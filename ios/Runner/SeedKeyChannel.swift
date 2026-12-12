import Flutter
import Foundation

/// Method channel `swiss.realunit.app/seed_key` (Dart: `SeedKeyChannelAdapter`). Errors carry
/// the codes the Dart side maps onto `SeedKeyHardwareFailure`; messages never contain key
/// material.
enum SeedKeyChannel {
  static let name = "swiss.realunit.app/seed_key"

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    channel.setMethodCallHandler(handle)
  }

  private static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any]
    func data() throws -> Data {
      guard let typed = arguments?["data"] as? FlutterStandardTypedData else {
        throw SeedKeyStoreError(code: "unavailable", message: "missing data")
      }
      return typed.data
    }

    // Keychain and Secure Enclave calls can block (the biometric read waits for the prompt),
    // so they run off the main thread; the result is delivered on the main thread.
    DispatchQueue.global(qos: .userInitiated).async {
      let reply: Any?
      do {
        switch call.method {
        case "deviceWrap":
          reply = FlutterStandardTypedData(bytes: try SeedKeyStore.deviceWrap(try data()))
        case "deviceUnwrap":
          reply = FlutterStandardTypedData(bytes: try SeedKeyStore.deviceUnwrap(try data()))
        case "storeBiometricCopy":
          try SeedKeyStore.storeBiometricCopy(try data())
          reply = nil
        case "hasBiometricCopy":
          reply = SeedKeyStore.hasBiometricCopy()
        case "readBiometricCopy":
          let copy = try SeedKeyStore.readBiometricCopy(
            reason: arguments?["reason"] as? String ?? "",
            cancelLabel: arguments?["cancelLabel"] as? String ?? "")
          reply = FlutterStandardTypedData(bytes: copy)
        case "deleteBiometricCopy":
          SeedKeyStore.deleteBiometricCopy()
          reply = nil
        case "deleteAll":
          SeedKeyStore.deleteAll()
          reply = nil
        default:
          reply = FlutterMethodNotImplemented
        }
      } catch let error as SeedKeyStoreError {
        reply = FlutterError(code: error.code, message: error.message, details: nil)
      } catch {
        // Not classified by the store: never reported as a lost key or a failed check.
        reply = FlutterError(code: "unavailable", message: "unexpected error", details: nil)
      }
      DispatchQueue.main.async { result(reply) }
    }
  }
}
