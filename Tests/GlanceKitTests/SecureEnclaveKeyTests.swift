import Foundation
import LocalAuthentication
import Testing
@testable import GlanceKit

private func laError(_ code: LAError.Code) -> NSError { NSError(domain: LAErrorDomain, code: code.rawValue) }

// A Mac mini's Touch ID is on its keyboard: with that off the key is fine, and must not be called replaced or unprotected.
@Test func aDisconnectedTouchIDKeyboardIsNotABadKey() {
  let connect = "Connect your Touch ID keyboard, then try again."
  #expect(SecureEnclaveKey.unavailable(laError(.biometryDisconnected)) == connect)
  #expect(SecureEnclaveKey.unavailable(laError(.biometryNotPaired)) == connect)
  let wrapped = NSError(domain: "CryptoTokenKit", code: -1,
                        userInfo: [NSUnderlyingErrorKey: laError(.biometryDisconnected)])
  #expect(SecureEnclaveKey.unavailable(wrapped) == connect)
}

@Test func onlyTouchIDBeingAwayExcusesAKey() {
  #expect(SecureEnclaveKey.unavailable(laError(.biometryLockout)) == "Touch ID isn't available right now.")
  #expect(SecureEnclaveKey.unavailable(laError(.biometryNotAvailable)) == "Touch ID isn't available right now.")
  #expect(SecureEnclaveKey.unavailable(laError(.notInteractive)) == nil)
  #expect(SecureEnclaveKey.unavailable(laError(.invalidContext)) == nil)
  #expect(SecureEnclaveKey.unavailable(NSError(domain: "other", code: -13)) == nil)
}
