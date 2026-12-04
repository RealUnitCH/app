import Foundation
import LocalAuthentication
import Security

/// A failure the Dart side maps onto `SeedKeyHardwareFailure` by `code`.
struct SeedKeyStoreError: Error {
  let code: String
  let message: String
}

/// The keychain items that protect the seed key.
///
/// - Device key: a P-256 key in the Secure Enclave (a keychain key of this device only where
///   there is no Secure Enclave, e.g. the simulator), `WhenUnlockedThisDeviceOnly`, no user
///   presence. It wraps the PIN-encrypted seed key (ECIES, AES-GCM), so a copy of the app data
///   or a backup cannot be attacked off the device.
/// - Biometric copy: the seed key as a keychain item with the access control
///   `biometryCurrentSet` (`WhenPasscodeSetThisDeviceOnly`). Reading it shows Face ID / Touch
///   ID; a change of the enrolled biometrics makes it unreadable.
enum SeedKeyStore {
  static let deviceTag = Data("swiss.realunit.app.seedkey.device.v1".utf8)
  static let biometricService = "swiss.realunit.app.seedkey"
  static let biometricAccount = "biometric.v1"
  private static let algorithm = SecKeyAlgorithm.eciesEncryptionCofactorVariableIVX963SHA256AESGCM

  // MARK: Device key

  static func deviceWrap(_ plaintext: Data) throws -> Data {
    let key = try deviceKey(create: true)
    guard let publicKey = SecKeyCopyPublicKey(key) else {
      throw SeedKeyStoreError(code: "crypto", message: "no public key")
    }
    var error: Unmanaged<CFError>?
    guard let sealed = SecKeyCreateEncryptedData(publicKey, algorithm, plaintext as CFData, &error)
    else {
      throw SeedKeyStoreError(code: "crypto", message: "wrap failed")
    }
    return sealed as Data
  }

  static func deviceUnwrap(_ wrapped: Data) throws -> Data {
    let key = try deviceKey(create: false)
    var error: Unmanaged<CFError>?
    guard let opened = SecKeyCreateDecryptedData(key, algorithm, wrapped as CFData, &error) else {
      throw SeedKeyStoreError(code: "crypto", message: "device key did not open the data")
    }
    return opened as Data
  }

  /// True when the device key lives in the Secure Enclave.
  static func deviceKeyIsInSecureEnclave() -> Bool {
    guard let key = try? deviceKey(create: false),
      let attributes = SecKeyCopyAttributes(key) as? [String: Any]
    else { return false }
    return (attributes[kSecAttrTokenID as String] as? String) == (kSecAttrTokenIDSecureEnclave as String)
  }

  private static func deviceKey(create: Bool) throws -> SecKey {
    let query: [String: Any] = [
      kSecClass as String: kSecClassKey,
      kSecAttrApplicationTag as String: deviceTag,
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecReturnRef as String: true,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecSuccess, let item = item {
      return item as! SecKey  // swiftlint:disable:this force_cast
    }
    guard create else {
      throw SeedKeyStoreError(code: "key_unavailable", message: "device key missing")
    }
    return try createDeviceKey()
  }

  private static func createDeviceKey() throws -> SecKey {
    var error: Unmanaged<CFError>?
    if let access = SecAccessControlCreateWithFlags(
      nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .privateKeyUsage, &error)
    {
      let enclave: [String: Any] = [
        kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
        kSecAttrKeySizeInBits as String: 256,
        kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
        kSecPrivateKeyAttrs as String: [
          kSecAttrIsPermanent as String: true,
          kSecAttrApplicationTag as String: deviceTag,
          kSecAttrAccessControl as String: access,
        ],
      ]
      if let key = SecKeyCreateRandomKey(enclave as CFDictionary, &error) { return key }
    }
    // No Secure Enclave: a non-extractable keychain key that never leaves this device.
    let keychain: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeySizeInBits as String: 256,
      kSecPrivateKeyAttrs as String: [
        kSecAttrIsPermanent as String: true,
        kSecAttrApplicationTag as String: deviceTag,
        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        kSecAttrIsExtractable as String: false,
      ],
    ]
    guard let key = SecKeyCreateRandomKey(keychain as CFDictionary, &error) else {
      throw SeedKeyStoreError(code: "unavailable", message: "device key not created")
    }
    return key
  }

  // MARK: Biometric copy

  static func storeBiometricCopy(_ seedKey: Data) throws {
    deleteBiometricCopy()
    var error: Unmanaged<CFError>?
    guard
      let access = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, &error)
    else {
      throw SeedKeyStoreError(code: "unavailable", message: "access control not created")
    }
    let item: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: biometricService,
      kSecAttrAccount as String: biometricAccount,
      kSecAttrAccessControl as String: access,
      kSecValueData as String: seedKey,
    ]
    let status = SecItemAdd(item as CFDictionary, nil)
    guard status == errSecSuccess else {
      // Typically: no device passcode or no biometrics enrolled.
      throw SeedKeyStoreError(code: "not_enrolled", message: "biometric copy not stored (\(status))")
    }
  }

  static func hasBiometricCopy() -> Bool {
    let context = LAContext()
    context.interactionNotAllowed = true
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: biometricService,
      kSecAttrAccount as String: biometricAccount,
      kSecUseAuthenticationContext as String: context,
      kSecReturnAttributes as String: true,
    ]
    let status = SecItemCopyMatching(query as CFDictionary, nil)
    return status == errSecSuccess || status == errSecInteractionNotAllowed
  }

  /// Shows Face ID / Touch ID and returns the seed key. Blocks the calling thread until the
  /// prompt ends: never call it on the main thread.
  static func readBiometricCopy(reason: String, cancelLabel: String) throws -> Data {
    let context = LAContext()
    context.localizedReason = reason
    context.localizedCancelTitle = cancelLabel
    var policyError: NSError?
    if !context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &policyError) {
      switch LAError.Code(rawValue: policyError?.code ?? 0) {
      case .biometryLockout:
        throw SeedKeyStoreError(code: "locked_out", message: "biometrics locked")
      case .biometryNotEnrolled, .passcodeNotSet:
        throw SeedKeyStoreError(code: "not_enrolled", message: "biometrics not enrolled")
      default:
        throw SeedKeyStoreError(code: "unavailable", message: "biometrics unavailable")
      }
    }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: biometricService,
      kSecAttrAccount as String: biometricAccount,
      kSecUseAuthenticationContext as String: context,
      kSecReturnData as String: true,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    switch status {
    case errSecSuccess:
      guard let data = item as? Data else {
        throw SeedKeyStoreError(code: "crypto", message: "biometric copy unreadable")
      }
      return data
    case errSecUserCanceled:
      throw SeedKeyStoreError(code: "cancelled", message: "cancelled")
    case errSecAuthFailed:
      throw SeedKeyStoreError(code: "failed", message: "not recognised")
    case errSecItemNotFound:
      throw SeedKeyStoreError(code: "key_unavailable", message: "no biometric copy")
    default:
      throw SeedKeyStoreError(code: "unavailable", message: "keychain status \(status)")
    }
  }

  static func deleteBiometricCopy() {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: biometricService,
      kSecAttrAccount as String: biometricAccount,
    ]
    SecItemDelete(query as CFDictionary)
  }

  static func deleteAll() {
    deleteBiometricCopy()
    let query: [String: Any] = [
      kSecClass as String: kSecClassKey,
      kSecAttrApplicationTag as String: deviceTag,
    ]
    SecItemDelete(query as CFDictionary)
  }
}
