import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:go_router/go_router.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/screens/kyc/cubits/kyc/kyc_cubit.dart';
import 'package:realunit_wallet/screens/kyc/kyc_leave_on_initial_failure.dart';
import 'package:realunit_wallet/screens/kyc/kyc_page_manager.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_failure_page.dart';
import 'package:realunit_wallet/screens/kyc/subpages/kyc_loading_page.dart';
import 'package:realunit_wallet/setup/routing/onboarding_kyc.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/pin_routes.dart';

class _MockKycCubit extends MockCubit<KycState> implements KycCubit {}

void main() {
  setUp(debugResetOnboardingKycStepShown);
  tearDown(debugResetOnboardingKycStepShown);

  GoRouter buildRouter(KycCubit cubit, {String initialLocation = '/dashboard'}) {
    final router = GoRouter(
      initialLocation: initialLocation,
      routes: [
        GoRoute(
          name: AppRoutes.dashboard,
          path: '/dashboard',
          builder: (_, _) => const Text('dashboard'),
        ),
        GoRoute(
          name: AppRoutes.kyc,
          path: '/kyc',
          builder: (_, _) => BlocProvider<KycCubit>.value(
            value: cubit,
            child: const KycLeaveOnInitialFailure(child: KycViewManager()),
          ),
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
    await tester.pump();
  }

  // The loading spinner and KycCompletedPage animate, so these tests step
  // with fixed pumps instead of pumpAndSettle.
  Future<void> step(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  List<String> matchesOf(GoRouter router) =>
      router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList();

  group('$KycLeaveOnInitialFailure', () {
    testWidgets(
      'a failing first check shows the loading view, never the failure page, '
      'and returns to the dashboard',
      (tester) async {
        final cubit = _MockKycCubit();
        final states = StreamController<KycState>();
        addTearDown(states.close);
        whenListen(cubit, states.stream, initialState: const KycLoading());

        final router = buildRouter(cubit);
        await pumpRouter(tester, router);
        unawaited(router.pushNamed(AppRoutes.kyc));
        await step(tester);

        states.add(const KycFailure('offline'));
        await tester.pump();
        expect(find.byType(KycFailurePage), findsNothing);
        expect(find.byType(KycLoadingPage), findsOneWidget);

        await step(tester);
        await step(tester);
        expect(find.byType(KycFailurePage), findsNothing);
        expect(find.text('dashboard'), findsOneWidget);
        expect(matchesOf(router), ['/dashboard']);
        // No step was shown: a re-lock would keep the onboarding marker.
        expect(onboardingKycStepShown(), isFalse);
      },
    );

    testWidgets(
      'a failure after the flow already showed a step stays on the failure page',
      (tester) async {
        final cubit = _MockKycCubit();
        final states = StreamController<KycState>();
        addTearDown(states.close);
        whenListen(cubit, states.stream, initialState: const KycLoading());

        final router = buildRouter(cubit);
        await pumpRouter(tester, router);
        unawaited(router.pushNamed(AppRoutes.kyc));
        await step(tester);

        states.add(const KycCompleted());
        await step(tester);
        // The first check settled on a real step: from now on a re-lock
        // restores the normal entry.
        expect(onboardingKycStepShown(), isTrue);
        states.add(const KycLoading());
        await tester.pump();
        states.add(const KycFailure('boom'));
        await step(tester);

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

        final router = buildRouter(cubit);
        await pumpRouter(tester, router);
        unawaited(router.pushNamed(AppRoutes.kyc));
        await step(tester);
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

      final router = buildRouter(cubit);
      await pumpRouter(tester, router);
      unawaited(router.pushNamed(AppRoutes.kyc));
      await tester.pump();
      expect(find.byType(KycFailurePage), findsNothing);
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

      final router = buildRouter(cubit, initialLocation: '/kyc');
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
