import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/gcm.dart';
import 'package:realunit_wallet/packages/security/seed_key_hardware_port.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:web3dart/crypto.dart';

/// Derives the PIN key: PBKDF2-HMAC-SHA256, 32 bytes.
typedef PinKeyDerivation = Future<Uint8List> Function(String pin, Uint8List salt, int iterations);

/// The seed key is not released: the app is locked and the PIN (or a
/// biometric check) is needed first.
class SeedKeyLockedException implements Exception {
  const SeedKeyLockedException();

  @override
  String toString() => 'SeedKeyLockedException: the seed key is locked until the PIN is entered';
}

/// A stored binding exists, but neither it nor an unbound copy yields the seed
/// key for the entered PIN, and retrying will not change that: the device key
/// is missing (for example after a device backup was restored on another
/// device) or does not open the stored data. Only a restore from the recovery
/// phrase gets the wallet back.
class SeedKeyUnavailableException implements Exception {
  const SeedKeyUnavailableException(this.reason);

  final String reason;

  @override
  String toString() => 'SeedKeyUnavailableException: $reason';
}

/// Keeps the key that encrypts the seed bound to the PIN and to the device.
///
/// Stored form (`v1:<salt hex>:<iterations>:<base64>`): the seed key is
/// encrypted with AES-GCM under a key derived from the PIN (PBKDF2, own salt),
/// and that ciphertext is wrapped again by a non-exportable device key (see
/// [SeedKeyHardwarePort]). Unwrapping therefore needs the PIN and this device.
/// With biometrics enabled, a second copy sits behind a biometric-bound
/// hardware key.
///
/// The plain key is held in memory only for an unlocked session: it is
/// released by [unlockWithPin] or [unlockWithBiometric] and dropped by [lock]
/// (PIN re-lock) and [deleteAll] (delete, wipe).
///
/// Installations from before the binding hold the key unbound. The first
/// correct PIN binds it; the unbound entry is deleted only after the stored
/// binding has been read back and yields the same key. Until a PIN exists
/// (onboarding), the key stays unbound as before.
class SeedKeyService {
  SeedKeyService(
    this._storage,
    this._hardware, {
    @visibleForTesting int pinKeyIterations = defaultPinKeyIterations,
    @visibleForTesting PinKeyDerivation? derivePinKey,
  }) : _iterations = pinKeyIterations,
       _derivePinKey = derivePinKey ?? _pbkdf2;

  /// Same work factor as the PIN hash.
  static const defaultPinKeyIterations = 250000;

  static const _version = 'v1';
  static const _biometricTitle = 'Unlock wallet';
  static const _biometricReason = 'Authenticate to unlock your wallet';
  static const _biometricCancel = 'Use PIN';

  final SecureStorage _storage;
  final SeedKeyHardwarePort _hardware;
  final int _iterations;
  final PinKeyDerivation _derivePinKey;

  Uint8List? _sessionKey;

  /// Whether the seed key is released for this session.
  bool get isReleased => _sessionKey != null;

  /// The key for a seed that is about to be stored. Before any PIN exists the
  /// key is created unbound; [setPin] binds it.
  Future<Uint8List> keyForNewSeed() async {
    final released = _sessionKey;
    if (released != null) return released;
    if (await _hasBinding()) throw const SeedKeyLockedException();
    return _sessionKey = await _storage.getOrCreateMnemonicKey();
  }

  /// The key for decrypting the stored seed.
  Future<Uint8List> keyForDecrypt() async {
    final released = _sessionKey;
    if (released != null) return released;
    if (await _hasBinding()) throw const SeedKeyLockedException();
    final unbound = await _storage.readMnemonicKey();
    if (unbound == null) throw const SeedDecryptionException('no seed key stored');
    return _sessionKey = unbound;
  }

  /// Whether an unlock has to release a seed key at all. False for a wallet
  /// without software seed (BitBox) and where the hardware keys do not exist.
  Future<bool> needsKeyRelease() async {
    if (!_hardware.isSupported) return false;
    return await _hasBinding() || await _storage.readMnemonicKey() != null;
  }

  /// Whether any copy of the seed key exists, on every platform. Without one
  /// no stored seed can be decrypted any more.
  Future<bool> hasSeedKey() async =>
      isReleased || await _hasBinding() || await _storage.readMnemonicKey() != null;

  /// Creates or changes the PIN. [persistPin] writes the PIN credential.
  ///
  /// The binding to the new PIN is staged before the credential is written and
  /// promoted afterwards, so an interruption at any point leaves a binding that
  /// matches the stored PIN ([unlockWithPin] tries both). Throws
  /// [SeedKeyLockedException] without touching the PIN when a binding exists
  /// but the key is not released.
  Future<void> setPin(String pin, Future<void> Function() persistPin) async {
    final key = _sessionKey ?? await _storage.readMnemonicKey();
    if (key == null) {
      if (await _hasBinding()) throw const SeedKeyLockedException();
      await persistPin();
      return;
    }
    if (!_hardware.isSupported) {
      await persistPin();
      _sessionKey = key;
      return;
    }
    final String record;
    try {
      record = await _bind(pin, key);
      // The new binding must open with the new PIN and yield exactly this key
      // before the PIN is written; otherwise the old PIN and binding stay.
      final readBack = await _tryUnwrap(record, pin);
      if (readBack == null || !listEquals(readBack, key)) {
        throw const SeedKeyHardwareException(
          SeedKeyHardwareFailure.crypto,
          'the new binding does not open with the new PIN',
        );
      }
    } on SeedKeyHardwareException catch (e) {
      // The device key is not usable right now. With the unbound key still
      // stored, the PIN is set and the binding is retried on the next unlock;
      // otherwise (a PIN change) the old PIN and its binding stay.
      if (await _storage.readMnemonicKey() == null) rethrow;
      developer.log('Seed key not bound yet: $e', name: 'SeedKeyService');
      await persistPin();
      _sessionKey = key;
      return;
    }
    await _storage.writeBoundMnemonicKey(record, staged: true);
    await persistPin();
    await _storage.writeBoundMnemonicKey(record);
    await _storage.deleteBoundMnemonicKey(staged: true);
    _sessionKey = key;
    await _dropUnboundIfVerified(pin, key);
  }

  /// Releases the seed key after a correct [pin] and completes an interrupted
  /// PIN change or a pending migration.
  ///
  /// Throws [SeedKeyUnavailableException] when the stored binding cannot be
  /// opened on this device and no unbound key is left, and the
  /// [SeedKeyHardwareException] of the device key when it is only unusable
  /// right now (a later unlock may succeed).
  Future<void> unlockWithPin(String pin) async {
    if (!_hardware.isSupported) {
      final unbound = await _storage.readMnemonicKey();
      if (unbound != null) _sessionKey = unbound;
      return;
    }
    final bound = await _storage.readBoundMnemonicKey();
    final staged = await _storage.readBoundMnemonicKey(staged: true);
    final unbound = await _storage.readMnemonicKey();

    SeedKeyHardwareException? transientFailure;
    void noteFailure(SeedKeyHardwareException e) {
      if (!_isPermanent(e.failure)) transientFailure ??= e;
    }

    Uint8List? key;
    if (bound != null) key = await _tryUnwrap(bound, pin, onHardwareFailure: noteFailure);
    if (key == null && staged != null) {
      key = await _tryUnwrap(staged, pin, onHardwareFailure: noteFailure);
      // An interrupted PIN change: the credential already holds the new PIN.
      if (key != null) await _storage.writeBoundMnemonicKey(staged);
    }
    // A staged binding that did not match belongs to a PIN change that never
    // reached the credential.
    if (staged != null && key != null) await _storage.deleteBoundMnemonicKey(staged: true);

    if (key == null) {
      if (unbound == null) {
        if (bound == null && staged == null) return; // no software seed
        final transient = transientFailure;
        if (transient != null) throw transient;
        throw const SeedKeyUnavailableException('the stored binding does not open on this device');
      }
      // Migration of an unbound key (or repair of a binding that no longer
      // opens while the unbound key still exists). If the device key is not
      // usable right now, the unbound key stays and the next unlock retries.
      key = unbound;
      try {
        await _storage.writeBoundMnemonicKey(await _bind(pin, unbound));
      } on SeedKeyHardwareException catch (e) {
        developer.log('Seed key not bound yet: $e', name: 'SeedKeyService');
        _sessionKey = key;
        return;
      }
    }

    _sessionKey = key;
    await _dropUnboundIfVerified(pin, key);
    await _ensureBiometricCopy(key);
  }

  /// Shows the biometric prompt and releases the seed key from its biometric
  /// copy. Throws [SeedKeyHardwareException].
  Future<void> unlockWithBiometric() async {
    final Uint8List key;
    try {
      key = await _hardware.readBiometricCopy(
        title: _biometricTitle,
        reason: _biometricReason,
        cancelLabel: _biometricCancel,
      );
    } on SeedKeyHardwareException catch (e) {
      // An invalidated copy (biometric enrollment changed) is removed, so the
      // next PIN unlock writes a fresh one.
      if (e.failure == SeedKeyHardwareFailure.keyUnavailable) await _hardware.deleteBiometricCopy();
      rethrow;
    }
    if (key.length != 32) {
      throw const SeedKeyHardwareException(SeedKeyHardwareFailure.crypto, 'unexpected key length');
    }
    _sessionKey = key;
  }

  /// Stores the released seed key as the biometric copy. A no-op without a
  /// software seed key.
  Future<void> storeBiometricCopy() async {
    if (!await needsKeyRelease()) return;
    final key = _sessionKey;
    if (key == null) throw const SeedKeyLockedException();
    await _hardware.storeBiometricCopy(key);
  }

  Future<void> deleteBiometricCopy() async {
    if (!_hardware.isSupported) return;
    await _hardware.deleteBiometricCopy();
  }

  /// Drops the released key (PIN re-lock).
  void lock() => _sessionKey = null;

  /// Whether a binding (final or staged) is stored.
  Future<bool> hasStoredBinding() => _hasBinding();

  /// Removes a stored binding that no wallet needs any more, together with
  /// every other copy of the seed key. A binding survives where the app data
  /// does not (on iOS the keychain outlives an uninstall); without this, a new
  /// seed or a new PIN would be refused as locked. Call it only when no stored
  /// wallet holds a seed. Returns whether a binding was removed.
  Future<bool> discardOrphanedBinding() async {
    if (!await _hasBinding()) return false;
    await deleteAll();
    return true;
  }

  /// Removes every copy of the seed key (delete, wipe).
  Future<void> deleteAll() async {
    _sessionKey = null;
    await _storage.deleteBoundMnemonicKey(staged: true);
    await _storage.deleteBoundMnemonicKey();
    await _storage.deleteMnemonicKey();
    if (_hardware.isSupported) await _hardware.deleteAll();
  }

  Future<bool> _hasBinding() async =>
      await _storage.readBoundMnemonicKey() != null ||
      await _storage.readBoundMnemonicKey(staged: true) != null;

  Future<void> _ensureBiometricCopy(Uint8List key) async {
    try {
      if (!await _storage.getIsBiometricEnabled()) return;
      if (await _hardware.hasBiometricCopy()) return;
      await _hardware.storeBiometricCopy(key);
    } catch (e) {
      // The PIN unlock already succeeded; biometrics fall back to the PIN until
      // the copy can be written on a later unlock.
      developer.log('Biometric copy of the seed key not stored: $e', name: 'SeedKeyService');
    }
  }

  /// Deletes the unbound key once the stored binding opens with [pin] and
  /// yields exactly [key]. Otherwise the unbound key stays.
  Future<void> _dropUnboundIfVerified(String pin, Uint8List key) async {
    if (await _storage.readMnemonicKey() == null) return;
    final stored = await _storage.readBoundMnemonicKey();
    final readBack = stored == null ? null : await _tryUnwrap(stored, pin);
    if (readBack == null || !listEquals(readBack, key)) {
      developer.log('Seed key binding not verified; unbound key kept', name: 'SeedKeyService');
      return;
    }
    await _storage.deleteMnemonicKey();
  }

  Future<String> _bind(String pin, Uint8List key) async {
    final salt = SecureStorage.generatePinSalt();
    final pinKey = await _derivePinKey(pin, salt, _iterations);
    final inner = encryptWithKey(pinKey, key);
    final wrapped = await _hardware.deviceWrap(inner);
    return '$_version:${bytesToHex(salt)}:$_iterations:${base64.encode(wrapped)}';
  }

  /// A missing device key or data it does not open stays that way; any other
  /// failure of the device key may pass.
  static bool _isPermanent(SeedKeyHardwareFailure failure) =>
      failure == SeedKeyHardwareFailure.keyUnavailable || failure == SeedKeyHardwareFailure.crypto;

  /// The seed key from a stored binding, or null when it does not open.
  /// [onHardwareFailure] receives a failure of the device key.
  Future<Uint8List?> _tryUnwrap(
    String record,
    String pin, {
    void Function(SeedKeyHardwareException e)? onHardwareFailure,
  }) async {
    final parts = record.split(':');
    if (parts.length != 4 || parts[0] != _version) return null;
    final iterations = int.tryParse(parts[2]);
    if (iterations == null || iterations <= 0) return null;
    try {
      final salt = hexToBytes(parts[1]);
      final inner = await _hardware.deviceUnwrap(base64.decode(parts[3]));
      final pinKey = await _derivePinKey(pin, salt, iterations);
      return decryptWithKey(pinKey, inner);
    } on SeedKeyHardwareException catch (e) {
      developer.log('Device key did not unwrap the seed key: $e', name: 'SeedKeyService');
      onHardwareFailure?.call(e);
      return null;
    } on InvalidCipherTextException {
      return null;
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  /// AES-256-GCM, output `iv (12 bytes) || ciphertext || tag`.
  @visibleForTesting
  static Uint8List encryptWithKey(Uint8List key, Uint8List plaintext) {
    final iv = SecureStorage.generatePinSalt().sublist(0, 12);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(true, AEADParameters(KeyParameter(key), 128, iv, Uint8List(0)));
    return Uint8List.fromList([...iv, ...cipher.process(plaintext)]);
  }

  /// Inverse of [encryptWithKey]. Throws [InvalidCipherTextException] for a
  /// wrong key or tampered data.
  @visibleForTesting
  static Uint8List decryptWithKey(Uint8List key, Uint8List data) {
    if (data.length < 12 + 16) throw const FormatException('ciphertext too short');
    final cipher = GCMBlockCipher(AESEngine())
      ..init(false, AEADParameters(KeyParameter(key), 128, data.sublist(0, 12), Uint8List(0)));
    return cipher.process(data.sublist(12));
  }

  static Future<Uint8List> _pbkdf2(String pin, Uint8List salt, int iterations) async =>
      hexToBytes(await SecureStorage.hashPinAsync(pin, salt, iterations: iterations));
}
