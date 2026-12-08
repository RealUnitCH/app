import 'package:flutter_test/flutter_test.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/screens/kyc/steps/registration/stash_resolved_referral_code.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    debugSetPendingReferralCodeSync(null);
    debugStashResolvedReferralCode = null;
    debugTypedReferralAfterPeek = null;
  });

  tearDown(() {
    debugStashResolvedReferralCode = null;
    debugTypedReferralAfterPeek = null;
  });

  test('null resolved leaves a deeplink stash in place', () async {
    await stashPendingReferralCode('AB12CD');
    await stashResolvedReferralCode(null);
    expect(await peekPendingReferralCode(), 'AB12CD');
  });

  test('a resolved code overwrites the stash as confirmed', () async {
    await stashPendingReferralCode('OLD1');
    await stashResolvedReferralCode('EVT1');
    expect(await peekPendingReferral(), const PendingReferral(code: 'EVT1', confirmed: true));
  });

  test('a resolved code stores nothing before Continue', () async {
    final stash = TypedReferralStash();
    stash.onResolved('AB12CD');
    await stash.awaitIdle();
    expect(await peekPendingReferralCode(), isNull);
  });

  test('Continue stores the code as confirmed', () async {
    final stash = TypedReferralStash();
    stash.onResolved('AB12CD');
    await stash.confirm();
    expect(await peekPendingReferral(), const PendingReferral(code: 'AB12CD', confirmed: true));
  });

  test('Continue confirms a deeplink code accepted in the field and keeps its kind', () async {
    await stashPendingReferralCode('EVT1', kind: ReferralLinkKind.promo);
    final stash = TypedReferralStash();
    stash.onResolved('EVT1');
    await stash.confirm();
    expect(
      await peekPendingReferral(),
      const PendingReferral(code: 'EVT1', kind: ReferralLinkKind.promo, confirmed: true),
    );
  });

  test('Skip after Continue takes the typed code back', () async {
    final stash = TypedReferralStash();
    stash.onResolved('AB12CD');
    await stash.confirm();

    await stash.skip();
    expect(stash.resolved, isNull);
    expect(await peekPendingReferralCode(), isNull);
  });

  test('Skip after Continue on a deeplink code leaves it unconfirmed as before', () async {
    await stashPendingReferralCode('EVT1', kind: ReferralLinkKind.promo);
    final stash = TypedReferralStash();
    stash.onResolved('EVT1');
    await stash.confirm();

    await stash.skip();
    expect(
      await peekPendingReferral(),
      const PendingReferral(code: 'EVT1', kind: ReferralLinkKind.promo),
    );
  });

  test('Skip leaves a distinct deeplink when nothing was typed', () async {
    await stashPendingReferralCode('EVT1');
    final stash = TypedReferralStash();
    await stash.skip();
    expect(await peekPendingReferralCode(), 'EVT1');
  });

  test('Continue without a code takes an earlier confirmation back', () async {
    final stash = TypedReferralStash();
    stash.onResolved('AB12CD');
    await stash.confirm();
    stash.onResolved(null);
    await stash.confirm();
    expect(await peekPendingReferralCode(), isNull);
  });

  test('persistIfStillCurrent does not overwrite a newer deeplink', () async {
    final stash = TypedReferralStash();
    stash.onResolved('AB12CD');
    await stash.confirm();
    await stashPendingReferralCode('NEWER1');
    await stash.persistIfStillCurrent();
    expect(await peekPendingReferralCode(), 'NEWER1');
  });

  test('persistIfStillCurrent does not overwrite a deeplink that lands after peek', () async {
    final stash = TypedReferralStash();
    stash.onResolved('AB12CD');
    await stash.confirm();
    debugTypedReferralAfterPeek = () => stashPendingReferralCode('NEWER1');
    await stash.persistIfStillCurrent();
    expect(await peekPendingReferralCode(), 'NEWER1');
  });

  test('persistIfStillCurrent writes only a code confirmed with Continue', () async {
    final stash = TypedReferralStash();
    stash.onResolved('AB12CD');
    await stash.persistIfStillCurrent();
    expect(await peekPendingReferralCode(), isNull);

    await stash.confirm();
    await clearPendingReferralCode();
    await stash.persistIfStillCurrent();
    expect(await peekPendingReferral(), const PendingReferral(code: 'AB12CD', confirmed: true));
  });
}
