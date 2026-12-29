import Foundation
import Testing

@testable import PaperCrypto

private final class InterruptibleKeys: KeyStorage {
  var marker: Data?
  var failBefore = false
  var failAfter = false
  func load(_ id: Data) throws -> Data? { marker }
  func save(_ value: Data, for id: Data) throws {
    if failBefore { throw PaperError.storage }
    marker = value
    if failAfter { throw PaperError.storage }
  }
  func remove(_ id: Data) { marker = nil }
}

private func temporary(_ test: (URL) throws -> Void) throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  try test(root)
}

@Test func interruptedJournal() throws {
  try temporary { root in
    let keys = InterruptibleKeys()
    do {
      let journal = try Journal(root, vault: keys, clock: { 1 })
      keys.failBefore = true
      #expect(throws: PaperError.storage) { try journal.update { $0.retryAt = 2 } }
    }
    keys.failBefore = false
    do {
      let journal = try Journal(root, vault: keys, clock: { 1 })
      #expect(journal.ledger.retryAt == 0)
      keys.failAfter = true
      #expect(throws: PaperError.storage) { try journal.update { $0.retryAt = 3 } }
    }
    keys.failAfter = false
    let journal = try Journal(root, vault: keys, clock: { 1 })
    #expect(journal.ledger.retryAt == 3)
    #expect(journal.ledger.generation == 2)
    #expect(
      try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
  }
}

@Test func refuseMissingOrStaleMarker() throws {
  try temporary { root in
    let keys = InterruptibleKeys()
    do {
      let journal = try Journal(root, vault: keys, clock: { 1 })
      let old = keys.marker
      try journal.update { $0.retryAt = 1 }
      keys.marker = old
    }
    #expect(throws: PaperError.storage) { _ = try Journal(root, vault: keys, clock: { 1 }) }
    keys.marker = nil
    #expect(throws: PaperError.storage) { _ = try Journal(root, vault: keys, clock: { 1 }) }
  }
}

@Test func deadlineAndDigest() throws {
  var state = Ledger()
  var bytes = Data(count: 1192)
  bytes.replaceSubrange(110..<118, with: integer(UInt64(604900)))
  state.letters.append(Letter(bytes, sending: false, now: 1))
  state.purge(604801)
  #expect(state.letters.first?.frame == nil)
  #expect(state.letters.first?.acknowledge == false)
  #expect(state.letters.first?.digest == bytes.hash256)
  state.purge(605019)
  #expect(state.letters.count == 1)
  state.purge(605020)
  #expect(state.letters.isEmpty)
}

@Test func loopbackOnly() throws {
  for bad in [
    "https://127.0.0.1:80", "http://localhost:8787", "http://127.0.0.1:80@invalid:80",
    "http://127.0.0.1:80/path", "http://127.0.0.1:65536", "http://[::1]:8787",
  ] {
    #expect(throws: PaperError.malformed) { _ = try Relay(bad) }
  }
}

@Test func startupBurnsExpiredInvite() throws {
  try temporary { root in
    let keys = MemoryKeys()
    do {
      let client = try Delivery(directory: root, keys: keys, clock: { 1 })
      _ = try client.invite()
    }
    let client = try Delivery(directory: root, keys: keys, clock: { 601 })
    #expect(try client.state().link == .empty)
  }
}
