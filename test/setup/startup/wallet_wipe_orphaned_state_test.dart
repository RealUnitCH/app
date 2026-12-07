import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/hardware_wallet/bitbox.dart';
import 'package:realunit_wallet/packages/repository/settings_repository.dart';
import 'package:realunit_wallet/packages/repository/wallet_repository.dart';
import 'package:realunit_wallet/packages/security/seed_key_hardware_port.dart';
import 'package:realunit_wallet/packages/security/seed_key_service.dart';
import 'package:realunit_wallet/packages/service/app_store.dart';
import 'package:realunit_wallet/packages/service/balance_service.dart';
import 'package:realunit_wallet/packages/service/wallet_service.dart';
import 'package:realunit_wallet/packages/storage/database.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:realunit_wallet/packages/storage/wallet_storage.dart';
import 'package:realunit_wallet/packages/wallet/wallet.dart';
import 'package:realunit_wallet/setup/startup/wallet_wipe.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockFlutterSecureStorage extends Mock implements FlutterSecureStorage {}

class _MockBitboxService extends Mock implements BitboxService {}

class _MockAppStore extends Mock implements AppStore {
  // The start-up wipe runs before any wallet is loaded.
  @override
  bool get isWalletLoaded => false;
}

class _MockBalanceService extends Mock implements BalanceService {}

/// Device key stand-in: XOR with a secret that stays in this object.
class _FakeHardware implements SeedKeyHardwarePort {
  /// The next deleteAll calls that fail, as a native delete that throws after
  /// the keychain copies are already gone.
  int failingDeleteAlls = 0;

  /// Native deleteAll calls that completed.
  int completedDeleteAlls = 0;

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
  Future<void> deleteAll() async {
    if (failingDeleteAlls > 0) {
      failingDeleteAlls--;
      throw const SeedKeyHardwareException(SeedKeyHardwareFailure.unavailable, 'killed');
    }
    completedDeleteAlls++;
  }
}

Future<Uint8List> _fastDerive(String pin, Uint8List salt, int iterations) async =>
    Uint8List.fromList(
      List<int>.generate(
        32,
        (i) => (pin.codeUnitAt(i % pin.length) + salt[i % salt.length]) & 0xff,
      ),
    );

const _boundKey = 'wallet.mnemonic.key.bound.v1';
const _pinCredentialKey = 'pin.credential';
const _biometricEnabledKey = 'biometric.enabled';
const _seed = 'test mnemonic words go here twelve total for a real bip39';
const _address = '0xabCDeF0123456789abCDeF0123456789aBCDeF01';

// The keychain (seed-key binding, PIN credential) outlives an iOS uninstall,
// and a device backup restored on another phone brings the keychain and the
// stored wallet id but not the wallet database. Start-up must turn such
// left-over state into a clean onboarding, and must not touch a wallet whose
// row still exists.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> keychain;
  late SecureStorage secureStorage;
  late SettingsRepository settings;
  late _FakeHardware hardware;
  late AppDatabase db;

  SeedKeyService seedKeys() => SeedKeyService(
    secureStorage,
    hardware,
    pinKeyIterations: 10,
    derivePinKey: _fastDerive,
  );

  WalletWipeService wipeService(SeedKeyService keys) => WalletWipeService(
    secureStorage,
    WalletService(
      _MockBitboxService(),
      WalletRepository(db, keys),
      settings,
      _MockAppStore(),
      _MockBalanceService(),
    ),
    settings,
  );

  /// The state a previous installation leaves in the keychain: a binding of
  /// its seed key, a PIN credential and the biometric flag.
  Future<void> leaveKeychainOfPreviousInstall() async {
    final previous = seedKeys();
    await previous.keyForNewSeed();
    await previous.setPin('123456', () async {});
    keychain[_pinCredentialKey] = 'aa:bb';
    keychain[_biometricEnabledKey] = 'true';
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({'termsAccepted': true});
    settings = SettingsRepository(await SharedPreferences.getInstance());
    keychain = {};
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
    hardware = _FakeHardware();
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() => db.close());

  test('binding + PIN + wallet id, no wallet row: clean onboarding, nothing left', () async {
    // Restored backup on a second phone: keychain and wallet id, no database.
    await leaveKeychainOfPreviousInstall();
    await settings.saveCurrentWalletId(1);

    final keys = seedKeys();
    await wipeService(keys).finishPending();

    expect(settings.currentWalletId, isNull);
    expect(settings.termsAccepted, isFalse);
    expect(await secureStorage.hasPinHash(), isFalse);
    expect(keychain.containsKey(_boundKey), isFalse);
    expect(keychain.containsKey(_biometricEnabledKey), isFalse);
    expect(await secureStorage.isWalletWipePending(), isFalse);
    // Onboarding can store a new seed again.
    final id = await WalletRepository(
      db,
      keys,
    ).createWallet('Primary', WalletType.software, _seed, _address);
    expect(id, greaterThan(0));
  });

  test('a clean-up cut off after the keychain delete still ends clean on the next start', () async {
    await leaveKeychainOfPreviousInstall();
    await settings.saveCurrentWalletId(1);
    hardware.failingDeleteAlls = 1;

    // First start: the native delete fails after the keychain copies are gone.
    await expectLater(
      wipeService(seedKeys()).finishPending(),
      throwsA(isA<SeedKeyHardwareException>()),
    );
    expect(keychain.containsKey(_boundKey), isFalse);
    expect(await secureStorage.isWalletWipePending(), isTrue);

    // Next start: the marker finishes the wipe although the binding is gone.
    final keys = seedKeys();
    await wipeService(keys).finishPending();

    expect(hardware.completedDeleteAlls, greaterThan(0));
    expect(settings.currentWalletId, isNull);
    expect(await secureStorage.hasPinHash(), isFalse);
    expect(keychain.containsKey(_biometricEnabledKey), isFalse);
    expect(await secureStorage.isWalletWipePending(), isFalse);
    final id = await WalletRepository(
      db,
      keys,
    ).createWallet('Primary', WalletType.software, _seed, _address);
    expect(id, greaterThan(0));
  });

  test('a cut-off plain reinstall clean-up (no wallet id) also ends clean', () async {
    await leaveKeychainOfPreviousInstall();
    hardware.failingDeleteAlls = 1;

    // First start: the native delete fails after the keychain copies are gone.
    await expectLater(
      wipeService(seedKeys()).finishPending(),
      throwsA(isA<SeedKeyHardwareException>()),
    );
    expect(keychain.containsKey(_boundKey), isFalse);
    expect(await secureStorage.isWalletWipePending(), isTrue);
    expect(hardware.completedDeleteAlls, 0);

    // Next start: no binding and no wallet id are left, the native keys still go.
    await wipeService(seedKeys()).finishPending();

    expect(hardware.completedDeleteAlls, 1);
    expect(await secureStorage.hasPinHash(), isFalse);
    expect(keychain.containsKey(_boundKey), isFalse);
    expect(await secureStorage.isWalletWipePending(), isFalse);
  });

  test('plain reinstall (binding + PIN, no wallet id): the left-over PIN goes too', () async {
    await leaveKeychainOfPreviousInstall();

    await wipeService(seedKeys()).finishPending();

    expect(await secureStorage.hasPinHash(), isFalse);
    expect(keychain.containsKey(_boundKey), isFalse);
    expect(keychain.containsKey(_biometricEnabledKey), isFalse);
    expect(settings.currentWalletId, isNull);
  });

  test('a wallet row with a seed: binding, PIN, wallet id and row stay untouched', () async {
    final first = seedKeys();
    final id = await WalletRepository(
      db,
      first,
    ).createWallet('Primary', WalletType.software, _seed, _address);
    await first.setPin('123456', () async {});
    keychain[_pinCredentialKey] = 'aa:bb';
    await settings.saveCurrentWalletId(id);
    final before = Map<String, String>.of(keychain);

    await wipeService(seedKeys()).finishPending();

    expect(keychain, before);
    expect(hardware.completedDeleteAlls, 0);
    expect(settings.currentWalletId, id);
    expect(settings.termsAccepted, isTrue);
    expect(await db.getWalletById(id), isNotNull);
  });

  test('a current BitBox wallet keeps its id and PIN; only the orphaned binding goes', () async {
    await leaveKeychainOfPreviousInstall();
    final id = await db.insertWallet('BitBox', '', _address, WalletType.bitbox.index);
    await settings.saveCurrentWalletId(id);

    await wipeService(seedKeys()).finishPending();

    expect(keychain.containsKey(_boundKey), isFalse);
    expect(await secureStorage.hasPinHash(), isTrue);
    expect(settings.currentWalletId, id);
  });
}
