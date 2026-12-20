import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/screens/pin/bloc/auth/pin_auth_cubit.dart';
import 'package:realunit_wallet/setup/routing/referral_pending_code.dart';
import 'package:realunit_wallet/setup/startup/wallet_wipe.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockFlutterSecureStorage extends Mock implements FlutterSecureStorage {}

class _MockWalletService extends Mock implements WalletService {}

const _pinCredentialKey = 'pin.credential';
const _mnemonicKey = 'wallet.mnemonic.encryption.key';
const _wipePendingKey = 'wallet.wipePending';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> stored;
  late List<String> events;
  late bool walletPresent;
  late int storedWallets;
  late _MockWalletService walletService;
  late SecureStorage secureStorage;
  late SettingsRepository settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'currentWalletId': 1,
      'termsAccepted': true,
      pendingReferralCodeKey: 'INVITE1',
    });
    debugSetPendingReferralCodeSync('INVITE1');
    settings = SettingsRepository(await SharedPreferences.getInstance());

    stored = {_pinCredentialKey: 'aa:bb', _mnemonicKey: 'key'};
    events = <String>[];
    final storage = _MockFlutterSecureStorage();
    when(() => storage.read(key: any(named: 'key'))).thenAnswer(
      (invocation) async => stored[invocation.namedArguments[#key] as String],
    );
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer((invocation) async {
      final key = invocation.namedArguments[#key] as String;
      events.add('write:$key');
      stored[key] = invocation.namedArguments[#value] as String;
    });
    when(() => storage.delete(key: any(named: 'key'))).thenAnswer((invocation) async {
      final key = invocation.namedArguments[#key] as String;
      events.add('delete:$key');
      stored.remove(key);
    });
    secureStorage = SecureStorage.withStorage(storage);

    walletPresent = true;
    storedWallets = 1;
    walletService = _MockWalletService();
    when(() => walletService.hasWallet()).thenAnswer((_) => walletPresent);
    // Models WalletService.deleteCurrentWallet: only with the hidden entries
    // does a second stored wallet stay and become current; without them the
    // current id goes with the first delete, whatever rows are left.
    when(
      () => walletService.deleteCurrentWallet(
        hardwareWalletEntries: any(named: 'hardwareWalletEntries'),
      ),
    ).thenAnswer((invocation) async {
      final entries = invocation.namedArguments[#hardwareWalletEntries] as bool;
      events.add('deleteWallet');
      storedWallets--;
      if (entries && storedWallets > 0) return storedWallets;
      stored.remove(_mnemonicKey);
      walletPresent = false;
      return null;
    });
    when(() => walletService.discardOrphanedSeedKeys()).thenAnswer((_) async {
      events.add('discardOrphanedSeedKeys');
      return false;
    });
    when(() => walletService.clearSeedKeysWithoutSeedWallet()).thenAnswer((_) async {
      events.add('clearSeedKeys');
      return true;
    });
    when(() => walletService.currentWalletExists()).thenAnswer((_) async => walletPresent);
    when(() => walletService.hasOrphanedSeedKeys()).thenAnswer((_) async => false);
  });

  WalletWipeService service() => WalletWipeService(secureStorage, walletService, settings);

  group('wipe', () {
    test('deletes the wallet and the PIN, and clears the marker last', () async {
      await service().wipe();

      expect(walletPresent, isFalse);
      expect(await secureStorage.hasPinHash(), isFalse);
      expect(await secureStorage.isWalletWipePending(), isFalse);
      expect(events.first, 'write:$_wipePendingKey');
      expect(events.last, 'delete:$_wipePendingKey');
    });

    test('deletes the wallet before the PIN', () async {
      await service().wipe();

      expect(
        events.indexOf('deleteWallet'),
        lessThan(events.indexOf('delete:$_pinCredentialKey')),
      );
    });

    test('without the hidden entries deletes once, as before the feature', () async {
      // A device with a row an older app version left behind.
      storedWallets = 2;

      await service().wipe();

      expect(walletPresent, isFalse);
      expect(events.where((e) => e == 'deleteWallet'), hasLength(1));
      verify(() => walletService.deleteCurrentWallet(hardwareWalletEntries: false)).called(1);
      verifyNever(() => walletService.deleteCurrentWallet(hardwareWalletEntries: true));
      expect(await secureStorage.hasPinHash(), isFalse);
    });

    test('with the hidden entries deletes a BitBox kept beside the software wallet before the PIN',
        () async {
      storedWallets = 2;

      await service().wipe(hardwareWalletEntries: true);

      expect(walletPresent, isFalse);
      expect(events.where((e) => e == 'deleteWallet'), hasLength(2));
      expect(
        events.lastIndexOf('deleteWallet'),
        lessThan(events.indexOf('delete:$_pinCredentialKey')),
      );
      expect(await secureStorage.hasPinHash(), isFalse);
    });

    test('resets the accepted terms and the pending invite code', () async {
      await service().wipe();

      expect(settings.termsAccepted, isFalse);
      expect(await peekPendingReferralCode(), isNull);
    });

    test('clears all seed-key material under the marker, before the PIN goes', () async {
      await service().wipe();

      expect(
        events.indexOf('write:$_wipePendingKey'),
        lessThan(events.indexOf('clearSeedKeys')),
      );
      expect(events.indexOf('deleteWallet'), lessThan(events.indexOf('clearSeedKeys')));
      expect(
        events.indexOf('clearSeedKeys'),
        lessThan(events.indexOf('delete:$_pinCredentialKey')),
      );
      // Not only a stored binding: everything goes when no wallet holds a seed.
      verifyNever(() => walletService.discardOrphanedSeedKeys());
    });

    test('without a wallet id it still clears the seed-key material', () async {
      walletPresent = false;

      await service().wipe();

      verifyNever(
        () => walletService.deleteCurrentWallet(
          hardwareWalletEntries: any(named: 'hardwareWalletEntries'),
        ),
      );
      verify(() => walletService.clearSeedKeysWithoutSeedWallet()).called(1);
      expect(await secureStorage.isWalletWipePending(), isFalse);
    });

    test('a failed seed-key clean-up keeps the PIN and the marker', () async {
      when(
        () => walletService.clearSeedKeysWithoutSeedWallet(),
      ).thenThrow(StateError('keystore busy'));

      await expectLater(service().wipe(), throwsA(isA<StateError>()));

      expect(await secureStorage.hasPinHash(), isTrue);
      expect(await secureStorage.isWalletWipePending(), isTrue);
    });

    test('a failed wallet delete keeps the PIN and the marker', () async {
      when(
        () => walletService.deleteCurrentWallet(
          hardwareWalletEntries: any(named: 'hardwareWalletEntries'),
        ),
      ).thenThrow(StateError('database busy'));

      await expectLater(service().wipe(), throwsA(isA<StateError>()));

      expect(walletPresent, isTrue);
      expect(await secureStorage.hasPinHash(), isTrue);
      expect(await secureStorage.isWalletWipePending(), isTrue);
    });
  });

  group('finishPending', () {
    test('finishes a wipe that stopped after the PIN was gone', () async {
      // The state an interrupted wipe used to leave: the wallet is still on
      // the device, its PIN is not.
      stored
        ..remove(_pinCredentialKey)
        ..[_wipePendingKey] = 'true';

      await service().finishPending();

      expect(walletPresent, isFalse);
      expect(stored.containsKey(_mnemonicKey), isFalse);
      expect(await secureStorage.isWalletWipePending(), isFalse);
    });

    test('finishes a wipe that stopped before the wallet was gone', () async {
      stored[_wipePendingKey] = 'true';

      await service().finishPending();

      expect(walletPresent, isFalse);
      expect(await secureStorage.hasPinHash(), isFalse);
      expect(await secureStorage.isWalletWipePending(), isFalse);
    });

    test('the next start offers no PIN setup for the old wallet', () async {
      stored
        ..remove(_pinCredentialKey)
        ..[_wipePendingKey] = 'true';

      await service().finishPending();
      final pinAuth = PinAuthCubit(secureStorage);
      addTearDown(pinAuth.close);
      await pinAuth.initialize();

      expect(pinAuth.state.isPinSetup, isFalse);
      expect(walletService.hasWallet(), isFalse);
    });

    test('without a started wipe it leaves the wallet and the PIN alone', () async {
      await service().finishPending();

      expect(walletPresent, isTrue);
      expect(await secureStorage.hasPinHash(), isTrue);
      verifyNever(
        () => walletService.deleteCurrentWallet(
          hardwareWalletEntries: any(named: 'hardwareWalletEntries'),
        ),
      );
      verifyNever(() => walletService.discardOrphanedSeedKeys());
      verifyNever(() => walletService.clearSeedKeysWithoutSeedWallet());
      expect(events, isEmpty);
    });

    test(
      'an orphaned binding without an existing current wallet wipes before deleting keys',
      () async {
        // Restored backup: the wallet id and the PIN arrived, the wallet row did not.
        when(() => walletService.hasOrphanedSeedKeys()).thenAnswer((_) async => true);
        when(() => walletService.currentWalletExists()).thenAnswer((_) async => false);

        await service().finishPending();

        expect(await secureStorage.hasPinHash(), isFalse);
        expect(settings.termsAccepted, isFalse);
        expect(walletPresent, isFalse, reason: 'the left-over wallet id is removed');
        expect(await secureStorage.isWalletWipePending(), isFalse);
        // The marker is set before any key material is deleted.
        expect(events.first, 'write:$_wipePendingKey');
        expect(events, contains('clearSeedKeys'));
      },
    );

    test('an orphaned binding beside an existing current wallet (BitBox) wipes nothing', () async {
      when(() => walletService.hasOrphanedSeedKeys()).thenAnswer((_) async => true);
      when(() => walletService.currentWalletExists()).thenAnswer((_) async => true);

      await service().finishPending();

      expect(await secureStorage.hasPinHash(), isTrue);
      verify(() => walletService.discardOrphanedSeedKeys()).called(1);
      verifyNever(() => walletService.clearSeedKeysWithoutSeedWallet());
      verifyNever(
        () => walletService.deleteCurrentWallet(
          hardwareWalletEntries: any(named: 'hardwareWalletEntries'),
        ),
      );
      expect(await secureStorage.isWalletWipePending(), isFalse);
    });
  });
}
