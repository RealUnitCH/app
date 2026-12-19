import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/security/seed_key_service.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/biometric_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_blockchain_api_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_faucet_service.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/buy/buy_payment_info.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/real_unit_sell_payment_info_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/sell_payment_info.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/dto/referral_summary_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_sell_payment_info_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_engine.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_service.dart';
import 'package:realunit_wallet/screens/buy/buy_payment_details_page.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/legal/subpages/legal_document_page.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/pin/setup_pin_page.dart';
import 'package:realunit_wallet/screens/pin/verify_pin_page.dart';
import 'package:realunit_wallet/screens/sell_bitbox/sell_bitbox_page.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/screens/settings_security/settings_security_page.dart';
import 'package:realunit_wallet/screens/verify_seed/verify_seed_page.dart';
import 'package:realunit_wallet/screens/walletconnect/walletconnect_session_page.dart';
import 'package:realunit_wallet/screens/web_view/web_view_page.dart';
import 'package:realunit_wallet/setup/di.dart';
import 'package:realunit_wallet/setup/routing/pin_route_guard.dart';
import 'package:realunit_wallet/setup/routing/router_config.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/legal_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/onboarding_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/pin_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/settings_routes.dart';
import 'package:realunit_wallet/styles/currency.dart';

class _MockHomeBloc extends MockBloc<HomeEvent, HomeState> implements HomeBloc {}

class _MockPinAuthCubit extends Mock implements PinAuthCubit {}

class _MockWalletService extends Mock implements WalletService {}

class _MockSecureStorage extends Mock implements SecureStorage {}

class _MockBiometricService extends Mock implements BiometricService {}

class _MockSeedKeyService extends Mock implements SeedKeyService {}

class _MockFaucetService extends Mock implements DfxFaucetService {}

class _MockBlockchainService extends Mock implements DfxBlockchainApiService {}

class _MockSellService extends Mock implements RealUnitSellPaymentInfoService {}

class _MockAppStore extends Mock implements AppStore {}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState> implements SettingsBloc {}

class _MockReferralService extends Mock implements RealUnitReferralService {}

/// Stands in for the native web view, which widget tests cannot host.
class _FakeWebViewPlatform extends InAppWebViewPlatform with MockPlatformInterfaceMixin {
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _FakeWebViewWidget(params);
}

class _FakeWebViewWidget extends PlatformInAppWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      throw UnimplementedError();

  @override
  void dispose() {}
}

class _FakeEngine implements WalletConnectEngine {
  @override
  Stream<WalletConnectIncoming> get events => const Stream.empty();

  @override
  Future<void> init({required String address, required List<int> chainIds}) async {}

  @override
  Future<void> pair(String uri) async {}

  @override
  Future<String> approveSession(String proposalId, {required String address}) async => 'topic';

  @override
  Future<void> rejectSession(String proposalId) async {}

  @override
  Future<void> approveRequest(int requestId, String result) async {}

  @override
  Future<void> rejectRequest(int requestId) async {}

  @override
  Future<void> disconnect(String topic) async {}

  @override
  Future<bool> reset() async => true;
}

const _buyInfo = BuyPaymentInfo(
  amount: 300,
  id: 1,
  iban: 'CH00 0000 0000 0000 0000 0',
  bic: 'BICCBIC',
  name: 'RealUnit AG',
  street: 'Bahnhofstrasse',
  number: '1',
  zip: '8001',
  city: 'Zurich',
  country: 'Switzerland',
  currency: Currency.chf,
);

const _sellInfo = SellPaymentInfo(
  id: 1,
  amount: 100,
  exchangeRate: 1.0,
  rate: 1.0,
  beneficiary: BeneficiaryDto(iban: 'CH56'),
  estimatedAmount: 100,
  currency: Currency.chf,
  depositAddress: '0xA',
  tokenAddress: '0xB',
  chainId: 1,
  ethBalance: 0.01,
  requiredGasEth: 0.001,
);

const _pairing =
    'wc:00e46b69-d0cc-4b3e-b6a2-cee442f97188@2?relay-protocol=irn&symKey=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

const _mnemonic = 'test test test test test test test test test test test junk';

/// Drives every route whose builder reads `state.extra` with a non-null cast
/// (or a type check) through the production [routerConfig] with valid params,
/// and checks that the route opens its page with exactly those params.
void main() {
  late _MockHomeBloc homeBloc;
  late _MockSettingsBloc settingsBloc;

  setUp(() {
    homeBloc = _MockHomeBloc();
    whenListen(homeBloc, const Stream<HomeState>.empty(), initialState: const HomeState());
    settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: const SettingsState(),
    );

    final pinAuthCubit = _MockPinAuthCubit();
    when(
      () => pinAuthCubit.state,
    ).thenReturn(const PinAuthState(isPinSetup: true, isPinVerified: true));
    when(() => pinAuthCubit.stream).thenAnswer((_) => const Stream.empty());

    final biometrics = _MockBiometricService();
    when(biometrics.isEnabled).thenAnswer((_) async => false);
    when(biometrics.isAvailable).thenAnswer((_) async => false);
    when(biometrics.canUse).thenAnswer((_) async => false);

    final secureStorage = _MockSecureStorage();
    when(secureStorage.getPinLockedUntil).thenAnswer((_) async => null);
    when(secureStorage.getPinFailedAttempts).thenAnswer((_) async => 0);
    when(secureStorage.getIsBiometricEnabled).thenAnswer((_) async => false);

    final referral = _MockReferralService();
    when(referral.getSummary).thenAnswer(
      (_) async => const ReferralSummaryDto(
        eligible: false,
        termsAccepted: false,
        openCount: 0,
        creditedCount: 0,
        realuSum: 0,
        chfSum: 0,
      ),
    );

    getIt
      ..registerSingleton<HomeBloc>(homeBloc)
      ..registerSingleton<SettingsBloc>(settingsBloc)
      ..registerSingleton<PinAuthCubit>(pinAuthCubit)
      ..registerSingleton<WalletService>(_MockWalletService())
      ..registerSingleton<SecureStorage>(secureStorage)
      ..registerSingleton<BiometricService>(biometrics)
      ..registerSingleton<SeedKeyService>(_MockSeedKeyService())
      ..registerSingleton<DfxFaucetService>(_MockFaucetService())
      ..registerSingleton<DfxBlockchainApiService>(_MockBlockchainService())
      ..registerSingleton<RealUnitSellPaymentInfoService>(_MockSellService())
      ..registerSingleton<RealUnitReferralService>(referral)
      ..registerSingleton<AppStore>(_MockAppStore())
      ..registerSingleton<WalletConnectService>(
        WalletConnectService.forTesting(
          engine: _FakeEngine(),
          address: '0x1111111111111111111111111111111111111111',
          signMessage: (message) async => 'sig',
        ),
      );
  });

  tearDown(() async {
    await getIt.reset();
  });

  Future<void> pumpRouter(WidgetTester tester) async {
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<HomeBloc>.value(value: homeBloc),
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
        ],
        child: MaterialApp.router(
          routerConfig: routerConfig,
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: S.delegate.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
    addTearDown(() => routerConfig.goNamed(AppRoutes.home));
  }

  /// Pushes [name] with [extra] and lets the push land without settling, so
  /// no page starts its network work.
  Future<void> push(WidgetTester tester, String name, Object extra) async {
    unawaited(routerConfig.pushNamed(name, extra: extra));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('verifySeed opens VerifySeedPage with the pushed wallet', (tester) async {
    await pumpRouter(tester);
    final wallet = SoftwareWallet(1, 'W', _mnemonic);

    await push(tester, OnboardingRoutes.verifySeed, wallet);

    expect(tester.widget<VerifySeedPage>(find.byType(VerifySeedPage)).wallet, same(wallet));
  });

  testWidgets('pinGate opens VerifyPinPage with the pushed description and callback', (
    tester,
  ) async {
    await pumpRouter(tester);
    void onAuthenticated() {}

    await push(
      tester,
      PinRoutes.gate,
      VerifyPinParams(description: 'Confirm', onAuthenticated: onAuthenticated),
    );

    final page = tester.widget<VerifyPinPage>(find.byType(VerifyPinPage));
    expect(page.description, 'Confirm');
    expect(page.onAuthenticated, same(onAuthenticated));
  });

  testWidgets('buyPaymentDetails opens BuyPaymentDetailsPage with the pushed params', (
    tester,
  ) async {
    await pumpRouter(tester);
    const params = BuyPaymentDetailsParams(
      buyPaymentInfo: _buyInfo,
      amount: '100',
      purposeOfPayment: 'RU-2026-000123',
    );

    await push(tester, AppRoutes.buyPaymentDetails, params);

    expect(
      tester.widget<BuyPaymentDetailsPage>(find.byType(BuyPaymentDetailsPage)).params,
      same(params),
    );
  });

  testWidgets('sellBitbox opens SellBitboxPage with the pushed payment info', (tester) async {
    await pumpRouter(tester);

    await push(tester, AppRoutes.sellBitbox, _sellInfo);

    expect(
      tester.widget<SellBitboxPage>(find.byType(SellBitboxPage)).paymentInfo,
      same(_sellInfo),
    );
  });

  testWidgets('legal document opens LegalDocumentPage with the pushed params', (tester) async {
    await pumpRouter(tester);
    const params = LegalDocumentParams(title: 'Terms', assetBaseName: 'terms');

    await push(tester, LegalRoutes.document, params);

    expect(
      tester.widget<LegalDocumentPage>(find.byType(LegalDocumentPage)).params,
      same(params),
    );
  });

  group('walletConnectSession', () {
    /// The page the route builds, read in the first frame it is shown: a page
    /// without a pairing closes itself right after that frame.
    Future<WalletConnectSessionPage> openedPage(WidgetTester tester, Object extra) async {
      unawaited(routerConfig.pushNamed(AppRoutes.walletConnectSession, extra: extra));
      for (var i = 0; i < 5; i++) {
        await tester.pump();
        // A freshly pushed route is offstage in its first frame.
        final pages = find.byType(WalletConnectSessionPage, skipOffstage: false);
        if (pages.evaluate().isNotEmpty) return tester.widget(pages);
      }
      fail('the walletConnectSession route opened no WalletConnectSessionPage');
    }

    testWidgets('passes a String extra through as the pairing URI', (tester) async {
      await pumpRouter(tester);

      final page = await openedPage(tester, _pairing);

      expect(page.pairingUri, _pairing);
      await tester.pump();
      expect(find.byType(WalletConnectSessionPage), findsOneWidget);
    });

    testWidgets('turns a non-String extra into no pairing URI, and the page closes', (
      tester,
    ) async {
      await pumpRouter(tester);

      final page = await openedPage(tester, 42);

      expect(page.pairingUri, isNull);
      await tester.pumpAndSettle();
      expect(find.byType(WalletConnectSessionPage), findsNothing);
    });
  });

  testWidgets(
    'changePin, opened behind the PIN gate, opens SetupPinPage without the biometrics prompt '
    'and with the callback',
    (tester) async {
      await pumpRouter(tester);
      void onCompleted() {}

      // The way the security settings open it: the PIN gate first, then the
      // route with the grant the gate's success hands out.
      unawaited(
        pushAfterFreshPin(
          routerConfig.routerDelegate.navigatorKey.currentContext!,
          routeName: SettingsRoutes.changePin,
          extra: ChangePinParams(onCompleted: onCompleted),
        ),
      );
      await tester.pump();
      await tester.pump();
      tester.widget<VerifyPinPage>(find.byType(VerifyPinPage)).onAuthenticated();
      await tester.pump();
      // Let the PIN gate finish its exit transition.
      await tester.pump(const Duration(seconds: 1));

      final page = tester.widget<SetupPinPage>(find.byType(SetupPinPage));
      expect(page.promptBiometrics, isFalse);
      expect(page.onCompleted, same(onCompleted));
      expect(find.byType(VerifyPinPage), findsNothing);
    },
  );

  testWidgets('webView opens WebViewPage with the pushed params', (tester) async {
    final previous = InAppWebViewPlatform.instance;
    InAppWebViewPlatform.instance = _FakeWebViewPlatform();
    // A host without a registered implementation has none to restore.
    if (previous != null) addTearDown(() => InAppWebViewPlatform.instance = previous);
    await pumpRouter(tester);
    final params = WebViewRouteParams(title: 'Site', url: Uri.parse('https://realunit.ch'));

    await push(tester, AppRoutes.webView, params);

    expect(find.byType(WebViewPage), findsOneWidget);
    expect(find.text('Site'), findsOneWidget);
  });
}
