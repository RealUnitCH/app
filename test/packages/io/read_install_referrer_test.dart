import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';

/// The install referrer reader (R8 of `docs/referral-link-rule.md`) beyond
/// the shared cases in `referral_link_vectors_test.dart`.
void main() {
  String? code(String referrer) => readInstallReferrer(referrer).code;

  test('reads invite=, promo= and code= with their kind', () {
    expect(readInstallReferrer('invite=AB12CD').kind, ReferralLinkKind.invite);
    expect(readInstallReferrer('promo=EVT12').kind, ReferralLinkKind.promo);
    final open = readInstallReferrer('code=AB12CD');
    expect(open.code, 'AB12CD');
    expect(open.kind, isNull);
  });

  test('decodes a referrer without = exactly once', () {
    expect(code('invite%3DAB12CD'), 'AB12CD');
    expect(code('invite%3dAB12CD'), 'AB12CD');
    expect(code('invite%253DAB12CD'), isNull);
  });

  test('keeps the code next to utm fields and an empty code key', () {
    expect(code('utm_source=google-play&invite=EVT12'), 'EVT12');
    expect(code('invite=&promo=EVT12'), 'EVT12');
  });

  test('reads a nested query or a RealUnit link in a wrapper key', () {
    expect(code('utm_content=promo%3DEVT12'), 'EVT12');
    expect(code('utm_source=google-play&referrer=invite%3DAB12CD'), 'AB12CD');
    expect(code('u=invite%3DAB12CD'), 'AB12CD');
    expect(code('utm_content=https://realunit.app/invite/AB12CD'), 'AB12CD');
    expect(code('link=https%3A%2F%2Frealunit.app%2Fpromo%2FEVT12'), 'EVT12');
  });

  test('ignores campaign names and foreign links in wrapper keys', () {
    expect(readInstallReferrer('utm_content=summer-sale').status, ReferralLinkStatus.none);
    expect(code('utm_content=summer-sale&u=invite%3DAB12CD'), 'AB12CD');
    expect(code('u=https://example.com/&link=https://realunit.app/promo/EVT12'), 'EVT12');
  });

  test('rejects instead of guessing', () {
    for (final referrer in [
      'invite=https://example.com&code=AB12CD',
      'invite=${'X' * 33}',
      'invite=AB%2F12',
      'invite=AB12CD.',
      'promo=https://realunit.app/invite/AB12CD',
      'utm_content=invite%3DAAA111&invite=BBB222',
    ]) {
      expect(readInstallReferrer(referrer).status, ReferralLinkStatus.rejected, reason: referrer);
    }
  });

  test('compares keys exactly and reads no link as the whole referrer', () {
    for (final referrer in [
      '',
      'utm_source=google-play',
      'Invite=AB12CD',
      '\u200Einvite=AB12CD',
      'https://realunit.app/invite/AB12CD',
      'https://realunit.app?invite=AB12CD',
      'invite/AB12CD',
    ]) {
      expect(readInstallReferrer(referrer).status, ReferralLinkStatus.none, reason: referrer);
    }
  });

  test('the link size limit does not apply to the referrer itself', () {
    expect(code('invite=AB12CD&x=${'y' * kReferralLinkMaxLength}'), 'AB12CD');
  });

  test('a nested link in the referrer keeps the link size limit', () {
    final long = 'https://realunit.app/invite/AB12CD?x=${'y' * kReferralLinkMaxLength}';
    final referrer = 'utm_content=${Uri.encodeComponent(long)}';
    expect(readInstallReferrer(referrer).status, ReferralLinkStatus.rejected);
  });
}
