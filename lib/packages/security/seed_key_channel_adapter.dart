import 'dart:io';

import 'package:flutter/services.dart';
import 'package:realunit_wallet/packages/security/seed_key_hardware_port.dart';

/// Production [SeedKeyHardwarePort]: forwards to the native code in
/// `SeedKeyChannel.kt` (Android) and `SeedKeyChannel.swift` (iOS).
///
/// The method-channel round-trip is the platform boundary itself, so its body
/// cannot run under `flutter test`; the callers are covered against an
/// in-memory fake. The native code has its own tests (`android/app/src/androidTest`,
/// `ios/RunnerTests`).
// @no-integration-test: thin platform-channel forwarder; the hardware keys and
//   the biometric prompt only exist on a device or simulator, where the native
//   tests and the manual check in docs/security/seed-key-binding.md run.
class SeedKeyChannelAdapter implements SeedKeyHardwarePort {
  const SeedKeyChannelAdapter();

  static const MethodChannel _channel = MethodChannel('swiss.realunit.app/seed_key');

  // coverage:ignore-start
  @override
  bool get isSupported => Platform.isAndroid || Platform.isIOS;

  @override
  Future<Uint8List> deviceWrap(Uint8List plaintext) => _bytes('deviceWrap', {'data': plaintext});

  @override
  Future<Uint8List> deviceUnwrap(Uint8List wrapped) => _bytes('deviceUnwrap', {'data': wrapped});

  @override
  Future<void> storeBiometricCopy(Uint8List seedKey) =>
      _call<void>('storeBiometricCopy', {'data': seedKey});

  @override
  Future<Uint8List> readBiometricCopy({
    required String title,
    required String reason,
    required String cancelLabel,
  }) => _bytes('readBiometricCopy', {
    'title': title,
    'reason': reason,
    'cancelLabel': cancelLabel,
  });

  @override
  Future<bool> hasBiometricCopy() async => await _call<bool>('hasBiometricCopy') ?? false;

  @override
  Future<void> deleteBiometricCopy() => _call<void>('deleteBiometricCopy');

  @override
  Future<void> deleteAll() => _call<void>('deleteAll');

  Future<Uint8List> _bytes(String method, Map<String, Object> arguments) async {
    final result = await _call<Uint8List>(method, arguments);
    if (result == null) {
      throw SeedKeyHardwareException(
        SeedKeyHardwareFailure.unavailable,
        '$method returned nothing',
      );
    }
    return result;
  }

  Future<T?> _call<T>(String method, [Map<String, Object>? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw SeedKeyHardwareException(failureFromCode(e.code), e.message);
    }
  }
  // coverage:ignore-end

  /// Maps the error codes of the native side onto [SeedKeyHardwareFailure].
  /// An unknown code is treated as a passing failure ([SeedKeyHardwareFailure.unavailable]),
  /// never as a missing key or failed authentication.
  static SeedKeyHardwareFailure failureFromCode(String code) => switch (code) {
    'cancelled' => SeedKeyHardwareFailure.cancelled,
    'failed' => SeedKeyHardwareFailure.failed,
    'locked_out' => SeedKeyHardwareFailure.lockedOut,
    'locked_out_permanently' => SeedKeyHardwareFailure.lockedOutPermanently,
    'not_enrolled' => SeedKeyHardwareFailure.notEnrolled,
    'key_unavailable' => SeedKeyHardwareFailure.keyUnavailable,
    'crypto' => SeedKeyHardwareFailure.crypto,
    _ => SeedKeyHardwareFailure.unavailable,
  };
}
