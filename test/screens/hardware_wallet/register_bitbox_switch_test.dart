import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox_credentials.dart';
import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/repository/wallet_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/session_cache.dart';
import 'package:realunit_wallet/packages/service/settings_service.dart';
import 'package:realunit_wallet/packages/service/transaction_history_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/database.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/packages/walletconnect/walletconnect_service.dart';
import 'package:realunit_wallet/screens/hardware_wallet/hardware_wallet_paired_page.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';

class _MockWalletRepository extends Mock implements WalletRepository {}

class _MockSettingsRepository extends Mock implements SettingsRepository {}

class _MockBitboxService extends Mock implements BitboxService {}

class _MockAppStore extends Mock implements AppStore {}

class _MockSessionCache extends Mock implements SessionCache {}

class _MockBalanceService extends Mock implements BalanceService {}

class _MockSettingsService extends Mock implements SettingsService {}

class _MockTransactionHistoryService extends Mock implements TransactionHistoryService {}

class _MockWalletConnectService extends Mock implements WalletConnectService {}

const _softwareAddress = '0x0000000000000000000000000000000000000001';
const _bitboxAddress = '0x0000000000000000000000000000000000000002';

WalletInfo _row(int id, WalletType type, String address) =>
    WalletInfo(id: id, name: 'W$id', seed: '', address: address, type: type.index);

/// "BitBox-Adresse registrieren" with the real [HomeBloc] and the real
/// [WalletService]: a switch that has not stored the BitBox within the timeout
/// is withdrawn and never makes the BitBox current later; a switch that stored
/// it is waited for.
void main() {
  late _MockWalletRepository repo;
  late _MockSettingsRepository settings;
  late _MockAppStore appStore;
  late _MockSessionCache session;
  late _MockWalletConnectService walletConnect;
  late HomeBloc homeBloc;
  late HomeBloc Function() buildHomeBloc;
  late int? storedCurrentId;

  setUpAll(() {
    registerFallbackValue(SoftwareViewWallet(0, '_fallback', _softwareAddress) as AWallet);
  });

  setUp(() async {
    // A switch reads the pending referral code. Without the mock the answer
    // never arrives in the fake-async zone of a widget test.
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    await GetIt.instance.reset();
    repo = _MockWalletRepository();
    settings = _MockSettingsRepository();
    appStore = _MockAppStore();
    session = _MockSessionCache();
    walletConnect = _MockWalletConnectService();
    final bitboxService = _MockBitboxService();
    final balanceService = _MockBalanceService();
    final settingsService = _MockSettingsService();
    final history = _MockTransactionHistoryService();

    storedCurrentId = 1;
    when(() => settings.currentWalletId).thenAnswer((_) => storedCurrentId);
    when(() => settings.saveCurrentWalletId(any())).thenAnswer((inv) async {
      storedCurrentId = inv.positionalArguments.single as int;
      return true;
    });
    when(() => settings.pairedBitboxAddress).thenReturn(_bitboxAddress);
    when(() => repo.listWalletInfos()).thenAnswer(
      (_) async => [
        _row(1, WalletType.software, _softwareAddress),
        _row(2, WalletType.bitbox, _bitboxAddress),
      ],
    );
    when(() => repo.hasSeedKey()).thenAnswer((_) async => true);
    when(
      () => repo.getWalletInfo(1),
    ).thenAnswer((_) async => _row(1, WalletType.software, _softwareAddress));
    when(
      () => repo.getWalletInfo(2),
    ).thenAnswer((_) async => _row(2, WalletType.bitbox, _bitboxAddress));
    when(() => bitboxService.getCredentials(any())).thenReturn(BitboxCredentials(_bitboxAddress));
    when(() => appStore.isWalletLoaded).thenReturn(false);
    when(() => appStore.sessionCache).thenReturn(session);
    when(() => appStore.primaryAddress).thenReturn(_bitboxAddress);
    when(
      () => appStore.wallet = any(),
    ).thenAnswer((inv) => inv.positionalArguments.single as AWallet);
    when(() => session.clear()).thenAnswer((_) async {});
    when(() => walletConnect.reset()).thenAnswer((_) async {});
    when(() => balanceService.startSync(any())).thenReturn(null);
    when(() => settingsService.isSoftwareTermsAccepted).thenReturn(true);
    when(() => settingsService.isTermsAccepted).thenReturn(true);
    when(() => history.apiBasedSync()).thenAnswer((_) async {});

    final walletService = WalletService(bitboxService, repo, settings, appStore, balanceService);
    GetIt.instance.registerSingleton<WalletService>(walletService);
    // Built inside the test body (see pumpPage), so its event handlers run in
    // the test's fake-async zone and advance with the pumps.
    buildHomeBloc = () => HomeBloc(
      walletService,
      balanceService,
      history,
      settingsService,
      appStore,
      bitboxService,
      walletConnectService: walletConnect,
    );
  });

  tearDown(() async {
    await GetIt.instance.reset();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    homeBloc = buildHomeBloc();
    addTearDown(homeBloc.close);
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const HardwareWalletPairedPage()),
        GoRoute(
          path: '/kyc',
          name: AppRoutes.kyc,
          builder: (_, _) => const Scaffold(body: Text('route:kyc')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      BlocProvider<HomeBloc>.value(
        value: homeBloc,
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: S.delegate.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a quick switch makes the BitBox current and opens KYC', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text(S.current.hardwareWalletRegisterAddress));
    await tester.pumpAndSettle();

    expect(storedCurrentId, 2);
    expect(homeBloc.state.openWallet?.id, 2);
    expect(find.text('route:kyc'), findsOneWidget);
    expect(find.text(S.current.hardwareWalletSwitchFailed), findsNothing);
  });

  testWidgets('a switch that has not stored the BitBox at the timeout is withdrawn: the software '
      'wallet stays current, also after the switch would have finished', (tester) async {
    final slowClear = Completer<void>();
    // The session clear runs right before the id would be stored.
    when(() => session.clear()).thenAnswer((_) => slowClear.future);
    await pumpPage(tester);

    await tester.tap(find.text(S.current.hardwareWalletRegisterAddress));
    await tester.pump();
    await tester.pump(registerBitboxSwitchTimeout + const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text(S.current.hardwareWalletSwitchFailed), findsOneWidget);

    // The switch would go on now; it must not store the BitBox any more.
    slowClear.complete();
    await tester.pumpAndSettle();

    expect(storedCurrentId, 1);
    verifyNever(() => settings.saveCurrentWalletId(any()));
    verifyNever(() => walletConnect.reset());
    expect(homeBloc.state.openWallet, isNull);
    expect(find.text('route:kyc'), findsNothing);
  });

  testWidgets('a switch that stored the BitBox is waited for past the timeout and opens KYC', (
    tester,
  ) async {
    final slowReset = Completer<void>();
    // The WalletConnect reset runs after the id is stored.
    when(() => walletConnect.reset()).thenAnswer((_) => slowReset.future);
    await pumpPage(tester);

    await tester.tap(find.text(S.current.hardwareWalletRegisterAddress));
    await tester.pump();
    await tester.pump(registerBitboxSwitchTimeout + const Duration(seconds: 1));
    await tester.pump();

    expect(storedCurrentId, 2);
    expect(find.text(S.current.hardwareWalletSwitchFailed), findsNothing);
    expect(find.text('route:kyc'), findsNothing);

    slowReset.complete();
    await tester.pumpAndSettle();

    expect(homeBloc.state.openWallet?.id, 2);
    expect(find.text('route:kyc'), findsOneWidget);
    expect(find.text(S.current.hardwareWalletSwitchFailed), findsNothing);
  });
}
