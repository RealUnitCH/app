import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/generated/i18n.dart';
import 'package:realunit_wallet/main.dart';
import 'package:realunit_wallet/packages/utils/marketing_version.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/screens/update_required/bloc/client_policy_cubit.dart';
import 'package:realunit_wallet/setup/account_sync.dart';
import 'package:realunit_wallet/setup/routing/router_config.dart';
import 'package:realunit_wallet/setup/routing/routes/app_routes.dart';

class _MockHomeBloc extends MockBloc<HomeEvent, HomeState> implements HomeBloc {}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState> implements SettingsBloc {}

class _MockPinAuthCubit extends MockCubit<PinAuthState> implements PinAuthCubit {}

class _MockClientPolicyCubit extends MockCubit<ClientPolicyState> implements ClientPolicyCubit {}

class _MockAccountSync extends Mock implements AccountSync {}

/// Pumps the real [WalletApp] with mock blocs in GetIt and a stub router, and
/// checks the listeners of its build: the wallet transitions reach
/// [AccountSync], and HomeBloc, PinAuthCubit and ClientPolicyCubit drive boot
/// navigation, the wallet load and the history-sync snackbar. While the wallet
/// is loading, boot navigation waits on the stub start route.
void main() {
  final getIt = GetIt.instance;
  late _MockHomeBloc homeBloc;
  late _MockPinAuthCubit pinAuth;
  late _MockClientPolicyCubit clientPolicy;
  late _MockAccountSync accountSync;
  late StreamController<HomeState> homeStates;
  late StreamController<PinAuthState> pinStates;
  late StreamController<ClientPolicyState> policyStates;
  late GoRouter router;

  final walletA = SoftwareViewWallet(1, 'A', '0x0000000000000000000000000000000000000001');
  final walletB = SoftwareViewWallet(2, 'B', '0x0000000000000000000000000000000000000002');
  const loading = HomeState(hasWallet: true, isLoadingWallet: true);

  setUpAll(() {
    registerFallbackValue(walletA);
    registerFallbackValue(const LoadCurrentWalletEvent());
  });

  setUp(() {
    homeBloc = _MockHomeBloc();
    homeStates = StreamController<HomeState>.broadcast();
    whenListen(homeBloc, homeStates.stream, initialState: loading);

    final settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: const SettingsState(),
    );

    pinAuth = _MockPinAuthCubit();
    pinStates = StreamController<PinAuthState>.broadcast();
    whenListen(pinAuth, pinStates.stream, initialState: const PinAuthState());
    when(() => pinAuth.peekResumeLocation()).thenReturn(null);

    clientPolicy = _MockClientPolicyCubit();
    policyStates = StreamController<ClientPolicyState>.broadcast();
    whenListen(clientPolicy, policyStates.stream, initialState: const ClientPolicyInitial());
    when(() => clientPolicy.severity).thenReturn(ClientPolicySeverity.none);

    accountSync = _MockAccountSync();

    getIt
      ..registerSingleton<HomeBloc>(homeBloc)
      ..registerSingleton<SettingsBloc>(settingsBloc)
      ..registerSingleton<PinAuthCubit>(pinAuth)
      ..registerSingleton<ClientPolicyCubit>(clientPolicy)
      ..registerSingleton<AccountSync>(accountSync);
  });

  tearDown(() async {
    await homeStates.close();
    await pinStates.close();
    await policyStates.close();
    await getIt.reset();
  });

  Widget stubPage(String name) => Scaffold(body: Text('stub:$name'));

  Future<void> pumpApp(WidgetTester tester) async {
    router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => stubPage('start')),
        GoRoute(path: '/home', name: AppRoutes.home, builder: (_, _) => stubPage('home')),
        GoRoute(
          path: '/updateRequired',
          name: AppRoutes.updateRequired,
          builder: (_, _) => stubPage('updateRequired'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(WalletApp(router: router));
    await tester.pump();
  }

  String location() => router.routerDelegate.currentConfiguration.uri.path;

  Future<void> emitHome(WidgetTester tester, HomeState state) async {
    homeStates.add(state);
    await tester.pump();
    await tester.pump();
  }

  group('walletAppRouter', () {
    test('without a test router it is the app router', () {
      expect(identical(walletAppRouter(null), routerConfig), isTrue);
    });

    test('a test router replaces the app router', () {
      final testRouter = GoRouter(
        routes: [GoRoute(path: '/', builder: (_, _) => stubPage('x'))],
      );
      addTearDown(testRouter.dispose);
      expect(identical(walletAppRouter(testRouter), testRouter), isTrue);
    });
  });

  testWidgets('WalletApp hands the router to MaterialApp.router', (tester) async {
    await pumpApp(tester);
    expect(
      identical(tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig, router),
      isTrue,
    );
  });

  testWidgets('opening, switching and closing the wallet reach AccountSync', (tester) async {
    await pumpApp(tester);
    verifyZeroInteractions(accountSync);

    await emitHome(tester, HomeState(hasWallet: true, isLoadingWallet: true, openWallet: walletA));
    verify(() => accountSync.onOpened(walletA)).called(1);

    await emitHome(tester, HomeState(hasWallet: true, isLoadingWallet: true, openWallet: walletB));
    verify(() => accountSync.onSwitched(walletB)).called(1);

    await emitHome(tester, loading);
    verify(() => accountSync.onClosed()).called(1);

    verifyNoMoreInteractions(accountSync);
    expect(location(), '/');
  });

  testWidgets('HomeBloc leaving the loading state runs boot navigation', (tester) async {
    await pumpApp(tester);
    expect(location(), '/');

    // Terms not accepted: boot navigation sends the user to the home route.
    await emitHome(tester, const HomeState(hasWallet: true));
    await tester.pumpAndSettle();

    expect(location(), '/home');
    expect(find.text('stub:home'), findsOneWidget);
  });

  testWidgets('a failed history sync shows the snackbar once', (tester) async {
    await pumpApp(tester);
    expect(find.text(S.current.historySyncFailed), findsNothing);

    await emitHome(
      tester,
      const HomeState(hasWallet: true, isLoadingWallet: true, historySyncFailed: true),
    );
    await tester.pump(const Duration(milliseconds: 750));

    expect(find.text(S.current.historySyncFailed), findsOneWidget);
  });

  testWidgets('a verified PIN with a closed wallet loads the current wallet', (tester) async {
    await pumpApp(tester);
    const ready = HomeState(
      hasWallet: true,
      softwareTermsAccepted: true,
      onboardingCompleted: true,
    );
    // Change the wallet state without an emission, so only the PIN listener runs.
    when(() => homeBloc.state).thenReturn(ready);
    verifyNever(() => homeBloc.add(any(that: isA<LoadCurrentWalletEvent>())));

    pinStates.add(const PinAuthState(isPinSetup: true, isPinVerified: true));
    await tester.pump();
    await tester.pump();

    // _loadWalletIfNeeded runs from the listener and again from _navigate,
    // whose gates all pass except the wallet load.
    verify(() => homeBloc.add(any(that: isA<LoadCurrentWalletEvent>()))).called(2);
  });

  testWidgets('a client policy change runs boot navigation', (tester) async {
    await pumpApp(tester);
    when(() => homeBloc.state).thenReturn(const HomeState(softwareTermsAccepted: true));
    when(() => clientPolicy.severity).thenReturn(ClientPolicySeverity.hard);
    expect(location(), '/');

    policyStates.add(const ClientPolicyFailOpen());
    await tester.pumpAndSettle();

    // No wallet and a hard policy: the update-required route.
    expect(location(), '/updateRequired');
    expect(find.text('stub:updateRequired'), findsOneWidget);
  });
}
