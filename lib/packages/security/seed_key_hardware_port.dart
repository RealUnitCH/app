import 'dart:typed_data';

/// Why a hardware-key operation did not return the seed key.
enum SeedKeyHardwareFailure {
  /// The user cancelled the biometric prompt or chose the PIN instead.
  cancelled,

  /// The scan did not match.
  failed,

  /// Too many failed scans; recovers after a while or after the device unlock.
  lockedOut,

  /// Biometrics stay locked until the device credential is entered.
  lockedOutPermanently,

  /// No biometrics are enrolled.
  notEnrolled,

  /// No stored copy exists, or the biometric enrollment changed and the
  /// hardware key was invalidated. The PIN must be used.
  keyUnavailable,

  /// The hardware or the prompt is not available.
  unavailable,

  /// The stored data could not be decrypted or written.
  crypto,
}

/// A hardware-key operation failed. [failure] says why.
class SeedKeyHardwareException implements Exception {
  const SeedKeyHardwareException(this.failure, [this.message]);

  final SeedKeyHardwareFailure failure;
  final String? message;

  @override
  String toString() => message == null
      ? 'SeedKeyHardwareException: ${failure.name}'
      : 'SeedKeyHardwareException: ${failure.name} ($message)';
}

/// Platform boundary for the non-exportable keys that protect the seed key.
///
/// * The device key (Android Keystore AES-GCM, StrongBox when available; iOS
///   Secure Enclave, `WhenUnlockedThisDeviceOnly`) wraps the PIN-encrypted seed
///   key. It needs no user authentication, but it never leaves the device, so
///   a copy of the app storage taken off the device cannot be brute-forced.
/// * The biometric copy holds the seed key under a key that only releases it
///   after a successful biometric check (Android `BiometricPrompt` with a
///   `CryptoObject`; iOS Keychain access control `biometryCurrentSet`). A
///   change of the enrolled biometrics invalidates it.
abstract interface class SeedKeyHardwarePort {
  /// False on platforms without the native implementation (tests, desktop).
  bool get isSupported;

  Future<Uint8List> deviceWrap(Uint8List plaintext);

  Future<Uint8List> deviceUnwrap(Uint8List wrapped);

  /// Stores [seedKey] as the biometric copy, replacing an earlier one. Does not
  /// show a prompt.
  Future<void> storeBiometricCopy(Uint8List seedKey);

  /// Shows the biometric prompt and returns the seed key. Throws a
  /// [SeedKeyHardwareException] when the prompt fails or no copy exists.
  Future<Uint8List> readBiometricCopy({
    required String title,
    required String reason,
    required String cancelLabel,
  });

  Future<bool> hasBiometricCopy();

  Future<void> deleteBiometricCopy();

  /// Removes the biometric copy and both hardware keys.
  Future<void> deleteAll();
}
