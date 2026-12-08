import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fake_async/fake_async.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:realunit_wallet/packages/io/install_referrer_port.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/setup/routing/capture_install_referrer.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';

class _FakePort implements InstallReferrerPort {
  _FakePort(this.value, {this.throwing = false});

  final String? value;
  final bool throwing;
  int calls = 0;

  @override
  Future<String?> readInstallReferrer() async {
    calls += 1;
    if (throwing) throw StateError('channel down');
    return value;
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    debugSetPendingReferralCodeSync(null);
  });

  test('stashes the invite code from a Play referrer once, unconfirmed, then consumes', () async {
    final prefs = await SharedPreferences.getInstance();
    final port = _FakePort('invite=AB12CD');

    await captureInstallReferrer(prefs: prefs, port: port);
    expect(
      await peekPendingReferral(),
      const PendingReferral(code: 'AB12CD', kind: ReferralLinkKind.invite),
    );
    expect(prefs.getBool(installReferrerConsumedKey), isTrue);

    await captureInstallReferrer(prefs: prefs, port: port);
    expect(port.calls, 1);
  });

  test('a code key keeps the kind open', () async {
    final prefs = await SharedPreferences.getInstance();

    await captureInstallReferrer(prefs: prefs, port: _FakePort('code=EVT12'));
    expect(await peekPendingReferral(), const PendingReferral(code: 'EVT12'));
  });

  test('marks consumed when Play returns an empty referrer', () async {
    final prefs = await SharedPreferences.getInstance();
    final port = _FakePort('');

    await captureInstallReferrer(prefs: prefs, port: port);
    expect(await peekPendingReferralCode(), isNull);
    expect(prefs.getBool(installReferrerConsumedKey), isTrue);
  });

  test('a rejected referrer stashes nothing and is consumed', () async {
    final prefs = await SharedPreferences.getInstance();

    await captureInstallReferrer(prefs: prefs, port: _FakePort('promo=ATTK1234%2Fpromo%2FEVT1'));
    expect(await peekPendingReferralCode(), isNull);
    expect(prefs.getBool(installReferrerConsumedKey), isTrue);
  });

  test('consumes on a channel failure so app start does not fail again', () async {
    final prefs = await SharedPreferences.getInstance();
    final port = _FakePort(null, throwing: true);

    await captureInstallReferrer(prefs: prefs, port: port);
    expect(prefs.getBool(installReferrerConsumedKey), isTrue);
    expect(port.calls, 1);
  });

  test('consumes the referrer also when storing its code fails', () async {
    final prefs = await SharedPreferences.getInstance();

    await captureInstallReferrer(
      prefs: prefs,
      port: _FakePort('invite=AB12CD'),
      stash: (code, {kind}) async => throw StateError('storage full'),
    );
    expect(prefs.getBool(installReferrerConsumedKey), isTrue);
  });

  test('does not consume a null referrer (Play timeout) so the next launch retries', () async {
    final prefs = await SharedPreferences.getInstance();
    final port = _FakePort(null);

    await captureInstallReferrer(prefs: prefs, port: port);
    expect(prefs.getBool(installReferrerConsumedKey), isNot(true));
    expect(await peekPendingReferralCode(), isNull);
  });

  test('does not consume a hung Play read so setup is not stuck', () async {
    final prefs = await SharedPreferences.getInstance();
    fakeAsync((async) {
      final port = _HungPort();
      var finished = false;
      captureInstallReferrer(prefs: prefs, port: port).then((_) {
        finished = true;
      });
      async.elapse(const Duration(seconds: 4));
      expect(finished, isTrue);
      expect(prefs.getBool(installReferrerConsumedKey), isNot(true));
    });
  });
}

class _HungPort implements InstallReferrerPort {
  @override
  Future<String?> readInstallReferrer() => Completer<String?>().future;
}
