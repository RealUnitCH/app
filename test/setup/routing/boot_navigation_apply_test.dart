import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/dto/referral_bind_result_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/wallet/real_unit_registration_info_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/wallet/real_unit_registration_state.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_registration_service.dart';
import 'package:realunit_wallet/packages/utils/marketing_version.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/setup/routing/boot_navigation.dart';
import 'package:realunit_wallet/setup/routing/onboarding_kyc.dart';
import 'package:realunit_wallet/setup/routing/referral_bind.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/pin_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/settings_routes.dart';
import 'package:realunit_wallet/setup/routing/share_register_name_prompt.dart';

// Drives the real `_navigate` wiring — `resolveBootNavigation` + the go_router
// side effect `applyBootNavAction` — against a real [GoRouter]. This is the seam
// the pure-function table and the cubit tests can't reach: it proves the
// decision is actually enacted on a router, and that a resume of an
// `extra`-required route lands on the dashboard WITHOUT building (and crashing
// on) that route. Pumping the full `WalletApp` is impractical (it depends on the
// whole DI graph + the global router building real, service-backed pages), so we
// exercise the smallest faithful seam instead.
class _MockReferralService extends Mock implements RealUnitReferralService {}

class _MockRegistrationService extends Mock implements RealUnitRegistrationService {}

class _MockPinAuthCubit extends Mock implements PinAuthCubit {}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugSetPendingReferralCodeSync(null);
    debugResetBindInFlight();
    debugResetShareRegisterNamePromptInFlight();
    // The referral bind only runs while the app is unlocked.
    final pinAuthCubit = _MockPinAuthCubit();
    when(() => pinAuthCubit.state).thenReturn(
      const PinAuthState(isPinSetup: true, isPinVerified: true),
    );
    GetIt.instance.registerSingleton<PinAuthCubit>(pinAuthCubit);
  });

  tearDown(() async {
    await GetIt.instance.reset();
  });

  // Only the routes this seam touches. `/buyPaymentDetails` mirrors the real
  // builder's non-nullable `extra` cast, so building it from a bare path throws
  // — exactly the crash the restore allowlist must prevent.
  GoRouter buildRouter() {
    final router = GoRouter(
      initialLocation: '/verifyPin',
      observers: [ShareRegisterNameRouteObserver()],
      routes: [
        GoRoute(
          name: PinRoutes.verify,
          path: '/verifyPin',
          builder: (_, _) => const Text('verify'),
        ),
        GoRoute(
          name: AppRoutes.dashboard,
          path: '/dashboard',
          builder: (_, _) => const Text('dashboard'),
        ),
        GoRoute(
          name: SettingsRoutes.settings,
          path: '/settings',
          builder: (_, _) => const Text('settings'),
        ),
        // Mirrors the production builder: the KYC context is read off the URL,
        // not off `extra`, so a restore by bare location keeps the flow scoped.
        GoRoute(
          name: AppRoutes.kyc,
          path: '/kyc',
          builder: (_, state) => Text('kyc:${state.uri.queryParameters['context'] ?? 'unscoped'}'),
        ),
        GoRoute(
          name: AppRoutes.buyPaymentDetails,
          path: '/buyPaymentDetails',
          builder: (_, state) => Text('buy ${state.extra!}'),
        ),
        GoRoute(
          name: AppRoutes.pay,
          path: '/pay',
          builder: (_, state) => Text('pay ${state.extra}'),
        ),
        GoRoute(
          name: AppRoutes.walletConnectScan,
          path: '/walletConnect',
          builder: (_, _) => const Text('WCSCAN'),
        ),
        GoRoute(
          name: AppRoutes.walletConnectSession,
          path: '/walletConnect/session',
          builder: (_, state) => Text('WC:${state.extra}'),
        ),
        GoRoute(
          name: AppRoutes.updateRequired,
          path: '/updateRequired',
          builder: (_, _) => const Text('updateRequired'),
        ),
        GoRoute(
          name: AppRoutes.receive,
          path: '/receive',
          builder: (_, _) => const Text('receive'),
        ),
      ],
    );
    addTearDown(router.dispose);
    return router;
  }

  // Fully-passed post-gate input: the router is on the PIN gate right after a
  // re-lock, so a captured non-gate route can be restored.
  BootNavAction resolveAfterRelock(String? resumeLocation) => resolveBootNavigation(
    isLoadingWallet: false,
    softwareTermsAccepted: true,
    hasWallet: true,
    onboardingCompleted: true,
    isPinSetup: true,
    isPinVerified: true,
    bitboxAddressRecoveryNeeded: false,
    walletLoaded: true,
    currentLocation: '/verifyPin',
    resumeLocation: resumeLocation,
  );

  String locationOf(GoRouter router) => router.routerDelegate.currentConfiguration.uri.toString();

  testWidgets(
    're-lock -> PIN -> restore lands on the captured /kyc route with the '
    'dashboard underneath (pop-based exits keep working)',
    (tester) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      var cleared = false;
      applyBootNavAction(
        resolveAfterRelock('/kyc'),
        router,
        onLoadWallet: () {},
        onClearResume: () => cleared = true,
      );
      await tester.pumpAndSettle();

      expect(find.text('kyc:unscoped'), findsOneWidget);
      expect(effectiveLocation(router.routerDelegate.currentConfiguration), '/kyc');
      expect(cleared, isTrue);

      // The restore rebuilds the real entry shape (dashboard base + pushed
      // flow), so the flow's pop-based exits (Close buttons, AppBar auto-back)
      // still have somewhere to go — a bare `go` restore would strand them.
      expect(router.canPop(), isTrue);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('dashboard'), findsOneWidget);
      expect(locationOf(router), '/dashboard');
    },
  );

  testWidgets(
    'restore to /settings binds a pending code without popping the route',
    (tester) async {
      final service = _MockReferralService();
      when(() => service.bind(code: 'AB12CD')).thenAnswer(
        (_) async => const ReferralBindResultDto(kind: 'Invite'),
      );
      GetIt.instance.registerSingleton<RealUnitReferralService>(service);
      await stashPendingReferralCode('AB12CD', confirmed: true);

      final router = buildRouter();
      // The bind result opens a dialog that reads S.of(context); without the
      // localization delegates that build throws a null-check error.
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

      applyBootNavAction(
        resolveAfterRelock('/settings'),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      // Bind is scheduled on the next frame, not when /settings pops.
      await tester.pump();
      await tester.pump();

      verify(() => service.bind(code: 'AB12CD')).called(1);
      expect(find.text('settings'), findsOneWidget);
      expect(effectiveLocation(router.routerDelegate.currentConfiguration), '/settings');
      expect(router.canPop(), isTrue);
      expect(await peekPendingReferralCode(), isNull);
    },
  );

  // The KYC flow is scoped by the context its entry point reported, and a
  // background lock must not silently drop that scope. The restore re-pushes
  // the captured location by bare path — it has no `extra` to give — so the
  // context has to ride in the URL to survive.
  testWidgets(
    'restore keeps the KYC context the flow was entered with',
    (tester) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      applyBootNavAction(
        resolveAfterRelock('/kyc?context=RealunitBuy'),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(find.text('kyc:RealunitBuy'), findsOneWidget);
      expect(
        effectiveLocation(router.routerDelegate.currentConfiguration),
        '/kyc?context=RealunitBuy',
      );
    },
  );

  testWidgets('restoring /dashboard itself stays a plain go (nothing to pop)', (
    tester,
  ) async {
    final router = buildRouter();
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    applyBootNavAction(
      resolveAfterRelock('/dashboard'),
      router,
      onLoadWallet: () {},
      onClearResume: () {},
    );
    await tester.pumpAndSettle();

    expect(find.text('dashboard'), findsOneWidget);
    expect(locationOf(router), '/dashboard');
    expect(router.canPop(), isFalse);
  });

  testWidgets(
    'resuming an extra-required route lands on /dashboard without throwing',
    (tester) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      final action = resolveAfterRelock('/buyPaymentDetails');
      // Fail-closed: not on the allowlist -> dashboard, never the crashing route.
      expect((action as BootNavGoNamed).routeName, AppRoutes.dashboard);

      var cleared = false;
      applyBootNavAction(
        action,
        router,
        onLoadWallet: () {},
        onClearResume: () => cleared = true,
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('dashboard'), findsOneWidget);
      expect(locationOf(router), '/dashboard');
      // The dashboard is a final landing — the stale capture must be dropped.
      expect(cleared, isTrue);
    },
  );

  testWidgets('navigating to a gate keeps the capture for the pending unlock', (
    tester,
  ) async {
    final router = buildRouter();
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    // A re-lock diverts to the PIN gate. Clearing here would silently degrade
    // the post-unlock restore to the dashboard fallback.
    var cleared = false;
    applyBootNavAction(
      const BootNavGoNamed(PinRoutes.verify),
      router,
      onLoadWallet: () {},
      onClearResume: () => cleared = true,
    );
    await tester.pumpAndSettle();

    expect(find.text('verify'), findsOneWidget);
    expect(cleared, isFalse);
  });

  testWidgets(
    'premise guard: restoring /buyPaymentDetails from a bare path really throws',
    (tester) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      // Proves the crash the allowlist prevents is real: navigating to the
      // extra-required route without `extra` surfaces an exception.
      router.go('/buyPaymentDetails');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNotNull);
    },
  );

  testWidgets(
    'effectiveLocation reports a pushed route where the raw uri stays on the base',
    (tester) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      router.go('/dashboard');
      await tester.pumpAndSettle();
      expect(effectiveLocation(router.routerDelegate.currentConfiguration), '/dashboard');

      // The KYC flow is entered exactly like this: an imperative push on top
      // of the dashboard.
      unawaited(router.push('/kyc'));
      await tester.pumpAndSettle();

      // Premise guard for every effectiveLocation call site: the raw uri is
      // blind to the push — the helper is not.
      expect(locationOf(router), '/dashboard');
      expect(effectiveLocation(router.routerDelegate.currentConfiguration), '/kyc');
    },
  );

  group('pendingPaymentDeeplink replay', () {
    setUp(clearPendingPaymentDeeplink);
    tearDown(clearPendingPaymentDeeplink);

    testWidgets(
      'dashboard landing with a stashed payload pushes /pay on top and consumes the stash',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        stashPendingPaymentDeeplink('lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD');
        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        // /pay is pushed ON TOP of /dashboard: once an opaque push settles,
        // Flutter only keeps the topmost route built, so /dashboard's own
        // Text is correctly absent from the tree right now (not a bug) —
        // prove "on top of, not instead of" via the match list + canPop, and
        // via the AFTER-pop check below where /dashboard is onstage again.
        expect(find.text('pay lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD'), findsOneWidget);
        expect(
          router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList(),
          ['/dashboard', '/pay'],
        );
        expect(peekPendingPaymentDeeplink(), isNull);
        expect(router.canPop(), isTrue);
        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('dashboard'), findsOneWidget);
      },
    );

    testWidgets(
      'dashboard landing with no stash pushes nothing extra',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(find.text('dashboard'), findsOneWidget);
        expect(router.canPop(), isFalse);
      },
    );

    testWidgets(
      'a non-dashboard gate landing never consumes or replays the stash',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        stashPendingPaymentDeeplink('lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD');
        applyBootNavAction(
          const BootNavGoNamed(PinRoutes.verify),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(find.text('verify'), findsOneWidget);
        expect(peekPendingPaymentDeeplink(), 'lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD');
      },
    );

    testWidgets(
      'warm unlock with stash: resolveAfterRelock(null) lands on dashboard, '
      'pushes /pay, and consumes the stash',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        // Full gate-ladder path (not a bare BootNavGoNamed): after a plain
        // PIN unlock with no captured resume location, resolveBootNavigation
        // returns BootNavGoNamed(dashboard), which replays the stash.
        stashPendingPaymentDeeplink('lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD');
        applyBootNavAction(
          resolveAfterRelock(null),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(find.text('pay lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD'), findsOneWidget);
        expect(
          router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList(),
          ['/dashboard', '/pay'],
        );
        expect(peekPendingPaymentDeeplink(), isNull);
        expect(router.canPop(), isTrue);
        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('dashboard'), findsOneWidget);
      },
    );

    testWidgets(
      'BootNavRestore replays a stashed pendingPaymentDeeplink, pushing /pay '
      'on top of the restored location',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        stashPendingPaymentDeeplink('lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD');
        applyBootNavAction(
          resolveAfterRelock('/kyc'),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        // /pay is pushed ON TOP of the restored stack (dashboard base + /kyc):
        // prove via the match list + canPop, and via the AFTER-pop check
        // where /kyc is onstage again.
        expect(find.text('pay lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD'), findsOneWidget);
        expect(
          router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList(),
          ['/dashboard', '/kyc', '/pay'],
        );
        expect(peekPendingPaymentDeeplink(), isNull);
        expect(router.canPop(), isTrue);
        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('kyc:unscoped'), findsOneWidget);
      },
    );

    testWidgets(
      'restore /kyc with /pay on top does not bind a pending referral code',
      (tester) async {
        final service = _MockReferralService();
        when(() => service.bind(code: any(named: 'code'))).thenAnswer(
          (_) async => const ReferralBindResultDto(kind: 'Invite'),
        );
        GetIt.instance.registerSingleton<RealUnitReferralService>(service);
        await stashPendingReferralCode('AB12CD', confirmed: true);

        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        stashPendingPaymentDeeplink('lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD');
        applyBootNavAction(
          resolveAfterRelock('/kyc'),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pump();
        await tester.pump();

        verifyNever(() => service.bind(code: any(named: 'code')));
        expect(await peekPendingReferralCode(), 'AB12CD');
        expect(
          router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList(),
          ['/dashboard', '/kyc', '/pay'],
        );
      },
    );

    testWidgets(
      'BootNavStay replays a stashed pendingPaymentDeeplink, pushing /pay on '
      'top of the current location',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        // BootNavStay itself never navigates — put the router on a real
        // non-gate location first so /pay has something to land on top of.
        router.go('/dashboard');
        await tester.pumpAndSettle();

        stashPendingPaymentDeeplink('lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD');
        applyBootNavAction(
          const BootNavStay(),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(find.text('pay lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD'), findsOneWidget);
        expect(
          router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList(),
          ['/dashboard', '/pay'],
        );
        expect(peekPendingPaymentDeeplink(), isNull);
        expect(router.canPop(), isTrue);
        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('dashboard'), findsOneWidget);
      },
    );

    testWidgets(
      'BootNavStay on /receive with a stash clears it and never pushes /pay',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        router.go('/receive');
        await tester.pumpAndSettle();

        stashPendingPaymentDeeplink('lightning:LNURL1DP68GURN8GHJ7VF3XGENJVE5UMD');
        var cleared = false;
        applyBootNavAction(
          const BootNavStay(),
          router,
          onLoadWallet: () {},
          onClearResume: () => cleared = true,
        );
        await tester.pumpAndSettle();

        expect(find.text('receive'), findsOneWidget);
        expect(find.textContaining(RegExp(r'^pay ')), findsNothing);
        expect(peekPendingPaymentDeeplink(), isNull);
        expect(cleared, isTrue);
      },
    );

    testWidgets(
      'updateRequired landing clears the stash and never replays /pay',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        stashPendingPaymentDeeplink('pay-me');
        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.updateRequired),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(peekPendingPaymentDeeplink(), isNull);
        expect(find.text('updateRequired'), findsOneWidget);
        expect(find.textContaining(RegExp(r'^pay ')), findsNothing);
      },
    );
  });

  group('KYC after a new wallet finished onboarding', () {
    setUp(() {
      clearKycAfterOnboarding();
      clearPendingPaymentDeeplink();
    });
    tearDown(() {
      clearKycAfterOnboarding();
      clearPendingPaymentDeeplink();
    });

    List<String> matchesOf(GoRouter router) =>
        router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList();

    // The ladder right after the new user confirmed the PIN: every gate has
    // passed and the router still shows the PIN setup gate.
    BootNavAction resolveAfterPinSetup() => resolveBootNavigation(
      isLoadingWallet: false,
      softwareTermsAccepted: true,
      hasWallet: true,
      onboardingCompleted: true,
      isPinSetup: true,
      isPinVerified: true,
      bitboxAddressRecoveryNeeded: false,
      walletLoaded: true,
      currentLocation: '/setupPin',
      resumeLocation: null,
    );

    testWidgets(
      'the first dashboard landing opens /kyc on top of the dashboard, and '
      'popping it returns to the dashboard',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        markKycAfterOnboarding();
        final action = resolveAfterPinSetup();
        expect((action as BootNavGoNamed).routeName, AppRoutes.dashboard);
        applyBootNavAction(action, router, onLoadWallet: () {}, onClearResume: () {});
        await tester.pumpAndSettle();

        expect(matchesOf(router), ['/dashboard', '/kyc']);
        expect(find.text('kyc:unscoped'), findsOneWidget);
        expect(
          effectiveLocation(router.routerDelegate.currentConfiguration),
          '/kyc?entry=onboarding',
        );
        expect(peekKycAfterOnboarding(), isFalse);

        expect(router.canPop(), isTrue);
        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('dashboard'), findsOneWidget);
        expect(matchesOf(router), ['/dashboard']);
      },
    );

    testWidgets('the marker is one-shot: a later dashboard landing opens nothing', (
      tester,
    ) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      markKycAfterOnboarding();
      applyBootNavAction(
        resolveAfterPinSetup(),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();
      expect(matchesOf(router), ['/dashboard', '/kyc']);

      // A re-lock replaces the stack with the PIN gate; the unlock lands on
      // the dashboard again without opening KYC a second time.
      router.go('/verifyPin');
      await tester.pumpAndSettle();
      applyBootNavAction(
        resolveAfterRelock(null),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(matchesOf(router), ['/dashboard']);
      expect(find.text('dashboard'), findsOneWidget);
    });

    testWidgets('without the marker (restored wallet, boot) the landing stays on the dashboard', (
      tester,
    ) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      applyBootNavAction(
        resolveAfterPinSetup(),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(matchesOf(router), ['/dashboard']);
      expect(find.text('dashboard'), findsOneWidget);
      expect(router.canPop(), isFalse);
    });

    testWidgets('a gate landing before the dashboard keeps the marker', (tester) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      markKycAfterOnboarding();
      applyBootNavAction(
        const BootNavGoNamed(PinRoutes.verify),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(find.text('verify'), findsOneWidget);
      expect(peekKycAfterOnboarding(), isTrue);
    });

    // Lands on the automatic entry, optionally lets it show a step, then
    // backgrounds (capture), re-locks and unlocks; returns the restored location.
    Future<String> relockOnAutomaticEntry(
      WidgetTester tester, {
      required bool stepShown,
    }) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      markKycAfterOnboarding();
      applyBootNavAction(
        resolveAfterPinSetup(),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();
      final location = effectiveLocation(router.routerDelegate.currentConfiguration);
      expect(location, '/kyc?entry=onboarding');
      if (stepShown) markOnboardingKycStepShown();

      final capture = resumeCaptureFor(location);
      router.go('/verifyPin');
      await tester.pumpAndSettle();
      applyBootNavAction(
        resolveAfterRelock(capture),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(matchesOf(router), ['/dashboard', '/kyc']);
      return effectiveLocation(router.routerDelegate.currentConfiguration);
    }

    testWidgets(
      're-lock after the automatic KYC entry showed a step restores KYC on top '
      'of the dashboard without the onboarding marker',
      (tester) async {
        addTearDown(debugResetOnboardingKycStepShown);
        expect(await relockOnAutomaticEntry(tester, stepShown: true), '/kyc');
      },
    );

    testWidgets(
      're-lock while the automatic KYC entry still ran its first check keeps '
      'the onboarding marker on the restored route',
      (tester) async {
        addTearDown(debugResetOnboardingKycStepShown);
        expect(
          await relockOnAutomaticEntry(tester, stepShown: false),
          '/kyc?entry=onboarding',
        );
      },
    );

    testWidgets(
      'a hard update gate keeps the marker only until the next stay on it: '
      'the trigger is missed, never forced',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        markKycAfterOnboarding();
        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.updateRequired),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();
        expect(find.text('updateRequired'), findsOneWidget);
        expect(peekKycAfterOnboarding(), isTrue);

        // The next emission with the wallet loaded resolves to a stay on the
        // hard-allowed /updateRequired, which drops the marker.
        final next = resolveBootNavigation(
          isLoadingWallet: false,
          softwareTermsAccepted: true,
          hasWallet: true,
          onboardingCompleted: true,
          isPinSetup: true,
          isPinVerified: true,
          bitboxAddressRecoveryNeeded: false,
          walletLoaded: true,
          currentLocation: '/updateRequired',
          resumeLocation: null,
          clientPolicySeverity: ClientPolicySeverity.hard,
        );
        expect(next, isA<BootNavStay>());
        applyBootNavAction(next, router, onLoadWallet: () {}, onClearResume: () {});
        await tester.pumpAndSettle();

        expect(peekKycAfterOnboarding(), isFalse);
        expect(matchesOf(router), ['/updateRequired']);
      },
    );

    testWidgets('a restore landing drops the marker without opening KYC', (tester) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      markKycAfterOnboarding();
      applyBootNavAction(
        resolveAfterRelock('/settings'),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(matchesOf(router), ['/dashboard', '/settings']);
      expect(peekKycAfterOnboarding(), isFalse);
    });

    testWidgets('a stay landing drops the marker without opening KYC', (tester) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      router.go('/dashboard');
      await tester.pumpAndSettle();

      markKycAfterOnboarding();
      applyBootNavAction(
        const BootNavStay(),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(matchesOf(router), ['/dashboard']);
      expect(peekKycAfterOnboarding(), isFalse);
    });

    testWidgets(
      'a stashed payment deeplink goes on top of /kyc; popping it shows KYC, '
      'then the dashboard',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        markKycAfterOnboarding();
        stashPendingPaymentDeeplink('pay-me');
        applyBootNavAction(
          resolveAfterPinSetup(),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(matchesOf(router), ['/dashboard', '/kyc', '/pay']);
        expect(find.text('pay pay-me'), findsOneWidget);
        expect(peekPendingPaymentDeeplink(), isNull);

        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('kyc:unscoped'), findsOneWidget);
        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('dashboard'), findsOneWidget);
      },
    );

    testWidgets(
      'neither binds a pending referral code nor asks for a name signature '
      'while the post-onboarding KYC flow is open',
      (tester) async {
        final referralService = _MockReferralService();
        when(() => referralService.bind(code: any(named: 'code'))).thenAnswer(
          (_) async => const ReferralBindResultDto(kind: 'Invite'),
        );
        GetIt.instance.registerSingleton<RealUnitReferralService>(referralService);
        final registrationService = _MockRegistrationService();
        when(() => registrationService.getRegistrationInfo()).thenAnswer(
          (_) async => RealUnitRegistrationInfoDto(
            state: RealUnitRegistrationState.alreadyRegistered,
            nameUpdateRequired: true,
            shareRegisterName: 'Ada Lovelace',
          ),
        );
        GetIt.instance.registerSingleton<RealUnitRegistrationService>(registrationService);
        await stashPendingReferralCode('AB12CD', confirmed: true);

        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        markKycAfterOnboarding();
        applyBootNavAction(
          resolveAfterPinSetup(),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        // The emission that follows any landing resolves to a stay on /kyc;
        // its bind attempt must see the KYC route and wait as well.
        applyBootNavAction(
          const BootNavStay(),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(matchesOf(router), ['/dashboard', '/kyc']);
        verifyNever(() => referralService.bind(code: any(named: 'code')));
        verifyNever(() => registrationService.getRegistrationInfo());
        expect(await peekPendingReferralCode(), 'AB12CD');
      },
    );
  });

  group('share register name prompt on dashboard landing', () {
    setUp(() {
      final service = _MockRegistrationService();
      when(() => service.getRegistrationInfo()).thenAnswer(
        (_) async => RealUnitRegistrationInfoDto(
          state: RealUnitRegistrationState.alreadyRegistered,
          nameUpdateRequired: true,
          shareRegisterName: 'Ada Lovelace',
        ),
      );
      GetIt.instance.registerSingleton<RealUnitRegistrationService>(service);
    });

    List<String> matchesOf(GoRouter router) =>
        router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList();

    Future<void> pumpLocalizedRouter(
      WidgetTester tester,
      GoRouter router,
    ) {
      return tester.pumpWidget(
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
    }

    testWidgets('BootNavStay on /dashboard does not open /kyc', (tester) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      router.go('/dashboard');
      await tester.pumpAndSettle();

      applyBootNavAction(
        const BootNavStay(),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(matchesOf(router), ['/dashboard']);
    });

    testWidgets('BootNavGoNamed(AppRoutes.dashboard) opens /kyc', (tester) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      applyBootNavAction(
        const BootNavGoNamed(AppRoutes.dashboard),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(matchesOf(router), ['/dashboard', '/kyc']);
    });

    testWidgets('BootNavRestore(/dashboard) opens /kyc', (tester) async {
      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      applyBootNavAction(
        const BootNavRestore('/dashboard'),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(matchesOf(router), ['/dashboard', '/kyc']);
    });

    testWidgets(
      'dashboard waits for a running referral bind before asking for a name signature',
      (tester) async {
        final bindStarted = Completer<void>();
        final referralResult = Completer<ReferralBindResultDto>();
        final registrationInfo = Completer<RealUnitRegistrationInfoDto>();
        final referralService = _MockReferralService();
        when(
          () => referralService.bind(code: 'AB12CD'),
        ).thenAnswer((_) {
          bindStarted.complete();
          return referralResult.future;
        });
        GetIt.instance.registerSingleton<RealUnitReferralService>(
          referralService,
        );
        final registrationService = GetIt.instance<RealUnitRegistrationService>();
        when(() => registrationService.getRegistrationInfo()).thenAnswer(
          (_) => registrationInfo.future,
        );
        await stashPendingReferralCode('AB12CD', confirmed: true);

        // The deeplink bind starts before the post-unlock dashboard is attached.
        // Its dialog is therefore queued for the first attached frame.
        final router = buildRouter();
        await pumpLocalizedRouter(tester, router);
        await tester.pump();
        final firstBind = bindPendingReferralCode(router);
        await tester.pump();
        expect(bindStarted.isCompleted, isTrue);

        var firstBindDone = false;
        unawaited(firstBind.then((_) => firstBindDone = true));

        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pump();

        expect(locationOf(router), '/dashboard');
        verifyNever(() => registrationService.getRegistrationInfo());
        verify(() => referralService.bind(code: 'AB12CD')).called(1);

        referralResult.complete(
          const ReferralBindResultDto(
            kind: 'Invite',
            inviterName: 'Grace Hopper',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsOneWidget);
        expect(firstBindDone, isFalse);
        expect(matchesOf(router), ['/dashboard']);
        verifyNever(() => registrationService.getRegistrationInfo());
        verifyNoMoreInteractions(referralService);

        Navigator.of(tester.element(find.byType(AlertDialog))).pop();
        await tester.pumpAndSettle();

        expect(firstBindDone, isTrue);
        verify(() => registrationService.getRegistrationInfo()).called(1);

        registrationInfo.complete(
          RealUnitRegistrationInfoDto(
            state: RealUnitRegistrationState.alreadyRegistered,
            nameUpdateRequired: true,
            shareRegisterName: 'Ada Lovelace',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(matchesOf(router), ['/dashboard', '/kyc']);
      },
    );

    testWidgets(
      'registration completion before referral completion never puts the referral over /kyc',
      (tester) async {
        final referralResult = Completer<ReferralBindResultDto>();
        final registrationInfo = Completer<RealUnitRegistrationInfoDto>();
        final referralService = _MockReferralService();
        when(
          () => referralService.bind(code: 'AB12CD'),
        ).thenAnswer((_) => referralResult.future);
        GetIt.instance.registerSingleton<RealUnitReferralService>(referralService);
        final registrationService = GetIt.instance<RealUnitRegistrationService>();
        when(() => registrationService.getRegistrationInfo()).thenAnswer(
          (_) => registrationInfo.future,
        );
        await stashPendingReferralCode('AB12CD', confirmed: true);

        final router = buildRouter();
        await pumpLocalizedRouter(tester, router);
        await tester.pumpAndSettle();

        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pump();
        await tester.pump();
        verify(() => referralService.bind(code: 'AB12CD')).called(1);
        verifyNever(() => registrationService.getRegistrationInfo());

        registrationInfo.complete(
          RealUnitRegistrationInfoDto(
            state: RealUnitRegistrationState.alreadyRegistered,
            nameUpdateRequired: true,
            shareRegisterName: 'Ada Lovelace',
          ),
        );
        await tester.pump();
        expect(matchesOf(router), ['/dashboard']);

        referralResult.complete(
          const ReferralBindResultDto(kind: 'Invite', inviterName: 'Grace Hopper'),
        );
        // The router was attached before the bind started; settle the queued
        // dialog now.
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(matchesOf(router), ['/dashboard']);
        verifyNever(() => registrationService.getRegistrationInfo());

        Navigator.of(tester.element(find.byType(AlertDialog))).pop();
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(matchesOf(router), ['/dashboard', '/kyc']);
        verify(() => registrationService.getRegistrationInfo()).called(1);
      },
    );

    testWidgets(
      'asks for registration only after the referral dialog closes and never '
      'puts /kyc over it',
      (tester) async {
        final referralResult = Completer<ReferralBindResultDto>();
        final registrationInfo = Completer<RealUnitRegistrationInfoDto>();
        final referralService = _MockReferralService();
        when(
          () => referralService.bind(code: 'AB12CD'),
        ).thenAnswer((_) => referralResult.future);
        GetIt.instance.registerSingleton<RealUnitReferralService>(referralService);
        final registrationService = GetIt.instance<RealUnitRegistrationService>();
        when(() => registrationService.getRegistrationInfo()).thenAnswer(
          (_) => registrationInfo.future,
        );
        await stashPendingReferralCode('AB12CD', confirmed: true);

        final router = buildRouter();
        await pumpLocalizedRouter(tester, router);
        await tester.pumpAndSettle();

        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pump();
        await tester.pump();

        expect(matchesOf(router), ['/dashboard']);
        verify(() => referralService.bind(code: 'AB12CD')).called(1);
        verifyNever(() => registrationService.getRegistrationInfo());

        referralResult.complete(
          const ReferralBindResultDto(kind: 'Invite', inviterName: 'Grace Hopper'),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(matchesOf(router), ['/dashboard']);
        verifyNever(() => registrationService.getRegistrationInfo());

        Navigator.of(tester.element(find.byType(AlertDialog))).pop();
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        verify(() => registrationService.getRegistrationInfo()).called(1);
        expect(matchesOf(router), ['/dashboard']);

        registrationInfo.complete(
          RealUnitRegistrationInfoDto(
            state: RealUnitRegistrationState.alreadyRegistered,
            nameUpdateRequired: true,
            shareRegisterName: 'Ada Lovelace',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(matchesOf(router), ['/dashboard', '/kyc']);
      },
    );

    testWidgets('nameUpdateRequired=false keeps /dashboard', (tester) async {
      final service = GetIt.instance<RealUnitRegistrationService>();
      when(() => service.getRegistrationInfo()).thenAnswer(
        (_) async => RealUnitRegistrationInfoDto(
          state: RealUnitRegistrationState.alreadyRegistered,
          nameUpdateRequired: false,
          shareRegisterName: 'Ada Lovelace',
        ),
      );

      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      applyBootNavAction(
        const BootNavGoNamed(AppRoutes.dashboard),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(matchesOf(router), ['/dashboard']);
      expect(find.text('kyc:unscoped'), findsNothing);
    });

    testWidgets('a failing registration-info request keeps /dashboard', (tester) async {
      final service = GetIt.instance<RealUnitRegistrationService>();
      when(() => service.getRegistrationInfo()).thenThrow(Exception('offline'));

      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      applyBootNavAction(
        const BootNavGoNamed(AppRoutes.dashboard),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(matchesOf(router), ['/dashboard']);
      expect(find.text('kyc:unscoped'), findsNothing);
    });

    testWidgets(
      'a hanging registration-info request times out, releases the in-flight '
      'flag, and a later dashboard landing opens /kyc again',
      (tester) async {
        final never = Completer<RealUnitRegistrationInfoDto>();
        final service = GetIt.instance<RealUnitRegistrationService>();
        when(() => service.getRegistrationInfo()).thenAnswer((_) => never.future);

        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pump();
        expect(matchesOf(router), ['/dashboard']);

        // Advance past the prompt's local 20s timeout. The request itself stays
        // pending, so only the local `.timeout` can release the flag.
        await tester.pump(const Duration(seconds: 21));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(matchesOf(router), ['/dashboard']);
        expect(find.text('kyc:unscoped'), findsNothing);

        when(() => service.getRegistrationInfo()).thenAnswer(
          (_) async => RealUnitRegistrationInfoDto(
            state: RealUnitRegistrationState.alreadyRegistered,
            nameUpdateRequired: true,
            shareRegisterName: 'Ada Lovelace',
          ),
        );
        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(matchesOf(router), ['/dashboard', '/kyc']);
        expect(find.text('kyc:unscoped'), findsOneWidget);
        verify(() => service.getRegistrationInfo()).called(2);
      },
    );

    testWidgets(
      'a gate go replacing the KYC route releases the in-flight flag so a '
      'later dashboard landing opens /kyc again',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();
        expect(matchesOf(router), ['/dashboard', '/kyc']);

        // A re-lock replaces the pushed KYC route with the gate. The KYC push
        // future never completes; the prompt must not stay disabled.
        router.go('/verifyPin');
        await tester.pumpAndSettle();
        expect(matchesOf(router), ['/verifyPin']);

        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(matchesOf(router), ['/dashboard', '/kyc']);
      },
    );

    testWidgets('manualReview=true does not open /kyc', (tester) async {
      final service = GetIt.instance<RealUnitRegistrationService>();
      when(() => service.getRegistrationInfo()).thenAnswer(
        (_) async => RealUnitRegistrationInfoDto(
          state: RealUnitRegistrationState.alreadyRegistered,
          manualReview: true,
          nameUpdateRequired: true,
          shareRegisterName: 'Ada Lovelace',
        ),
      );

      final router = buildRouter();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      applyBootNavAction(
        const BootNavGoNamed(AppRoutes.dashboard),
        router,
        onLoadWallet: () {},
        onClearResume: () {},
      );
      await tester.pumpAndSettle();

      expect(matchesOf(router), ['/dashboard']);
    });

    testWidgets(
      'does not cover /verifyPin when the registration info arrives late',
      (tester) async {
        final completer = Completer<RealUnitRegistrationInfoDto>();
        final service = GetIt.instance<RealUnitRegistrationService>();
        when(() => service.getRegistrationInfo()).thenAnswer((_) => completer.future);

        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pump();

        router.go('/verifyPin');
        await tester.pump();

        completer.complete(
          RealUnitRegistrationInfoDto(
            state: RealUnitRegistrationState.alreadyRegistered,
            nameUpdateRequired: true,
            shareRegisterName: 'Ada Lovelace',
          ),
        );
        await tester.pumpAndSettle();

        expect(matchesOf(router), ['/verifyPin']);
        expect(find.text('kyc:unscoped'), findsNothing);

        when(() => service.getRegistrationInfo()).thenAnswer(
          (_) async => RealUnitRegistrationInfoDto(
            state: RealUnitRegistrationState.alreadyRegistered,
            nameUpdateRequired: true,
            shareRegisterName: 'Ada Lovelace',
          ),
        );
        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(matchesOf(router), ['/dashboard', '/kyc']);
      },
    );

    testWidgets(
      'does not cover /updateRequired when the registration info arrives late',
      (tester) async {
        final completer = Completer<RealUnitRegistrationInfoDto>();
        final service = GetIt.instance<RealUnitRegistrationService>();
        when(() => service.getRegistrationInfo()).thenAnswer((_) => completer.future);

        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pump();

        router.go('/updateRequired');
        await tester.pump();

        completer.complete(
          RealUnitRegistrationInfoDto(
            state: RealUnitRegistrationState.alreadyRegistered,
            nameUpdateRequired: true,
            shareRegisterName: 'Ada Lovelace',
          ),
        );
        await tester.pumpAndSettle();

        expect(matchesOf(router), ['/updateRequired']);
        expect(find.text('kyc:unscoped'), findsNothing);
      },
    );

    testWidgets(
      'does not cover /pay when the registration info arrives after the '
      'payment deeplink is pushed',
      (tester) async {
        final completer = Completer<RealUnitRegistrationInfoDto>();
        final service = GetIt.instance<RealUnitRegistrationService>();
        when(() => service.getRegistrationInfo()).thenAnswer((_) => completer.future);
        addTearDown(clearPendingPaymentDeeplink);

        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        stashPendingPaymentDeeplink('pay-me');
        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(find.text('pay pay-me'), findsOneWidget);
        expect(matchesOf(router), ['/dashboard', '/pay']);

        completer.complete(
          RealUnitRegistrationInfoDto(
            state: RealUnitRegistrationState.alreadyRegistered,
            nameUpdateRequired: true,
            shareRegisterName: 'Ada Lovelace',
          ),
        );
        await tester.pumpAndSettle();

        expect(matchesOf(router), ['/dashboard', '/pay']);
        expect(find.text('pay pay-me'), findsOneWidget);
        expect(find.text('kyc:unscoped'), findsNothing);
      },
    );

    testWidgets(
      'does not cover a dialog over the dashboard when the registration info '
      'arrives late, and closing it does not navigate again',
      (tester) async {
        final completer = Completer<RealUnitRegistrationInfoDto>();
        final service = GetIt.instance<RealUnitRegistrationService>();
        when(() => service.getRegistrationInfo()).thenAnswer((_) => completer.future);

        final router = buildRouter();
        // showDialog needs MaterialLocalizations; the production app always
        // has them, including when the referral bind opens its dialog.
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

        // Dashboard landing starts the prompt; its registration-info request
        // stays pending until the dialog is already on screen.
        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        // Shows the popup exactly where bindPendingReferralCode shows it: on
        // the router's navigator context, over the dashboard.
        final navigatorContext = router.routerDelegate.navigatorKey.currentContext!;
        unawaited(
          showDialog<void>(
            context: navigatorContext,
            barrierDismissible: false,
            builder: (dialogContext) => AlertDialog(
              content: const Text('referral-bound'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('close'),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('referral-bound'), findsOneWidget);

        completer.complete(
          RealUnitRegistrationInfoDto(
            state: RealUnitRegistrationState.alreadyRegistered,
            nameUpdateRequired: true,
            shareRegisterName: 'Ada Lovelace',
          ),
        );
        await tester.pumpAndSettle();

        // The dialog stays on top; KYC must not be pushed underneath it.
        expect(find.text('referral-bound'), findsOneWidget);
        expect(matchesOf(router), ['/dashboard']);
        expect(find.text('kyc:unscoped'), findsNothing);

        await tester.tap(find.text('close'));
        await tester.pumpAndSettle();

        // Closing reveals the dashboard only — no deferred/duplicate push.
        expect(find.text('dashboard'), findsOneWidget);
        expect(matchesOf(router), ['/dashboard']);
        expect(find.text('kyc:unscoped'), findsNothing);
      },
    );

    testWidgets(
      'does not cover a bottom sheet over the dashboard when the registration '
      'info arrives late, and closing it does not navigate again',
      (tester) async {
        final completer = Completer<RealUnitRegistrationInfoDto>();
        final service = GetIt.instance<RealUnitRegistrationService>();
        when(() => service.getRegistrationInfo()).thenAnswer((_) => completer.future);

        final router = buildRouter();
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

        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        final navigatorContext = router.routerDelegate.navigatorKey.currentContext!;
        unawaited(
          showModalBottomSheet<void>(
            context: navigatorContext,
            builder: (sheetContext) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('dashboard-sheet'),
                  TextButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: const Text('close-sheet'),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('dashboard-sheet'), findsOneWidget);

        completer.complete(
          RealUnitRegistrationInfoDto(
            state: RealUnitRegistrationState.alreadyRegistered,
            nameUpdateRequired: true,
            shareRegisterName: 'Ada Lovelace',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('dashboard-sheet'), findsOneWidget);
        expect(matchesOf(router), ['/dashboard']);
        expect(find.text('kyc:unscoped'), findsNothing);

        await tester.tap(find.text('close-sheet'));
        await tester.pumpAndSettle();

        expect(find.text('dashboard-sheet'), findsNothing);
        expect(find.text('dashboard'), findsOneWidget);
        expect(matchesOf(router), ['/dashboard']);
        expect(find.text('kyc:unscoped'), findsNothing);
      },
    );

    testWidgets(
      'does not cover another non-dashboard route when the registration info '
      'arrives late',
      (tester) async {
        final completer = Completer<RealUnitRegistrationInfoDto>();
        final service = GetIt.instance<RealUnitRegistrationService>();
        when(() => service.getRegistrationInfo()).thenAnswer((_) => completer.future);

        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pump();

        router.go('/settings');
        await tester.pump();

        completer.complete(
          RealUnitRegistrationInfoDto(
            state: RealUnitRegistrationState.alreadyRegistered,
            nameUpdateRequired: true,
            shareRegisterName: 'Ada Lovelace',
          ),
        );
        await tester.pumpAndSettle();

        expect(matchesOf(router), ['/settings']);
        expect(find.text('settings'), findsOneWidget);
        expect(find.text('kyc:unscoped'), findsNothing);
      },
    );
  });

  group('pendingWalletConnect replay', () {
    const pairing =
        'wc:00e46b69-d0cc-4b3e-b6a2-cee442f97188@2?relay-protocol=irn&symKey=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

    setUp(clearPendingWalletConnect);
    tearDown(clearPendingWalletConnect);

    testWidgets(
      'a restore after unlock opens the stashed session on top of the restored route',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        stashPendingWalletConnectPairing(pairing);
        applyBootNavAction(
          const BootNavRestore('/settings'),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(
          router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList(),
          ['/dashboard', '/settings', '/walletConnect/session'],
        );
        expect(find.text('WC:$pairing'), findsOneWidget);
        expect(peekPendingWalletConnect(), isNull);
      },
    );

    testWidgets(
      'dashboard landing with a stashed pairing pushes the session and consumes the stash',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        stashPendingWalletConnectPairing(pairing);
        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(find.text('WC:$pairing'), findsOneWidget);
        expect(
          router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList(),
          ['/dashboard', '/walletConnect/session'],
        );
        expect(peekPendingWalletConnect(), isNull);
        expect(router.canPop(), isTrue);
        router.pop();
        await tester.pumpAndSettle();
        expect(find.text('dashboard'), findsOneWidget);
      },
    );

    testWidgets(
      'dashboard landing with a stashed scan pushes the scan route and consumes the stash',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        stashPendingWalletConnectScan();
        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(find.text('WCSCAN'), findsOneWidget);
        expect(
          router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList(),
          ['/dashboard', '/walletConnect'],
        );
        expect(peekPendingWalletConnect(), isNull);
      },
    );

    testWidgets(
      'a non-dashboard gate landing never consumes or replays the stash',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        stashPendingWalletConnectPairing(pairing);
        applyBootNavAction(
          const BootNavGoNamed(PinRoutes.verify),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(find.text('verify'), findsOneWidget);
        expect(find.text('WC:$pairing'), findsNothing);
        final pending = peekPendingWalletConnect();
        expect(pending, isNotNull);
        expect(pending!.action, PendingWalletConnectAction.pair);
        expect(pending.uri, pairing);
      },
    );

    testWidgets(
      'updateRequired landing drops the stash and never opens the session',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        stashPendingWalletConnectPairing(pairing);
        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.updateRequired),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(find.text('updateRequired'), findsOneWidget);
        expect(find.text('WC:$pairing'), findsNothing);
        expect(peekPendingWalletConnect(), isNull);
      },
    );

    testWidgets(
      'BootNavStay on /receive drops the stash and never opens the session',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        router.go('/receive');
        await tester.pumpAndSettle();

        stashPendingWalletConnectPairing(pairing);
        applyBootNavAction(
          const BootNavStay(),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(find.text('receive'), findsOneWidget);
        expect(find.text('WC:$pairing'), findsNothing);
        expect(peekPendingWalletConnect(), isNull);
      },
    );

    testWidgets(
      'BootNavStay on an ordinary route opens the stashed session on top',
      (tester) async {
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        router.go('/settings');
        await tester.pumpAndSettle();

        stashPendingWalletConnectPairing(pairing);
        applyBootNavAction(
          const BootNavStay(),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(find.text('WC:$pairing'), findsOneWidget);
        expect(peekPendingWalletConnect(), isNull);
      },
    );

    testWidgets(
      'the first dashboard landing after onboarding opens /kyc and then the '
      'stashed session on top',
      (tester) async {
        addTearDown(clearKycAfterOnboarding);
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        markKycAfterOnboarding();
        stashPendingWalletConnectPairing(pairing);
        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(
          router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList(),
          ['/dashboard', '/kyc', '/walletConnect/session'],
        );
        expect(peekPendingWalletConnect(), isNull);
      },
    );

    testWidgets(
      'a dashboard landing with a payment deeplink and a pairing opens both '
      'and still runs the dashboard follow-ups',
      (tester) async {
        addTearDown(clearPendingPaymentDeeplink);
        final router = buildRouter();
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        stashPendingPaymentDeeplink('pay-me');
        stashPendingWalletConnectPairing(pairing);
        applyBootNavAction(
          const BootNavGoNamed(AppRoutes.dashboard),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(
          router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList(),
          ['/dashboard', '/pay', '/walletConnect/session'],
        );
        expect(peekPendingPaymentDeeplink(), isNull);
        expect(peekPendingWalletConnect(), isNull);
      },
    );
  });
}
