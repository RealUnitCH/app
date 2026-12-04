import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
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
import 'package:realunit_wallet/screens/kyc/cubits/kyc/kyc_cubit.dart';
import 'package:realunit_wallet/screens/kyc/kyc_page_manager.dart';
import 'package:realunit_wallet/screens/kyc/steps/email/kyc_email_page.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_failure_page.dart';
import 'package:realunit_wallet/setup/routing/effective_location.dart';
import 'package:realunit_wallet/setup/routing/referral_bind.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:realunit_wallet/setup/routing/router_config.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/pin_routes.dart';

// The KYC entry the app opens by itself after a new wallet's onboarding must
// never strand the user on an error screen they did not ask for: a failing
// first check closes the route back to the dashboard. Every other outcome, and
// every other entry, behaves exactly as when Buy/Sell open the flow.

class _MockDfxKycService extends Mock implements DfxKycService {}

class _MockRealUnitRegistrationService extends Mock implements RealUnitRegistrationService {}

class _MockRealUnitLegalService extends Mock implements RealUnitLegalService {}

class _MockAppStore extends Mock implements AppStore {}

class _MockAWallet extends Mock implements AWallet {}

class _MockKycCubit extends MockCubit<KycState> implements KycCubit {}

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

  tearDown(() async => GetIt.instance.reset());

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
  });

  group('$KycLeaveOnInitialFailure', () {
    Widget kycWith(KycCubit cubit) => BlocProvider<KycCubit>.value(
      value: cubit,
      child: const KycLeaveOnInitialFailure(child: KycViewManager()),
    );

    testWidgets(
      'a failure after the flow already showed a step stays on the failure page',
      (tester) async {
        final cubit = _MockKycCubit();
        final states = StreamController<KycState>();
        addTearDown(states.close);
        whenListen(cubit, states.stream, initialState: const KycLoading());

        final router = buildRouter(kycBuilder: (_, _) => kycWith(cubit));
        await pumpRouter(tester, router);
        unawaited(router.pushNamed(AppRoutes.kyc));
        // The loading spinner and KycCompletedPage animate, so step with
        // fixed pumps here.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        states.add(const KycCompleted());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        states.add(const KycLoading());
        await tester.pump();
        states.add(const KycFailure('boom'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.byType(KycFailurePage), findsOneWidget);
        expect(matchesOf(router), ['/dashboard', '/kyc']);
      },
    );

    testWidgets(
      'a failure that arrives while a gate replaces the KYC route never leaves '
      'the gate',
      (tester) async {
        final cubit = _MockKycCubit();
        final states = StreamController<KycState>();
        addTearDown(states.close);
        whenListen(cubit, states.stream, initialState: const KycLoading());

        final router = buildRouter(kycBuilder: (_, _) => kycWith(cubit));
        await pumpRouter(tester, router);
        unawaited(router.pushNamed(AppRoutes.kyc));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(matchesOf(router), ['/dashboard', '/kyc']);

        // A re-lock replaces the stack with the PIN gate; the outgoing KYC
        // page is still mounted during the transition when the request that
        // the backgrounding cut off fails.
        router.go('/verifyPin');
        await tester.pump();
        expect(find.byType(KycLeaveOnInitialFailure), findsOneWidget);
        states.add(const KycFailure('offline'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        expect(find.byType(KycLeaveOnInitialFailure), findsNothing);
        expect(find.text('verify'), findsOneWidget);
        expect(matchesOf(router), ['/verifyPin']);
      },
    );

    testWidgets('a failure the cubit already holds when the route builds is caught too', (
      tester,
    ) async {
      final cubit = _MockKycCubit();
      whenListen(
        cubit,
        const Stream<KycState>.empty(),
        initialState: const KycFailure('boom'),
      );

      final router = buildRouter(kycBuilder: (_, _) => kycWith(cubit));
      await pumpRouter(tester, router);
      unawaited(router.pushNamed(AppRoutes.kyc));
      await tester.pumpAndSettle();

      expect(find.text('dashboard'), findsOneWidget);
      expect(matchesOf(router), ['/dashboard']);
    });

    testWidgets('with nothing to pop back to, a failing first check goes to the dashboard', (
      tester,
    ) async {
      final cubit = _MockKycCubit();
      final states = StreamController<KycState>();
      addTearDown(states.close);
      whenListen(cubit, states.stream, initialState: const KycInitial());

      final router = GoRouter(
        initialLocation: '/kyc',
        routes: [
          GoRoute(
            name: AppRoutes.dashboard,
            path: '/dashboard',
            builder: (_, _) => const Text('dashboard'),
          ),
          GoRoute(name: AppRoutes.kyc, path: '/kyc', builder: (_, _) => kycWith(cubit)),
        ],
      );
      addTearDown(router.dispose);
      await pumpRouter(tester, router);
      expect(router.canPop(), isFalse);

      states.add(const KycLoading());
      await tester.pump();
      states.add(const KycFailure('boom'));
      await tester.pumpAndSettle();

      expect(find.text('dashboard'), findsOneWidget);
      expect(matchesOf(router), ['/dashboard']);
    });
  });
}
