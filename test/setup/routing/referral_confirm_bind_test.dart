import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/io/install_referrer_port.dart';
import 'package:realunit_wallet/packages/io/referral_link_rule.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/dto/referral_bind_result_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';
import 'package:realunit_wallet/screens/kyc/steps/registration/stash_resolved_referral_code.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/setup/routing/boot_navigation.dart';
import 'package:realunit_wallet/setup/routing/capture_install_referrer.dart';
import 'package:realunit_wallet/setup/routing/referral_bind.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:realunit_wallet/setup/routing/routes/app_link_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockService extends Mock implements RealUnitReferralService {}

class _MockPinAuthCubit extends Mock implements PinAuthCubit {}

class _FakeReferrerPort implements InstallReferrerPort {
  _FakeReferrerPort(this.value);

  final String value;

  @override
  Future<String?> readInstallReferrer() async => value;
}

/// A code from outside the app (link, intent, install referrer) is bound only
/// after the user applied it in the confirmation, never while the app is
/// locked. A code confirmed with Continue on the registration step is bound
/// without a second prompt.
void main() {
  late _MockService service;
  late _MockPinAuthCubit pin;

  void unlocked(bool value) => when(() => pin.state).thenReturn(
    PinAuthState(isPinSetup: true, isPinVerified: value),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    debugSetPendingReferralCodeSync(null);
    debugResetBindInFlight();
    await GetIt.instance.reset();
    service = _MockService();
    when(() => service.bind(code: any(named: 'code'))).thenAnswer(
      (_) async => const ReferralBindResultDto(kind: 'Invite'),
    );
    GetIt.instance.registerSingleton<RealUnitReferralService>(service);
    pin = _MockPinAuthCubit();
    unlocked(true);
    GetIt.instance.registerSingleton<PinAuthCubit>(pin);
  });

  tearDown(() async {
    await GetIt.instance.reset();
    await clearPendingReferralCode();
    debugResetBindInFlight();
  });

  Future<GoRouter> pump(WidgetTester tester, {String initial = '/dashboard'}) async {
    late final GoRouter router;
    router = GoRouter(
      initialLocation: initial,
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
        GoRoute(
          path: '/verifyPin',
          builder: (_, _) => const Scaffold(body: Text('VERIFY')),
        ),
        GoRoute(
          path: '/kyc',
          builder: (_, _) => const BindReferralOnKycExit(child: Scaffold(body: Text('KYC'))),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('de'),
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: S.delegate.supportedLocales,
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  final prompt = find.text('Code einlösen?');

  testWidgets('a warm link in the unlocked app asks first and binds once on apply', (
    tester,
  ) async {
    final router = await pump(tester);

    router.go('realunit-wallet://invite/DUMMY1');
    await tester.pumpAndSettle();

    expect(prompt, findsOneWidget);
    expect(find.textContaining('Einladungscode DUMMY1'), findsOneWidget);
    verifyNever(() => service.bind(code: any(named: 'code')));

    await tester.tap(find.text('Einlösen'));
    await tester.pumpAndSettle();

    verify(() => service.bind(code: 'DUMMY1')).called(1);
    expect(await peekPendingReferral(), isNull);
  });

  for (final link in [
    'https://realunit.app/invite/DUMMY1',
    'realunit-wallet:invite/DUMMY1',
    'intent://realunit.app/invite/DUMMY1#Intent;scheme=https;package=swiss.realunit.app;end',
    'intent://invite/DUMMY1#Intent;scheme=realunit-wallet;end',
    'android-app://swiss.realunit.app/https/realunit.app/invite/DUMMY1',
    'ios-app://6759720010/realunit-wallet/invite/DUMMY1',
  ]) {
    testWidgets('a warm $link asks first and binds nothing before apply', (tester) async {
      final router = await pump(tester);

      router.go(link);
      await tester.pumpAndSettle();

      expect(prompt, findsOneWidget);
      expect(find.textContaining('Einladungscode DUMMY1'), findsOneWidget);
      verifyNever(() => service.bind(code: any(named: 'code')));

      await tester.tap(find.text('Einlösen'));
      await tester.pumpAndSettle();
      verify(() => service.bind(code: 'DUMMY1')).called(1);
    });
  }

  testWidgets('a promo link names the promo code', (tester) async {
    final router = await pump(tester);

    router.go('https://realunit.app/promo/EVT12');
    await tester.pumpAndSettle();

    expect(find.textContaining('Promo-Code EVT12'), findsOneWidget);
  });

  testWidgets('Not now binds nothing, keeps the code and asks again at the next prompt', (
    tester,
  ) async {
    final router = await pump(tester);

    router.go('realunit-wallet://invite/DUMMY1');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nicht jetzt'));
    await tester.pumpAndSettle();

    expect(prompt, findsNothing);
    verifyNever(() => service.bind(code: any(named: 'code')));
    expect(
      await peekPendingReferral(),
      const PendingReferral(code: 'DUMMY1', kind: ReferralLinkKind.invite),
    );

    // The next unlock landing offers it again.
    unawaited(bindPendingReferralCode(router));
    await tester.pumpAndSettle();
    expect(prompt, findsOneWidget);
    await tester.tap(find.text('Einlösen'));
    await tester.pumpAndSettle();

    verify(() => service.bind(code: 'DUMMY1')).called(1);
  });

  testWidgets('a link in the locked app shows nothing until unlock, then asks', (tester) async {
    unlocked(false);
    final router = await pump(tester, initial: '/verifyPin');

    router.go('realunit-wallet://invite/DUMMY1');
    await tester.pumpAndSettle();
    unawaited(bindPendingReferralCode(router));
    await tester.pumpAndSettle();

    expect(prompt, findsNothing);
    verifyNever(() => service.bind(code: any(named: 'code')));

    unlocked(true);
    router.go('/dashboard');
    unawaited(bindPendingReferralCode(router));
    await tester.pumpAndSettle();

    expect(prompt, findsOneWidget);
    await tester.tap(find.text('Einlösen'));
    await tester.pumpAndSettle();
    verify(() => service.bind(code: 'DUMMY1')).called(1);
  });

  testWidgets('a cold start link is offered on the first landing after unlock', (tester) async {
    unlocked(false);
    final router = await pump(tester, initial: 'realunit-wallet://promo/EVT12');
    expect(find.text('HOME'), findsOne);
    verifyNever(() => service.bind(code: any(named: 'code')));

    unlocked(true);
    router.go('/dashboard');
    unawaited(bindPendingReferralCode(router));
    await tester.pumpAndSettle();

    expect(find.textContaining('Promo-Code EVT12'), findsOneWidget);
    await tester.tap(find.text('Einlösen'));
    await tester.pumpAndSettle();
    verify(() => service.bind(code: 'EVT12')).called(1);
  });

  testWidgets('an install referrer code is offered and bound only after apply', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    await captureInstallReferrer(prefs: prefs, port: _FakeReferrerPort('code=DUMMY1'));
    final router = await pump(tester);

    unawaited(bindPendingReferralCode(router));
    await tester.pumpAndSettle();

    expect(find.textContaining('Einladungs- oder Promo-Code DUMMY1'), findsOneWidget);
    verifyNever(() => service.bind(code: any(named: 'code')));
    await tester.tap(find.text('Einlösen'));
    await tester.pumpAndSettle();
    verify(() => service.bind(code: 'DUMMY1')).called(1);
  });

  testWidgets('a code confirmed with Continue is bound without a prompt', (tester) async {
    final router = await pump(tester);
    await stashPendingReferralCode('DUMMY1', confirmed: true);

    unawaited(bindPendingReferralCode(router));
    await tester.pumpAndSettle();

    expect(prompt, findsNothing);
    verify(() => service.bind(code: 'DUMMY1')).called(1);
  });

  testWidgets('a code that arrives while the prompt is open is not bound by its apply', (
    tester,
  ) async {
    final router = await pump(tester);

    router.go('realunit-wallet://invite/DUMMY1');
    await tester.pumpAndSettle();
    await stashPendingReferralCode('OTHER2');
    await tester.tap(find.text('Einlösen'));
    await tester.pumpAndSettle();

    verifyNever(() => service.bind(code: any(named: 'code')));
    expect(find.textContaining('OTHER2'), findsOneWidget);
  });

  testWidgets('leaving /kyc while locked binds nothing until the app is unlocked', (
    tester,
  ) async {
    final router = await pump(tester);
    unawaited(router.push('/kyc'));
    await tester.pumpAndSettle();
    await stashPendingReferralCode('DUMMY1', confirmed: true);

    // The app locks: the PIN prompt replaces the stack and /kyc is disposed.
    unlocked(false);
    router.go('/verifyPin');
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(find.text('VERIFY'), findsOne);
    verifyNever(() => service.bind(code: any(named: 'code')));
    expect(await peekPendingReferralCode(), 'DUMMY1');

    unlocked(true);
    router.go('/dashboard');
    unawaited(bindPendingReferralCode(router));
    await tester.pumpAndSettle();
    verify(() => service.bind(code: 'DUMMY1')).called(1);
  });

  for (final leave in ['Skip', 'Continue on an empty field']) {
    testWidgets('a link code kept by $leave after Continue on another code is offered later', (
      tester,
    ) async {
      final router = await pump(tester);
      unawaited(router.push('/kyc'));
      await tester.pumpAndSettle();
      router.go('realunit-wallet://invite/LINKY1');
      await tester.pumpAndSettle();

      // The registration step: Continue on a typed code, back, then leave.
      final stash = TypedReferralStash()..onResolved('TYPEDX');
      await stash.confirm();
      if (leave == 'Skip') {
        await stash.skip();
      } else {
        stash.onResolved(null);
        await stash.confirm();
      }
      expect(prompt, findsNothing);

      router.pop();
      await tester.pumpAndSettle();

      expect(prompt, findsOneWidget);
      expect(find.textContaining('Einladungscode LINKY1'), findsOneWidget);
      verifyNever(() => service.bind(code: any(named: 'code')));
    });
  }

  testWidgets('an unconfirmed code is offered when /kyc is left, not bound', (tester) async {
    final router = await pump(tester);
    unawaited(router.push('/kyc'));
    await tester.pumpAndSettle();
    router.go('realunit-wallet://invite/DUMMY1');
    await tester.pumpAndSettle();
    expect(prompt, findsNothing);

    router.pop();
    await tester.pumpAndSettle();

    expect(prompt, findsOneWidget);
    verifyNever(() => service.bind(code: any(named: 'code')));
  });
}
