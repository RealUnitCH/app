import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';

/// Parts of the shared link rule (`docs/referral-link-rule.md`) beyond the
/// shared cases in `referral_link_vectors_test.dart`: the size limit in the
/// app carriers and the letter case of the kind in them.
void main() {
  String query(int length) => 'x=${'A' * (length - 2)}';

  group('R0 is measured from the kind to the end of the query', () {
    test('the scheme, host and fragment do not count', () {
      // `invite/AB12CD?` is 14 characters, the query fills the rest.
      final link = 'https://www.realunit.app/invite/AB12CD?${query(kReferralLinkMaxLength - 14)}';
      expect(readReferralLink(link).code, 'AB12CD');
      expect(readReferralLink('$link#${'F' * 4000}').code, 'AB12CD');
      expect(readReferralLink('${link}A').status, ReferralLinkStatus.rejected);
    });

    test('in an app carrier it is measured on the RealUnit link inside', () {
      final q = query(kReferralLinkMaxLength - 14);
      for (final carrier in [
        'intent://realunit.app/invite/AB12CD?$q#Intent;scheme=https;package=swiss.realunit.app;end',
        'intent://invite/AB12CD?$q#Intent;scheme=realunit-wallet;end',
        'android-app://swiss.realunit.app/https/realunit.app/invite/AB12CD?$q',
        'ios-app://6759720010/realunit-wallet/invite/AB12CD?$q',
      ]) {
        expect(readReferralLink(carrier).code, 'AB12CD', reason: carrier);
        final over = carrier.replaceFirst('?x=', '?x=A');
        final result = readReferralLink(over);
        expect(result.status, ReferralLinkStatus.rejected, reason: over);
        expect(result.kind, ReferralLinkKind.invite, reason: over);
      }
    });

    test('a link that is no referral link is never rejected for its size', () {
      final link = 'https://realunit.app/other?${query(5000)}';
      expect(readReferralLink(link).status, ReferralLinkStatus.none);
    });
  });

  group('the kind is lower case only', () {
    test('also in the app carriers', () {
      for (final link in [
        'realunit-wallet:INVITE/AB12CD',
        'realunit-wallet:Promo/AB12CD',
        'intent://realunit.app/Invite/AB12CD#Intent;scheme=https;end',
        'intent://PROMO/AB12CD#Intent;scheme=realunit-wallet;end',
        'android-app://swiss.realunit.app/https/realunit.app/INVITE/AB12CD',
        'ios-app://6759720010/realunit-wallet/Invite/AB12CD',
        'ios-app://6759720010/PROMO/AB12CD',
      ]) {
        final result = readReferralLink(link);
        expect(result.status, ReferralLinkStatus.none, reason: link);
        expect(result.kind, isNull, reason: link);
      }
    });

    test('a nested link with an upper-case kind under a code key is rejected', () {
      const link = 'https://realunit.app/invite?code=https%3A%2F%2Frealunit.app%2FINVITE%2FAB12CD';
      expect(readReferralLink(link).status, ReferralLinkStatus.rejected);
    });
  });

  group('a link nested in a query value is read literally (R4, R5)', () {
    void expectResult(String link, ReferralLinkStatus status, [String? code]) {
      final result = readReferralLink(link);
      expect(result.status, status, reason: link);
      expect(result.code, code, reason: link);
      expect(result.kind, ReferralLinkKind.invite, reason: link);
    }

    test('a value with a leading space is no link value but a nested query', () {
      expectResult(
        'https://realunit.app/invite?u=+https%3A%2F%2Fexample.com%2F%3Fa%3D1%26code%3DXYZ123',
        ReferralLinkStatus.code,
        'XYZ123',
      );
    });

    test('a link value in the query of a nested link rejects', () {
      expectResult(
        'https://realunit.app/invite?code=https%3A%2F%2Frealunit.app%2Finvite%2FAB12CD'
        '%3Fu%3Dhttps%3A%2F%2Fexample.com%2F%3Fx%3D1',
        ReferralLinkStatus.rejected,
      );
    });

    test('the query of a nested link starts at its first ?', () {
      expectResult(
        'https://realunit.app/invite?u=realunit-wallet%3Ainvite%2FAB12CD%3Fx%3D%2F%2F%2541',
        ReferralLinkStatus.code,
        'AB12CD',
      );
    });

    test('the host is compared exactly, ASCII letters in any case', () {
      expectResult(
        'https://realunit.app/invite?u=HTTPS%3A%2F%2FWWW.RealUnit.APP%2Finvite%2FAB12CD',
        ReferralLinkStatus.code,
        'AB12CD',
      );
      for (final host in [
        'realunit.app.',
        'realunit.app%3A443',
        'x%40realunit.app',
        'realunit.app%5Cinvite',
        'example.com%5C%40realunit.app',
        'realunit%252eapp',
        '%09realunit.app',
      ]) {
        expectResult(
          'https://realunit.app/invite?u=https%3A%2F%2F$host%2Finvite%2FAB12CD',
          ReferralLinkStatus.none,
        );
        expectResult(
          'https://realunit.app/invite?code=https%3A%2F%2F$host%2Finvite%2FAB12CD',
          ReferralLinkStatus.rejected,
        );
      }
    });

    test('nothing is removed, \\ is ordinary and dot segments stay', () {
      for (final path in [
        'invite%2F.%2FAB12CD',
        'invite%2F..%2Finvite%2FAB12CD',
        'invite%2FAB12CD%09',
        'invite%2FAB%0A12CD',
        'invite%2F%2FAB12CD',
      ]) {
        expectResult(
          'https://realunit.app/invite?u=https%3A%2F%2Frealunit.app%2F$path',
          ReferralLinkStatus.rejected,
        );
      }
      // `invite\AB12CD` is no kind: the nested link is foreign.
      expectResult(
        'https://realunit.app/invite?u=https%3A%2F%2Frealunit.app%2Finvite%5CAB12CD',
        ReferralLinkStatus.none,
      );
      expectResult(
        'https://realunit.app/invite?code=realunit-wallet%3Ainvite%5CAB12CD',
        ReferralLinkStatus.rejected,
      );
    });

    test('realunit-wallet: takes an optional // and one leading /', () {
      for (final value in [
        'realunit-wallet%3Ainvite%2FAB12CD',
        'REALUNIT-WALLET%3A%2F%2Finvite%2FAB12CD',
        'realunit-wallet%3A%2Finvite%2FAB12CD',
        'realunit-wallet%3A%2F%2F%2Finvite%2FAB12CD%2F',
      ]) {
        expectResult('https://realunit.app/invite?u=$value', ReferralLinkStatus.code, 'AB12CD');
      }
      expectResult(
        'https://realunit.app/invite?u=realunit-wallet%3A%2F%2F%2F%2Finvite%2FAB12CD',
        ReferralLinkStatus.none,
      );
    });

    test('the fragment of a nested link is ignored', () {
      expectResult(
        'https://realunit.app/invite?code=https%3A%2F%2Frealunit.app%2Finvite%23%3Fcode%3DAB12CD',
        ReferralLinkStatus.rejected,
      );
      expectResult(
        'https://realunit.app/invite?u=https%3A%2F%2Frealunit.app%2Finvite%2FAB12CD%23%3Fcode%3DZZ99ZZ',
        ReferralLinkStatus.code,
        'AB12CD',
      );
    });

    test('a leading ? of a nested query is part of the first key', () {
      expectResult('https://realunit.app/invite?u=%3Fcode%3DAB12CD', ReferralLinkStatus.none);
      expectResult(
        'https://realunit.app/invite?u=%3Fa%3D1%26code%3DAB12CD',
        ReferralLinkStatus.code,
        'AB12CD',
      );
    });

    test('nothing nests further', () {
      for (final value in [
        // a nested query with a link value under a code or wrapper key
        'code%3Dhttps%253A%252F%252Frealunit.app%252Finvite%252FAB12CD',
        'u%3Dhttps%253A%252F%252Frealunit.app%252Finvite%252FAB12CD',
        // a nested query with a wrapper value that holds `=`
        'u%3Dcode%253DAB12CD',
        // the query of a nested link with a link value or a value with `=`
        'https%3A%2F%2Frealunit.app%2Finvite%3Fu%3Drealunit-wallet%3Ainvite%2FAB12CD',
        'https%3A%2F%2Frealunit.app%2Finvite%3Fq%3Dcode%253DAB12CD',
        // a code key whose value is no code
        'https%3A%2F%2Frealunit.app%2Finvite%3Fcode%3Dspring%2520sale',
      ]) {
        expectResult('https://realunit.app/invite?u=$value', ReferralLinkStatus.rejected);
      }
      expectResult(
        'https://realunit.app/invite?u=https%3A%2F%2Frealunit.app%2Finvite%2FAB12CD%3Futm_content%3Dspring',
        ReferralLinkStatus.code,
        'AB12CD',
      );
    });

    test('a nested link or key of another kind rejects', () {
      for (final value in [
        'https%3A%2F%2Frealunit.app%2Fpromo%2FAB12CD',
        'promo%3DAB12CD',
        'https%3A%2F%2Frealunit.app%2Finvite%3Fpromo%3DAB12CD',
      ]) {
        expectResult('https://realunit.app/invite?u=$value', ReferralLinkStatus.rejected);
      }
    });

    test(
      'a nested link without a code is ignored under a wrapper key and rejected under a code key',
      () {
        expectResult(
          'https://realunit.app/invite/AB12CD?u=https%3A%2F%2Frealunit.app%2Finvite',
          ReferralLinkStatus.code,
          'AB12CD',
        );
        expectResult(
          'https://realunit.app/invite/AB12CD?code=https%3A%2F%2Frealunit.app%2Finvite',
          ReferralLinkStatus.rejected,
        );
      },
    );
  });

  test('// after the kind is rejected in every form', () {
    for (final link in [
      'https://realunit.app/invite//',
      'https://realunit.app/invite//AB12CD',
      'https://realunit.app/invite/AB12CD//',
      'realunit-wallet://invite//AB12CD',
      'realunit-wallet:invite//',
      'realunit-wallet:promo/AB12CD//',
    ]) {
      expect(readReferralLink(link).status, ReferralLinkStatus.rejected, reason: link);
    }
  });
}
