import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/config/api_config.dart';
import 'package:realunit_wallet/packages/config/network_mode.dart';
import 'package:realunit_wallet/packages/repository/balance_repository.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/dfx/models/referral/dto/referral_summary_dto.dart';
import 'package:realunit_wallet/packages/service/dfx/real_unit_referral_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/screens/settings/settings_page.dart';
import 'package:realunit_wallet/screens/settings/widgets/settings_section.dart';

import '../../helper/helper.dart';

void main() {
  late MockSettingsBloc settingsBloc;
  late MockHomeBloc homeBloc;
  late MockSoftwareWallet wallet;
  late MockWalletService walletService;

  setUp(() async {
    await GetIt.instance.reset();
    settingsBloc = MockSettingsBloc();
    homeBloc = MockHomeBloc();
    wallet = MockSoftwareWallet();
    walletService = MockWalletService();
    final referral = MockRealUnitReferralService();

    when(() => wallet.walletType).thenReturn(WalletType.software);
    when(() => settingsBloc.state).thenReturn(const SettingsState());
    when(() => homeBloc.state).thenReturn(HomeState(openWallet: wallet));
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
    GetIt.instance.registerSingleton<SettingsBloc>(settingsBloc);
    GetIt.instance.registerSingleton<RealUnitReferralService>(referral);
    GetIt.instance.registerSingleton<WalletService>(walletService);
    GetIt.instance.registerSingleton<BalanceRepository>(MockBalanceRepository());
    final appStore = MockAppStore();
    when(() => appStore.apiConfig).thenReturn(const ApiConfig(networkMode: NetworkMode.mainnet));
    GetIt.instance.registerSingleton<AppStore>(appStore);
  });

  tearDown(() async {
    await GetIt.instance.reset();
  });

  // These tests mount the hidden rows on purpose; the router never does (see
  // the group 'entries hidden without the switch').
  Future<void> pumpSettings(
    WidgetTester tester, {
    bool hardwareWalletEntries = true,
  }) async {
    await tester.pumpWidget(
      wrapForGolden(
        BlocProvider<HomeBloc>.value(
          value: homeBloc,
          child: SettingsPage(
            unavailablePollInterval: Duration.zero,
            hardwareWalletEntries: hardwareWalletEntries,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  List<String> titles(WidgetTester tester) => [
    for (final section in tester.widgetList<SettingsSections>(find.byType(SettingsSections)))
      for (final option in section.settings) option.title,
  ];

  group('entries hidden without the switch', () {
    test('the page the router builds hides both rows', () {
      expect(const SettingsPage().hardwareWalletEntries, isFalse);
    });

    Future<void> expectNoRows(WidgetTester tester) async {
      await pumpSettings(tester, hardwareWalletEntries: false);

      expect(titles(tester), contains(S.current.walletAddress));
      expect(titles(tester), isNot(contains(S.current.settingsHardwareWallet)));
      expect(titles(tester), isNot(contains(S.current.settingsMoveBalance)));
      verifyNever(() => walletService.listWallets());
    }

    testWidgets('a software wallet alone sees neither row', (tester) async {
      when(() => walletService.listWallets()).thenAnswer((_) async => [wallet]);

      await expectNoRows(tester);
    });

    testWidgets('a software wallet with a BitBox beside it sees neither row', (tester) async {
      final bitbox = MockBitboxWallet();
      when(() => bitbox.walletType).thenReturn(WalletType.bitbox);
      when(() => walletService.listWallets()).thenAnswer((_) async => [wallet, bitbox]);

      await expectNoRows(tester);
    });

    testWidgets('a BitBox wallet sees neither row', (tester) async {
      final bitbox = MockBitboxWallet();
      when(() => bitbox.walletType).thenReturn(WalletType.bitbox);
      when(() => homeBloc.state).thenReturn(HomeState(openWallet: bitbox));
      when(() => walletService.listWallets()).thenAnswer((_) async => [wallet, bitbox]);

      await expectNoRows(tester);
    });

    testWidgets('a debug wallet sees neither row', (tester) async {
      final debug = DebugWallet(1, 'Debug', '0x000000000000000000000000000000000000dEaD');
      when(() => homeBloc.state).thenReturn(HomeState(openWallet: debug));
      when(() => walletService.listWallets()).thenAnswer((_) async => [debug]);

      await expectNoRows(tester);
    });
  });

  testWidgets('a software wallet alone offers the hardware wallet row', (tester) async {
    when(() => walletService.listWallets()).thenAnswer((_) async => [wallet]);

    await pumpSettings(tester);

    expect(titles(tester), contains(S.current.settingsHardwareWallet));
    expect(titles(tester), isNot(contains(S.current.settingsMoveBalance)));
  });

  testWidgets('a BitBox wallet alone does not offer the hardware wallet row', (tester) async {
    final bitbox = MockBitboxWallet();
    when(() => bitbox.walletType).thenReturn(WalletType.bitbox);
    when(() => homeBloc.state).thenReturn(HomeState(openWallet: bitbox));
    when(() => walletService.listWallets()).thenAnswer((_) async => [bitbox]);

    await pumpSettings(tester);

    expect(titles(tester), isNot(contains(S.current.settingsHardwareWallet)));
    expect(titles(tester), isNot(contains(S.current.settingsMoveBalance)));
  });

  testWidgets('a debug wallet does not offer the hardware wallet row', (tester) async {
    final debug = DebugWallet(1, 'Debug', '0x000000000000000000000000000000000000dEaD');
    when(() => homeBloc.state).thenReturn(HomeState(openWallet: debug));
    when(() => walletService.listWallets()).thenAnswer((_) async => [debug]);

    await pumpSettings(tester);

    expect(titles(tester), isNot(contains(S.current.settingsHardwareWallet)));
    expect(titles(tester), isNot(contains(S.current.settingsMoveBalance)));
  });

  testWidgets('an unreadable wallet list hides both hardware wallet rows and keeps the page', (
    tester,
  ) async {
    when(() => walletService.listWallets()).thenAnswer((_) async => throw StateError('db'));

    await pumpSettings(tester);

    expect(tester.takeException(), isNull);
    expect(titles(tester), contains(S.current.walletAddress));
    expect(titles(tester), isNot(contains(S.current.settingsHardwareWallet)));
    expect(titles(tester), isNot(contains(S.current.settingsMoveBalance)));
  });
}
