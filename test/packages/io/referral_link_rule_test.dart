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
