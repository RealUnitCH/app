import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/screens/kyc/steps/registration/stash_resolved_referral_code.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';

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

  test('a pending link code, Continue on another code, then Skip keeps the link code', () async {
    await stashPendingReferralCode('LINKY1', kind: ReferralLinkKind.invite);
    final stash = TypedReferralStash();
    stash.onResolved('TYPEDX');
    await stash.confirm();
    expect(await peekPendingReferral(), const PendingReferral(code: 'TYPEDX', confirmed: true));

    await stash.skip();
    expect(
      await peekPendingReferral(),
      const PendingReferral(code: 'LINKY1', kind: ReferralLinkKind.invite),
    );
    // Unconfirmed: nothing is bound before the user applies it.
    expect(await takeConfirmedPendingReferralCode(), isNull);
  });

  test('a pending link code, Continue on another code, then Continue on an empty field '
      'keeps the link code', () async {
    await stashPendingReferralCode('LINKY1', kind: ReferralLinkKind.promo);
    final stash = TypedReferralStash();
    stash.onResolved('TYPEDX');
    await stash.confirm();

    stash.onResolved(null);
    await stash.confirm();
    expect(
      await peekPendingReferral(),
      const PendingReferral(code: 'LINKY1', kind: ReferralLinkKind.promo),
    );
  });

  test('a confirmed earlier code comes back confirmed after Skip', () async {
    await stashPendingReferralCode('EARLY1', confirmed: true);
    final stash = TypedReferralStash();
    stash.onResolved('TYPEDX');
    await stash.confirm();

    await stash.skip();
    expect(await peekPendingReferral(), const PendingReferral(code: 'EARLY1', confirmed: true));
  });

  test('Skip leaves a newer link code that replaced the confirmed code', () async {
    await stashPendingReferralCode('LINKY1', kind: ReferralLinkKind.invite);
    final stash = TypedReferralStash();
    stash.onResolved('TYPEDX');
    await stash.confirm();
    await stashPendingReferralCode('NEWER1', kind: ReferralLinkKind.promo);

    await stash.skip();
    expect(
      await peekPendingReferral(),
      const PendingReferral(code: 'NEWER1', kind: ReferralLinkKind.promo),
    );
  });

  test('Skip after the confirmed code was taken does not bring the link code back', () async {
    await stashPendingReferralCode('LINKY1', kind: ReferralLinkKind.invite);
    final stash = TypedReferralStash();
    stash.onResolved('TYPEDX');
    await stash.confirm();
    expect(await takeConfirmedPendingReferralCode(), 'TYPEDX');

    await stash.skip();
    expect(await peekPendingReferral(), isNull);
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
