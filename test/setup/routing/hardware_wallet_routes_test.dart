import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_faucet_service.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/dto/referral_summary_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_hardware_transfer_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_transfer_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/screens/hardware_wallet/hardware_wallet_buy_page.dart';
import 'package:realunit_wallet/screens/hardware_wallet/hardware_wallet_intro_page.dart';
import 'package:realunit_wallet/screens/hardware_wallet/hardware_wallet_paired_page.dart';
import 'package:realunit_wallet/screens/hardware_wallet/hardware_wallet_setup_page.dart';
import 'package:realunit_wallet/screens/hardware_wallet/move_balance_page.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/setup/routing/router_config.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/settings_routes.dart';

import '../../helper/helper.dart';

class _MockPinAuthCubit extends Mock implements PinAuthCubit {}

class _MockBitboxService extends Mock implements BitboxService {}

class _MockTransferService extends Mock implements RealUnitTransferService {}

class _MockHardwareTransferService extends Mock implements RealUnitHardwareTransferService {}

class _MockFaucet extends Mock implements DfxFaucetService {}

class _MockBalanceService extends Mock implements BalanceService {}

// The five routes of the hidden BitBox-beside-software feature, opened by name
// through the real `routerConfig`. No screen links to them yet (the entries
// stay hidden until FEATURE_ENV is wired); this proves each GoRoute builds its
// page. They are children of /settings, so the settings page is built below
// them and gets the registrations of `fresh_pin_call_sites_test.dart`.
void main() {
  late MockHomeBloc homeBloc;

  setUp(() async {
    await GetIt.instance.reset();
    final pinAuthCubit = _MockPinAuthCubit();
    when(
      () => pinAuthCubit.state,
    ).thenReturn(const PinAuthState(isPinSetup: true, isPinVerified: true));
    homeBloc = MockHomeBloc();
    whenListen(homeBloc, const Stream<HomeState>.empty(), initialState: const HomeState());

    final settingsBloc = MockSettingsBloc();
    when(() => settingsBloc.state).thenReturn(const SettingsState());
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
    // No stored wallets: the move-balance page shows its missing-wallets state.
    final walletService = MockWalletService();
    when(() => walletService.listWallets()).thenAnswer((_) async => []);
    final bitboxService = _MockBitboxService();
    when(() => bitboxService.getAllUsbDevices()).thenAnswer((_) async => []);
    when(() => bitboxService.startScan()).thenAnswer((_) async => true);

    GetIt.instance
      ..registerSingleton<PinAuthCubit>(pinAuthCubit)
      ..registerSingleton<HomeBloc>(homeBloc)
      ..registerSingleton<SettingsBloc>(settingsBloc)
      ..registerSingleton<RealUnitReferralService>(referral)
      ..registerSingleton<AppStore>(MockAppStore())
      ..registerSingleton<WalletService>(walletService)
      ..registerSingleton<BitboxService>(bitboxService)
      ..registerSingleton<RealUnitTransferService>(_MockTransferService())
      ..registerSingleton<RealUnitHardwareTransferService>(_MockHardwareTransferService())
      ..registerSingleton<DfxFaucetService>(_MockFaucet())
      ..registerSingleton<BalanceService>(_MockBalanceService());
  });

  // Restore the global router singleton so the location does not leak into a
  // later test.
  tearDown(() async {
    routerConfig.goNamed(AppRoutes.home);
    await GetIt.instance.reset();
  });

  Future<void> pumpRouter(WidgetTester tester) async {
    await tester.pumpWidget(
      BlocProvider<HomeBloc>.value(
        value: homeBloc,
        child: MaterialApp.router(
          routerConfig: routerConfig,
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

  final routes = <String, Type>{
    SettingsRoutes.hardwareWalletIntro: HardwareWalletIntroPage,
    SettingsRoutes.hardwareWalletBuy: HardwareWalletBuyPage,
    SettingsRoutes.hardwareWalletSetup: HardwareWalletSetupPage,
    SettingsRoutes.hardwareWalletPaired: HardwareWalletPairedPage,
    SettingsRoutes.moveBalance: MoveBalancePage,
  };

  for (final MapEntry(key: name, value: page) in routes.entries) {
    testWidgets('the route $name builds $page', (tester) async {
      await pumpRouter(tester);

      routerConfig.goNamed(name);
      await tester.pumpAndSettle();

      expect(find.byType(page), findsOneWidget);
    });
  }
}
