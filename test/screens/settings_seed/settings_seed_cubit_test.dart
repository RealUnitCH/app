import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/screens/settings_seed/bloc/settings_seed_cubit.dart';

class _MockAppStore extends Mock implements AppStore {}

class _MockWalletService extends Mock implements WalletService {}

// Canonical BIP39 test mnemonic — recommended fixture for any wallet code
// path that needs a deterministic, well-known seed.
const _testSeed =
    'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';

void main() {
  setUpAll(() => registerFallbackValue(WalletUnlockHold.forTest()));

  late SoftwareWallet wallet;
  late _MockAppStore appStore;
  late _MockWalletService walletService;

  setUp(() {
    wallet = SoftwareWallet(1, 'Test', _testSeed);
    appStore = _MockAppStore();
    walletService = _MockWalletService();
    when(
      () => walletService.ensureCurrentWalletUnlocked(),
    ).thenAnswer((_) async => WalletUnlockHold.forTest());
    when(() => walletService.lockCurrentWallet(any())).thenAnswer((_) async {});
    when(() => appStore.wallet).thenReturn(wallet);
  });

  group('$SettingsSeedCubit', () {
    test('initial state surfaces the wallet seed; ensureCurrentWalletUnlocked is invoked', () async {
      final cubit = SettingsSeedCubit(appStore, walletService);
      // For a wallet that is already a SoftwareWallet the seed is in initial
      // state. `_loadSeed()` still runs and invokes ensureCurrentWalletUnlocked
      // — drain the microtask queue so the call is observable to mocktail.
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.seed, _testSeed);
      expect(cubit.state.showSeed, isFalse);
      verify(() => walletService.ensureCurrentWalletUnlocked()).called(1);
    });

    test('close() locks the wallet so the mnemonic does not outlive the screen', () async {
      final cubit = SettingsSeedCubit(appStore, walletService);
      await Future<void>.delayed(Duration.zero);

      await cubit.close();

      verify(() => walletService.lockCurrentWallet(any())).called(1);
    });

    test('close() releases nothing when the unlock failed', () async {
      when(
        () => walletService.ensureCurrentWalletUnlocked(),
      ).thenAnswer((_) async => throw StateError('unlock failed'));
      final errors = <Object>[];
      late SettingsSeedCubit cubit;
      await runZonedGuarded(() async {
        cubit = SettingsSeedCubit(appStore, walletService);
        await Future<void>.delayed(Duration.zero);
      }, (error, _) => errors.add(error));

      await cubit.close();

      expect(errors.single, isStateError);
      verifyNever(() => walletService.lockCurrentWallet(any()));
    });

    blocTest<SettingsSeedCubit, SettingsSeedState>(
      'toggleShowSeed flips showSeed and keeps seed unchanged',
      build: () => SettingsSeedCubit(appStore, walletService),
      act: (c) => c.toggleShowSeed(),
      verify: (c) {
        expect(c.state.seed, _testSeed);
        expect(c.state.showSeed, isTrue);
      },
    );

    blocTest<SettingsSeedCubit, SettingsSeedState>(
      'toggleShowSeed twice returns to showSeed=false',
      build: () => SettingsSeedCubit(appStore, walletService),
      act: (c) => c
        ..toggleShowSeed()
        ..toggleShowSeed(),
      verify: (c) {
        expect(c.state.seed, _testSeed);
        expect(c.state.showSeed, isFalse);
      },
    );
  });

  group('$SettingsSeedState', () {
    test('copyWith only overrides the provided fields', () {
      const seed = SettingsSeedState('seed-a');
      final updated = seed.copyWith(showSeed: true);
      final unchanged = seed.copyWith();

      expect(updated.seed, 'seed-a');
      expect(updated.showSeed, isTrue);
      expect(unchanged.seed, 'seed-a');
      expect(unchanged.showSeed, isFalse);
    });

    test('Equatable props cover seed + showSeed', () {
      const a = SettingsSeedState('s', showSeed: true);
      const b = SettingsSeedState('s', showSeed: true);
      const c = SettingsSeedState('s');

      expect(a, b);
      expect(a, isNot(c));
    });
  });
}
