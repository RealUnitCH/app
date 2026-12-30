import 'dart:async';

import 'package:flutter/material.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/models/balance.dart';
import 'package:realunit_wallet/models/portfolio_value_point.dart';
import 'package:realunit_wallet/models/price_point.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox_credentials.dart';
import 'package:realunit_wallet/packages/repository/balance_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_price_service.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/dto/referral_summary_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/models/transactions/dto/transactions_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_account_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';
import 'package:realunit_wallet/packages/service/transaction_history_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/utils/default_assets.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/dashboard/dashboard_page.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/styles/currency.dart';

import '../../helper/helper.dart';

class _MockDfxPriceService extends Mock implements DFXPriceService {}

class _MockRealUnitAccountService extends Mock implements RealUnitAccountService {}

class _MockTransactionHistoryService extends Mock implements TransactionHistoryService {}

class _MockApiConfig extends Mock implements ApiConfig {}

class _MockBitboxService extends Mock implements BitboxService {}

void main() {
  late MockSettingsBloc settingsBloc;
  late MockHomeBloc homeBloc;
  late MockWalletService walletService;
  late StreamController<HomeState> homeStates;
  late BitboxWallet bitbox;

  const bitboxAddress = '0x0000000000000000000000000000000000000002';
  final software = SoftwareViewWallet(
    1,
    'Software',
    '0x0000000000000000000000000000000000000001',
  );

  setUpAll(() {
    registerFallbackValue(realUnitAsset);
    registerFallbackValue(Currency.chf);
    registerFallbackValue(const SwitchWalletEvent(0));
    registerFallbackValue(
      Balance(
        chainId: realUnitAsset.chainId,
        contractAddress: realUnitAsset.address,
        walletAddress: '0x0',
        balance: BigInt.zero,
        asset: realUnitAsset,
      ),
    );

    final getIt = GetIt.instance;
    final apiConfig = _MockApiConfig();
    final appStore = MockAppStore();
    when(() => apiConfig.asset).thenReturn(realUnitAsset);
    when(() => appStore.apiConfig).thenReturn(apiConfig);
    when(() => appStore.primaryAddress).thenReturn('0x0');
    getIt.registerSingleton<AppStore>(appStore);

    final priceService = _MockDfxPriceService();
    when(() => priceService.getPriceOfAsset(any(), any())).thenAnswer((_) async => BigInt.zero);
    when(() => priceService.getPriceChart(any(), any())).thenAnswer((_) async => <PricePoint>[]);
    getIt.registerSingleton<DFXPriceService>(priceService);

    final accountService = _MockRealUnitAccountService();
    when(() => accountService.getPortfolioHistory(any())).thenAnswer(
      (_) async => <PortfolioValuePoint>[],
    );
    getIt.registerSingleton<RealUnitAccountService>(accountService);

    final balanceRepository = MockBalanceRepository();
    when(() => balanceRepository.watchBalance(any())).thenAnswer(
      (_) => const Stream<Balance>.empty(),
    );
    getIt.registerSingleton<BalanceRepository>(balanceRepository);

    final transactionHistory = _MockTransactionHistoryService();
    when(() => transactionHistory.fetchPendingTransactions()).thenAnswer(
      (_) async => <TransactionDto>[],
    );
    getIt.registerSingleton<TransactionHistoryService>(transactionHistory);

    final referral = MockRealUnitReferralService();
    when(() => referral.getSummary()).thenAnswer(
      (_) async => const ReferralSummaryDto(
        eligible: false,
        termsAccepted: false,
        openCount: 0,
        creditedCount: 0,
        realuSum: 0,
        chfSum: 0,
      ),
    );
    getIt.registerSingleton<RealUnitReferralService>(referral);
  });

  tearDownAll(() async => GetIt.instance.reset());

  setUp(() {
    final getIt = GetIt.instance;
    if (getIt.isRegistered<WalletService>()) getIt.unregister<WalletService>();
    walletService = MockWalletService();
    getIt.registerSingleton<WalletService>(walletService);

    final bitboxService = _MockBitboxService();
    when(() => bitboxService.getCredentials(any())).thenAnswer(
      (invocation) => BitboxCredentials(invocation.positionalArguments.first as String),
    );
    bitbox = BitboxWallet(2, 'BitBox', bitboxAddress, bitboxService);

    settingsBloc = MockSettingsBloc();
    when(() => settingsBloc.state).thenReturn(const SettingsState());
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: const SettingsState(),
    );

    homeBloc = MockHomeBloc();
    homeStates = StreamController<HomeState>.broadcast();
    addTearDown(homeStates.close);
    final initial = HomeState(hasWallet: true, openWallet: software);
    when(() => homeBloc.state).thenReturn(initial);
    whenListen(homeBloc, homeStates.stream, initialState: initial);
  });

  // The switcher tests mount the hidden entry on purpose; the router never
  // does (see the group 'entries hidden without the switch').
  Future<void> pumpDashboard(
    WidgetTester tester, {
    bool hardwareWalletEntries = true,
  }) async {
    await tester.pumpApp(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          BlocProvider<HomeBloc>.value(value: homeBloc),
        ],
        child: DashboardPage(hardwareWalletEntries: hardwareWalletEntries),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  group('$DashboardPage entries hidden without the switch', () {
    test('the page the router builds hides the switcher', () {
      expect(const DashboardPage().hardwareWalletEntries, isFalse);
    });

    Future<void> expectPlainTitle(WidgetTester tester, AWallet open) async {
      final state = HomeState(hasWallet: true, openWallet: open);
      when(() => homeBloc.state).thenReturn(state);
      whenListen(homeBloc, homeStates.stream, initialState: state);
      when(() => walletService.listWallets()).thenAnswer((_) async => [software, bitbox]);

      await pumpDashboard(tester, hardwareWalletEntries: false);

      expect(find.text(S.current.realunitWallet), findsOneWidget);
      expect(find.text(S.current.walletSwitcherSoftware), findsNothing);
      expect(find.text(S.current.walletSwitcherBitbox), findsNothing);
      verifyNever(() => walletService.listWallets());
    }

    testWidgets('a software wallet with a BitBox beside it sees the plain title', (tester) async {
      await expectPlainTitle(tester, software);
    });

    testWidgets('a BitBox wallet with a software wallet beside it sees the plain title', (
      tester,
    ) async {
      await expectPlainTitle(tester, bitbox);
    });

    testWidgets('a debug wallet sees the plain title', (tester) async {
      await expectPlainTitle(
        tester,
        DebugWallet(3, 'Debug', '0x0000000000000000000000000000000000000003'),
      );
    });
  });

  group('showWalletSwitcher', () {
    test('true only for exactly one software and one BitBox wallet', () {
      final debug = DebugWallet(3, 'Debug', '0x0000000000000000000000000000000000000003');

      expect(showWalletSwitcher([software, bitbox]), isTrue);
      expect(showWalletSwitcher([software]), isFalse);
      expect(showWalletSwitcher([bitbox]), isFalse);
      expect(showWalletSwitcher(const []), isFalse);
      expect(showWalletSwitcher([software, bitbox, debug]), isFalse);
      expect(showWalletSwitcher([software, software, bitbox]), isFalse);
    });
  });

  group('dashboardWallets', () {
    test('keeps the previous list while the next one is read', () {
      final waiting = AsyncSnapshot<List<AWallet>>.withData(
        ConnectionState.waiting,
        [software, bitbox],
      );

      expect(dashboardWallets(waiting), [software, bitbox]);
    });

    test('is empty before the first list and after a failed read', () {
      expect(dashboardWallets(const AsyncSnapshot<List<AWallet>>.waiting()), isEmpty);
      expect(
        dashboardWallets(
          AsyncSnapshot<List<AWallet>>.withError(ConnectionState.done, StateError('db')),
        ),
        isEmpty,
      );
    });
  });

  group('$DashboardPage wallet switcher', () {
    testWidgets('shows both wallets and switches to the BitBox on tap', (tester) async {
      when(() => walletService.listWallets()).thenAnswer((_) async => [software, bitbox]);

      await pumpDashboard(tester);

      expect(find.text(S.current.walletSwitcherSoftware), findsOneWidget);
      expect(find.text(S.current.walletSwitcherBitbox), findsOneWidget);

      await tester.tap(find.text(S.current.walletSwitcherBitbox));
      await tester.pump();

      verify(() => homeBloc.add(const SwitchWalletEvent(2))).called(1);
    });

    testWidgets('a tap on the open wallet reaches HomeBloc too, which may be leaving it', (
      tester,
    ) async {
      when(() => walletService.listWallets()).thenAnswer((_) async => [software, bitbox]);

      await pumpDashboard(tester);
      await tester.tap(find.text(S.current.walletSwitcherSoftware));
      await tester.pump();

      verify(() => homeBloc.add(const SwitchWalletEvent(1))).called(1);
    });

    testWidgets('re-reads the list after a switch and keeps the switcher meanwhile', (
      tester,
    ) async {
      final secondRead = Completer<List<AWallet>>();
      var reads = 0;
      when(() => walletService.listWallets()).thenAnswer((_) {
        reads++;
        return reads == 1 ? Future.value([software, bitbox]) : secondRead.future;
      });

      await pumpDashboard(tester);
      expect(find.text(S.current.walletSwitcherBitbox), findsOneWidget);

      final switched = HomeState(hasWallet: true, openWallet: bitbox);
      when(() => homeBloc.state).thenReturn(switched);
      homeStates.add(switched);
      await tester.pump();
      await tester.pump();

      expect(reads, 2);
      expect(find.text(S.current.walletSwitcherBitbox), findsOneWidget);
      expect(find.text(S.current.realunitWallet), findsNothing);

      secondRead.complete([software, bitbox]);
      await tester.pump();
      expect(find.text(S.current.walletSwitcherBitbox), findsOneWidget);
    });

    testWidgets('shows after a BitBox was paired on a page above the dashboard', (tester) async {
      when(() => walletService.listWallets()).thenAnswer((_) async => [software]);
      await pumpDashboard(tester);
      expect(find.text(S.current.realunitWallet), findsOneWidget);

      final navigator = Navigator.of(tester.element(find.byType(DashboardPage)));
      unawaited(
        navigator.push(MaterialPageRoute<void>(builder: (_) => const Text('pairing'))),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('pairing'), findsOneWidget);

      // The pairing stores the BitBox and keeps the software wallet open.
      when(() => walletService.listWallets()).thenAnswer((_) async => [software, bitbox]);
      navigator.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text(S.current.walletSwitcherSoftware), findsOneWidget);
      expect(find.text(S.current.walletSwitcherBitbox), findsOneWidget);
    });

    testWidgets('a list that cannot be read keeps the plain title', (tester) async {
      when(() => walletService.listWallets()).thenAnswer((_) async => throw StateError('db'));

      await pumpDashboard(tester);

      expect(tester.takeException(), isNull);
      expect(find.text(S.current.realunitWallet), findsOneWidget);
      expect(find.text(S.current.walletSwitcherBitbox), findsNothing);
    });

    testWidgets('a switcher list without an open wallet keeps the plain title', (tester) async {
      const noWallet = HomeState(hasWallet: true);
      when(() => homeBloc.state).thenReturn(noWallet);
      whenListen(homeBloc, homeStates.stream, initialState: noWallet);
      when(() => walletService.listWallets()).thenAnswer((_) async => [software, bitbox]);

      await pumpDashboard(tester);

      verify(() => walletService.listWallets()).called(1);
      expect(find.text(S.current.realunitWallet), findsOneWidget);
      expect(find.text(S.current.walletSwitcherSoftware), findsNothing);
      expect(find.text(S.current.walletSwitcherBitbox), findsNothing);
    });

    testWidgets('a single software wallet keeps the plain title', (tester) async {
      when(() => walletService.listWallets()).thenAnswer((_) async => [software]);

      await pumpDashboard(tester);

      expect(find.text(S.current.realunitWallet), findsOneWidget);
      expect(find.text(S.current.walletSwitcherBitbox), findsNothing);
    });
  });
}
