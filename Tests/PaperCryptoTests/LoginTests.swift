import Foundation
import Security
import Testing

@testable import PaperCrypto

@Test(.enabled(if: ProcessInfo.processInfo.environment["PAPER_TEST_LOGIN"] == "1"))
func disposableLoginItem() throws {
  var allowed: DarwinBoolean = false
  try #require(SecKeychainGetUserInteractionAllowed(&allowed) == errSecSuccess)
  try #require(SecKeychainSetUserInteractionAllowed(false) == errSecSuccess)
  defer { _ = SecKeychainSetUserInteractionAllowed(allowed.boolValue) }
  let store = KeychainKeys(service: "org.paper-plane.test." + UUID().uuidString)
  let account = randomBytes()
  defer { try? store.remove(account) }
  let missing = try store.load(account) == nil
  try #require(missing)
  for _ in 0..<2 {
    let value = randomBytes()
    try store.save(value, for: account)
    let matches = try store.load(account) == value
    #expect(matches)
  }
  try store.remove(account)
  let deleted = try store.load(account) == nil
  #expect(deleted)
}

@Test func keychainFailuresAreNotMissingItems() {
  #expect(KeyAccessError(errSecAuthFailed) == .refused)
  #expect(KeyAccessError(errSecUserCanceled) == .cancelled)
  #expect(KeyAccessError(errSecInteractionNotAllowed) == .unavailable)
  #expect(KeyAccessError(errSecNotAvailable) == .unavailable)
}
