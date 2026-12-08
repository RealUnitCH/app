import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/screens/settings/bloc/settings_bloc.dart';
import 'package:realunit_wallet/screens/update_required/bloc/client_policy_cubit.dart';
import 'package:realunit_wallet/setup/account_sync.dart';
import 'package:realunit_wallet/setup/lifecycle_initializer.dart';

import '../helper/helper.dart';

class _MockAppStore extends Mock implements AppStore {}

class _MockBalanceService extends Mock implements BalanceService {}

class _MockClientPolicyCubit extends Mock implements ClientPolicyCubit {}

class _MockPinAuthCubit extends Mock implements PinAuthCubit {}

class _MockWalletService extends Mock implements WalletService {}

class _MockAccountSync extends Mock implements AccountSync {}

void main() {
  setUpAll(() => registerFallbackValue(WalletUnlockHold.forTest()));

  setUpAll(() {
    registerFallbackValue(const RefreshWalletFeaturesEvent());
  });

  late _MockAppStore appStore;
  late _MockBalanceService balanceService;
  late _MockClientPolicyCubit clientPolicyCubit;
  late _MockPinAuthCubit pinAuthCubit;
  late _MockWalletService walletService;
  late MockSettingsBloc settingsBloc;
  late _MockAccountSync accountSync;

  setUp(() {
    appStore = _MockAppStore();
    balanceService = _MockBalanceService();
    clientPolicyCubit = _MockClientPolicyCubit();
    pinAuthCubit = _MockPinAuthCubit();
    walletService = _MockWalletService();
    settingsBloc = MockSettingsBloc();
    accountSync = _MockAccountSync();

    final getIt = GetIt.instance;
    getIt.registerSingleton<AppStore>(appStore);
    getIt.registerSingleton<BalanceService>(balanceService);
    getIt.registerSingleton<ClientPolicyCubit>(clientPolicyCubit);
    getIt.registerSingleton<PinAuthCubit>(pinAuthCubit);
    getIt.registerSingleton<WalletService>(walletService);
    getIt.registerSingleton<SettingsBloc>(settingsBloc);
    getIt.registerSingleton<AccountSync>(accountSync);

    when(() => walletService.forceLockCurrentWallet()).thenReturn(null);
    when(() => clientPolicyCubit.refresh()).thenAnswer((_) => Future.value());
    when(() => settingsBloc.add(any())).thenReturn(null);
    when(() => appStore.isWalletLoaded).thenReturn(false);
  });

  tearDown(() => GetIt.instance.reset());

  Future<void> pumpLifecycle(WidgetTester tester) => tester.pumpWidget(
    const LifecycleInitializer(
      child: SizedBox.shrink(),
    ),
  );

  testWidgets(
    'AppLifecycleState.hidden drops the mnemonic via WalletService.forceLockCurrentWallet',
    (tester) async {
      await pumpLifecycle(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();

      verify(() => walletService.forceLockCurrentWallet()).called(1);
      verifyNever(() => walletService.lockCurrentWallet(any()));
      verifyNever(() => settingsBloc.add(any()));
    },
  );

  testWidgets(
    'the background lock drops the mnemonic before the PIN gate is armed',
    (tester) async {
      await pumpLifecycle(tester);

      // The binding's state carries across tests; step through inactive so
      // the move to hidden is a real transition.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();

      verifyInOrder([
        () => walletService.forceLockCurrentWallet(),
        () => pinAuthCubit.onAppHidden(any()),
      ]);
    },
  );

  testWidgets(
    'the PIN gate is armed even when the mnemonic drop throws',
    (tester) async {
      when(() => walletService.forceLockCurrentWallet()).thenThrow(StateError('lock failed'));
      await pumpLifecycle(tester);

      try {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      } on StateError {
        // The lock failure itself still surfaces; only the gate matters here.
      }
      await tester.pump();
      tester.takeException();

      verify(() => pinAuthCubit.onAppHidden(any())).called(1);
    },
  );

  testWidgets(
    'AppLifecycleState.paused arms the lock (covers a skipped/coalesced hidden)',
    (tester) async {
      await pumpLifecycle(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      // paused must now drop the mnemonic and arm the PIN gate too, so a
      // platform that never emits `hidden` still locks.
      verify(() => walletService.forceLockCurrentWallet()).called(1);
      verify(() => pinAuthCubit.onAppHidden(any())).called(1);
      // and it still cancels the balance sync it always did.
      verify(() => balanceService.cancelSync()).called(1);
    },
  );

  testWidgets(
    'hidden + paused in one background episode lock exactly once (idempotent)',
    (tester) async {
      await pumpLifecycle(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      verify(() => walletService.forceLockCurrentWallet()).called(1);
      verify(() => pinAuthCubit.onAppHidden(any())).called(1);
    },
  );

  testWidgets(
    'paused + hidden in the reverse order also lock exactly once',
    (tester) async {
      await pumpLifecycle(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();

      verify(() => walletService.forceLockCurrentWallet()).called(1);
      verify(() => pinAuthCubit.onAppHidden(any())).called(1);
    },
  );

  testWidgets(
    'AppLifecycleState.inactive does NOT lock (biometric/permission prompts raise it)',
    (tester) async {
      await pumpLifecycle(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();

      verifyNever(() => walletService.forceLockCurrentWallet());
      verifyNever(() => pinAuthCubit.onAppHidden(any()));
    },
  );

  testWidgets(
    'AppLifecycleState.resumed does NOT lock and re-arms for the next background',
    (tester) async {
      when(() => appStore.isWalletLoaded).thenReturn(true);
      when(() => appStore.primaryAddress).thenReturn('0xabc');
      when(() => balanceService.updateBalance(any())).thenAnswer((_) async {});
      when(() => pinAuthCubit.onAppResumed()).thenAnswer((_) {});

      await pumpLifecycle(tester);

      // The lifecycle machine only permits single-step moves along
      // detached ↔ paused ↔ hidden ↔ inactive ↔ resumed, and the binding's
      // state carries across tests in this file. Step along the chain from the
      // current state so every transition is valid.
      const chain = <AppLifecycleState>[
        AppLifecycleState.detached,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ];
      void driveTo(AppLifecycleState target) {
        if (tester.binding.lifecycleState == null) {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        }
        var index = chain.indexOf(tester.binding.lifecycleState!);
        final targetIndex = chain.indexOf(target);
        while (index != targetIndex) {
          index += index < targetIndex ? 1 : -1;
          tester.binding.handleAppLifecycleStateChanged(chain[index]);
        }
      }

      // Known foreground baseline.
      driveTo(AppLifecycleState.resumed);
      await tester.pump();

      // First background episode locks once.
      driveTo(AppLifecycleState.hidden);
      await tester.pump();
      verify(() => walletService.forceLockCurrentWallet()).called(1);

      // Resume clears the arm guard and must not itself lock.
      driveTo(AppLifecycleState.resumed);
      await tester.pump();
      verify(() => settingsBloc.add(const RefreshWalletFeaturesEvent())).called(greaterThan(0));

      // Second background episode locks again — only possible because resume
      // reset the guard; without the reset the handler would be a no-op.
      driveTo(AppLifecycleState.hidden);
      await tester.pump();
      verify(() => walletService.forceLockCurrentWallet()).called(1);
    },
  );

  testWidgets(
    'AppLifecycleState.resumed refreshes client policy',
    (tester) async {
      when(() => appStore.primaryAddress).thenReturn('0xabc');
      when(() => balanceService.updateBalance(any())).thenAnswer((_) async {});
      when(() => pinAuthCubit.onAppResumed()).thenAnswer((_) {});

      await pumpLifecycle(tester);

      const chain = <AppLifecycleState>[
        AppLifecycleState.detached,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ];
      void driveTo(AppLifecycleState target) {
        if (tester.binding.lifecycleState == null) {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        }
        var index = chain.indexOf(tester.binding.lifecycleState!);
        final targetIndex = chain.indexOf(target);
        while (index != targetIndex) {
          index += index < targetIndex ? 1 : -1;
          tester.binding.handleAppLifecycleStateChanged(chain[index]);
        }
      }

      driveTo(AppLifecycleState.inactive);
      await tester.pump();
      clearInteractions(clientPolicyCubit);

      driveTo(AppLifecycleState.resumed);
      await tester.pump();

      verify(() => clientPolicyCubit.refresh()).called(1);
    },
  );

  testWidgets(
    'resume without a loaded wallet still refreshes wallet features',
    (tester) async {
      when(() => appStore.isWalletLoaded).thenReturn(false);
      when(() => pinAuthCubit.onAppResumed()).thenAnswer((_) {});

      await pumpLifecycle(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      verify(() => settingsBloc.add(const RefreshWalletFeaturesEvent())).called(greaterThan(0));
      verifyNever(() => balanceService.updateBalance(any()));
    },
  );

  testWidgets(
    'resume asks the account sync to fetch an unknown pay access again',
    (tester) async {
      when(() => pinAuthCubit.onAppResumed()).thenAnswer((_) {});

      await pumpLifecycle(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      verify(() => accountSync.onResumed()).called(greaterThan(0));
    },
  );
}
