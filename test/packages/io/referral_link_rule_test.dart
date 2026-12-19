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
        'android-app://swiss.realunit.app/https/realunit.app/INVITE/AB12CD',
        'ios-app://6759720010/realunit-wallet/Invite/AB12CD',
        'ios-app://6759720010/PROMO/AB12CD',
        'https://realunit.app/%49nvite/AB12CD',
      ]) {
        final result = readReferralLink(link);
        expect(result.status, ReferralLinkStatus.none, reason: link);
        expect(result.kind, isNull, reason: link);
      }
    });

    test('except in host position, where it is compared in lower case', () {
      for (final (link, kind) in [
        ('realunit-wallet://INVITE/AB12CD', ReferralLinkKind.invite),
        ('REALUNIT-WALLET://Promo/AB12CD', ReferralLinkKind.promo),
        ('intent://PROMO/AB12CD#Intent;scheme=realunit-wallet;end', ReferralLinkKind.promo),
        ('intent://Invite/AB12CD#Intent;scheme=realunit-wallet;end', ReferralLinkKind.invite),
      ]) {
        final result = readReferralLink(link);
        expect(result.kind, kind, reason: link);
        expect(result.code, 'AB12CD', reason: link);
      }
    });

    test('a nested link with an upper-case kind under a code key is rejected', () {
      const link = 'https://realunit.app/invite?code=https%3A%2F%2Frealunit.app%2FINVITE%2FAB12CD';
      expect(readReferralLink(link).status, ReferralLinkStatus.rejected);
    });
  });

  group('the outer link is read in the form a parsed URI shows (R2)', () {
    // Each link gives the same result raw and through Uri.parse, the form
    // the router hands the app.
    void expectBoth(
      String link,
      ReferralLinkStatus status,
      ReferralLinkKind? kind, [
      String? code,
    ]) {
      for (final text in [link, Uri.parse(link).toString()]) {
        final result = readReferralLink(text);
        expect(result.status, status, reason: text);
        expect(result.kind, kind, reason: text);
        expect(result.code, code, reason: text);
      }
    }

    test('unreserved escapes are replaced before the link is read', () {
      expectBoth(
        'https://realunit.app/%69nvite/AB12CD',
        ReferralLinkStatus.code,
        ReferralLinkKind.invite,
        'AB12CD',
      );
      expectBoth(
        'https://realunit.app/invite/%41B12CD',
        ReferralLinkStatus.code,
        ReferralLinkKind.invite,
        'AB12CD',
      );
      expectBoth(
        'https://realunit.app/promo?%63ode=%61b12cd',
        ReferralLinkStatus.code,
        ReferralLinkKind.promo,
        'AB12CD',
      );
      expectBoth(
        'https://realunit.app/invite/%2e/AB12CD',
        ReferralLinkStatus.code,
        ReferralLinkKind.invite,
        'AB12CD',
      );
      expectBoth(
        'realunit-wallet:%69nvite/AB12CD',
        ReferralLinkStatus.code,
        ReferralLinkKind.invite,
        'AB12CD',
      );
      expectBoth(
        'android-app://swiss.realunit.app/https/realunit.app/%69nvite/AB12CD',
        ReferralLinkStatus.code,
        ReferralLinkKind.invite,
        'AB12CD',
      );
      // Reserved escapes stay: an encoded slash still rejects.
      expectBoth(
        'https://realunit.app/invite/AB%2F12CD',
        ReferralLinkStatus.rejected,
        ReferralLinkKind.invite,
      );
    });

    test('a % that starts no valid escape is written as %25 in the same pass', () {
      // `%%33D` reads as `%253D`, a literal `%3D`, never as an escaped `=`.
      expectBoth(
        'https://realunit.app/invite?u=code%%33DAB12CD',
        ReferralLinkStatus.none,
        ReferralLinkKind.invite,
      );
      // `%%32%36` reads as `%2526`, a literal `%26`, so no `&` splits the
      // nested query and `x%26code` is no named key.
      expectBoth(
        'https://realunit.app/invite?u=x%%32%36code%3DAB12CD',
        ReferralLinkStatus.none,
        ReferralLinkKind.invite,
      );
      expectBoth('https://realunit.app/%%36%39nvite/AB12CD', ReferralLinkStatus.none, null);
      // A value with a stray `%` now decodes, so a wrapper ignores it.
      expectBoth(
        'https://realunit.app/invite/AB12CD?u=%zz&utm_content=50%',
        ReferralLinkStatus.code,
        ReferralLinkKind.invite,
        'AB12CD',
      );
      expectBoth(
        'https://realunit.app/invite?code=AB%zz',
        ReferralLinkStatus.rejected,
        ReferralLinkKind.invite,
      );
      expectBoth(
        'https://realunit.app/invite/AB%2',
        ReferralLinkStatus.rejected,
        ReferralLinkKind.invite,
      );
    });

    test('R0 counts the form with unreserved escapes replaced', () {
      // `invite/AB12CD?x=` counts 16; each `%41` counts 1 as `A`.
      final fits = 'https://realunit.app/invite/AB12CD?x=${'%41' * 2032}';
      expectBoth(fits, ReferralLinkStatus.code, ReferralLinkKind.invite, 'AB12CD');
      expectBoth('${fits}A', ReferralLinkStatus.rejected, ReferralLinkKind.invite);
      // `%2F` is no unreserved escape and still counts 3.
      final slashes = 'https://realunit.app/invite/AB12CD?x=${'%2F' * 677}A';
      expectBoth(slashes, ReferralLinkStatus.code, ReferralLinkKind.invite, 'AB12CD');
      expectBoth('${slashes}A', ReferralLinkStatus.rejected, ReferralLinkKind.invite);
    });

    test('scheme and host are compared in lower case, a default port is fine', () {
      for (final link in [
        'HTTPS://REALUNIT.APP/invite/AB12CD',
        'https://realunit.app:443/invite/AB12CD',
        'https://realunit.app:0443/invite/AB12CD',
        'http://www.realunit.app:80/invite/AB12CD',
        'https://dev.realunit.app:/invite/AB12CD',
      ]) {
        expectBoth(link, ReferralLinkStatus.code, ReferralLinkKind.invite, 'AB12CD');
      }
    });

    test('any other port makes the link not RealUnit', () {
      for (final link in [
        'https://realunit.app:8443/invite/AB12CD',
        'https://realunit.app:80/invite/AB12CD',
        'http://realunit.app:443/invite/AB12CD',
      ]) {
        expectBoth(link, ReferralLinkStatus.none, null);
      }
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

    test('an escaped tab before a nested host rejects the outer link', () {
      // The outer query still holds `%09` after its reading (R2).
      for (final key in ['u', 'code']) {
        expectResult(
          'https://realunit.app/invite?$key=https%3A%2F%2F%09realunit.app%2Finvite%2FAB12CD',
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

  group('the outer link from the operating system (R2)', () {
    ReferralLinkResult read(String link) => readReferralLink(link);

    test('leading and trailing C0 controls and spaces, tab and newline are removed', () {
      for (final link in [
        '\u0000 https://realunit.app/invite/AB12CD \u001f',
        'https://realunit.app/inv\tite/AB\n12CD\r',
        '\u0001realunit-wallet:invite/AB12CD\u0002',
      ]) {
        expect(read(link).code, 'AB12CD', reason: link);
      }
    });

    test('\\ counts as / only before the first ?', () {
      expect(read(r'https:\\realunit.app\invite\AB12CD').code, 'AB12CD');
      expect(read(r'https://realunit.app\invite\AB12CD?x=1').code, 'AB12CD');
      // In the query `\` stays: the nested link has the kind `invite\AB12CD`
      // and is foreign, so the wrapper is ignored.
      final nested = read(r'https://realunit.app/invite?u=realunit-wallet:invite\AB12CD');
      expect(nested.status, ReferralLinkStatus.none);
      expect(nested.kind, ReferralLinkKind.invite);
      expect(
        read(r'https://realunit.app/invite?code=realunit-wallet:invite\AB12CD').status,
        ReferralLinkStatus.rejected,
      );
    });

    test('a host with a character outside ASCII is no RealUnit link', () {
      for (final link in [
        'https://réalunit.app/invite/AB12CD',
        'https://ｒealunit.app/invite/AB12CD',
        'https://realunit.app%C3%A9/invite/AB12CD',
        'https://xn--realunit.appİ/invite/AB12CD',
        // Unicode lower case maps `İ` onto `i`; the host still is no RealUnit
        // host.
        'https://realunİt.app/invite/AB12CD',
        'https://REALUNİT.APP/invite/AB12CD',
        'https://realun%C4%B0t.app/invite/AB12CD',
        'intent://réalunit.app/invite/AB12CD#Intent;scheme=https;end',
      ]) {
        final result = read(link);
        expect(result.status, ReferralLinkStatus.none, reason: link);
        expect(result.kind, isNull, reason: link);
      }
      expect(read('https://REALUNIT.App/invite/AB12CD').code, 'AB12CD');
    });

    test('characters outside printable ASCII count as their UTF-8 escapes for R0', () {
      // `invite/AB12CD?x=` is 16 characters; each `é` counts as `%C3%A9`.
      final fits = 'https://realunit.app/invite/AB12CD?x=${'é' * 338}AAAA';
      expect(read(fits).code, 'AB12CD');
      expect(read('${fits}A').status, ReferralLinkStatus.rejected);
      // Read literally this link has only 417 characters.
      expect(
        read('https://realunit.app/invite/AB12CD?x=${'é' * 400}').status,
        ReferralLinkStatus.rejected,
      );
      // A space and a control character inside count as escapes too.
      final spaces = 'https://realunit.app/invite/AB12CD?x=${' ' * 677}A';
      expect(read(spaces).code, 'AB12CD');
      expect(read('${spaces}A').status, ReferralLinkStatus.rejected);
      expect(
        read('realunit-wallet:invite/AB12CD?x=${'é' * 400}').status,
        ReferralLinkStatus.rejected,
      );
    });

    group('R0 counts a character the same, escaped or not', () {
      // `invite/AB12CD?x=` counts 16, so the rest of the query may count 2032.
      void expectLimit(String unit, int unitCount, {String fill = 'A'}) {
        final times = 2032 ~/ unitCount;
        final rest = 2032 - times * unitCount;
        final fits = 'https://realunit.app/invite/AB12CD?x=${unit * times}${fill * rest}';
        expect(read(fits).code, 'AB12CD', reason: '$unit fits');
        expect(read('${fits}A').status, ReferralLinkStatus.rejected, reason: '$unit over');
      }

      test('escapes and the listed ASCII characters count 3', () {
        for (final unit in [
          '%2F',
          '%7c',
          ' ',
          '"',
          "'",
          '<',
          '>',
          r'\',
          '^',
          '`',
          '{',
          '|',
          '}',
          '[',
          ']',
        ]) {
          expectLimit(unit, 3);
        }
      });

      test('a % that starts no valid escape counts 3', () {
        expectLimit('%', 3, fill: 'x');
        expectLimit('%G', 4);
      });

      test('other printable ASCII counts 1', () {
        expectLimit('a', 1);
        expectLimit('=', 1);
      });

      test('outside printable ASCII: 3 per UTF-8 byte, a lone surrogate as U+FFFD', () {
        expectLimit('\u0001', 3);
        expectLimit('\u007f', 3);
        expectLimit('é', 6);
        expectLimit('€', 9);
        expectLimit('😀', 12);
        expectLimit('\ud800', 9);
        expectLimit('\udc00', 9);
      });

      test('a nested link is counted literally from its kind to the end of its query', () {
        // `invite/AB12CD?x=` counts 16 in the nested link as well; each `+`
        // counts 1 in the outer link and becomes a space that counts 3 in the
        // nested one. The nested fragment does not count.
        String nested(int n, [String extra = '']) =>
            'https://realunit.app/invite?u=https%3A%2F%2Frealunit.app%2Finvite%2FAB12CD%3Fx%3D${'+' * n}$extra'
            '%23${'x' * 10}';
        expect(readReferralLink(nested(677, 'A')).code, 'AB12CD');
        expect(readReferralLink(nested(677, 'AA')).status, ReferralLinkStatus.rejected);
        expect(
          readInstallReferrer(
            'utm_content=${Uri.encodeComponent('https://realunit.app/invite/AB12CD?x=${'é' * 338}AAAA')}',
          ).code,
          'AB12CD',
        );
        expect(
          readInstallReferrer(
            'utm_content=${Uri.encodeComponent('https://realunit.app/invite/AB12CD?x=${'é' * 338}AAAAA')}',
          ).status,
          ReferralLinkStatus.rejected,
        );
      });

      test('a nested link counts a character outside the BMP as its four UTF-8 bytes', () {
        // The nested link arrives decoded, so `😀` is a surrogate pair there.
        // It counts 12 (not 9 for each half): `invite/AB12CD?x=` counts 16,
        // 169 emoji count 2028 and four more letters reach 2048.
        String referrer(String tail) => 'utm_content=${Uri.encodeComponent(
          'https://realunit.app/invite/AB12CD?x=${'😀' * 169}$tail',
        )}';
        expect(readInstallReferrer(referrer('AAAA')).code, 'AB12CD');
        expect(readInstallReferrer(referrer('AAAAA')).status, ReferralLinkStatus.rejected);
      });
    });

    test('encoding does not change what a value decodes to', () {
      expect(read('https://realunit.app/invite?code=ＡＢ１２ＣＤ').status, ReferralLinkStatus.rejected);
      expect(read('https://realunit.app/invite?Cöde=AB12CD&code=BBB222').code, 'BBB222');
      expect(read('https://realunit.app/invite/AB12CD?x=ä b').code, 'AB12CD');
    });
  });

  group('decoding keeps every character (R3, R4)', () {
    test('a leading byte-order mark stays part of the value', () {
      for (final link in [
        'https://realunit.app/invite/%EF%BB%BFAB12CD',
        'https://realunit.app/invite?code=%EF%BB%BFAB12CD',
        'https://realunit.app/invite?u=code%3D%25EF%25BB%25BFAB12CD',
        'https://realunit.app/invite?u=https%3A%2F%2Frealunit.app%2Finvite%2F%25EF%25BB%25BFAB12CD',
        'https://realunit.app/invite/\uFEFFAB12CD',
      ]) {
        expect(readReferralLink(link).status, ReferralLinkStatus.rejected, reason: link);
      }
      expect(readInstallReferrer('code=%EF%BB%BFAB12CD').status, ReferralLinkStatus.rejected);
      expect(
        readReferralLink('https://realunit.app/invite/AB12CD?%EF%BB%BFcode=BBB222').code,
        'AB12CD',
      );
    });

    test('index.html folds ASCII letters only', () {
      expect(
        readReferralLink('https://realunit.app/invite/INDEX.HTML').status,
        ReferralLinkStatus.none,
      );
      for (final link in [
        'https://realunit.app/invite/%C4%B0NDEX.html',
        'https://realunit.app/invite/İNDEX.html',
        'https://realunit.app/invite/%C4%B1ndex.html',
        'https://realunit.app/promo/ıNDEX.HTML',
      ]) {
        expect(readReferralLink(link).status, ReferralLinkStatus.rejected, reason: link);
      }
    });
  });

  test('a result prints its status, kind and code', () {
    expect(
      readReferralLink('https://realunit.app/promo/EVT12').toString(),
      'ReferralLinkResult(ReferralLinkStatus.code, ReferralLinkKind.promo, EVT12)',
    );
    expect(
      readReferralLink('https://realunit.app/invite/AB%2F12CD').toString(),
      'ReferralLinkResult(ReferralLinkStatus.rejected, ReferralLinkKind.invite, null)',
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
