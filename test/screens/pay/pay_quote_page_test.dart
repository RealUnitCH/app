import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:clock/clock.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/models/transaction.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_blockchain_api_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_faucet_service.dart';
import 'package:realunit_wallet/packages/service/dfx/exceptions/api_exception.dart';
import 'package:realunit_wallet/packages/service/dfx/models/history/dto/pay_quote_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/pay/swap_payment_info.dart';
import 'package:realunit_wallet/packages/service/dfx/models/payment/sell/dto/eip7702/eip7702_data_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_pay_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/utils/default_assets.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/pay/cubits/pay_quote/pay_quote_cubit.dart';
import 'package:realunit_wallet/screens/pay/pay_process_page.dart';
import 'package:realunit_wallet/screens/pay/pay_quote_page.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/screens/transaction_history/transaction_detail_page.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/styles/currency.dart';
import 'package:realunit_wallet/styles/language.dart';

import '../../helper/helper.dart';

class _MockPayQuoteCubit extends MockCubit<PayQuoteState> implements PayQuoteCubit {}

class _MockPayService extends Mock implements RealUnitPayService {}

class _MockFaucetService extends Mock implements DfxFaucetService {}

class _MockBlockchainService extends Mock implements DfxBlockchainApiService {}

class _MockWalletService extends Mock implements WalletService {}

class _MockAppStore extends Mock implements AppStore {}

class _MockApiConfig extends Mock implements ApiConfig {}

class _MockWallet extends Mock implements SoftwareWallet {}

// The paying step is reached only when the quote carries a delegation.
// These tests never sign it; the confirm stub never returns.
const _delegation = Eip7702Data(
  relayerAddress: '0x1',
  delegationManagerAddress: '0x2',
  delegatorAddress: '0x3',
  userNonce: 0,
  domain: Eip7702Domain(
    name: 'DelegationManager',
    version: '1',
    chainId: 1,
    verifyingContract: '0x4',
  ),
  types: Eip7702Types(delegation: [], caveat: []),
  message: Eip7702Message(
    delegate: '0x5',
    delegator: '0x6',
    authority: '0x7',
    caveats: [],
    salt: 0,
  ),
  tokenAddress: '0x8',
  amountWei: '2',
  depositAddress: '',
);

void main() {
  late _MockPayQuoteCubit quoteCubit;

  // One REALU pays 1.20 CHF. Bill 2.00 CHF, fee 0.05 CHF, so 2 shares
  // pay 2.40 CHF. One share would not cover 2.05 CHF.
  const readySwap = SwapPaymentInfo(
    id: 99,
    amount: 2,
    estimatedAmount: 2.4,
    targetAsset: 'ZCHF',
    ethBalance: 1.0,
    requiredGasEth: 0.001,
    isValid: true,
    ethereumTransactionFeeChf: 0.05,
    ethereumTransactionFeeRealu: 0.05 / 1.2,
    eip7702: _delegation,
  );

  final ready = PayQuoteReady(
    paymentLinkId: 'pl_realunit_ocp_sepolia',
    quoteId: 'plq_realunit_ocp_sepolia',
    fiatAsset: 'CHF',
    fiatAmount: 2,
    zchfAmount: 2.0,
    expiresAt: DateTime.utc(2099),
    merchantName: 'Café Zürich',
    swap: readySwap,
  );

  setUpAll(() {
    final getIt = GetIt.instance;

    // PayQuotePage resolves the pay service from getIt and creates the cubit
    // without load(); a route gate calls load() after the route animation
    // completes (immediately when pumped as home). The load throws a typed
    // error here so the page builds deterministically (PayQuoteError) without
    // a live backend.
    // The confirm button pushes PayProcessPage. A software wallet whose
    // confirm never returns stays on that step, so these tests can pop it.
    registerFallbackValue(readySwap);
    final payService = _MockPayService();
    when(() => payService.getPaymentDetails(any())).thenThrow(
      const ApiException(code: 'TEST', message: 'no backend in widget test'),
    );
    when(
      () => payService.confirmOcpPay(
        swap: any(named: 'swap'),
        paymentLinkId: any(named: 'paymentLinkId'),
        quoteId: any(named: 'quoteId'),
      ),
    ).thenAnswer((_) => Completer<String>().future);
    getIt.registerSingleton<RealUnitPayService>(payService);
    getIt.registerSingleton<DfxFaucetService>(_MockFaucetService());
    getIt.registerSingleton<DfxBlockchainApiService>(_MockBlockchainService());
    getIt.registerSingleton<WalletService>(_MockWalletService());
    final appStore = _MockAppStore();
    final apiConfig = _MockApiConfig();
    when(() => apiConfig.asset).thenReturn(realUnitAsset);
    final wallet = _MockWallet();
    when(() => wallet.walletType).thenReturn(WalletType.software);
    when(() => appStore.wallet).thenReturn(wallet);
    when(() => appStore.apiConfig).thenReturn(apiConfig);
    getIt.registerSingleton<AppStore>(appStore);
  });

  tearDownAll(() async => GetIt.instance.reset());

  setUp(() {
    quoteCubit = _MockPayQuoteCubit();
    when(() => quoteCubit.state).thenReturn(const PayQuoteLoading());
  });

  Widget buildSubject({SettingsBloc? settings}) {
    final settingsBloc = settings ?? MockSettingsBloc();
    if (settings == null) {
      when(() => settingsBloc.state).thenReturn(const SettingsState());
    }
    return MultiBlocProvider(
      providers: [
        BlocProvider<SettingsBloc>.value(value: settingsBloc),
        BlocProvider<PayQuoteCubit>.value(value: quoteCubit),
      ],
      child: const PayQuoteView(),
    );
  }

  group('$PayQuotePage', () {
    testWidgets('builds its own cubit and renders $PayQuoteView', (tester) async {
      final settingsBloc = MockSettingsBloc();
      when(() => settingsBloc.state).thenReturn(const SettingsState());
      await tester.pumpApp(
        BlocProvider<SettingsBloc>.value(
          value: settingsBloc,
          child: const PayQuotePage(paymentLinkId: 'pl_abc'),
        ),
      );

      expect(find.byType(PayQuoteView), findsOne);
    });
  });

  group('$PayQuoteView', () {
    testWidgets('loading state shows a $CupertinoActivityIndicator', (tester) async {
      when(() => quoteCubit.state).thenReturn(const PayQuoteLoading());
      await tester.pumpApp(buildSubject());

      expect(find.byType(CupertinoActivityIndicator), findsOne);
    });

    testWidgets('ready state shows the REALU total and the four-line breakdown', (tester) async {
      when(() => quoteCubit.state).thenReturn(
        PayQuoteReady(
          paymentLinkId: ready.paymentLinkId,
          quoteId: ready.quoteId,
          fiatAsset: ready.fiatAsset,
          fiatAmount: ready.fiatAmount,
          zchfAmount: ready.zchfAmount,
          merchantName: ready.merchantName,
          expiresAt: DateTime.utc(2026, 1, 1, 0, 5),
          swap: ready.swap,
        ),
      );
      await withClock(Clock.fixed(DateTime.utc(2026, 1, 1)), () async {
        await tester.pumpApp(buildSubject());
      });

      expect(find.text(S.current.payQuoteMerchant), findsOne);
      expect(find.text('Café Zürich'), findsOne);
      expect(find.text(S.current.youSell), findsOne);
      expect(find.text('2 REALU'), findsOne);
      expect(find.text('05:00'), findsOne);
      expect(find.text(S.current.payQuoteRequested), findsOne);
      expect(find.text('2.00 CHF'), findsOne);
      expect(find.text('1.66666667 REALU'), findsOne);
      expect(find.text(S.current.payQuoteRealuFees), findsOne);
      expect(find.text('0.05 CHF'), findsOne);
      expect(find.text('0.04166667 REALU'), findsOne);
      expect(find.text(S.current.payQuoteRounding), findsOne);
      expect(find.text('0.35 CHF'), findsOne);
      expect(find.text('0.29166667 REALU'), findsOne);
      expect(find.text(S.current.payQuoteTotal), findsOne);
      expect(find.text('2.40 CHF'), findsOne);
      expect(find.text('2.00 REALU'), findsOne);
      expect(find.text(S.current.payConfirmButton), findsOne);
    });

    testWidgets('euro receipt keeps the franc amount the till requested', (tester) async {
      when(() => quoteCubit.state).thenReturn(
        PayQuoteReady(
          paymentLinkId: ready.paymentLinkId,
          quoteId: ready.quoteId,
          fiatAsset: ready.fiatAsset,
          fiatAmount: ready.fiatAmount,
          zchfAmount: ready.zchfAmount,
          merchantName: ready.merchantName,
          expiresAt: DateTime.utc(2026, 1, 1, 0, 5),
          swap: ready.swap,
          billEur: 1.84,
          feeEur: 0.04,
          roundingEur: 0.28,
          totalEur: 2.16,
        ),
      );
      final settingsBloc = MockSettingsBloc();
      when(() => settingsBloc.state).thenReturn(
        const SettingsState(language: Language.de, currency: Currency.eur),
      );
      await withClock(Clock.fixed(DateTime.utc(2026, 1, 1)), () async {
        await tester.pumpApp(buildSubject(settings: settingsBloc));
      });

      expect(find.text('2.00 CHF'), findsOne);
      expect(find.text('1.84 EUR'), findsOne);
      expect(find.text('0.04 EUR'), findsOne);
      expect(find.text('0.28 EUR'), findsOne);
      expect(find.text('2.16 EUR'), findsOne);
      expect(find.text('0.05 CHF'), findsNothing);
      expect(find.text('0.35 CHF'), findsNothing);
      expect(find.text('2.40 CHF'), findsNothing);
    });

    testWidgets('ready state shows merchant and REALU swap details when present', (tester) async {
      when(() => quoteCubit.state).thenReturn(
        PayQuoteReady(
          paymentLinkId: 'pl_realunit_ocp_sepolia',
          quoteId: 'plq_realunit_ocp_sepolia',
          fiatAsset: 'CHF',
          fiatAmount: 2,
          zchfAmount: 2.0,
          merchantName: 'Café Zürich',
          merchantCity: 'Zürich',
          expiresAt: DateTime.utc(2099),
          swap: readySwap,
        ),
      );
      await tester.pumpApp(buildSubject());

      expect(find.text('Café Zürich'), findsOne);
      expect(find.text('Zürich'), findsNothing);
      expect(find.text('2 REALU'), findsOne);
      expect(find.text('1.66666667 REALU'), findsOne);
      expect(find.text('0.29166667 REALU'), findsOne);
    });

    testWidgets('confirm button navigates to the process step', (tester) async {
      when(() => quoteCubit.state).thenReturn(ready);
      await tester.pumpApp(buildSubject());

      await tester.tap(find.text(S.current.payConfirmButton));
      // The process page renders a CupertinoActivityIndicator that animates
      // forever, so pumpAndSettle would time out; pump fixed frames to drive
      // the push transition instead.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(PayProcessView), findsOne);
    });

    testWidgets('double-tap on Pay does not push two process routes', (tester) async {
      when(() => quoteCubit.state).thenReturn(ready);
      await tester.pumpApp(buildSubject());

      await tester.tap(find.text(S.current.payConfirmButton));
      await tester.tap(find.text(S.current.payConfirmButton), warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Offstage: a second pushed route would hide the first; count both.
      expect(find.byType(PayProcessView, skipOffstage: false), findsOne);
    });

    testWidgets('Pay re-enables after the process route pops', (tester) async {
      when(() => quoteCubit.state).thenReturn(ready);
      await tester.pumpApp(buildSubject());

      await tester.tap(find.text(S.current.payConfirmButton));
      await tester.pump();
      await tester.pump(); // flush the post-frame callback that arms the route gate
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(PayProcessView), findsOne);
      expect(
        find.text(S.current.payFailureTitle, skipOffstage: false),
        findsNothing,
      );
      expect(find.text(S.current.payPaying, skipOffstage: false), findsOne);

      // The confirm has not left the device. Popping false re-enables Pay.
      // The route leaves on the frame after its reverse animation completes.
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      navigator.pop(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(PayProcessView), findsNothing);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, S.current.payConfirmButton),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('pay hands the quote to the process step and opens the completed payment', (
      tester,
    ) async {
      when(() => quoteCubit.state).thenReturn(ready);
      final settingsBloc = MockSettingsBloc();
      when(() => settingsBloc.state).thenReturn(const SettingsState());

      TransactionDetailArgs? opened;
      final router = GoRouter(
        initialLocation: '/quote',
        routes: [
          GoRoute(
            path: '/quote',
            builder: (_, _) => MultiBlocProvider(
              providers: [
                BlocProvider<SettingsBloc>.value(value: settingsBloc),
                BlocProvider<PayQuoteCubit>.value(value: quoteCubit),
              ],
              child: const PayQuoteView(),
            ),
          ),
          GoRoute(
            name: AppRoutes.transactionDetail,
            path: '/transactionDetail',
            builder: (_, state) {
              opened = state.extra! as TransactionDetailArgs;
              return const Scaffold(body: Text('detail-opened'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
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

      await tester.tap(find.text(S.current.payConfirmButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PayProcessView), findsOne);

      // The figures of the confirmation: bill, shares, proceeds and fee.
      final expected = const PayQuoteDto(
        merchantName: 'Café Zürich',
        billChf: 2,
        shares: 2,
        proceedsChf: 2.4,
        feeChf: 0.05,
        feeRealu: 0.05 / 1.2,
      ).encode();
      expect(tester.widget<PayProcessPage>(find.byType(PayProcessPage)).quote?.encode(), expected);

      // The process step stores the quote and hands back the booked payment.
      const walletAddress = '0x1111111111111111111111111111111111111111';
      final completed = Transaction(
        height: 0,
        txId: '0xpay',
        chainId: realUnitAsset.chainId,
        senderAddress: walletAddress,
        receiverAddress: '0x2222222222222222222222222222222222222222',
        amount: BigInt.from(2),
        asset: realUnitAsset,
        type: TransactionTypes.tokenTransfer,
        category: TransferCategory.payment,
        note: '',
        data: expected,
        timestamp: DateTime.utc(2026, 10, 8, 12),
      );
      Navigator.of(tester.element(find.byType(PayProcessView))).pop(
        PayProcessCompleted(transaction: completed, walletAddress: walletAddress),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('detail-opened'), findsOne);
      expect(opened, isNotNull);
      expect(opened!.transaction, same(completed));
      expect(opened!.walletAddress, walletAddress);
      expect(opened!.returnToDashboard, isTrue);
    });

    testWidgets('the ready view shows the expiry message once its countdown runs out', (
      tester,
    ) async {
      var now = DateTime.utc(2026, 1, 1);
      when(() => quoteCubit.state).thenReturn(
        PayQuoteReady(
          paymentLinkId: ready.paymentLinkId,
          quoteId: ready.quoteId,
          fiatAsset: ready.fiatAsset,
          fiatAmount: ready.fiatAmount,
          zchfAmount: ready.zchfAmount,
          merchantName: ready.merchantName,
          expiresAt: DateTime.utc(2026, 1, 1, 0, 0, 2),
          swap: ready.swap,
        ),
      );
      await withClock(Clock(() => now), () async {
        await tester.pumpApp(buildSubject());
      });
      expect(find.text('00:02'), findsOne);
      expect(find.text(S.current.payFailureQuoteExpired), findsNothing);

      now = DateTime.utc(2026, 1, 1, 0, 0, 3);
      await tester.pump(const Duration(seconds: 1));

      expect(find.text(S.current.payFailureQuoteExpired), findsOne);
      expect(find.text(S.current.payConfirmButton), findsNothing);
    });

    for (final result in <Object?>[true, null]) {
      testWidgets('the quote page leaves when the process step pops $result', (tester) async {
        when(() => quoteCubit.state).thenReturn(ready);
        await tester.pumpApp(const Scaffold(body: Text('before-quote')));
        final root = tester.state<NavigatorState>(find.byType(Navigator).first);
        unawaited(root.push(MaterialPageRoute<void>(builder: (_) => buildSubject())));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(PayQuoteView), findsOne);

        await tester.tap(find.text(S.current.payConfirmButton));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(PayProcessView), findsOne);

        // `true` (the swap ran) and `null` (back) both leave this quote, so
        // REALU cannot be sold twice on it.
        Navigator.of(tester.element(find.byType(PayProcessView))).pop(result);
        for (var i = 0; i < 4; i++) {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
        }

        expect(find.byType(PayProcessView), findsNothing);
        expect(find.byType(PayQuoteView), findsNothing);
        expect(find.text('before-quote'), findsOne);
      });
    }

    testWidgets('expired state shows the re-scan message', (tester) async {
      when(() => quoteCubit.state).thenReturn(const PayQuoteExpired());
      await tester.pumpApp(buildSubject());

      expect(find.text(S.current.payFailureQuoteExpired), findsOne);
    });

    testWidgets('unavailable state shows the unavailable message', (tester) async {
      when(() => quoteCubit.state).thenReturn(const PayQuoteUnavailable());
      await tester.pumpApp(buildSubject());

      expect(find.text(S.current.payQuoteUnavailable), findsOne);
    });

    testWidgets('error state shows the API message 1:1', (tester) async {
      when(() => quoteCubit.state).thenReturn(const PayQuoteError('boom'));
      await tester.pumpApp(buildSubject());

      expect(find.text('boom'), findsOne);
      expect(find.text(S.current.payFailureGeneric), findsNothing);
      expect(find.text(S.current.payConfirmButton), findsNothing);
    });

    testWidgets('error state without API text falls back to the generic copy', (tester) async {
      when(() => quoteCubit.state).thenReturn(const PayQuoteError(''));
      await tester.pumpApp(buildSubject());

      expect(find.text(S.current.payFailureGeneric), findsOne);
      expect(find.text(S.current.payConfirmButton), findsNothing);
    });

    testWidgets('error state retry button re-invokes load()', (tester) async {
      when(() => quoteCubit.state).thenReturn(const PayQuoteError('boom'));
      when(() => quoteCubit.load()).thenAnswer((_) async {});
      await tester.pumpApp(buildSubject());

      await tester.tap(find.byKey(const ValueKey('payQuoteRetryButton')));
      await tester.pump();

      verify(() => quoteCubit.load()).called(1);
    });
  });
}
