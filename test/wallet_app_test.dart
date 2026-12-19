import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/main.dart';
import 'package:realunit_wallet/packages/utils/marketing_version.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/home/bloc/home_bloc.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/screens/update_required/bloc/client_policy_cubit.dart';
import 'package:realunit_wallet/setup/account_sync.dart';

class _MockHomeBloc extends MockBloc<HomeEvent, HomeState> implements HomeBloc {}

class _MockSettingsBloc extends MockBloc<SettingsEvent, SettingsState> implements SettingsBloc {}

class _MockPinAuthCubit extends MockCubit<PinAuthState> implements PinAuthCubit {}

class _MockClientPolicyCubit extends MockCubit<ClientPolicyState> implements ClientPolicyCubit {}

class _MockAccountSync extends Mock implements AccountSync {}

/// Pumps the real [WalletApp] with mock blocs in GetIt and a stub router, and
/// checks that the wallet transitions of HomeBloc reach [AccountSync] through
/// the app's own wiring. The wallet stays loading, so boot navigation waits
/// and never leaves the stub route.
void main() {
  final getIt = GetIt.instance;
  late _MockHomeBloc homeBloc;
  late _MockAccountSync accountSync;
  late StreamController<HomeState> homeStates;

  final walletA = SoftwareViewWallet(1, 'A', '0x0000000000000000000000000000000000000001');
  final walletB = SoftwareViewWallet(2, 'B', '0x0000000000000000000000000000000000000002');

  setUpAll(() => registerFallbackValue(walletA));

  setUp(() {
    homeBloc = _MockHomeBloc();
    homeStates = StreamController<HomeState>.broadcast();
    whenListen(
      homeBloc,
      homeStates.stream,
      initialState: const HomeState(hasWallet: true, isLoadingWallet: true),
    );

    final settingsBloc = _MockSettingsBloc();
    whenListen(
      settingsBloc,
      const Stream<SettingsState>.empty(),
      initialState: const SettingsState(),
    );

    final pinAuth = _MockPinAuthCubit();
    whenListen(pinAuth, const Stream<PinAuthState>.empty(), initialState: const PinAuthState());
    when(() => pinAuth.peekResumeLocation()).thenReturn(null);

    final clientPolicy = _MockClientPolicyCubit();
    whenListen(
      clientPolicy,
      const Stream<ClientPolicyState>.empty(),
      initialState: const ClientPolicyInitial(),
    );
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
    await getIt.reset();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const SizedBox.shrink())],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(WalletApp(router: router));
    await tester.pump();
  }

  Future<void> emit(WidgetTester tester, AWallet? wallet) async {
    homeStates.add(HomeState(hasWallet: true, isLoadingWallet: true, openWallet: wallet));
    await tester.pump();
  }

  testWidgets('opening, switching and closing the wallet reach AccountSync', (tester) async {
    await pumpApp(tester);
    verifyZeroInteractions(accountSync);

    await emit(tester, walletA);
    verify(() => accountSync.onOpened(walletA)).called(1);

    await emit(tester, walletB);
    verify(() => accountSync.onSwitched(walletB)).called(1);

    await emit(tester, null);
    verify(() => accountSync.onClosed()).called(1);

    verifyNoMoreInteractions(accountSync);
  });
}
