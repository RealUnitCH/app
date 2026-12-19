import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/packages/service/dfx/models/kyc/dto/kyc_level_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/kyc/kyc_level.dart';
import 'package:realunit_wallet/packages/service/dfx/models/user/dto/user_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_legal_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_registration_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/kyc/steps/email/kyc_email_page.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_failure_page.dart';
import 'package:realunit_wallet/setup/routing/boot_navigation.dart';
import 'package:realunit_wallet/setup/routing/onboarding_kyc.dart';
import 'package:realunit_wallet/setup/routing/referral_bind.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:realunit_wallet/setup/routing/router_config.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/pin_routes.dart';

// The KYC entry the app opens by itself after a new wallet's onboarding,
// end to end across the production `/kyc` builder (router_config.dart), the
// boot landing and KycPageManager: it must never strand the user on an error
// screen they did not ask for, while every other outcome, and every other
// entry, behaves exactly as when Buy/Sell open the flow. The widget that
// closes the route is unit-tested in kyc_leave_on_initial_failure_test.dart.

class _MockDfxKycService extends Mock implements DfxKycService {}

class _MockRealUnitRegistrationService extends Mock implements RealUnitRegistrationService {}

class _MockRealUnitLegalService extends Mock implements RealUnitLegalService {}

class _MockAppStore extends Mock implements AppStore {}

class _MockAWallet extends Mock implements AWallet {}

UserDto _user({String? mail}) => UserDto(
  mail: mail,
  kyc: const UserKycDto(hash: 'h', level: KycLevel.level0, dataComplete: false),
);

KycLevelDto _kycStatus() => const KycLevelDto(
  kycLevel: KycLevel.level0,
  kycSteps: [],
  processStatus: KycProcessStatus.inProgress,
);

void main() {
  late _MockDfxKycService kycService;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugSetPendingReferralCodeSync(null);
    debugResetBindInFlight();
    kycService = _MockDfxKycService();
    final appStore = _MockAppStore();
    final wallet = _MockAWallet();
    when(() => appStore.wallet).thenReturn(wallet);
    when(() => wallet.walletType).thenReturn(WalletType.software);

    final getIt = GetIt.instance;
    getIt.registerSingleton<DfxKycService>(kycService);
    getIt.registerSingleton<RealUnitRegistrationService>(_MockRealUnitRegistrationService());
    getIt.registerSingleton<RealUnitLegalService>(_MockRealUnitLegalService());
    getIt.registerSingleton<AppStore>(appStore);
  });

  tearDown(() async {
    debugResetOnboardingKycStepShown();
    await GetIt.instance.reset();
  });

  GoRouter buildRouter({required GoRouterWidgetBuilder kycBuilder}) {
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(
          name: AppRoutes.dashboard,
          path: '/dashboard',
          builder: (_, _) => const Text('dashboard'),
        ),
        GoRoute(name: AppRoutes.kyc, path: '/kyc', builder: kycBuilder),
        GoRoute(
          name: AppRoutes.pay,
          path: '/pay',
          builder: (_, _) => const Text('pay'),
        ),
        GoRoute(
          name: PinRoutes.verify,
          path: '/verifyPin',
          builder: (_, _) => const Text('verify'),
        ),
      ],
    );
    addTearDown(router.dispose);
    return router;
  }

  Future<void> pumpRouter(WidgetTester tester, GoRouter router) async {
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
  }

  List<String> matchesOf(GoRouter router) =>
      router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList();

  group('production /kyc route builder', () {
    testWidgets(
      'post-onboarding entry: a failing first KYC check returns to the dashboard '
      'without the failure page',
      (tester) async {
        when(
          () => kycService.getKycStatus(context: any(named: 'context')),
        ).thenThrow(Exception('offline'));
        when(() => kycService.getUser()).thenAnswer((_) async => _user());

        final router = buildRouter(kycBuilder: buildKycRoute);
        await pumpRouter(tester, router);

        unawaited(router.pushNamed(AppRoutes.kyc, queryParameters: kycOnboardingRouteQuery()));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(KycFailurePage), findsNothing);
        expect(find.text('dashboard'), findsOneWidget);
        expect(matchesOf(router), ['/dashboard']);
        // The check ran unscoped — the API attached no context to this entry.
        verify(() => kycService.getKycStatus(context: null)).called(1);
      },
    );

    testWidgets(
      'post-onboarding entry: an asynchronous network failure of the first '
      'check also returns to the dashboard',
      (tester) async {
        when(
          () => kycService.getKycStatus(context: any(named: 'context')),
        ).thenAnswer((_) async => throw Exception('offline'));
        when(() => kycService.getUser()).thenAnswer((_) async => _user());

        final router = buildRouter(kycBuilder: buildKycRoute);
        await pumpRouter(tester, router);

        unawaited(router.pushNamed(AppRoutes.kyc, queryParameters: kycOnboardingRouteQuery()));
        await tester.pumpAndSettle();

        expect(find.byType(KycFailurePage), findsNothing);
        expect(matchesOf(router), ['/dashboard']);
      },
    );

    testWidgets(
      'post-onboarding entry: a fresh wallet lands on the API-chosen email step '
      'and the back arrow returns to the dashboard',
      (tester) async {
        when(
          () => kycService.getKycStatus(context: any(named: 'context')),
        ).thenAnswer((_) async => _kycStatus());
        when(() => kycService.getUser()).thenAnswer((_) async => _user());

        final router = buildRouter(kycBuilder: buildKycRoute);
        await pumpRouter(tester, router);

        unawaited(router.pushNamed(AppRoutes.kyc, queryParameters: kycOnboardingRouteQuery()));
        await tester.pumpAndSettle();

        expect(find.byType(KycEmailView), findsOneWidget);
        expect(onboardingKycStepShown(), isTrue);
        expect(
          effectiveLocation(router.routerDelegate.currentConfiguration),
          '/kyc?entry=onboarding',
        );

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        expect(find.text('dashboard'), findsOneWidget);
        expect(matchesOf(router), ['/dashboard']);
      },
    );

    testWidgets(
      'post-onboarding entry under a payment deeplink: a failing first check '
      'keeps /pay and closes KYC once the user is back on it',
      (tester) async {
        when(
          () => kycService.getKycStatus(context: any(named: 'context')),
        ).thenThrow(Exception('offline'));
        when(() => kycService.getUser()).thenAnswer((_) async => _user());

        final router = buildRouter(kycBuilder: buildKycRoute);
        await pumpRouter(tester, router);

        // The landing builds dashboard -> KYC -> pay in one turn.
        unawaited(router.pushNamed(AppRoutes.kyc, queryParameters: kycOnboardingRouteQuery()));
        unawaited(router.pushNamed(AppRoutes.pay));
        await tester.pumpAndSettle();

        expect(find.text('pay'), findsOneWidget);
        expect(matchesOf(router), ['/dashboard', '/kyc', '/pay']);

        router.pop();
        await tester.pumpAndSettle();

        expect(find.byType(KycFailurePage), findsNothing);
        expect(find.text('dashboard'), findsOneWidget);
        expect(matchesOf(router), ['/dashboard']);
      },
    );

    testWidgets(
      'Buy/Sell entry (no marker): a failing first KYC check still shows the '
      'failure page',
      (tester) async {
        when(
          () => kycService.getKycStatus(context: any(named: 'context')),
        ).thenThrow(Exception('offline'));
        when(() => kycService.getUser()).thenAnswer((_) async => _user());

        final router = buildRouter(kycBuilder: buildKycRoute);
        await pumpRouter(tester, router);

        unawaited(
          router.pushNamed(AppRoutes.kyc, queryParameters: kycRouteQuery('RealunitBuy')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(KycFailurePage), findsOneWidget);
        expect(matchesOf(router), ['/dashboard', '/kyc']);
      },
    );

    testWidgets(
      'composed: the post-onboarding dashboard landing opens the production '
      'KYC route, and an offline first check leaves only the dashboard',
      (tester) async {
        addTearDown(clearKycAfterOnboarding);
        when(
          () => kycService.getKycStatus(context: any(named: 'context')),
        ).thenAnswer((_) async => throw Exception('offline'));
        when(() => kycService.getUser()).thenAnswer((_) async => _user());

        final router = buildRouter(kycBuilder: buildKycRoute);
        await pumpRouter(tester, router);
        router.go('/verifyPin');
        await tester.pumpAndSettle();

        markKycAfterOnboarding();
        applyBootNavAction(
          resolveBootNavigation(
            isLoadingWallet: false,
            softwareTermsAccepted: true,
            hasWallet: true,
            onboardingCompleted: true,
            isPinSetup: true,
            isPinVerified: true,
            bitboxAddressRecoveryNeeded: false,
            walletLoaded: true,
            currentLocation: '/verifyPin',
            resumeLocation: null,
          ),
          router,
          onLoadWallet: () {},
          onClearResume: () {},
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(KycFailurePage), findsNothing);
        expect(find.text('dashboard'), findsOneWidget);
        expect(matchesOf(router), ['/dashboard']);
        verify(() => kycService.getKycStatus(context: null)).called(1);
      },
    );
  });
}
