import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/settings_service.dart';
import 'package:realunit_wallet/packages/service/transaction_history_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/setup/routing/boot_navigation.dart';
import 'package:realunit_wallet/setup/routing/onboarding_kyc.dart';
import 'package:realunit_wallet/setup/routing/referral_bind.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/onboarding_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/pin_routes.dart';
import 'package:realunit_wallet/setup/routing/share_register_name_prompt.dart';

// End-to-end seam of the onboarding finish: the real HomeBloc receives the
// wallet the way the create / restore pages hand it over, the user completes
// onboarding and sets the PIN, and `main.dart`'s `_navigate` pair
// (`resolveBootNavigation` + `applyBootNavAction`) runs on a real GoRouter.

class _MockWalletService extends Mock implements WalletService {}

class _MockBalanceService extends Mock implements BalanceService {}

class _MockTransactionHistoryService extends Mock implements TransactionHistoryService {}

class _MockSettingsService extends Mock implements SettingsService {}

class _MockAppStore extends Mock implements AppStore {}

class _MockBitboxService extends Mock implements BitboxService {}

const _address = '0x0000000000000000000000000000000000000001';

void main() {
  late _MockSettingsService settingsService;
  late _MockAppStore appStore;
  late _MockBalanceService balanceService;
  late _MockTransactionHistoryService historyService;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugSetPendingReferralCodeSync(null);
    debugResetBindInFlight();
    debugResetShareRegisterNamePromptInFlight();
    clearKycAfterOnboarding();
    clearPendingPaymentDeeplink();
    settingsService = _MockSettingsService();
    appStore = _MockAppStore();
    balanceService = _MockBalanceService();
    historyService = _MockTransactionHistoryService();
    when(() => settingsService.isSoftwareTermsAccepted).thenReturn(true);
    when(() => settingsService.isTermsAccepted).thenReturn(false);
    when(() => settingsService.setTermsAccepted(any())).thenReturn(null);
    when(() => appStore.primaryAddress).thenReturn(_address);
    when(() => balanceService.updateBalance(any())).thenAnswer((_) async {});
    when(() => balanceService.startSync(any())).thenReturn(null);
    when(() => historyService.apiBasedSync()).thenAnswer((_) async {});
  });

  tearDown(clearKycAfterOnboarding);

  HomeBloc buildBloc() {
    final walletService = _MockWalletService();
    when(() => walletService.hasWallet()).thenReturn(false);
    final bloc = HomeBloc(
      walletService,
      balanceService,
      historyService,
      settingsService,
      appStore,
      _MockBitboxService(),
    );
    addTearDown(bloc.close);
    return bloc;
  }

  GoRouter buildRouter() {
    final router = GoRouter(
      initialLocation: '/onboardingComplete',
      routes: [
        GoRoute(
          name: OnboardingRoutes.completed,
          path: '/onboardingComplete',
          builder: (_, _) => const Text('onboardingComplete'),
        ),
        GoRoute(name: PinRoutes.setup, path: '/setupPin', builder: (_, _) => const Text('setupPin')),
        GoRoute(
          name: AppRoutes.dashboard,
          path: '/dashboard',
          builder: (_, _) => const Text('dashboard'),
        ),
        GoRoute(
          name: AppRoutes.kyc,
          path: '/kyc',
          builder: (_, state) => Text('kyc:${state.uri.queryParameters[kycEntryQueryKey]}'),
        ),
      ],
    );
    addTearDown(router.dispose);
    return router;
  }

  // One `_navigate` run against the bloc state and the given PIN flags.
  void navigate(HomeBloc bloc, GoRouter router, {required bool pinSet}) {
    final home = bloc.state;
    applyBootNavAction(
      resolveBootNavigation(
        isLoadingWallet: home.isLoadingWallet,
        softwareTermsAccepted: home.softwareTermsAccepted,
        hasWallet: home.hasWallet,
        onboardingCompleted: home.onboardingCompleted,
        isPinSetup: pinSet,
        isPinVerified: pinSet,
        bitboxAddressRecoveryNeeded: home.bitboxAddressRecoveryNeeded,
        walletLoaded: home.openWallet != null,
        currentLocation: effectiveLocation(router.routerDelegate.currentConfiguration),
        resumeLocation: null,
      ),
      router,
      onLoadWallet: () {},
      onClearResume: () {},
    );
  }

  List<String> matchesOf(GoRouter router) =>
      router.routerDelegate.currentConfiguration.matches.map((m) => m.matchedLocation).toList();

  Future<void> finishOnboarding(
    WidgetTester tester, {
    required HomeBloc bloc,
    required GoRouter router,
    required LoadWalletEvent load,
  }) async {
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      // The constructor's wallet check may already have landed while the
      // router was pumped.
      if (!bloc.state.softwareTermsAccepted) {
        await bloc.stream.firstWhere((s) => s.softwareTermsAccepted);
      }
      when(() => appStore.wallet).thenReturn(load.wallet);
      bloc.add(load);
      await bloc.stream.firstWhere((s) => s.openWallet != null);
      bloc.add(const CompleteOnboardingEvent());
      await bloc.stream.firstWhere((s) => s.onboardingCompleted);
    });

    // "Next" on the onboarding-completed page: PIN not set yet → PIN setup.
    navigate(bloc, router, pinSet: false);
    await tester.pumpAndSettle();
    expect(find.text('setupPin'), findsOneWidget);

    // PIN confirmed → the first post-unlock landing.
    navigate(bloc, router, pinSet: true);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'new wallet: after onboarding and PIN setup the KYC flow is on top of the '
    'dashboard, and popping it returns to the dashboard',
    (tester) async {
      final bloc = buildBloc();
      final router = buildRouter();
      await finishOnboarding(
        tester,
        bloc: bloc,
        router: router,
        load: LoadWalletEvent(DebugWallet(1, 'Created', _address), isNewWallet: true),
      );

      expect(matchesOf(router), ['/dashboard', '/kyc']);
      expect(find.text('kyc:$kycEntryOnboarding'), findsOneWidget);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('dashboard'), findsOneWidget);
      expect(matchesOf(router), ['/dashboard']);

      // The landing that follows the pop (any later emission) stays put.
      navigate(bloc, router, pinSet: true);
      await tester.pumpAndSettle();
      expect(matchesOf(router), ['/dashboard']);
    },
  );

  testWidgets('restored wallet: the same finish lands on the dashboard only', (tester) async {
    final bloc = buildBloc();
    final router = buildRouter();
    await finishOnboarding(
      tester,
      bloc: bloc,
      router: router,
      load: LoadWalletEvent(DebugWallet(1, 'Restored', _address)),
    );

    expect(matchesOf(router), ['/dashboard']);
    expect(find.text('dashboard'), findsOneWidget);
    expect(router.canPop(), isFalse);
  });
}
