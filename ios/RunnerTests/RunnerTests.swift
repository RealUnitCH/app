import Flutter
import UIKit
import XCTest

@testable import Runner

class RunnerTests: XCTestCase {

  override func setUp() {
    super.setUp()
    SeedKeyStore.deleteAll()
  }

  override func tearDown() {
    SeedKeyStore.deleteAll()
    super.tearDown()
  }

  func testDeviceWrapRoundTrip() throws {
    let data = Data((0..<60).map { UInt8($0) })

    let wrapped = try SeedKeyStore.deviceWrap(data)

    XCTAssertNotEqual(wrapped, data)
    XCTAssertEqual(try SeedKeyStore.deviceUnwrap(wrapped), data)
  }

  func testTamperedDataIsRejected() throws {
    var wrapped = try SeedKeyStore.deviceWrap(Data(repeating: 7, count: 32))
    wrapped[wrapped.count - 1] ^= 1

    XCTAssertThrowsError(try SeedKeyStore.deviceUnwrap(wrapped)) { error in
      XCTAssertEqual((error as? SeedKeyStoreError)?.code, "crypto")
    }
  }

  func testDataOfADeletedDeviceKeyDoesNotOpen() throws {
    let wrapped = try SeedKeyStore.deviceWrap(Data(repeating: 3, count: 32))
    SeedKeyStore.deleteAll()

    XCTAssertThrowsError(try SeedKeyStore.deviceUnwrap(wrapped)) { error in
      XCTAssertEqual((error as? SeedKeyStoreError)?.code, "key_unavailable")
    }
    _ = try SeedKeyStore.deviceWrap(Data([1]))
    XCTAssertThrowsError(try SeedKeyStore.deviceUnwrap(wrapped))
  }

  func testDeviceKeyIsNotExtractable() throws {
    _ = try SeedKeyStore.deviceWrap(Data([1]))
    let query: [String: Any] = [
      kSecClass as String: kSecClassKey,
      kSecAttrApplicationTag as String: SeedKeyStore.deviceTag,
      kSecReturnRef as String: true,
    ]
    var item: CFTypeRef?
    XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &item), errSecSuccess)
    let key = item as! SecKey  // swiftlint:disable:this force_cast
    var error: Unmanaged<CFError>?
    XCTAssertNil(SecKeyCopyExternalRepresentation(key, &error))
  }

  func testBiometricCopyStoreAndDelete() throws {
    do {
      try SeedKeyStore.storeBiometricCopy(Data(repeating: 9, count: 32))
    } catch let error as SeedKeyStoreError {
      // A simulator without a passcode / enrolled biometrics cannot store the copy.
      XCTAssertEqual(error.code, "not_enrolled")
      return
    }
    XCTAssertTrue(SeedKeyStore.hasBiometricCopy())

    SeedKeyStore.deleteBiometricCopy()
    XCTAssertFalse(SeedKeyStore.hasBiometricCopy())
  }
}
