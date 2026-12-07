import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/pin/verify_pin_page.dart';
import 'package:realunit_wallet/setup/routing/boot_navigation.dart';
import 'package:realunit_wallet/setup/routing/pin_route_guard.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:realunit_wallet/setup/routing/router_config.dart';
import 'package:realunit_wallet/setup/routing/routes/app_link_entry.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/onboarding_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/pin_routes.dart';
import 'package:realunit_wallet/setup/routing/routes/settings_routes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helper/helper.dart';

class _MockPinAuthCubit extends Mock implements PinAuthCubit {}

const _locations = {
  AppRoutes.home: '/home',
  AppRoutes.dashboard: '/dashboard',
  AppRoutes.kyc: '/kyc',
  AppRoutes.updateRequired: '/updateRequired',
  AppRoutes.receive: '/receive',
  SettingsRoutes.settings: '/settings',
  SettingsRoutes.seed: '/settings/seed',
  SettingsRoutes.changePin: '/settings/security/changePin',
  PinRoutes.gate: '/pinGate',
  PinRoutes.setup: '/setupPin',
  PinRoutes.verify: '/verifyPin',
  OnboardingRoutes.welcome: '/welcome',
  OnboardingRoutes.createWallet: '/createWallet',
  OnboardingRoutes.restoreWallet: '/restoreWallet',
  OnboardingRoutes.verifySeed: '/verifySeed',
  OnboardingRoutes.debugAuth: '/debugAuth',
  AppRoutes.bitboxAddressRecovery: '/bitboxAddressRecovery',
};

String _locationOf(String name) => _locations[name]!;

String? _nameOf(String path) =>
    _locations.entries.where((entry) => entry.value == path).firstOrNull?.key;

void main() {
  group('resolvePinRouteGuard', () {
    String? decide(
      String path, {
      bool isLocked = false,
      bool isPinSetup = true,
      String currentLocation = '/dashboard',
      String? freshPinRoute,
      bool hasWallet = true,
      bool isBitboxAddressRecoveryNeeded = false,
    }) => resolvePinRouteGuard(
      path: path,
      routeName: _nameOf(path),
      currentLocation: currentLocation,
      locationOf: _locationOf,
      isLocked: isLocked,
      isPinSetup: isPinSetup,
      freshPinRoute: freshPinRoute,
      hasWallet: () => hasWallet,
      isBitboxAddressRecoveryNeeded: () => isBitboxAddressRecoveryNeeded,
    );

    test('a locked app sends every page to the PIN prompt', () {
      for (final path in _locations.values.where((p) => p != '/verifyPin')) {
        expect(decide(path, isLocked: true), '/verifyPin', reason: path);
      }
      expect(decide('/verifyPin', isLocked: true), isNull);
    });

    test('a locked app keeps a PIN prompt that is already showing', () {
      expect(
        decide('/settings', isLocked: true, currentLocation: '/verifyPin'),
        appLinkUrl,
      );
    });

    test('the PIN setup opens only while no PIN is set', () {
      expect(decide('/setupPin', isPinSetup: false), isNull);
      expect(decide('/setupPin'), appLinkUrl);
    });

    test('a protected route opens only with its own grant', () {
      expect(decide('/settings/seed'), appLinkUrl);
      expect(decide('/settings/seed', freshPinRoute: SettingsRoutes.seed), isNull);
      expect(decide('/settings/seed', freshPinRoute: SettingsRoutes.changePin), appLinkUrl);
      expect(decide('/settings/security/changePin'), appLinkUrl);
      expect(
        decide('/settings/security/changePin', freshPinRoute: SettingsRoutes.changePin),
        isNull,
      );
    });

    test('ordinary pages open while unlocked', () {
      for (final path in ['/home', '/dashboard', '/settings', '/kyc', '/updateRequired']) {
        expect(decide(path), isNull, reason: path);
      }
    });

    test('the wallet setup opens only while there is no wallet', () {
      for (final routeName in walletSetupRoutes) {
        final path = _locationOf(routeName);
        expect(decide(path), appLinkUrl, reason: path);
        expect(decide(path, hasWallet: false), isNull, reason: path);
        expect(decide(path, hasWallet: false, isPinSetup: false), isNull, reason: path);
      }
    });

    test('the wallet setup routes are the app routes whose screens set up a wallet', () {
      // Screens that generate, store or pair a new wallet: a call of a
      // WalletService setup method, or the debug sign-in event HomeBloc turns
      // into a stored wallet.
      final setupCall = RegExp(
        r'\.(restoreWallet|commitGeneratedWallet|createInitialBitboxWallet|createSeedWallet|'
        r'generateUncommittedSeedWallet)\(|\.add\(\s*DebugAuthCompleteEvent\(',
      );
      final setupScreenDirs = <String>{};
      for (final entity in Directory('lib/screens').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        if (!setupCall.hasMatch(entity.readAsStringSync())) continue;
        final segments = entity.uri.pathSegments;
        setupScreenDirs.add(segments[segments.indexOf('screens') + 1]);
      }
      final setupClasses = <String>{};
      for (final dir in setupScreenDirs) {
        for (final entity in Directory('lib/screens/$dir').listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          setupClasses.addAll(
            RegExp(
              r'^class (\w+)',
              multiLine: true,
            ).allMatches(entity.readAsStringSync()).map((match) => match.group(1)!),
          );
        }
      }

      // The paths of the routes in router_config.dart whose builder uses one
      // of those screens.
      final setupPaths = <String>{};
      final routeSources = File(
        'lib/setup/routing/router_config.dart',
      ).readAsStringSync().split('GoRoute(').skip(1);
      for (final source in routeSources) {
        final usesSetupScreen = setupClasses.any(
          (name) => RegExp('\\b$name\\b').hasMatch(source),
        );
        if (!usesSetupScreen) continue;
        setupPaths.add(RegExp(r"path:\s*'([^']*)'").firstMatch(source)!.group(1)!);
      }

      // Their names in the production router.
      final setupRouteNames = <String?>{};
      void collect(List<RouteBase> routes) {
        for (final route in routes) {
          if (route is GoRoute && setupPaths.contains(route.path)) {
            setupRouteNames.add(route.name);
          }
          collect(route.routes);
        }
      }

      collect(routerConfig.configuration.routes);

      expect(setupScreenDirs, isNotEmpty);
      expect(setupRouteNames, walletSetupRoutes);
    });

    test('the BitBox address recovery opens only while the wallet needs it', () {
      expect(decide('/bitboxAddressRecovery'), appLinkUrl);
      expect(decide('/bitboxAddressRecovery', hasWallet: false), appLinkUrl);
      expect(decide('/bitboxAddressRecovery', isBitboxAddressRecoveryNeeded: true), isNull);
    });
  });

  test('isAppLocked needs a set PIN, no PIN entry and a wallet', () {
    expect(isAppLocked(isPinSetup: true, isPinVerified: false, hasWallet: () => true), isTrue);
    expect(isAppLocked(isPinSetup: true, isPinVerified: true, hasWallet: () => true), isFalse);
    expect(isAppLocked(isPinSetup: false, isPinVerified: false, hasWallet: () => true), isFalse);
    expect(isAppLocked(isPinSetup: true, isPinVerified: false, hasWallet: () => false), isFalse);
  });

  group('router with the PIN check', () {
    late _MockPinAuthCubit pinAuthCubit;
    late MockHomeBloc homeBloc;
    var pinSetup = true;
    var pinVerified = true;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await clearPendingReferralCode();
      clearFreshPinGrant();
      pinSetup = true;
      pinVerified = true;
      pinAuthCubit = _MockPinAuthCubit();
      homeBloc = MockHomeBloc();
      when(() => pinAuthCubit.state).thenAnswer(
        (_) => PinAuthState(isPinSetup: pinSetup, isPinVerified: pinVerified),
      );
      when(() => homeBloc.state).thenReturn(const HomeState(hasWallet: true));
      GetIt.instance
        ..registerSingleton<PinAuthCubit>(pinAuthCubit)
        ..registerSingleton<HomeBloc>(homeBloc);
    });

    tearDown(() async {
      clearFreshPinGrant();
      await GetIt.instance.reset();
    });

    Widget page(String key, {List<Widget> actions = const []}) => Scaffold(
      body: Column(
        children: [
          Text(key, key: Key(key)),
          ...actions,
        ],
      ),
    );

    Widget openSeedButton() => Builder(
      builder: (context) => TextButton(
        key: const Key('openSeed'),
        onPressed: () => pushAfterFreshPin(context, routeName: SettingsRoutes.seed),
        child: const Text('seed'),
      ),
    );

    Future<GoRouter> pump(WidgetTester tester, {String initial = '/dashboard'}) async {
      late final GoRouter router;
      router = GoRouter(
        initialLocation: initial,
        redirect: (context, state) => appRouterRedirect(state, router),
        onException: appLinkOnException,
        routes: [
          GoRoute(name: AppRoutes.home, path: '/home', builder: (_, _) => page('home')),
          GoRoute(
            name: AppRoutes.dashboard,
            path: '/dashboard',
            builder: (_, _) => page('dashboard'),
          ),
          GoRoute(name: AppRoutes.kyc, path: '/kyc', builder: (_, _) => page('kyc')),
          GoRoute(name: AppRoutes.receive, path: '/receive', builder: (_, _) => page('receive')),
          GoRoute(
            name: AppRoutes.updateRequired,
            path: '/updateRequired',
            builder: (_, _) => page('updateRequired', actions: [openSeedButton()]),
          ),
          GoRoute(
            name: PinRoutes.gate,
            path: '/pinGate',
            builder: (_, state) {
              final params = state.extra! as VerifyPinParams;
              return page(
                'pinGate',
                actions: [
                  TextButton(
                    key: const Key('pinEntered'),
                    onPressed: params.onAuthenticated,
                    child: const Text('ok'),
                  ),
                ],
              );
            },
          ),
          GoRoute(name: PinRoutes.setup, path: '/setupPin', builder: (_, _) => page('setupPin')),
          GoRoute(
            name: OnboardingRoutes.restoreWallet,
            path: '/restoreWallet',
            builder: (_, _) => page('restoreWallet'),
          ),
          GoRoute(
            name: AppRoutes.bitboxAddressRecovery,
            path: '/bitboxAddressRecovery',
            builder: (_, _) => page('bitboxAddressRecovery'),
          ),
          GoRoute(
            name: PinRoutes.verify,
            path: '/verifyPin',
            builder: (_, _) => page('verifyPin'),
          ),
          GoRoute(
            name: SettingsRoutes.settings,
            path: '/settings',
            builder: (_, _) => page('settings', actions: [openSeedButton()]),
            routes: [
              GoRoute(
                name: SettingsRoutes.seed,
                path: 'seed',
                builder: (_, _) => page('seed'),
              ),
              GoRoute(
                name: SettingsRoutes.changePin,
                path: 'security/changePin',
                builder: (_, _) => page('changePin'),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      return router;
    }

    Finder shows(String key) => find.byKey(Key(key));

    Future<void> enterPinForSeed(WidgetTester tester) async {
      await tester.tap(shows('openSeed'));
      await tester.pumpAndSettle();
      expect(shows('pinGate'), findsOneWidget);
      await tester.tap(shows('pinEntered'));
      await tester.pumpAndSettle();
    }

    void apply(GoRouter router, BootNavAction action) => applyBootNavAction(
      action,
      router,
      onLoadWallet: () {},
      onClearResume: () {},
    );

    testWidgets('the recovery phrase opens after the PIN gate', (tester) async {
      final router = await pump(tester, initial: '/settings');

      await enterPinForSeed(tester);

      expect(shows('seed'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      expect(shows('settings'), findsOneWidget);
    });

    testWidgets('the recovery phrase asks for the PIN again after it was closed', (tester) async {
      final router = await pump(tester, initial: '/settings');
      await enterPinForSeed(tester);
      router.pop();
      await tester.pumpAndSettle();

      unawaited(router.pushNamed(SettingsRoutes.seed));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(shows('settings'), findsOneWidget);
      expect(shows('seed'), findsNothing);
    });

    testWidgets('a direct navigation to a protected route keeps the current screen', (
      tester,
    ) async {
      final router = await pump(tester, initial: '/settings');

      unawaited(router.pushNamed(SettingsRoutes.seed));
      await tester.pumpAndSettle();
      router.goNamed(SettingsRoutes.changePin);
      await tester.pumpAndSettle();
      router.goNamed(PinRoutes.setup);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(shows('settings'), findsOneWidget);
      expect(router.canPop(), isFalse);
    });

    testWidgets('a locked app shows the PIN prompt for any page and only once', (tester) async {
      final router = await pump(tester, initial: '/settings');
      pinVerified = false;

      unawaited(router.pushNamed(AppRoutes.dashboard));
      await tester.pumpAndSettle();
      expect(shows('verifyPin'), findsOneWidget);
      expect(shows('dashboard'), findsNothing);

      unawaited(router.pushNamed(SettingsRoutes.seed));
      await tester.pumpAndSettle();
      router.go('/settings');
      await tester.pumpAndSettle();

      expect(shows('verifyPin'), findsOneWidget);
      expect(shows('seed'), findsNothing);
      expect(shows('dashboard'), findsNothing);
    });

    testWidgets('a trailing slash does not get past the check', (tester) async {
      final router = await pump(tester, initial: '/settings');

      router.go('/settings/seed/');
      await tester.pumpAndSettle();
      router.go('/setupPin/');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(shows('settings'), findsOneWidget);
      expect(shows('seed'), findsNothing);
      expect(shows('setupPin'), findsNothing);
    });

    testWidgets('app start while locked opens the PIN prompt first', (tester) async {
      pinVerified = false;

      await pump(tester, initial: '/home');

      expect(shows('verifyPin'), findsOneWidget);
      expect(shows('home'), findsNothing);
    });

    testWidgets('app start of a device with a PIN but no wallet runs the onboarding', (
      tester,
    ) async {
      pinVerified = false;
      when(() => homeBloc.state).thenReturn(const HomeState());

      await pump(tester, initial: '/home');

      expect(shows('home'), findsOneWidget);
    });

    testWidgets('a set PIN is asked before an earlier boot gate, which follows after it', (
      tester,
    ) async {
      final router = await pump(tester, initial: '/dashboard');
      pinVerified = false;

      apply(router, const BootNavGoNamed(AppRoutes.home));
      await tester.pumpAndSettle();
      expect(shows('verifyPin'), findsOneWidget);
      expect(shows('home'), findsNothing);

      pinVerified = true;
      apply(router, const BootNavGoNamed(AppRoutes.home));
      await tester.pumpAndSettle();
      expect(shows('home'), findsOneWidget);
    });

    testWidgets('lock on return and unlock restore the screen the user was on', (tester) async {
      final router = await pump(tester, initial: '/dashboard');
      unawaited(router.pushNamed(SettingsRoutes.settings));
      await tester.pumpAndSettle();

      pinVerified = false;
      apply(router, const BootNavGoNamed(PinRoutes.verify));
      await tester.pumpAndSettle();
      expect(shows('verifyPin'), findsOneWidget);

      pinVerified = true;
      apply(router, const BootNavRestore('/settings'));
      await tester.pumpAndSettle();
      expect(shows('settings'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      expect(shows('dashboard'), findsOneWidget);
    });

    testWidgets('the onboarding without a PIN reaches the PIN setup', (tester) async {
      pinSetup = false;
      pinVerified = false;
      final router = await pump(tester, initial: '/home');

      apply(router, const BootNavGoNamed(PinRoutes.setup));
      await tester.pumpAndSettle();
      expect(shows('setupPin'), findsOneWidget);

      pinSetup = true;
      pinVerified = true;
      router.goNamed(AppRoutes.dashboard);
      await tester.pumpAndSettle();
      expect(shows('dashboard'), findsOneWidget);
    });

    testWidgets('the KYC flow survives a lock and returns after the PIN', (tester) async {
      final router = await pump(tester, initial: '/dashboard');
      unawaited(router.pushNamed(AppRoutes.kyc));
      await tester.pumpAndSettle();
      expect(shows('kyc'), findsOneWidget);

      pinVerified = false;
      apply(router, const BootNavGoNamed(PinRoutes.verify));
      await tester.pumpAndSettle();
      expect(shows('verifyPin'), findsOneWidget);

      pinVerified = true;
      apply(router, const BootNavRestore('/kyc'));
      await tester.pumpAndSettle();
      expect(shows('kyc'), findsOneWidget);
    });

    testWidgets('the required update still offers the recovery phrase and receive', (
      tester,
    ) async {
      final router = await pump(tester, initial: '/dashboard');
      apply(router, const BootNavGoNamed(AppRoutes.updateRequired));
      await tester.pumpAndSettle();
      expect(shows('updateRequired'), findsOneWidget);

      await enterPinForSeed(tester);
      expect(shows('seed'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();

      unawaited(router.pushNamed(AppRoutes.receive));
      await tester.pumpAndSettle();
      expect(shows('receive'), findsOneWidget);
    });

    testWidgets('an unlocked app with a wallet does not open the wallet restore', (tester) async {
      final router = await pump(tester, initial: '/settings');

      unawaited(router.pushNamed(OnboardingRoutes.restoreWallet));
      await tester.pumpAndSettle();
      router.go('/restoreWallet/');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(shows('settings'), findsOneWidget);
      expect(shows('restoreWallet'), findsNothing);
    });

    testWidgets('the wallet restore opens while there is no wallet', (tester) async {
      when(() => homeBloc.state).thenReturn(const HomeState());
      final router = await pump(tester, initial: '/home');

      unawaited(router.pushNamed(OnboardingRoutes.restoreWallet));
      await tester.pumpAndSettle();

      expect(shows('restoreWallet'), findsOneWidget);
    });

    testWidgets('the BitBox address recovery opens only while it is needed', (tester) async {
      final router = await pump(tester, initial: '/settings');

      router.goNamed(AppRoutes.bitboxAddressRecovery);
      await tester.pumpAndSettle();
      expect(shows('settings'), findsOneWidget);
      expect(shows('bitboxAddressRecovery'), findsNothing);

      when(
        () => homeBloc.state,
      ).thenReturn(const HomeState(hasWallet: true, bitboxAddressRecoveryNeeded: true));
      router.goNamed(AppRoutes.bitboxAddressRecovery);
      await tester.pumpAndSettle();
      expect(shows('bitboxAddressRecovery'), findsOneWidget);
    });

    testWidgets('an invite link keeps the PIN prompt in place', (tester) async {
      pinVerified = false;
      final router = await pump(tester, initial: '/verifyPin');

      router.go('realunit-wallet://invite/settings');
      await tester.pumpAndSettle();

      expect(shows('verifyPin'), findsOneWidget);
      expect(shows('settings'), findsNothing);
    });
  });
}
