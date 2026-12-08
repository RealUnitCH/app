import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/io/install_referrer_port.dart';
import 'package:realunit_wallet/packages/io/normalize_referral_code.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/setup/routing/boot_navigation.dart';
import 'package:realunit_wallet/setup/routing/capture_install_referrer.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:realunit_wallet/setup/routing/routes/app_link_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockPinAuthCubit extends Mock implements PinAuthCubit {}

class _FakePort implements InstallReferrerPort {
  _FakePort(this.value);

  final String value;

  @override
  Future<String?> readInstallReferrer() async => value;
}

/// Malformed links and install referrers (invalid UTF-8 escapes) carry no
/// code and never throw: not in the parsers, not in the router redirect, and
/// not in [captureInstallReferrer], which must not fail every app start.
void main() {
  const referrers = [
    'https://realunit.app/x/%FF',
    'https%3A%2F%2Frealunit.app%2Fx%2F%25FF',
    'invite%3D%FF',
    'utm_content=%FF',
  ];

  const links = [
    'https://realunit.app/promo?x=%FF',
    'realunit-wallet://open?x=%FF',
    'https://realunit.app/invite/%FF',
    'realunit-wallet://invite?code=%FF',
  ];

  group('parsers', () {
    for (final referrer in referrers) {
      test('install referrer $referrer', () {
        expect(readInstallReferrer(referrer).code, isNull);
      });
    }

    for (final link in links) {
      test('link $link', () {
        expect(extractReferralInviteCode(Uri.parse(link)), isNull);
        expect(readReferralLink(link).code, isNull);
        expect(referralCodeFromInput(link), isNull);
      });
    }
  });

  group('captureInstallReferrer', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      debugSetPendingReferralCodeSync(null);
    });

    for (final referrer in referrers) {
      test('returns normally and consumes $referrer', () async {
        final prefs = await SharedPreferences.getInstance();

        await captureInstallReferrer(prefs: prefs, port: _FakePort(referrer));

        expect(prefs.getBool(installReferrerConsumedKey), isTrue);
        expect(await peekPendingReferralCode(), isNull);
      });
    }
  });

  group('router redirect', () {
    setUp(() {
      final pinAuthCubit = _MockPinAuthCubit();
      when(() => pinAuthCubit.state).thenReturn(
        const PinAuthState(isPinVerified: true, isPinSetup: true),
      );
      GetIt.instance.registerSingleton<PinAuthCubit>(pinAuthCubit);
      SharedPreferences.setMockInitialValues({});
      debugSetPendingReferralCodeSync(null);
    });

    tearDown(() => GetIt.instance.reset());

    for (final link in links) {
      testWidgets('a warm $link keeps the current screen', (tester) async {
        late final GoRouter router;
        router = GoRouter(
          initialLocation: '/dashboard',
          redirect: (context, state) => appLinkSchemeRedirect(
            state,
            effectiveLocation(router.routerDelegate.currentConfiguration),
            router,
          ),
          onException: appLinkOnException,
          routes: [
            GoRoute(
              path: '/home',
              builder: (_, _) => const Scaffold(body: Text('HOME')),
            ),
            GoRoute(
              path: '/dashboard',
              builder: (_, _) => const Scaffold(body: Text('DASH')),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        router.go(link);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('DASH'), findsOne);
        expect(await peekPendingReferralCode(), isNull);
      });
    }
  });
}
