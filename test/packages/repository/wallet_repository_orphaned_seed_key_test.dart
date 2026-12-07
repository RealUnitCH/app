import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/repository/wallet_repository.dart';
import 'package:realunit_wallet/packages/security/seed_key_hardware_port.dart';
import 'package:realunit_wallet/packages/security/seed_key_service.dart';
import 'package:realunit_wallet/packages/storage/database.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';

class _MockFlutterSecureStorage extends Mock implements FlutterSecureStorage {}

/// Device key stand-in: XOR with a secret that stays in this object.
class _FakeHardware implements SeedKeyHardwarePort {
  final List<String> calls = [];

  @override
  bool get isSupported => true;

  @override
  Future<Uint8List> deviceWrap(Uint8List plaintext) async =>
      Uint8List.fromList(plaintext.map((b) => b ^ 0x5a).toList());

  @override
  Future<Uint8List> deviceUnwrap(Uint8List wrapped) async =>
      Uint8List.fromList(wrapped.map((b) => b ^ 0x5a).toList());

  @override
  Future<void> storeBiometricCopy(Uint8List seedKey) async {}

  @override
  Future<Uint8List> readBiometricCopy({
    required String title,
    required String reason,
    required String cancelLabel,
  }) async => throw const SeedKeyHardwareException(SeedKeyHardwareFailure.keyUnavailable);

  @override
  Future<bool> hasBiometricCopy() async => false;

  @override
  Future<void> deleteBiometricCopy() async {}

  @override
  Future<void> deleteAll() async => calls.add('deleteAll');
}

Future<Uint8List> _fastDerive(String pin, Uint8List salt, int iterations) async =>
    Uint8List.fromList(
      List<int>.generate(
        32,
        (i) => (pin.codeUnitAt(i % pin.length) + salt[i % salt.length]) & 0xff,
      ),
    );

const _boundKey = 'wallet.mnemonic.key.bound.v1';
const _seed = 'test mnemonic words go here twelve total for a real bip39';
const _address = '0xabCDeF0123456789abCDeF0123456789aBCDeF01';

// The keychain entries of the seed key survive an iOS uninstall while the
// wallet database does not. Start-up must then drop the orphaned binding, or
// no new software wallet can be created or restored; the binding of a wallet
// that still exists must stay.
void main() {
  late Map<String, String> keychain;
  late _KeychainStorage storage;
  late _FakeHardware hardware;
  late AppDatabase db;

  SeedKeyService seedKeys() => SeedKeyService(
    storage.secureStorage,
    hardware,
    pinKeyIterations: 10,
    derivePinKey: _fastDerive,
  );

  setUp(() {
    keychain = {};
    storage = _KeychainStorage(keychain);
    hardware = _FakeHardware();
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() => db.close());

  test('stored binding, no wallet: a new seed can be stored and the old binding is gone', () async {
    // A previous installation left its binding behind.
    final previous = seedKeys();
    await previous.keyForNewSeed();
    await previous.setPin('123456', () async {});
    final orphanedBinding = keychain[_boundKey];
    expect(orphanedBinding, isNotNull);

    // Fresh start after the reinstall: empty database, nothing released.
    final repo = WalletRepository(db, seedKeys());
    await expectLater(
      repo.createWallet('Primary', WalletType.software, _seed, _address),
      throwsA(isA<SeedKeyLockedException>()),
      reason: 'without the clean-up the orphaned binding blocks every new seed',
    );

    expect(await repo.discardOrphanedSeedKeys(), isTrue);

    expect(keychain.containsKey(_boundKey), isFalse);
    expect(hardware.calls, contains('deleteAll'));
    final id = await repo.createWallet('Primary', WalletType.software, _seed, _address);
    expect((await repo.getUnlockedWalletById(id))!.seed, _seed);
  });

  test('stored binding with a wallet: the binding stays and the key stays locked', () async {
    final first = seedKeys();
    final firstRepo = WalletRepository(db, first);
    await firstRepo.createWallet('Primary', WalletType.software, _seed, _address);
    await first.setPin('123456', () async {});
    final binding = keychain[_boundKey];
    expect(binding, isNotNull);

    final restarted = seedKeys();
    final repo = WalletRepository(db, restarted);
    expect(await repo.discardOrphanedSeedKeys(), isFalse);

    expect(keychain[_boundKey], binding);
    expect(hardware.calls, isNot(contains('deleteAll')));
    await expectLater(
      repo.createWallet('Second', WalletType.software, _seed, _address),
      throwsA(isA<SeedKeyLockedException>()),
    );
    await restarted.unlockWithPin('123456');
    final id = await repo.createWallet('Second', WalletType.software, _seed, _address);
    expect((await repo.getUnlockedWalletById(id))!.seed, _seed);
  });

  test('a stored binding beside only a view wallet is orphaned', () async {
    final previous = seedKeys();
    await previous.keyForNewSeed();
    await previous.setPin('123456', () async {});
    final repo = WalletRepository(db, seedKeys());
    await repo.createViewWallet('BitBox', WalletType.bitbox, _address);

    await repo.discardOrphanedSeedKeys();

    expect(keychain.containsKey(_boundKey), isFalse);
  });

  test('without a binding nothing is deleted', () async {
    final repo = WalletRepository(db, seedKeys());

    expect(await repo.discardOrphanedSeedKeys(), isFalse);

    expect(hardware.calls, isEmpty);
  });

  test(
    'clearSeedKeysWithoutSeedWallet: no wallet and no binding still deletes the hardware keys',
    () async {
      // A clean-up cut off after the keychain copies: only the hardware keys are left.
      keychain['wallet.mnemonic.encryption.key'] = 'left-over';
      final repo = WalletRepository(db, seedKeys());

      expect(await repo.clearSeedKeysWithoutSeedWallet(), isTrue);

      expect(hardware.calls, ['deleteAll']);
      expect(keychain, isEmpty);
    },
  );

  test('clearSeedKeysWithoutSeedWallet: a wallet with a seed keeps every key', () async {
    final first = seedKeys();
    await WalletRepository(db, first).createWallet('Primary', WalletType.software, _seed, _address);
    await first.setPin('123456', () async {});
    final before = Map<String, String>.of(keychain);

    expect(await WalletRepository(db, seedKeys()).clearSeedKeysWithoutSeedWallet(), isFalse);

    expect(keychain, before);
    expect(hardware.calls, isNot(contains('deleteAll')));
  });
}

/// SecureStorage over an in-memory keychain map.
class _KeychainStorage {
  _KeychainStorage(this.keychain) {
    final storage = _MockFlutterSecureStorage();
    when(() => storage.read(key: any(named: 'key'))).thenAnswer(
      (inv) async => keychain[inv.namedArguments[#key] as String],
    );
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer((inv) async {
      final key = inv.namedArguments[#key] as String;
      final value = inv.namedArguments[#value] as String?;
      if (value == null) {
        keychain.remove(key);
      } else {
        keychain[key] = value;
      }
    });
    when(() => storage.delete(key: any(named: 'key'))).thenAnswer(
      (inv) async => keychain.remove(inv.namedArguments[#key] as String),
    );
    secureStorage = SecureStorage.withStorage(storage);
  }

  final Map<String, String> keychain;
  late final SecureStorage secureStorage;
}
