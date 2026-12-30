import 'dart:async';

import 'package:flutter/material.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/service/dfx/dfx_kyc_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/hardware_connect_bitbox/connect_bitbox_page.dart';
import 'package:realunit_wallet/screens/hardware_wallet/hardware_wallet_buy_page.dart';
import 'package:realunit_wallet/screens/hardware_wallet/hardware_wallet_intro_page.dart';
import 'package:realunit_wallet/screens/hardware_wallet/hardware_wallet_paired_page.dart';
import 'package:realunit_wallet/screens/hardware_wallet/hardware_wallet_setup_page.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/settings_routes.dart';

import '../../helper/helper.dart';

class _MockBitboxService extends Mock implements BitboxService {}

class _MockDfxKycService extends Mock implements DfxKycService {}

class _RecordingUrlLauncher extends Fake
    with MockPlatformInterfaceMixin
    implements UrlLauncherPlatform {
  final List<String> launchedUrls = [];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launchedUrls.add(url);
    return true;
  }

  @override
  Future<bool> supportsMode(PreferredLaunchMode mode) async => true;

  @override
  Future<bool> supportsCloseForMode(PreferredLaunchMode mode) async => false;
}

void main() {
  late MockWalletService walletService;
  late MockHomeBloc homeBloc;

  setUpAll(() {
    registerFallbackValue(const SwitchWalletEvent(0));
  });

  setUp(() async {
    await GetIt.instance.reset();
    walletService = MockWalletService();
    final bitboxService = _MockBitboxService();
    when(() => bitboxService.getAllUsbDevices()).thenAnswer((_) async => []);
    when(() => bitboxService.startScan()).thenAnswer((_) async => true);
    GetIt.instance.registerSingleton<WalletService>(walletService);
    GetIt.instance.registerSingleton<BitboxService>(bitboxService);
    GetIt.instance.registerSingleton<DfxKycService>(_MockDfxKycService());

    homeBloc = MockHomeBloc();
    whenListen(homeBloc, const Stream<HomeState>.empty(), initialState: const HomeState());
  });

  tearDown(() async {
    await GetIt.instance.reset();
  });

  Widget marker(String name) => Scaffold(body: Text('route:$name'));

  Future<GoRouter> pumpRouter(WidgetTester tester, Widget start) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => start),
        GoRoute(
          path: '/buy',
          name: SettingsRoutes.hardwareWalletBuy,
          builder: (_, _) => marker(SettingsRoutes.hardwareWalletBuy),
        ),
        GoRoute(
          path: '/setup',
          name: SettingsRoutes.hardwareWalletSetup,
          builder: (_, _) => marker(SettingsRoutes.hardwareWalletSetup),
        ),
        GoRoute(
          path: '/paired',
          name: SettingsRoutes.hardwareWalletPaired,
          builder: (_, _) => marker(SettingsRoutes.hardwareWalletPaired),
        ),
        GoRoute(
          path: '/kyc',
          name: AppRoutes.kyc,
          builder: (_, _) => marker(AppRoutes.kyc),
        ),
        GoRoute(
          path: '/dashboard',
          name: AppRoutes.dashboard,
          builder: (_, _) => marker(AppRoutes.dashboard),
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
    return router;
  }

  group('$HardwareWalletIntroPage', () {
    testWidgets('the CTA opens the buy page', (tester) async {
      await pumpRouter(tester, const HardwareWalletIntroPage());

      await tester.tap(find.text(S.current.hardwareWalletIntroCta));
      await tester.pumpAndSettle();

      expect(find.text('route:${SettingsRoutes.hardwareWalletBuy}'), findsOneWidget);
    });
  });

  group('$HardwareWalletBuyPage', () {
    late UrlLauncherPlatform previous;
    late _RecordingUrlLauncher launcher;

    setUp(() {
      previous = UrlLauncherPlatform.instance;
      launcher = _RecordingUrlLauncher();
      UrlLauncherPlatform.instance = launcher;
    });

    tearDown(() => UrlLauncherPlatform.instance = previous);

    testWidgets('each shop button opens its page outside the app', (tester) async {
      await pumpRouter(tester, const HardwareWalletBuyPage());

      await tester.tap(find.text(S.current.hardwareWalletBuyShop));
      await tester.tap(find.text(S.current.hardwareWalletBuyBitbox02));
      await tester.tap(find.text(S.current.hardwareWalletBuyNova));
      await tester.pump();

      expect(launcher.launchedUrls, [
        'https://shop.bitbox.swiss/',
        'https://bitbox.swiss/bitbox02/',
        'https://bitbox.swiss/bitbox02/nova/',
      ]);
    });

    testWidgets('confirming a suitable device opens the setup page', (tester) async {
      await pumpRouter(tester, const HardwareWalletBuyPage());

      await tester.tap(find.text(S.current.hardwareWalletBuyConfirm));
      await tester.pumpAndSettle();

      expect(find.text('route:${SettingsRoutes.hardwareWalletSetup}'), findsOneWidget);
    });
  });

  group('$HardwareWalletSetupPage', () {
    testWidgets('pairs through addBitboxWallet and finishes on the paired page', (tester) async {
      final bitbox = MockBitboxWallet();
      when(() => walletService.addBitboxWallet(any())).thenAnswer((_) async => bitbox);
      final router = await pumpRouter(tester, const HardwareWalletSetupPage());

      await tester.tap(find.text(S.current.hardwareWalletSetupConfirm));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final page = tester.widget<ConnectBitboxPage>(find.byType(ConnectBitboxPage));
      // Pushed as a page, the pairing needs a Scaffold around it.
      expect(
        find.ancestor(of: find.byType(ConnectBitboxPage), matching: find.byType(Scaffold)),
        findsOneWidget,
      );
      expect(await page.acquireWallet!(), same(bitbox));
      verify(() => walletService.addBitboxWallet('BitBox')).called(1);
      verifyNever(() => walletService.createBitboxWallet(any()));

      page.onFinish(bitbox);
      await tester.pumpAndSettle();

      expect(find.text('route:${SettingsRoutes.hardwareWalletPaired}'), findsOneWidget);
      expect(find.byType(ConnectBitboxPage), findsNothing);

      // Back from the paired page ends on the dashboard, never stranded.
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('route:${AppRoutes.dashboard}'), findsOneWidget);
    });
  });

  group('$HardwareWalletPairedPage', () {
    final software = SoftwareViewWallet(1, 'Software', '0x0000000000000000000000000000000000000001');
    late MockBitboxWallet bitbox;

    setUp(() {
      bitbox = MockBitboxWallet();
      when(() => bitbox.id).thenReturn(2);
      when(() => bitbox.walletType).thenReturn(WalletType.bitbox);
    });

    void answerSwitch(void Function(SwitchWalletEvent event) answer) {
      when(() => homeBloc.add(any())).thenAnswer((invocation) {
        final event = invocation.positionalArguments.first;
        if (event is SwitchWalletEvent) answer(event);
      });
    }

    testWidgets('next goes to the dashboard', (tester) async {
      await pumpRouter(tester, const HardwareWalletPairedPage());

      await tester.tap(find.text(S.current.next));
      await tester.pumpAndSettle();

      expect(find.text('route:${AppRoutes.dashboard}'), findsOneWidget);
    });

    testWidgets('register switches to the BitBox and then opens KYC', (tester) async {
      when(() => walletService.listWallets()).thenAnswer((_) async => [software, bitbox]);
      answerSwitch((event) => event.completer?.complete());
      await pumpRouter(tester, const HardwareWalletPairedPage());

      await tester.tap(find.text(S.current.hardwareWalletRegisterAddress));
      await tester.pumpAndSettle();

      verify(() => homeBloc.add(const SwitchWalletEvent(2))).called(1);
      expect(find.text('route:${AppRoutes.kyc}'), findsOneWidget);
    });

    testWidgets('register asks HomeBloc also with the BitBox open, which may be leaving it', (
      tester,
    ) async {
      when(() => walletService.listWallets()).thenAnswer((_) async => [software, bitbox]);
      when(() => homeBloc.state).thenReturn(HomeState(hasWallet: true, openWallet: bitbox));
      answerSwitch((event) => event.completer?.complete());
      await pumpRouter(tester, const HardwareWalletPairedPage());

      await tester.tap(find.text(S.current.hardwareWalletRegisterAddress));
      await tester.pumpAndSettle();

      verify(() => homeBloc.add(const SwitchWalletEvent(2))).called(1);
      expect(find.text('route:${AppRoutes.kyc}'), findsOneWidget);
    });

    testWidgets('a switch that fails shows the failure and stays', (tester) async {
      when(() => walletService.listWallets()).thenAnswer((_) async => [software, bitbox]);
      answerSwitch((event) => event.completer?.completeError(StateError('db')));
      await pumpRouter(tester, const HardwareWalletPairedPage());

      await tester.tap(find.text(S.current.hardwareWalletRegisterAddress));
      await tester.pumpAndSettle();

      expect(find.text(S.current.hardwareWalletSwitchFailed), findsOneWidget);
      expect(find.text('route:${AppRoutes.kyc}'), findsNothing);
    });

    testWidgets('a switch that never finishes shows the failure after the timeout', (
      tester,
    ) async {
      when(() => walletService.listWallets()).thenAnswer((_) async => [software, bitbox]);
      answerSwitch((_) {});
      await pumpRouter(tester, const HardwareWalletPairedPage());

      await tester.tap(find.text(S.current.hardwareWalletRegisterAddress));
      await tester.pump();
      expect(find.text(S.current.hardwareWalletSwitchFailed), findsNothing);

      await tester.pump(registerBitboxSwitchTimeout + const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(find.text(S.current.hardwareWalletSwitchFailed), findsOneWidget);
      expect(find.text('route:${AppRoutes.kyc}'), findsNothing);
    });

    testWidgets('no stored BitBox shows the failure without a switch', (tester) async {
      when(() => walletService.listWallets()).thenAnswer((_) async => [software]);
      await pumpRouter(tester, const HardwareWalletPairedPage());

      await tester.tap(find.text(S.current.hardwareWalletRegisterAddress));
      await tester.pumpAndSettle();

      verifyNever(() => homeBloc.add(any()));
      expect(find.text(S.current.hardwareWalletSwitchFailed), findsOneWidget);
    });

    testWidgets('a wallet list that cannot be read shows the failure', (tester) async {
      when(() => walletService.listWallets()).thenAnswer((_) async => throw StateError('db'));
      await pumpRouter(tester, const HardwareWalletPairedPage());

      await tester.tap(find.text(S.current.hardwareWalletRegisterAddress));
      await tester.pumpAndSettle();

      verifyNever(() => homeBloc.add(any()));
      expect(find.text(S.current.hardwareWalletSwitchFailed), findsOneWidget);
    });
  });
}
