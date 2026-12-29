import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    debugSetPendingReferralCodeSync(null);
    debugPendingReferralBeforePrefs = null;
  });

  test('stash then peek: an unconfirmed code is not taken', () async {
    await stashPendingReferralCode('  AB12CD  ', kind: ReferralLinkKind.invite);
    expect(
      await peekPendingReferral(),
      const PendingReferral(code: 'AB12CD', kind: ReferralLinkKind.invite),
    );
    expect(pendingReferralCodeIsCurrent('AB12CD'), isTrue);
    expect(pendingReferralCodeIsCurrent('NEWER1'), isFalse);

    expect(await takeConfirmedPendingReferralCode(), isNull);
    expect(await peekPendingReferralCode(), 'AB12CD');
  });

  test('a confirmed code is taken once and then cleared', () async {
    await stashPendingReferralCode('AB12CD', confirmed: true);
    expect(await takeConfirmedPendingReferralCode(), 'AB12CD');
    expect(await peekPendingReferralCode(), isNull);
    expect(await takeConfirmedPendingReferralCode(), isNull);
  });

  test('confirmPendingReferralCodeIfEqual confirms only the same code', () async {
    await stashPendingReferralCode('AB12CD', kind: ReferralLinkKind.promo);
    await confirmPendingReferralCodeIfEqual('OTHER1');
    expect((await peekPendingReferral())!.confirmed, isFalse);

    await confirmPendingReferralCodeIfEqual('AB12CD');
    expect(
      await peekPendingReferral(),
      const PendingReferral(code: 'AB12CD', kind: ReferralLinkKind.promo, confirmed: true),
    );
  });

  test('a revoked confirmation keeps the code and its kind, also after a restart', () async {
    await stashPendingReferralCode('AB12CD', kind: ReferralLinkKind.promo, confirmed: true);

    await revokePendingReferralConfirmation();

    const unconfirmed = PendingReferral(code: 'AB12CD', kind: ReferralLinkKind.promo);
    expect(await peekPendingReferral(), unconfirmed);
    debugSetPendingReferralCodeSync(null);
    expect(await peekPendingReferral(), unconfirmed);
    expect(await takeConfirmedPendingReferralCode(), isNull);
  });

  test('revoking without a code stores nothing', () async {
    await revokePendingReferralConfirmation();
    expect(await peekPendingReferral(), isNull);
  });

  test('a newer code replaces a confirmed one unconfirmed', () async {
    await stashPendingReferralCode('AB12CD', confirmed: true);
    await stashPendingReferralCode('NEWER1');
    expect(await peekPendingReferral(), const PendingReferral(code: 'NEWER1'));
    expect(await takeConfirmedPendingReferralCode(), isNull);
  });

  test('the confirmation survives a restart', () async {
    await stashPendingReferralCode('AB12CD', kind: ReferralLinkKind.invite, confirmed: true);
    debugSetPendingReferralCodeSync(null);
    expect(
      await peekPendingReferral(),
      const PendingReferral(code: 'AB12CD', kind: ReferralLinkKind.invite, confirmed: true),
    );
  });

  test('a code stored before the confirmation record is unconfirmed', () async {
    SharedPreferences.setMockInitialValues({pendingReferralCodeKey: 'AB12CD'});
    expect(await peekPendingReferral(), const PendingReferral(code: 'AB12CD'));
    expect(await takeConfirmedPendingReferralCode(), isNull);
  });

  test('a confirmation record of another code does not confirm the stored code', () async {
    SharedPreferences.setMockInitialValues({
      pendingReferralCodeKey: 'AB12CD',
      pendingReferralMetaKey: '{"code":"OTHER1","kind":"invite","confirmed":true}',
    });
    expect(await peekPendingReferral(), const PendingReferral(code: 'AB12CD'));
  });

  test('an unreadable confirmation record leaves the code unconfirmed', () async {
    SharedPreferences.setMockInitialValues({
      pendingReferralCodeKey: 'AB12CD',
      pendingReferralMetaKey: '{',
    });
    expect(await peekPendingReferral(), const PendingReferral(code: 'AB12CD'));
  });

  test('ignores an empty stash and text that is not a code', () async {
    await stashPendingReferralCode('   ');
    expect(await peekPendingReferral(), isNull);

    await stashPendingReferralCode('x' * 33);
    expect(await peekPendingReferral(), isNull);

    await stashPendingReferralCode('AB%2F12');
    expect(await peekPendingReferral(), isNull);
  });

  test('extracts the code from a stashed invite URL', () async {
    await stashPendingReferralCode('https://realunit.app/invite/AB12CD');
    expect(await peekPendingReferralCode(), 'AB12CD');
  });

  test('peek reads a stored invite URL with the shared rule', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      pendingReferralCodeKey,
      'android-app://swiss.realunit.app/https/realunit.app/promo/EVT1',
    );
    expect(await peekPendingReferralCode(), 'EVT1');
    await prefs.setString(pendingReferralCodeKey, 'https://realunit.app/promo/EVT1%2Fx');
    expect(await peekPendingReferralCode(), isNull);
  });

  test('clear drops both memory and prefs', () async {
    await stashPendingReferralCode('EVT1', confirmed: true);
    await clearPendingReferralCode();
    expect(await peekPendingReferralCode(), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(pendingReferralCodeKey), isNull);
    expect(prefs.getString(pendingReferralMetaKey), isNull);
  });

  test('discardPendingReferralCodeIfEqual drops only a matching stash', () async {
    await stashPendingReferralCode('AB12CD');
    await discardPendingReferralCodeIfEqual('AB12CD');
    expect(await peekPendingReferralCode(), isNull);
  });

  test('discardPendingReferralCodeIfEqual leaves a newer distinct stash', () async {
    await stashPendingReferralCode('AB12CD');
    await stashPendingReferralCode('NEWER1');
    await discardPendingReferralCodeIfEqual('AB12CD');
    expect(await peekPendingReferralCode(), 'NEWER1');
  });

  test('after concurrent take and discard the code is not still claimable', () async {
    await stashPendingReferralCode('AB12CD', confirmed: true);
    final gate = Completer<void>();
    debugPendingReferralBeforePrefs = () => gate.future;
    addTearDown(() => debugPendingReferralBeforePrefs = null);

    final discarded = discardPendingReferralCodeIfEqual('AB12CD');
    await Future<void>.delayed(Duration.zero);
    final taken = takeConfirmedPendingReferralCode();
    gate.complete();
    await discarded;
    await taken;

    expect(await peekPendingReferralCode(), isNull);
    expect(await takeConfirmedPendingReferralCode(), isNull);
  });

  test('concurrent take and discard do not throw', () async {
    await stashPendingReferralCode('AB12CD', confirmed: true);
    await Future.wait<void>([
      takeConfirmedPendingReferralCode().then<void>((_) {}),
      discardPendingReferralCodeIfEqual('AB12CD'),
      takeConfirmedPendingReferralCode().then<void>((_) {}),
      discardPendingReferralCodeIfEqual('AB12CD'),
    ]);
    expect(await peekPendingReferralCode(), isNull);
  });

  test('a second take while the first is in flight returns null', () async {
    await stashPendingReferralCode('AB12CD', confirmed: true);
    final first = takeConfirmedPendingReferralCode();
    final second = takeConfirmedPendingReferralCode();
    final results = await Future.wait([first, second]);
    expect(results.where((code) => code == 'AB12CD').length, 1);
    expect(results.where((code) => code == null).length, 1);
    expect(await peekPendingReferralCode(), isNull);
  });
}
