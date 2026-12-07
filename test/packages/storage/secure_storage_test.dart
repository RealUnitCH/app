import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';
import 'package:web3dart/crypto.dart';

class _MockFlutterSecureStorage extends Mock implements FlutterSecureStorage {}

// A legacy store that answers every query: protected data is available and no
// entry exists unless a test stubs one.
void _stubReadableLegacy(_MockFlutterSecureStorage legacy) {
  when(() => legacy.isCupertinoProtectedDataAvailable()).thenAnswer((_) async => true);
  when(() => legacy.containsKey(key: any(named: 'key'))).thenAnswer((_) async => false);
}

void main() {
  late _MockFlutterSecureStorage mockStorage;
  late SecureStorage secureStorage;

  // Single-arg captureAny doesn't help for named-only APIs, so we wire each
  // matcher explicitly. flutter_secure_storage v9 takes everything by name.
  setUp(() {
    mockStorage = _MockFlutterSecureStorage();
    secureStorage = SecureStorage.withStorage(mockStorage);

    // Default no-op writers/deleters — individual tests can override these
    // when they need to assert on the captured args.
    when(
      () => mockStorage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer((_) async {});
    when(
      () => mockStorage.delete(key: any(named: 'key')),
    ).thenAnswer((_) async {});
  });

  group('SecureStorage encryption-key API', () {
    test('getEncryptionKey forwards the drift.encryption.password key', () async {
      when(
        () => mockStorage.read(key: 'drift.encryption.password'),
      ).thenAnswer((_) async => 'cafebabe');

      final key = await secureStorage.getEncryptionKey();

      expect(key, 'cafebabe');
      verify(() => mockStorage.read(key: 'drift.encryption.password')).called(1);
    });

    test('getEncryptionKey returns null when the underlying read returns null', () async {
      when(
        () => mockStorage.read(key: 'drift.encryption.password'),
      ).thenAnswer((_) async => null);

      expect(await secureStorage.getEncryptionKey(), isNull);
    });

    test('setEncryptionKey writes the value under drift.encryption.password', () async {
      await secureStorage.setEncryptionKey('deadbeef');

      verify(
        () => mockStorage.write(
          key: 'drift.encryption.password',
          value: 'deadbeef',
        ),
      ).called(1);
    });

    test('getNewEncryptionKey returns a 64-char hex string by default (32 bytes)', () {
      final key = SecureStorage.getNewEncryptionKey();
      expect(key, hasLength(64));
      expect(RegExp(r'^[0-9a-f]+$').hasMatch(key), isTrue);
    });

    test('getNewEncryptionKey honours a custom keySize', () {
      final key = SecureStorage.getNewEncryptionKey(keySize: 16);
      expect(key, hasLength(32)); // 16 bytes * 2 hex chars
    });

    test('getNewEncryptionKey returns distinct values across calls (CSPRNG)', () {
      expect(
        SecureStorage.getNewEncryptionKey(),
        isNot(SecureStorage.getNewEncryptionKey()),
      );
    });

    test('isProtectedDataAvailable forwards true from the plugin', () async {
      when(() => mockStorage.isCupertinoProtectedDataAvailable()).thenAnswer((_) async => true);

      expect(await secureStorage.isProtectedDataAvailable(), isTrue);
      verify(() => mockStorage.isCupertinoProtectedDataAvailable()).called(1);
    });

    test('isProtectedDataAvailable forwards false from the plugin', () async {
      when(() => mockStorage.isCupertinoProtectedDataAvailable()).thenAnswer((_) async => false);

      expect(await secureStorage.isProtectedDataAvailable(), isFalse);
    });

    test('isProtectedDataAvailable forwards null from the plugin', () async {
      when(() => mockStorage.isCupertinoProtectedDataAvailable()).thenAnswer((_) async => null);

      expect(await secureStorage.isProtectedDataAvailable(), isNull);
    });

    test('isEncryptionKeyAbsent is false when the key is readable', () async {
      when(
        () => mockStorage.read(key: 'drift.encryption.password'),
      ).thenAnswer((_) async => 'cafebabe');

      expect(await secureStorage.isEncryptionKeyAbsent(), isFalse);
      verifyNever(() => mockStorage.containsKey(key: any(named: 'key')));
      verifyNever(() => mockStorage.isCupertinoProtectedDataAvailable());
    });

    test('isEncryptionKeyAbsent is false when protected data is unavailable', () async {
      when(
        () => mockStorage.read(key: 'drift.encryption.password'),
      ).thenAnswer((_) async => null);
      when(() => mockStorage.isCupertinoProtectedDataAvailable()).thenAnswer((_) async => false);

      expect(await secureStorage.isEncryptionKeyAbsent(), isFalse);
      verifyNever(() => mockStorage.containsKey(key: any(named: 'key')));
    });

    test('isEncryptionKeyAbsent is false when containsKey reports the entry exists', () async {
      when(
        () => mockStorage.read(key: 'drift.encryption.password'),
      ).thenAnswer((_) async => null);
      when(() => mockStorage.isCupertinoProtectedDataAvailable()).thenAnswer((_) async => true);
      when(
        () => mockStorage.containsKey(key: 'drift.encryption.password'),
      ).thenAnswer((_) async => true);

      expect(await secureStorage.isEncryptionKeyAbsent(), isFalse);
    });

    test(
      'isEncryptionKeyAbsent is true when the entry is absent and protected data is true',
      () async {
        when(
          () => mockStorage.read(key: 'drift.encryption.password'),
        ).thenAnswer((_) async => null);
        when(() => mockStorage.isCupertinoProtectedDataAvailable()).thenAnswer((_) async => true);
        when(
          () => mockStorage.containsKey(key: 'drift.encryption.password'),
        ).thenAnswer((_) async => false);

        expect(await secureStorage.isEncryptionKeyAbsent(), isTrue);
      },
    );

    test(
      'isEncryptionKeyAbsent is true when the entry is absent and protected data is null',
      () async {
        when(
          () => mockStorage.read(key: 'drift.encryption.password'),
        ).thenAnswer((_) async => null);
        when(() => mockStorage.isCupertinoProtectedDataAvailable()).thenAnswer((_) async => null);
        when(
          () => mockStorage.containsKey(key: 'drift.encryption.password'),
        ).thenAnswer((_) async => false);

        expect(await secureStorage.isEncryptionKeyAbsent(), isTrue);
      },
    );

    test('isEncryptionKeyAbsent propagates a containsKey PlatformException', () async {
      when(
        () => mockStorage.read(key: 'drift.encryption.password'),
      ).thenAnswer((_) async => null);
      when(() => mockStorage.isCupertinoProtectedDataAvailable()).thenAnswer((_) async => true);
      when(() => mockStorage.containsKey(key: 'drift.encryption.password')).thenThrow(
        PlatformException(code: 'Unexpected security result code'),
      );

      await expectLater(
        secureStorage.isEncryptionKeyAbsent(),
        throwsA(isA<PlatformException>()),
      );
    });
  });

  group('SecureStorage PIN hash + salt API', () {
    test('getPinHash forwards the pin.hash key', () async {
      when(
        () => mockStorage.read(key: 'pin.hash'),
      ).thenAnswer((_) async => 'abc123');

      expect(await secureStorage.getPinHash(), 'abc123');
    });

    test('hasPinHash is true when only the atomic credential is present', () async {
      when(
        () => mockStorage.read(key: 'pin.credential'),
      ).thenAnswer((_) async => 'deadbeef:hash');
      when(() => mockStorage.read(key: 'pin.hash')).thenAnswer((_) async => null);

      expect(await secureStorage.hasPinHash(), isTrue);
    });

    test('hasPinHash is true when only the legacy hash is present', () async {
      when(() => mockStorage.read(key: 'pin.credential')).thenAnswer((_) async => null);
      when(
        () => mockStorage.read(key: 'pin.hash'),
      ).thenAnswer((_) async => 'something');

      expect(await secureStorage.hasPinHash(), isTrue);
    });

    test('hasPinHash is false only when both credential and legacy hash are null', () async {
      when(() => mockStorage.read(key: 'pin.credential')).thenAnswer((_) async => null);
      when(() => mockStorage.read(key: 'pin.hash')).thenAnswer((_) async => null);

      expect(await secureStorage.hasPinHash(), isFalse);
    });

    test('deletePinHash deletes pin.credential, pin.hash and pin.salt in parallel', () async {
      await secureStorage.deletePinHash();

      verify(() => mockStorage.delete(key: 'pin.credential')).called(1);
      verify(() => mockStorage.delete(key: 'pin.hash')).called(1);
      verify(() => mockStorage.delete(key: 'pin.salt')).called(1);
    });

    test('deleteMnemonicKey deletes the mnemonic encryption key', () async {
      await secureStorage.deleteMnemonicKey();

      verify(() => mockStorage.delete(key: 'wallet.mnemonic.encryption.key')).called(1);
    });

    test('getPinSalt returns null when no salt is stored', () async {
      when(
        () => mockStorage.read(key: 'pin.salt'),
      ).thenAnswer((_) async => null);

      expect(await secureStorage.getPinSalt(), isNull);
    });

    test('getPinSalt hex-decodes the stored value', () async {
      final salt = Uint8List.fromList([1, 2, 3, 4, 0xff]);
      when(
        () => mockStorage.read(key: 'pin.salt'),
      ).thenAnswer((_) async => bytesToHex(salt));

      final decoded = await secureStorage.getPinSalt();
      expect(decoded, salt);
    });

    test('setPinCredential writes saltHex:hash atomically and clears the legacy split keys',
        () async {
      final salt = Uint8List.fromList([0xde, 0xad, 0xbe, 0xef]);

      await secureStorage.setPinCredential(salt, 'thehash');

      // One combined write: the salt/hash pair can never be torn.
      verify(
        () => mockStorage.write(key: 'pin.credential', value: 'deadbeef:thehash'),
      ).called(1);
      // The legacy split keys are cleared so a leftover pair is never consulted.
      verify(() => mockStorage.delete(key: 'pin.hash')).called(1);
      verify(() => mockStorage.delete(key: 'pin.salt')).called(1);
    });
  });

  group('SecureStorage verifyPin', () {
    test('is notVerifiable when no pin hash is stored (legacy path)', () async {
      when(() => mockStorage.read(key: 'pin.credential')).thenAnswer((_) async => null);
      when(() => mockStorage.read(key: 'pin.hash')).thenAnswer((_) async => null);
      when(
        () => mockStorage.read(key: 'pin.salt'),
      ).thenAnswer((_) async => bytesToHex(Uint8List(16)));

      expect(
        await secureStorage.verifyPin('123456'),
        PinVerificationResult.notVerifiable,
      );
    });

    test('is notVerifiable when no salt is stored (legacy path)', () async {
      when(() => mockStorage.read(key: 'pin.credential')).thenAnswer((_) async => null);
      when(
        () => mockStorage.read(key: 'pin.hash'),
      ).thenAnswer((_) async => 'something');
      when(() => mockStorage.read(key: 'pin.salt')).thenAnswer((_) async => null);

      expect(
        await secureStorage.verifyPin('123456'),
        PinVerificationResult.notVerifiable,
      );
    });

    test('is correct when the pin hashes to the stored value on the legacy path', () async {
      final salt = SecureStorage.generatePinSalt();
      // Build the actual current-target hash through the real hashPin helper
      // so we don't pin a specific iteration count in the test.
      final expectedHash = SecureStorage.hashPin('123456', salt);

      // credential absent → verifyPin falls back to the legacy split keys.
      when(() => mockStorage.read(key: 'pin.credential')).thenAnswer((_) async => null);
      when(
        () => mockStorage.read(key: 'pin.hash'),
      ).thenAnswer((_) async => expectedHash);
      when(
        () => mockStorage.read(key: 'pin.salt'),
      ).thenAnswer((_) async => bytesToHex(salt));

      expect(
        await secureStorage.verifyPin('123456'),
        PinVerificationResult.correct,
      );
      // No rehash write expected on the fast path.
      verifyNever(
        () => mockStorage.write(key: 'pin.credential', value: any(named: 'value')),
      );
      verifyNever(
        () => mockStorage.write(key: 'pin.hash', value: any(named: 'value')),
      );
    });

    test('is wrong when the pin is wrong on every accepted iteration count (legacy path)',
        () async {
      final salt = SecureStorage.generatePinSalt();
      // Pin some unrelated hash that no candidate iteration count can produce
      // for the test pin.
      const unrelatedHash = 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff';

      when(() => mockStorage.read(key: 'pin.credential')).thenAnswer((_) async => null);
      when(
        () => mockStorage.read(key: 'pin.hash'),
      ).thenAnswer((_) async => unrelatedHash);
      when(
        () => mockStorage.read(key: 'pin.salt'),
      ).thenAnswer((_) async => bytesToHex(salt));

      expect(
        await secureStorage.verifyPin('123456'),
        PinVerificationResult.wrong,
      );
    });

    test('is correct via the atomic credential key', () async {
      final salt = SecureStorage.generatePinSalt();
      // The stored credential holds the current-target hash for the entered pin.
      final hash = SecureStorage.hashPin('123456', salt);

      when(
        () => mockStorage.read(key: 'pin.credential'),
      ).thenAnswer((_) async => '${bytesToHex(salt)}:$hash');

      expect(
        await secureStorage.verifyPin('123456'),
        PinVerificationResult.correct,
      );
      // Fast path: nothing is rewritten and the legacy split keys are never read.
      verifyNever(
        () => mockStorage.write(key: any(named: 'key'), value: any(named: 'value')),
      );
      verifyNever(() => mockStorage.read(key: 'pin.hash'));
      verifyNever(() => mockStorage.read(key: 'pin.salt'));
    });

    test('is wrong via the atomic credential key', () async {
      final salt = SecureStorage.generatePinSalt();
      const unrelatedHash = 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff';

      when(
        () => mockStorage.read(key: 'pin.credential'),
      ).thenAnswer((_) async => '${bytesToHex(salt)}:$unrelatedHash');

      expect(
        await secureStorage.verifyPin('123456'),
        PinVerificationResult.wrong,
      );
    });

    for (final malformed in ['kein-doppelpunkt', ':abc', 'abc:', 'zz:aa']) {
      test('is notVerifiable when the stored credential is malformed ("$malformed")', () async {
        when(
          () => mockStorage.read(key: 'pin.credential'),
        ).thenAnswer((_) async => malformed);

        expect(
          await secureStorage.verifyPin('123456'),
          PinVerificationResult.notVerifiable,
        );
        // A malformed credential must NOT silently fall back to the legacy pair.
        verifyNever(() => mockStorage.read(key: 'pin.hash'));
        verifyNever(() => mockStorage.read(key: 'pin.salt'));
      });
    }

    test('the atomic credential takes precedence over the legacy split keys', () async {
      final salt = SecureStorage.generatePinSalt();
      final hash = SecureStorage.hashPin('123456', salt);

      // Credential matches the entered pin; the legacy pair holds unrelated data
      // that would NOT match — proving the credential path wins and the legacy
      // keys are never consulted.
      when(
        () => mockStorage.read(key: 'pin.credential'),
      ).thenAnswer((_) async => '${bytesToHex(salt)}:$hash');
      when(() => mockStorage.read(key: 'pin.hash')).thenAnswer((_) async => 'deadbeef');
      when(
        () => mockStorage.read(key: 'pin.salt'),
      ).thenAnswer((_) async => bytesToHex(SecureStorage.generatePinSalt()));

      expect(
        await secureStorage.verifyPin('123456'),
        PinVerificationResult.correct,
      );
      verifyNever(() => mockStorage.read(key: 'pin.hash'));
      verifyNever(() => mockStorage.read(key: 'pin.salt'));
    });

    test('legacy hash is accepted once (correct) and migrated onto the atomic credential',
        () async {
      final salt = SecureStorage.generatePinSalt();
      // 10_000 is one of the documented legacy iteration counts.
      final legacyHash = SecureStorage.hashPin('123456', salt, iterations: 10000);

      when(() => mockStorage.read(key: 'pin.credential')).thenAnswer((_) async => null);
      when(
        () => mockStorage.read(key: 'pin.hash'),
      ).thenAnswer((_) async => legacyHash);
      when(
        () => mockStorage.read(key: 'pin.salt'),
      ).thenAnswer((_) async => bytesToHex(salt));

      expect(
        await secureStorage.verifyPin('123456'),
        PinVerificationResult.correct,
      );

      // The rehash migrates onto the atomic credential key (saltHex:newHash) and
      // clears the legacy split keys — it must NOT write pin.hash any more.
      final newHash = SecureStorage.hashPin('123456', salt);
      verify(
        () => mockStorage.write(key: 'pin.credential', value: '${bytesToHex(salt)}:$newHash'),
      ).called(1);
      verify(() => mockStorage.delete(key: 'pin.hash')).called(1);
      verify(() => mockStorage.delete(key: 'pin.salt')).called(1);
      verifyNever(
        () => mockStorage.write(key: 'pin.hash', value: any(named: 'value')),
      );
    });
  });

  group('SecureStorage PIN lockout API', () {
    test('getPinFailedAttempts returns 0 when no value is stored', () async {
      when(
        () => mockStorage.read(key: 'pin.failedAttempts'),
      ).thenAnswer((_) async => null);

      expect(await secureStorage.getPinFailedAttempts(), 0);
    });

    test('getPinFailedAttempts returns 0 when the stored value is unparseable', () async {
      when(
        () => mockStorage.read(key: 'pin.failedAttempts'),
      ).thenAnswer((_) async => 'not-a-number');

      expect(await secureStorage.getPinFailedAttempts(), 0);
    });

    test('getPinFailedAttempts parses an integer string', () async {
      when(
        () => mockStorage.read(key: 'pin.failedAttempts'),
      ).thenAnswer((_) async => '4');

      expect(await secureStorage.getPinFailedAttempts(), 4);
    });

    test('setPinFailedAttempts writes the count as a string', () async {
      await secureStorage.setPinFailedAttempts(7);

      verify(
        () => mockStorage.write(key: 'pin.failedAttempts', value: '7'),
      ).called(1);
    });

    test('getPinLockedUntil returns null when no value is stored', () async {
      when(
        () => mockStorage.read(key: 'pin.lockedUntil'),
      ).thenAnswer((_) async => null);

      expect(await secureStorage.getPinLockedUntil(), isNull);
    });

    test('getPinLockedUntil returns null when stored value is unparseable', () async {
      when(
        () => mockStorage.read(key: 'pin.lockedUntil'),
      ).thenAnswer((_) async => 'not-an-iso-date');

      expect(await secureStorage.getPinLockedUntil(), isNull);
    });

    test('getPinLockedUntil parses an ISO-8601 string', () async {
      final until = DateTime.utc(2030, 1, 2, 3, 4, 5);
      when(
        () => mockStorage.read(key: 'pin.lockedUntil'),
      ).thenAnswer((_) async => until.toIso8601String());

      expect(await secureStorage.getPinLockedUntil(), until);
    });

    test('setPinLockedUntil with a value writes the ISO-8601 string', () async {
      final until = DateTime.utc(2030, 1, 2, 3, 4, 5);

      await secureStorage.setPinLockedUntil(until);

      verify(
        () => mockStorage.write(
          key: 'pin.lockedUntil',
          value: until.toIso8601String(),
        ),
      ).called(1);
    });

    test('setPinLockedUntil(null) deletes the stored entry', () async {
      await secureStorage.setPinLockedUntil(null);

      verify(() => mockStorage.delete(key: 'pin.lockedUntil')).called(1);
      verifyNever(
        () => mockStorage.write(
          key: 'pin.lockedUntil',
          value: any(named: 'value'),
        ),
      );
    });

    test('resetPinLockout deletes both attempts and lockout in parallel', () async {
      await secureStorage.resetPinLockout();

      verify(() => mockStorage.delete(key: 'pin.failedAttempts')).called(1);
      verify(() => mockStorage.delete(key: 'pin.lockedUntil')).called(1);
    });
  });

  group('SecureStorage biometric API', () {
    test('getIsBiometricEnabled is true when the stored string equals "true"', () async {
      when(
        () => mockStorage.read(key: 'biometric.enabled'),
      ).thenAnswer((_) async => 'true');

      expect(await secureStorage.getIsBiometricEnabled(), isTrue);
    });

    test('getIsBiometricEnabled is false on any other stored value', () async {
      when(
        () => mockStorage.read(key: 'biometric.enabled'),
      ).thenAnswer((_) async => 'false');

      expect(await secureStorage.getIsBiometricEnabled(), isFalse);
    });

    test('getIsBiometricEnabled is false when nothing is stored', () async {
      when(
        () => mockStorage.read(key: 'biometric.enabled'),
      ).thenAnswer((_) async => null);

      expect(await secureStorage.getIsBiometricEnabled(), isFalse);
    });

    test('setIsBiometricEnabled writes the boolean as a string', () async {
      await secureStorage.setIsBiometricEnabled(enabled: true);
      verify(
        () => mockStorage.write(key: 'biometric.enabled', value: 'true'),
      ).called(1);

      await secureStorage.setIsBiometricEnabled(enabled: false);
      verify(
        () => mockStorage.write(key: 'biometric.enabled', value: 'false'),
      ).called(1);
    });

    test('deleteBiometricEnabled forwards to delete on biometric.enabled', () async {
      await secureStorage.deleteBiometricEnabled();

      verify(() => mockStorage.delete(key: 'biometric.enabled')).called(1);
    });
  });

  group('SecureStorage getOrCreateMnemonicKey', () {
    test('returns the base64-decoded stored key when one exists', () async {
      final stored = Uint8List.fromList(List.generate(32, (i) => i + 1));
      when(
        () => mockStorage.read(key: 'wallet.mnemonic.encryption.key'),
      ).thenAnswer((_) async => base64.encode(stored));

      final result = await secureStorage.getOrCreateMnemonicKey();

      expect(result, stored);
      // Must NOT write a new key on the existing-key path.
      verifyNever(
        () => mockStorage.write(
          key: 'wallet.mnemonic.encryption.key',
          value: any(named: 'value'),
        ),
      );
    });

    test('getOrCreateMnemonicKey does not mint before migration flag', () async {
      final storage = SecureStorage.withStorage(
        mockStorage,
        isolateFromWalletKit: true,
      );
      when(
        () => mockStorage.read(key: 'wallet.mnemonic.encryption.key'),
      ).thenAnswer((_) async => null);
      when(
        () => mockStorage.read(key: 'secure.storage.namespaced'),
      ).thenAnswer((_) async => null);

      await expectLater(
        storage.getOrCreateMnemonicKey(),
        throwsA(isA<StateError>()),
      );
      verifyNever(
        () => mockStorage.write(
          key: 'wallet.mnemonic.encryption.key',
          value: any(named: 'value'),
        ),
      );
    });

    test('getOrCreateMnemonicKey mints after migration flag', () async {
      final storage = SecureStorage.withStorage(
        mockStorage,
        isolateFromWalletKit: true,
      );
      when(
        () => mockStorage.read(key: 'wallet.mnemonic.encryption.key'),
      ).thenAnswer((_) async => null);
      when(
        () => mockStorage.read(key: 'secure.storage.namespaced'),
      ).thenAnswer((_) async => '1');

      final result = await storage.getOrCreateMnemonicKey();

      expect(result, hasLength(32));
      verify(
        () => mockStorage.write(
          key: 'wallet.mnemonic.encryption.key',
          value: any(named: 'value'),
        ),
      ).called(1);
    });

    test('generates and persists a fresh 32-byte key when none exists', () async {
      String? captured;
      when(
        () => mockStorage.read(key: 'wallet.mnemonic.encryption.key'),
      ).thenAnswer((_) async => null);
      when(
        () => mockStorage.write(
          key: 'wallet.mnemonic.encryption.key',
          value: any(named: 'value'),
        ),
      ).thenAnswer((invocation) async {
        captured = invocation.namedArguments[#value] as String;
      });

      final result = await secureStorage.getOrCreateMnemonicKey();

      expect(result, hasLength(32));
      expect(captured, isNotNull);
      // The persisted value must base64-decode back to the returned key.
      expect(base64.decode(captured!), result);

      verify(
        () => mockStorage.write(
          key: 'wallet.mnemonic.encryption.key',
          value: any(named: 'value'),
        ),
      ).called(1);
    });

    test(
      'returns distinct keys across two cold starts when no key is stored (CSPRNG)',
      () async {
        when(
          () => mockStorage.read(key: 'wallet.mnemonic.encryption.key'),
        ).thenAnswer((_) async => null);

        final a = await secureStorage.getOrCreateMnemonicKey();
        final b = await secureStorage.getOrCreateMnemonicKey();

        expect(a, isNot(b));
      },
    );
  });

  group('SecureStorage default constructor', () {
    test('SecureStorage() wires up a production-defaults storage', () {
      // Exercises the public default constructor itself — no method is
      // invoked, so the underlying platform channel never fires. This pins
      // the production wiring without booting a real keystore. Avoid the
      // `const` keyword so the constructor body is actually evaluated at
      // runtime instead of being canonicalized at compile time.
      // ignore: prefer_const_constructors
      final storage = SecureStorage();

      expect(storage, isA<SecureStorage>());
    });
  });

  group('SecureStorage namespaced migrate', () {
    test('withStorage default does not write the migration flag', () async {
      final storage = SecureStorage.withStorage(mockStorage);

      await storage.migrateFromUnnamespacedStoreIfNeeded();

      verifyNever(
        () => mockStorage.write(
          key: 'secure.storage.namespaced',
          value: any(named: 'value'),
        ),
      );
    });

    test(
      'isolateFromWalletKit: true copies a missing pin.credential from legacy '
      'and writes the migration flag',
      () async {
        final namespaced = _MockFlutterSecureStorage();
        final legacy = _MockFlutterSecureStorage();
        _stubReadableLegacy(legacy);
        final store = <String, String>{};

        when(() => namespaced.read(key: any(named: 'key'))).thenAnswer((invocation) async {
          final key = invocation.namedArguments[#key] as String;
          return store[key];
        });
        when(
          () => namespaced.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        ).thenAnswer((invocation) async {
          final key = invocation.namedArguments[#key] as String;
          final value = invocation.namedArguments[#value] as String;
          store[key] = value;
        });
        when(() => legacy.read(key: any(named: 'key'))).thenAnswer((_) async => null);
        when(
          () => legacy.read(key: 'pin.credential'),
        ).thenAnswer((_) async => 'deadbeef:hash');

        final storage = SecureStorage.withStorage(
          namespaced,
          isolateFromWalletKit: true,
        );
        await storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy);

        verify(
          () => namespaced.write(key: 'pin.credential', value: 'deadbeef:hash'),
        ).called(1);
        verify(
          () => namespaced.write(key: 'secure.storage.namespaced', value: '1'),
        ).called(1);
      },
    );

    test('second call after flag 1 is a no-op (no legacy reads)', () async {
      final namespaced = _MockFlutterSecureStorage();
      final legacy = _MockFlutterSecureStorage();
      _stubReadableLegacy(legacy);

      when(() => namespaced.read(key: any(named: 'key'))).thenAnswer((_) async => null);
      when(
        () => namespaced.read(key: 'secure.storage.namespaced'),
      ).thenAnswer((_) async => '1');
      when(
        () => namespaced.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((_) async {});
      when(() => legacy.read(key: any(named: 'key'))).thenAnswer((_) async => null);

      final storage = SecureStorage.withStorage(
        namespaced,
        isolateFromWalletKit: true,
      );
      await storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy);

      verifyNever(() => legacy.read(key: any(named: 'key')));
      verifyNever(
        () => namespaced.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      );
    });

    test('overwrites a namespaced key that differs from the legacy value', () async {
      final namespaced = _MockFlutterSecureStorage();
      final legacy = _MockFlutterSecureStorage();
      _stubReadableLegacy(legacy);
      final store = <String, String>{
        'pin.credential': 'already:present',
      };

      when(() => namespaced.read(key: any(named: 'key'))).thenAnswer((invocation) async {
        final key = invocation.namedArguments[#key] as String;
        return store[key];
      });
      when(
        () => namespaced.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((invocation) async {
        final key = invocation.namedArguments[#key] as String;
        final value = invocation.namedArguments[#value] as String;
        store[key] = value;
      });
      when(() => legacy.read(key: any(named: 'key'))).thenAnswer((_) async => null);
      when(
        () => legacy.read(key: 'pin.credential'),
      ).thenAnswer((_) async => 'legacy:value');

      final storage = SecureStorage.withStorage(
        namespaced,
        isolateFromWalletKit: true,
      );
      await storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy);

      verify(
        () => namespaced.write(key: 'pin.credential', value: 'legacy:value'),
      ).called(1);
      verify(
        () => namespaced.write(key: 'secure.storage.namespaced', value: '1'),
      ).called(1);
    });

    test('dest value that differs from legacy is overwritten', () async {
      final namespaced = _MockFlutterSecureStorage();
      final legacy = _MockFlutterSecureStorage();
      _stubReadableLegacy(legacy);
      final store = <String, String>{
        'wallet.mnemonic.encryption.key': 'minted-wrong',
      };

      when(() => namespaced.read(key: any(named: 'key'))).thenAnswer((invocation) async {
        final key = invocation.namedArguments[#key] as String;
        return store[key];
      });
      when(
        () => namespaced.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((invocation) async {
        final key = invocation.namedArguments[#key] as String;
        final value = invocation.namedArguments[#value] as String;
        store[key] = value;
      });
      when(() => legacy.read(key: any(named: 'key'))).thenAnswer((_) async => null);
      when(
        () => legacy.read(key: 'wallet.mnemonic.encryption.key'),
      ).thenAnswer((_) async => 'legacy-mnemonic');

      final storage = SecureStorage.withStorage(
        namespaced,
        isolateFromWalletKit: true,
      );
      await storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy);

      verify(
        () => namespaced.write(
          key: 'wallet.mnemonic.encryption.key',
          value: 'legacy-mnemonic',
        ),
      ).called(1);
      verify(
        () => namespaced.write(key: 'secure.storage.namespaced', value: '1'),
      ).called(1);
    });

    test(
      'does not write the migration flag when a namespaced copy write throws',
      () async {
        final namespaced = _MockFlutterSecureStorage();
        final legacy = _MockFlutterSecureStorage();
        _stubReadableLegacy(legacy);

        when(() => namespaced.read(key: any(named: 'key'))).thenAnswer((_) async => null);
        when(() => legacy.read(key: any(named: 'key'))).thenAnswer((_) async => null);
        when(
          () => legacy.read(key: 'pin.credential'),
        ).thenAnswer((_) async => 'deadbeef:hash');
        when(
          () => namespaced.write(
            key: 'pin.credential',
            value: any(named: 'value'),
          ),
        ).thenThrow(Exception('write failed'));

        final storage = SecureStorage.withStorage(
          namespaced,
          isolateFromWalletKit: true,
        );
        await storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy);

        verifyNever(
          () => namespaced.write(
            key: 'secure.storage.namespaced',
            value: any(named: 'value'),
          ),
        );
      },
    );

    test('marker read throw does not propagate', () async {
      final namespaced = _MockFlutterSecureStorage();
      final legacy = _MockFlutterSecureStorage();
      _stubReadableLegacy(legacy);

      when(() => namespaced.read(key: any(named: 'key'))).thenAnswer((_) async => null);
      when(
        () => namespaced.read(key: 'secure.storage.namespaced'),
      ).thenThrow(Exception('marker read failed'));
      when(
        () => namespaced.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((_) async {});
      when(() => legacy.read(key: any(named: 'key'))).thenAnswer((_) async => null);

      final storage = SecureStorage.withStorage(
        namespaced,
        isolateFromWalletKit: true,
      );
      await expectLater(
        storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy),
        completes,
      );
      verifyNever(
        () => namespaced.write(
          key: 'secure.storage.namespaced',
          value: any(named: 'value'),
        ),
      );
    });

    test('marker write throw does not propagate', () async {
      final namespaced = _MockFlutterSecureStorage();
      final legacy = _MockFlutterSecureStorage();
      _stubReadableLegacy(legacy);
      final store = <String, String>{};

      when(() => namespaced.read(key: any(named: 'key'))).thenAnswer((invocation) async {
        final key = invocation.namedArguments[#key] as String;
        return store[key];
      });
      when(
        () => namespaced.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((invocation) async {
        final key = invocation.namedArguments[#key] as String;
        final value = invocation.namedArguments[#value] as String;
        store[key] = value;
      });
      when(
        () => namespaced.write(
          key: 'secure.storage.namespaced',
          value: any(named: 'value'),
        ),
      ).thenThrow(Exception('marker write failed'));
      when(() => legacy.read(key: any(named: 'key'))).thenAnswer((_) async => null);
      when(
        () => legacy.read(key: 'pin.credential'),
      ).thenAnswer((_) async => 'deadbeef:hash');

      final storage = SecureStorage.withStorage(
        namespaced,
        isolateFromWalletKit: true,
      );
      await expectLater(
        storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy),
        completes,
      );
    });

    test('does not write the migration flag when read-back mismatches', () async {
      final namespaced = _MockFlutterSecureStorage();
      final legacy = _MockFlutterSecureStorage();
      _stubReadableLegacy(legacy);
      var pinReads = 0;

      when(() => namespaced.read(key: any(named: 'key'))).thenAnswer((invocation) async {
        final key = invocation.namedArguments[#key] as String;
        if (key == 'pin.credential') {
          pinReads += 1;
          // First read is the existence check (must be empty so we copy).
          // Second read is the post-write verification.
          return pinReads == 1 ? null : 'tampered';
        }
        return null;
      });
      when(() => legacy.read(key: any(named: 'key'))).thenAnswer((_) async => null);
      when(
        () => legacy.read(key: 'pin.credential'),
      ).thenAnswer((_) async => 'deadbeef:hash');
      when(
        () => namespaced.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((_) async {});
      when(() => namespaced.delete(key: any(named: 'key'))).thenAnswer((_) async {});

      final storage = SecureStorage.withStorage(
        namespaced,
        isolateFromWalletKit: true,
      );
      await storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy);

      verify(() => namespaced.delete(key: 'pin.credential')).called(1);
      verifyNever(
        () => namespaced.write(
          key: 'secure.storage.namespaced',
          value: any(named: 'value'),
        ),
      );
    });

    // Builds an isolated storage over an in-memory namespaced store.
    (SecureStorage, Map<String, String>) isolatedStorage() {
      final namespaced = _MockFlutterSecureStorage();
      final store = <String, String>{};
      when(() => namespaced.read(key: any(named: 'key'))).thenAnswer(
        (invocation) async => store[invocation.namedArguments[#key] as String],
      );
      when(
        () => namespaced.write(key: any(named: 'key'), value: any(named: 'value')),
      ).thenAnswer((invocation) async {
        store[invocation.namedArguments[#key] as String] =
            invocation.namedArguments[#value] as String;
      });
      when(() => namespaced.containsKey(key: any(named: 'key'))).thenAnswer(
        (invocation) async => store.containsKey(invocation.namedArguments[#key] as String),
      );
      when(() => namespaced.isCupertinoProtectedDataAvailable()).thenAnswer((_) async => true);
      return (SecureStorage.withStorage(namespaced, isolateFromWalletKit: true), store);
    }

    test('copies a pending wallet wipe marker from legacy', () async {
      final (storage, store) = isolatedStorage();
      final legacy = _MockFlutterSecureStorage();
      _stubReadableLegacy(legacy);
      when(() => legacy.read(key: any(named: 'key'))).thenAnswer(
        (invocation) async =>
            invocation.namedArguments[#key] == 'wallet.wipePending' ? 'true' : null,
      );

      await storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy);

      expect(store['wallet.wipePending'], 'true');
      expect(await storage.isWalletWipePending(), isTrue);
      expect(store['secure.storage.namespaced'], '1');
    });

    test(
      'does not finish while protected data is unavailable, and the database '
      'key is then never reported absent',
      () async {
        final (storage, store) = isolatedStorage();
        final legacy = _MockFlutterSecureStorage();
        when(() => legacy.isCupertinoProtectedDataAvailable()).thenAnswer((_) async => false);
        when(() => legacy.read(key: any(named: 'key'))).thenAnswer((_) async => null);

        await storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy);

        expect(store, isEmpty);
        expect(await storage.isNamespaceMigrationComplete(), isFalse);
        expect(await storage.isEncryptionKeyAbsent(), isFalse);
        verifyNever(() => legacy.read(key: any(named: 'key')));
      },
    );

    test('does not finish when the protected-data check throws', () async {
      final (storage, store) = isolatedStorage();
      final legacy = _MockFlutterSecureStorage();
      when(
        () => legacy.isCupertinoProtectedDataAvailable(),
      ).thenThrow(PlatformException(code: 'keychain'));

      await storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy);

      expect(store, isEmpty);
      expect(await storage.isNamespaceMigrationComplete(), isFalse);
    });

    test(
      'does not finish when legacy holds an entry it cannot read, and a later '
      'run completes the copy',
      () async {
        final (storage, store) = isolatedStorage();
        final legacy = _MockFlutterSecureStorage();
        var readable = false;
        when(() => legacy.isCupertinoProtectedDataAvailable()).thenAnswer((_) async => null);
        when(() => legacy.read(key: any(named: 'key'))).thenAnswer(
          (invocation) async =>
              readable && invocation.namedArguments[#key] == 'drift.encryption.password'
                  ? 'db-key'
                  : null,
        );
        when(() => legacy.containsKey(key: any(named: 'key'))).thenAnswer(
          (invocation) async => invocation.namedArguments[#key] == 'drift.encryption.password',
        );

        await storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy);

        expect(store, isEmpty);
        expect(await storage.isEncryptionKeyAbsent(), isFalse);
        await expectLater(storage.getOrCreateMnemonicKey(), throwsA(isA<StateError>()));

        readable = true;
        await storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy);

        expect(store['drift.encryption.password'], 'db-key');
        expect(store['secure.storage.namespaced'], '1');
        expect(await storage.getEncryptionKey(), 'db-key');
      },
    );

    test('after a finished migration an empty store reports the database key absent', () async {
      final (storage, store) = isolatedStorage();
      final legacy = _MockFlutterSecureStorage();
      _stubReadableLegacy(legacy);
      when(() => legacy.read(key: any(named: 'key'))).thenAnswer((_) async => null);

      await storage.migrateFromUnnamespacedStoreIfNeeded(legacy: legacy);

      expect(store, {'secure.storage.namespaced': '1'});
      expect(await storage.isNamespaceMigrationComplete(), isTrue);
      expect(await storage.isEncryptionKeyAbsent(), isTrue);
    });

    test('isNamespaceMigrationComplete is true without isolation', () async {
      expect(await SecureStorage.withStorage(mockStorage).isNamespaceMigrationComplete(), isTrue);
    });
  });

  group('SecureStorage hashPinAsync', () {
    test('produces the same hash as the synchronous helper', () async {
      final salt = SecureStorage.generatePinSalt();

      // Use a tiny iteration count to keep the off-thread compute snappy
      // — we only care about behavioural parity, not the iteration value.
      final sync = SecureStorage.hashPin('123456', salt, iterations: 1);
      final async = await SecureStorage.hashPinAsync(
        '123456',
        salt,
        iterations: 1,
      );

      expect(async, sync);
    });
  });
}
