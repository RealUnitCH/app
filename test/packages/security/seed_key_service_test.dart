import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:pointycastle/api.dart';
import 'package:realunit_wallet/packages/security/seed_key_channel_adapter.dart';
import 'package:realunit_wallet/packages/security/seed_key_hardware_port.dart';
import 'package:realunit_wallet/packages/security/seed_key_service.dart';
import 'package:realunit_wallet/packages/storage/secure_storage.dart';

class _MockFlutterSecureStorage extends Mock implements FlutterSecureStorage {}

const _unboundKey = 'wallet.mnemonic.encryption.key';
const _boundKey = 'wallet.mnemonic.key.bound.v1';
const _stagedKey = 'wallet.mnemonic.key.bound.v1.staged';
const _biometricEnabledKey = 'biometric.enabled';

/// Stand-in for the non-exportable device key: wraps with a per-device secret
/// that never leaves this object, like the Keystore / Secure Enclave key.
class _FakeHardware implements SeedKeyHardwarePort {
  _FakeHardware({int deviceSecret = 0x5a, this.supported = true}) : _secret = deviceSecret;

  final int _secret;
  final bool supported;
  final List<String> calls = [];

  Uint8List? biometricCopy;
  SeedKeyHardwareException? deviceFailure;
  SeedKeyHardwareException? biometricFailure;
  SeedKeyHardwareException? biometricStoreFailure;
  bool corruptUnwrap = false;

  @override
  bool get isSupported => supported;

  @override
  Future<Uint8List> deviceWrap(Uint8List plaintext) async {
    calls.add('deviceWrap');
    final failure = deviceFailure;
    if (failure != null) throw failure;
    return Uint8List.fromList([0xd1, ...plaintext.map((b) => b ^ _secret)]);
  }

  @override
  Future<Uint8List> deviceUnwrap(Uint8List wrapped) async {
    calls.add('deviceUnwrap');
    final failure = deviceFailure;
    if (failure != null) throw failure;
    if (wrapped.isEmpty || wrapped.first != 0xd1) {
      throw const SeedKeyHardwareException(SeedKeyHardwareFailure.crypto);
    }
    final out = Uint8List.fromList(wrapped.sublist(1).map((b) => b ^ _secret).toList());
    if (corruptUnwrap) out[out.length - 1] ^= 0xff;
    return out;
  }

  @override
  Future<void> storeBiometricCopy(Uint8List seedKey) async {
    calls.add('storeBiometricCopy');
    final failure = biometricStoreFailure;
    if (failure != null) throw failure;
    biometricCopy = Uint8List.fromList(seedKey);
  }

  @override
  Future<Uint8List> readBiometricCopy({
    required String title,
    required String reason,
    required String cancelLabel,
  }) async {
    calls.add('readBiometricCopy');
    final failure = biometricFailure;
    if (failure != null) throw failure;
    final copy = biometricCopy;
    if (copy == null) {
      throw const SeedKeyHardwareException(SeedKeyHardwareFailure.keyUnavailable);
    }
    return copy;
  }

  @override
  Future<bool> hasBiometricCopy() async => biometricCopy != null;

  @override
  Future<void> deleteBiometricCopy() async {
    calls.add('deleteBiometricCopy');
    biometricCopy = null;
  }

  @override
  Future<void> deleteAll() async {
    calls.add('deleteAll');
    biometricCopy = null;
  }
}

/// Fast stand-in for PBKDF2 so the state-machine tests stay quick; one test
/// below runs the real derivation.
Future<Uint8List> _fastDerive(String pin, Uint8List salt, int iterations) async {
  final bytes = utf8.encode('$pin:${base64.encode(salt)}:$iterations');
  return Uint8List.fromList(List<int>.generate(32, (i) => bytes[i % bytes.length] ^ i));
}

void main() {
  late Map<String, String> store;
  late List<String> storageLog;
  late _MockFlutterSecureStorage flutterStorage;
  late SecureStorage storage;
  late _FakeHardware hardware;

  SeedKeyService build({_FakeHardware? withHardware}) => SeedKeyService(
    storage,
    withHardware ?? hardware,
    pinKeyIterations: 10,
    derivePinKey: _fastDerive,
  );

  Uint8List seedKeyBytes() => Uint8List.fromList(List<int>.generate(32, (i) => 200 - i));

  setUp(() {
    store = <String, String>{};
    storageLog = <String>[];
    flutterStorage = _MockFlutterSecureStorage();
    when(() => flutterStorage.read(key: any(named: 'key'))).thenAnswer(
      (inv) async => store[inv.namedArguments[#key] as String],
    );
    when(
      () => flutterStorage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer((inv) async {
      final key = inv.namedArguments[#key] as String;
      storageLog.add('write:$key');
      final value = inv.namedArguments[#value] as String?;
      if (value == null) {
        store.remove(key);
      } else {
        store[key] = value;
      }
    });
    when(() => flutterStorage.delete(key: any(named: 'key'))).thenAnswer((inv) async {
      final key = inv.namedArguments[#key] as String;
      storageLog.add('delete:$key');
      store.remove(key);
    });
    storage = SecureStorage.withStorage(flutterStorage);
    hardware = _FakeHardware();
  });

  group('onboarding and first PIN', () {
    test('a new seed key is created unbound until a PIN exists', () async {
      final service = build();

      final key = await service.keyForNewSeed();

      expect(key, hasLength(32));
      expect(store[_unboundKey], base64.encode(key));
      expect(store.containsKey(_boundKey), isFalse);
      expect(await service.keyForDecrypt(), key);
    });

    test(
      'setPin binds the key around the credential write and then drops the unbound key',
      () async {
        final service = build();
        final key = await service.keyForNewSeed();
        storageLog.clear();

        await service.setPin('123456', () async => storageLog.add('persistPin'));

        expect(storageLog, [
          'write:$_stagedKey',
          'persistPin',
          'write:$_boundKey',
          'delete:$_stagedKey',
          'delete:$_unboundKey',
        ]);
        expect(store.containsKey(_unboundKey), isFalse);
        expect(store[_boundKey], startsWith('v1:'));
        expect(store[_boundKey], isNot(contains(base64.encode(key))));
        expect(service.isReleased, isTrue);
      },
    );

    test('setPin without any seed key (BitBox) only persists the PIN', () async {
      final service = build();
      var persisted = false;

      await service.setPin('123456', () async => persisted = true);

      expect(persisted, isTrue);
      expect(store, isEmpty);
      expect(hardware.calls, isEmpty);
    });
  });

  group('unlock', () {
    late Uint8List key;

    setUp(() async {
      final service = build();
      key = await service.keyForNewSeed();
      await service.setPin('123456', () async {});
    });

    test('a fresh session is locked until the PIN releases the key', () async {
      final service = build();

      await expectLater(service.keyForDecrypt(), throwsA(isA<SeedKeyLockedException>()));
      await expectLater(service.keyForNewSeed(), throwsA(isA<SeedKeyLockedException>()));

      await service.unlockWithPin('123456');

      expect(service.isReleased, isTrue);
      expect(await service.keyForDecrypt(), key);
    });

    test('lock drops the released key', () async {
      final service = build();
      await service.unlockWithPin('123456');

      service.lock();

      expect(service.isReleased, isFalse);
      await expectLater(service.keyForDecrypt(), throwsA(isA<SeedKeyLockedException>()));
    });

    test('a PIN that does not open the binding releases nothing', () async {
      final service = build();

      await expectLater(
        service.unlockWithPin('654321'),
        throwsA(isA<SeedKeyUnavailableException>()),
      );
      expect(service.isReleased, isFalse);
    });

    test('a copy of the storage on another device does not open, even with the PIN', () async {
      final otherDevice = _FakeHardware(deviceSecret: 0x33);
      final service = build(withHardware: otherDevice);

      await expectLater(
        service.unlockWithPin('123456'),
        throwsA(isA<SeedKeyUnavailableException>()),
      );
      expect(service.isReleased, isFalse);
    });

    test('a PIN change while the key is locked is refused before the PIN is written', () async {
      final service = build();
      var persisted = false;

      await expectLater(
        service.setPin('111111', () async => persisted = true),
        throwsA(isA<SeedKeyLockedException>()),
      );
      expect(persisted, isFalse);
    });

    test('a PIN change rebinds the key to the new PIN', () async {
      final service = build();
      await service.unlockWithPin('123456');

      await service.setPin('111111', () async {});

      final next = build();
      await expectLater(next.unlockWithPin('123456'), throwsA(isA<SeedKeyUnavailableException>()));
      await next.unlockWithPin('111111');
      expect(await next.keyForDecrypt(), key);
    });

    test('a PIN change whose new binding does not open keeps the old PIN and binding', () async {
      final service = build();
      await service.unlockWithPin('123456');
      final oldBinding = store[_boundKey];
      hardware.corruptUnwrap = true;
      var persisted = false;

      await expectLater(
        service.setPin('111111', () async => persisted = true),
        throwsA(
          isA<SeedKeyHardwareException>().having(
            (e) => e.failure,
            'failure',
            SeedKeyHardwareFailure.crypto,
          ),
        ),
      );

      expect(persisted, isFalse);
      expect(store[_boundKey], oldBinding);
      expect(store.containsKey(_stagedKey), isFalse);
      hardware.corruptUnwrap = false;
      final next = build();
      await next.unlockWithPin('123456');
      expect(await next.keyForDecrypt(), key);
    });

    test('a PIN change that stops before the credential keeps the old PIN working', () async {
      final service = build();
      await service.unlockWithPin('123456');

      await expectLater(
        service.setPin('111111', () async => throw StateError('killed')),
        throwsA(isA<StateError>()),
      );
      expect(store.containsKey(_stagedKey), isTrue);

      final next = build();
      await next.unlockWithPin('123456');
      expect(await next.keyForDecrypt(), key);
      expect(store.containsKey(_stagedKey), isFalse, reason: 'the stale staged binding is removed');
    });

    test('a PIN change that stops after the credential opens with the new PIN', () async {
      final service = build();
      await service.unlockWithPin('123456');
      final oldBinding = store[_boundKey];

      // Simulates a process end right after the credential write: the staged
      // binding exists, the final write never happened, and the stored
      // credential (outside this service) already holds the new PIN.
      await expectLater(
        service.setPin('111111', () async => throw StateError('killed after the credential')),
        throwsA(isA<StateError>()),
      );
      expect(store[_boundKey], oldBinding);

      final next = build();
      await next.unlockWithPin('111111');
      expect(await next.keyForDecrypt(), key);
      expect(store[_boundKey], isNot(oldBinding), reason: 'the staged binding was promoted');
      expect(store.containsKey(_stagedKey), isFalse);
    });
  });

  group('migration of an unbound key', () {
    late Uint8List legacy;

    setUp(() {
      legacy = seedKeyBytes();
      store[_unboundKey] = base64.encode(legacy);
    });

    test('the first correct PIN binds it and deletes the unbound entry after read-back', () async {
      final service = build();
      final encrypted = SecureStorage.encryptSeed(legacy, 'seed words');

      await service.unlockWithPin('123456');

      expect(store.containsKey(_unboundKey), isFalse);
      expect(store[_boundKey], startsWith('v1:'));
      expect(SecureStorage.decryptSeed(await service.keyForDecrypt(), encrypted), 'seed words');
      expect(
        storageLog.indexOf('write:$_boundKey'),
        lessThan(storageLog.indexOf('delete:$_unboundKey')),
      );

      final next = build();
      await next.unlockWithPin('123456');
      expect(await next.keyForDecrypt(), legacy);
    });

    test('a failed read-back keeps the unbound entry', () async {
      hardware.corruptUnwrap = true;
      final service = build();

      await service.unlockWithPin('123456');

      expect(store[_unboundKey], base64.encode(legacy));
      expect(await service.keyForDecrypt(), legacy);
    });

    test('an unusable device key keeps the unbound entry and retries on the next unlock', () async {
      hardware.deviceFailure = const SeedKeyHardwareException(SeedKeyHardwareFailure.unavailable);
      final service = build();

      await service.unlockWithPin('123456');

      expect(store[_unboundKey], base64.encode(legacy));
      expect(store.containsKey(_boundKey), isFalse);
      expect(await service.keyForDecrypt(), legacy);

      hardware.deviceFailure = null;
      await build().unlockWithPin('123456');
      expect(store.containsKey(_unboundKey), isFalse);
      expect(store[_boundKey], startsWith('v1:'));
    });

    test('an unusable device key during the first PIN keeps the key unbound', () async {
      hardware.deviceFailure = const SeedKeyHardwareException(SeedKeyHardwareFailure.unavailable);
      final service = build();
      var persisted = false;

      await service.setPin('123456', () async => persisted = true);

      expect(persisted, isTrue);
      expect(store[_unboundKey], base64.encode(legacy));
      expect(store.containsKey(_boundKey), isFalse);
    });

    test('a first-PIN binding that does not open keeps the key unbound', () async {
      hardware.corruptUnwrap = true;
      final service = build();
      var persisted = false;

      await service.setPin('123456', () async => persisted = true);

      expect(persisted, isTrue);
      expect(store[_unboundKey], base64.encode(legacy));
      expect(store.containsKey(_boundKey), isFalse);
      expect(store.containsKey(_stagedKey), isFalse);
      expect(await service.keyForDecrypt(), legacy);
    });

    test('a binding that no longer opens is repaired from the unbound key', () async {
      store[_boundKey] = 'v1:00:10:${base64.encode([0xd1, 1, 2, 3])}';
      final service = build();

      await service.unlockWithPin('123456');

      expect(await service.keyForDecrypt(), legacy);
      expect(store.containsKey(_unboundKey), isFalse);
    });
  });

  group('biometric copy', () {
    test('a PIN unlock with biometrics enabled writes the copy once', () async {
      store[_unboundKey] = base64.encode(seedKeyBytes());
      store[_biometricEnabledKey] = 'true';
      final service = build();

      await service.unlockWithPin('123456');
      await build().unlockWithPin('123456');

      expect(hardware.biometricCopy, seedKeyBytes());
      expect(hardware.calls.where((c) => c == 'storeBiometricCopy'), hasLength(1));
    });

    test('no copy is written while biometrics are off', () async {
      store[_unboundKey] = base64.encode(seedKeyBytes());
      await build().unlockWithPin('123456');

      expect(hardware.biometricCopy, isNull);
    });

    test('unlockWithBiometric releases the key from the copy', () async {
      final service = build();
      await service.keyForNewSeed();
      await service.setPin('123456', () async {});
      await service.storeBiometricCopy();

      final next = build();
      await next.unlockWithBiometric();

      expect(await next.keyForDecrypt(), await service.keyForDecrypt());
    });

    test('an invalidated copy is removed so the next PIN unlock writes a new one', () async {
      store[_unboundKey] = base64.encode(seedKeyBytes());
      store[_biometricEnabledKey] = 'true';
      await build().unlockWithPin('123456');
      hardware.biometricFailure = const SeedKeyHardwareException(
        SeedKeyHardwareFailure.keyUnavailable,
      );

      await expectLater(build().unlockWithBiometric(), throwsA(isA<SeedKeyHardwareException>()));
      expect(hardware.biometricCopy, isNull);

      hardware.biometricFailure = null;
      await build().unlockWithPin('123456');
      expect(hardware.biometricCopy, seedKeyBytes());
    });

    test('a cancelled prompt keeps the copy', () async {
      hardware.biometricCopy = seedKeyBytes();
      hardware.biometricFailure = const SeedKeyHardwareException(SeedKeyHardwareFailure.cancelled);

      await expectLater(build().unlockWithBiometric(), throwsA(isA<SeedKeyHardwareException>()));
      expect(hardware.biometricCopy, isNotNull);
    });

    test('unlockWithBiometric reports a missing or invalidated copy', () async {
      final service = build();

      await expectLater(
        service.unlockWithBiometric(),
        throwsA(
          isA<SeedKeyHardwareException>().having(
            (e) => e.failure,
            'failure',
            SeedKeyHardwareFailure.keyUnavailable,
          ),
        ),
      );
      expect(service.isReleased, isFalse);
    });

    test('unlockWithBiometric rejects a copy of the wrong length', () async {
      hardware.biometricCopy = Uint8List(5);

      await expectLater(
        build().unlockWithBiometric(),
        throwsA(isA<SeedKeyHardwareException>()),
      );
    });

    test('storeBiometricCopy needs the released key', () async {
      store[_unboundKey] = base64.encode(seedKeyBytes());
      store[_boundKey] = 'v1:00:10:AA==';

      await expectLater(build().storeBiometricCopy(), throwsA(isA<SeedKeyLockedException>()));
    });

    test('storeBiometricCopy is a no-op without a software seed key', () async {
      await build().storeBiometricCopy();

      expect(hardware.calls, isEmpty);
    });

    test('deleteBiometricCopy removes the copy', () async {
      hardware.biometricCopy = seedKeyBytes();

      await build().deleteBiometricCopy();

      expect(hardware.biometricCopy, isNull);
    });
  });

  group('needsKeyRelease', () {
    test('false without any seed key', () async {
      expect(await build().needsKeyRelease(), isFalse);
    });

    test('true with an unbound or a bound key', () async {
      store[_unboundKey] = base64.encode(seedKeyBytes());
      expect(await build().needsKeyRelease(), isTrue);

      store.remove(_unboundKey);
      store[_boundKey] = 'v1:00:10:AA==';
      expect(await build().needsKeyRelease(), isTrue);
    });

    test('false where the hardware keys do not exist', () async {
      store[_unboundKey] = base64.encode(seedKeyBytes());

      expect(await build(withHardware: _FakeHardware(supported: false)).needsKeyRelease(), isFalse);
    });
  });

  group('hasSeedKey', () {
    test('false without any seed key', () async {
      expect(await build().hasSeedKey(), isFalse);
    });

    test('true with an unbound, a bound or a staged key', () async {
      for (final MapEntry(:key, :value) in {
        _unboundKey: base64.encode(seedKeyBytes()),
        _boundKey: 'v1:00:10:AA==',
        _stagedKey: 'v1:00:10:AA==',
      }.entries) {
        store
          ..clear()
          ..[key] = value;
        expect(await build().hasSeedKey(), isTrue, reason: key);
      }
    });

    test('true with an unbound key where the hardware keys do not exist', () async {
      store[_unboundKey] = base64.encode(seedKeyBytes());

      expect(await build(withHardware: _FakeHardware(supported: false)).hasSeedKey(), isTrue);
    });

    test('false after deleteAll', () async {
      final service = build();
      await service.keyForNewSeed();
      expect(await service.hasSeedKey(), isTrue);

      await service.deleteAll();

      expect(await service.hasSeedKey(), isFalse);
    });
  });

  test('deleteAll removes every copy and the hardware keys', () async {
    final service = build();
    await service.keyForNewSeed();
    await service.setPin('123456', () async {});
    store[_stagedKey] = 'v1:staged';
    store[_unboundKey] = 'left';

    await service.deleteAll();

    expect(store, isEmpty);
    expect(hardware.calls.last, 'deleteAll');
    expect(service.isReleased, isFalse);
  });

  group('without hardware keys (tests, desktop)', () {
    test('the key stays unbound and is released by the PIN', () async {
      final noHardware = _FakeHardware(supported: false);
      final service = build(withHardware: noHardware);
      final key = await service.keyForNewSeed();
      await service.setPin('123456', () async {});

      expect(store[_unboundKey], base64.encode(key));
      expect(noHardware.calls, isEmpty);

      final next = build(withHardware: noHardware);
      await next.unlockWithPin('123456');
      expect(await next.keyForDecrypt(), key);

      await next.deleteAll();
      expect(noHardware.calls, isEmpty);
    });
  });

  test('keyForDecrypt without any stored key reports the missing key', () async {
    await expectLater(build().keyForDecrypt(), throwsA(isA<SeedDecryptionException>()));
  });

  test('keyForDecrypt before any PIN unlock releases the unbound key', () async {
    store[_unboundKey] = base64.encode(seedKeyBytes());
    final service = build();

    expect(await service.keyForDecrypt(), seedKeyBytes());
    expect(service.isReleased, isTrue);
    expect(store.containsKey(_boundKey), isFalse);
    expect(hardware.calls, isEmpty);
  });

  test('a failing biometric copy write does not fail the PIN unlock', () async {
    store[_unboundKey] = base64.encode(seedKeyBytes());
    store[_biometricEnabledKey] = 'true';
    hardware.biometricStoreFailure = const SeedKeyHardwareException(
      SeedKeyHardwareFailure.notEnrolled,
    );
    final service = build();

    await service.unlockWithPin('123456');

    expect(service.isReleased, isTrue);
    expect(await service.keyForDecrypt(), seedKeyBytes());
    expect(hardware.calls, contains('storeBiometricCopy'));
    expect(hardware.biometricCopy, isNull);
    expect(store[_boundKey], startsWith('v1:'));
  });

  test('a device key that is unusable for now reports its failure, not a lost key', () async {
    final service = build();
    await service.keyForNewSeed();
    await service.setPin('123456', () async {});
    hardware.deviceFailure = const SeedKeyHardwareException(SeedKeyHardwareFailure.unavailable);

    final next = build();
    await expectLater(
      next.unlockWithPin('123456'),
      throwsA(
        isA<SeedKeyHardwareException>().having(
          (e) => e.failure,
          'failure',
          SeedKeyHardwareFailure.unavailable,
        ),
      ),
    );
    expect(next.isReleased, isFalse);
    expect(hardware.calls.last, 'deviceUnwrap');

    hardware.deviceFailure = null;
    await next.unlockWithPin('123456');
    expect(next.isReleased, isTrue);
  });

  test('a missing device key (backup restored on another device) is a lost key', () async {
    final service = build();
    await service.keyForNewSeed();
    await service.setPin('123456', () async {});
    hardware.deviceFailure = const SeedKeyHardwareException(
      SeedKeyHardwareFailure.keyUnavailable,
      'device key missing',
    );

    final next = build();
    await expectLater(next.unlockWithPin('123456'), throwsA(isA<SeedKeyUnavailableException>()));
    expect(next.isReleased, isFalse);
  });

  test('a PIN key of an invalid length does not open the binding', () async {
    final service = build();
    await service.keyForNewSeed();
    await service.setPin('123456', () async {});

    final next = SeedKeyService(
      storage,
      hardware,
      pinKeyIterations: 10,
      derivePinKey: (pin, salt, iterations) async => Uint8List(5),
    );

    expect(
      () => SeedKeyService.decryptWithKey(Uint8List(5), Uint8List(40)),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(next.unlockWithPin('123456'), throwsA(isA<SeedKeyUnavailableException>()));
    expect(next.isReleased, isFalse);
  });

  test('a stored binding of an unknown format does not open', () async {
    store[_boundKey] = 'v9:whatever';

    await expectLater(
      build().unlockWithPin('123456'),
      throwsA(isA<SeedKeyUnavailableException>()),
    );
  });

  test('the real PIN derivation binds and opens the key', () async {
    final service = SeedKeyService(storage, hardware, pinKeyIterations: 1000);
    final key = await service.keyForNewSeed();
    await service.setPin('123456', () async {});

    final next = SeedKeyService(storage, hardware, pinKeyIterations: 1000);
    await next.unlockWithPin('123456');

    expect(await next.keyForDecrypt(), key);
    expect(store[_boundKey], contains(':1000:'));
  });

  group('AES-GCM helpers', () {
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i));

    test('round-trip', () {
      final data = Uint8List.fromList([1, 2, 3]);

      expect(SeedKeyService.decryptWithKey(key, SeedKeyService.encryptWithKey(key, data)), data);
    });

    test('a wrong key or a tampered byte is rejected', () {
      final sealed = SeedKeyService.encryptWithKey(key, Uint8List.fromList([1, 2, 3]));
      final otherKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
      final tampered = Uint8List.fromList(sealed)..[sealed.length - 1] ^= 1;

      expect(
        () => SeedKeyService.decryptWithKey(otherKey, sealed),
        throwsA(isA<InvalidCipherTextException>()),
      );
      expect(
        () => SeedKeyService.decryptWithKey(key, tampered),
        throwsA(isA<InvalidCipherTextException>()),
      );
      expect(
        () => SeedKeyService.decryptWithKey(key, Uint8List(10)),
        throwsA(isA<FormatException>()),
      );
    });
  });

  test('the exceptions describe themselves', () {
    expect(const SeedKeyLockedException().toString(), startsWith('SeedKeyLockedException: '));
    expect(
      const SeedKeyUnavailableException('no match').toString(),
      'SeedKeyUnavailableException: no match',
    );
  });

  test('native error codes map onto failures', () {
    expect(SeedKeyChannelAdapter.failureFromCode('cancelled'), SeedKeyHardwareFailure.cancelled);
    expect(SeedKeyChannelAdapter.failureFromCode('failed'), SeedKeyHardwareFailure.failed);
    expect(SeedKeyChannelAdapter.failureFromCode('locked_out'), SeedKeyHardwareFailure.lockedOut);
    expect(
      SeedKeyChannelAdapter.failureFromCode('locked_out_permanently'),
      SeedKeyHardwareFailure.lockedOutPermanently,
    );
    expect(
      SeedKeyChannelAdapter.failureFromCode('not_enrolled'),
      SeedKeyHardwareFailure.notEnrolled,
    );
    expect(
      SeedKeyChannelAdapter.failureFromCode('key_unavailable'),
      SeedKeyHardwareFailure.keyUnavailable,
    );
    expect(
      SeedKeyChannelAdapter.failureFromCode('unavailable'),
      SeedKeyHardwareFailure.unavailable,
    );
    expect(SeedKeyChannelAdapter.failureFromCode('crypto'), SeedKeyHardwareFailure.crypto);
  });

  test('an unknown native error code is a passing failure, never a lost key', () async {
    expect(SeedKeyChannelAdapter.failureFromCode('anything'), SeedKeyHardwareFailure.unavailable);

    // End to end: a binding whose device key reports an unknown code is not a lost key.
    final service = build();
    await service.keyForNewSeed();
    await service.setPin('123456', () async {});
    hardware.deviceFailure = SeedKeyHardwareException(
      SeedKeyChannelAdapter.failureFromCode('-25291'),
    );
    await expectLater(
      build().unlockWithPin('123456'),
      throwsA(isA<SeedKeyHardwareException>()),
    );
  });
}
