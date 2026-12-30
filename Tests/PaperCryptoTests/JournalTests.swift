import Foundation
import SQLite3
import Testing

@testable import PaperCrypto

private final class InterruptibleKeys: KeyStorage {
  var marker: Data?
  var locked = false
  var denied = false
  var reads = 0
  var interruptAfterBlock = false
  var failBefore = false
  var failAfter = false
  func load(_ id: Data) throws -> Data? {
    reads += 1
    if locked { throw PaperError.storage }
    return marker
  }
  func save(_ value: Data, for id: Data) throws {
    if denied { throw KeyAccessError.refused }
    if failBefore { throw PaperError.storage }
    marker = value
    if interruptAfterBlock { failBefore = true }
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
      try journal.update { $0.retryAt = 3 }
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
    #expect(throws: PaperError.mismatch) { _ = try Journal(root, vault: keys, clock: { 1 }) }
    keys.marker = nil
    #expect(throws: PaperError.mismatch) { _ = try Journal(root, vault: keys, clock: { 1 }) }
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

@Test func relayOrigins() throws {
  for good in [
    "https://example.invalid", "https://relay.example.invalid:8443/", "http://127.0.0.1:8080",
  ] {
    _ = try Relay(good)
  }
  for bad in [
    "https://", "https:///path", "https://user@example.invalid", "https://example.invalid?",
    "https://example.invalid#fragment",
    "https://example.invalid/path", "https://example.invalid:0", "https://example.invalid:65536",
    "https://example.invalid:", "https://example.invalid/%2f",
    "https://example.invalid\\@evil.invalid",
    "http://example.invalid:80", "http://localhost:8787", "http://127.0.0.1:80@invalid:80",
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

@Test func quietDeadlineSurvivesRestart() throws {
  try temporary { root in
    let keys = MemoryKeys()
    var now: UInt64 = 1
    do {
      let delivery = try Delivery(directory: root, keys: keys, clock: { now })
      try delivery.quiet(until: 3601)
    }
    now = 3600
    let delivery = try Delivery(directory: root, keys: keys, clock: { now })
    #expect(try delivery.state().quietUntil == 3601)
    now += 1
    #expect(try delivery.state().quietUntil == nil)
    try delivery.quiet(until: .max)
    #expect(try delivery.state().quietUntil == .max)
    try delivery.quiet(until: nil)
    #expect(try delivery.state().quietUntil == nil)
  }
}

@Test func removalResumesAfterBlockAndErasesKeys() throws {
  try temporary { root in
    let keys = InterruptibleKeys()
    let f = try Friends()
    let now = f.a.now
    do {
      let journal = try Journal(root, vault: keys, clock: { now })
      try journal.save(#require(f.a.keys.load(f.id)), for: f.id)
    }
    do {
      let delivery = try Delivery(directory: root, keys: keys, clock: { now })
      try delivery.send("fixture")
      keys.interruptAfterBlock = true
      #expect(throws: PaperError.storage) { try delivery.revoke() }
    }
    keys.interruptAfterBlock = false
    keys.failBefore = false
    do {
      let delivery = try Delivery(directory: root, keys: keys, clock: { now + 60 })
      #expect(try delivery.state().removalPending)
      #expect(throws: PaperError.invalidState) { try delivery.send("fixture") }
    }
    do {
      let journal = try Journal(root, vault: keys, clock: { now + 60 })
      #expect(journal.ledger.friend == nil && journal.ledger.pending.count == 1)
      #expect(throws: PaperError.invalidState) { _ = try journal.load(f.id) }
      #expect(journal.ledger.letters.isEmpty && journal.ledger.blocked.contains(f.id))
      #expect(journal.ledger.pending.first?.deadline == now + 604800)
    }
    let delivery = try Delivery(directory: root, keys: keys, clock: { now + 604800 })
    #expect(try delivery.state().link == .empty)
  }
}

@Test func quietHoldsShownAndFreshNotesUntilTheirOwnDeadlines() throws {
  try temporary { root in
    let keys = MemoryKeys()
    let f = try Friends()
    var now = f.a.now
    do {
      let journal = try Journal(root, vault: keys, clock: { now })
      try journal.save(#require(f.a.keys.load(f.id)), for: f.id)
      let receiver = PaperClient(keys: journal, inbox: journal, clock: { now })
      for lifetime: UInt64 in [600, 10, 600, 600, 600] {
        let frame = try f.b.client.seal("fixture", for: f.id, lifetime: lifetime)
        _ = try receiver.receive(frame, from: f.id)
      }
    }
    let client = try Delivery(directory: root, keys: keys, clock: { now })
    let first = try #require(client.state().landing)
    try client.landed(first)
    try client.quiet(until: now + 10)
    #expect(try client.state().landing == nil)
    #expect(throws: PaperError.invalidState) { try client.read(first) }
    now += 10
    #expect(try client.state().shown)
    #expect(try client.state().landing == first)
    try client.dismiss(first)
    var ids: Set<Data> = [first]
    for _ in 0..<2 {
      let id = try #require(client.state().landing)
      ids.insert(id)
      try client.landed(id)
      try client.dismiss(id)
    }
    #expect(try client.state().landing == nil)
    now += 50
    let last = try #require(client.state().landing)
    ids.insert(last)
    try client.landed(last)
    try client.dismiss(last)
    now += 60
    #expect(ids.count == 4)
    #expect(try client.state().landing == nil)
  }
}

@Test func emptySetupRecovers() throws {
  try temporary { root in
    let keys = MemoryKeys()
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data().write(to: root.appendingPathComponent("delivery.sqlite"))
    _ = try Delivery(directory: root, keys: keys)
  }
}

@Test func markerWriteReallySucceeded() throws {
  try temporary { root in
    let f = try Friends()
    let keys = InterruptibleKeys()
    do {
      let journal = try Journal(root, vault: keys, clock: { f.a.now })
      try journal.save(#require(f.a.keys.load(f.id)), for: f.id)
    }
    keys.failAfter = true
    do {
      let client = try Delivery(directory: root, keys: keys, clock: { f.a.now })
      try client.send("fixture")
    }
    keys.failAfter = false
    let journal = try Journal(root, vault: keys, clock: { f.a.now })
    #expect(journal.ledger.letters.count == 1)
  }
}

@Test func distinctLostStore() throws {
  try temporary { root in
    let keys = InterruptibleKeys()
    _ = try Delivery(directory: root, keys: keys)
    let prior = keys.marker
    try temporary { other in
      do {
        _ = try Delivery(directory: other, keys: keys)
        Issue.record("Missing snapshot accepted")
      } catch let error as PaperError {
        #expect(error == .mismatch)
      }
      #expect(keys.marker == prior)
      keys.locked = true
      #expect(throws: PaperError.storage) {
        _ = try Journal(other, vault: keys, startOver: true, clock: { 1 })
      }
      #expect(keys.marker == prior)
      keys.locked = false
      do {
        let restored = try Journal(other, vault: keys, startOver: true, clock: { 1 })
        #expect(restored.ledger.friend == nil)
      }
      _ = try Delivery(directory: other, keys: keys)
    }
  }
}

@Test func interruptedFirstLaunch() throws {
  try temporary { root in
    let keys = InterruptibleKeys()
    keys.failBefore = true
    #expect(throws: PaperError.storage) { _ = try Delivery(directory: root, keys: keys) }
    keys.failBefore = false
    let client = try Delivery(directory: root, keys: keys)
    _ = try client.invite()
  }
}

@Test(arguments: [false, true]) func damagedFileRecovery(truncate: Bool) throws {
  try temporary { root in
    let keys = MemoryKeys()
    _ = try Delivery(directory: root, keys: keys)
    let file = root.appendingPathComponent("delivery.sqlite")
    let data = try Data(contentsOf: file)
    let broken = truncate ? Data(data.prefix(data.count / 2)) : Data(repeating: 7, count: 8192)
    try broken.write(to: file)
    #expect(throws: PaperError.mismatch) { _ = try Delivery(directory: root, keys: keys) }
    let preserved = try Data(contentsOf: file) == broken
    #expect(preserved)
    do {
      let restored = try Delivery(directory: root, keys: keys, startOver: true)
      _ = try restored.invite()
    }
    _ = try Delivery(directory: root, keys: keys)
  }
}

private func workspace(_ test: (URL) async throws -> Void) async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  try await test(root)
}

@Test func resetRevokesReadableIdentity() async throws {
  try await workspace { root in
    let f = try Friends()
    let keys = MemoryKeys()
    do {
      let journal = try Journal(root, vault: keys, clock: { f.a.now })
      try journal.save(#require(f.a.keys.load(f.id)), for: f.id)
    }
    try await workspace { other in
      do {
        let first = try Delivery(directory: other, keys: keys, startOver: true, clock: { f.a.now })
        first.post = { _ in try .result(.revoke, status: 1) }
        try await first.sync()
        #expect(try first.state().removalPending)
      }
      let reset = try Delivery(directory: other, keys: keys, clock: { f.a.now + 5 })
      var revoked = false
      reset.post = { frame in
        try frame.verifyRevocation(
          friend: f.id, a: f.invite.bytes.part(53, 117), b: f.claim.bytes.part(117, 181))
        revoked = true
        return try .result(.revoke, status: 0)
      }
      try await reset.sync()
      #expect(revoked)
    }
  }
}

@Test func onlyCorruptionOffersReset() {
  for code in [SQLITE_CORRUPT, SQLITE_NOTADB, SQLITE_CORRUPT | 256] {
    #expect(Journal.sqliteError(code) == .mismatch)
  }
  for code in [SQLITE_BUSY, SQLITE_LOCKED, SQLITE_FULL, SQLITE_IOERR, SQLITE_IOERR | 256] {
    #expect(Journal.sqliteError(code) == .storage)
  }
}

@Test func busyDatabaseCannotReset() throws {
  try temporary { root in
    let keys = MemoryKeys()
    let open = try Delivery(directory: root, keys: keys)
    _ = try open.invite()
    #expect(throws: PaperError.storage) {
      _ = try Delivery(directory: root, keys: keys, startOver: true)
    }
    guard case .invited = try open.state().link else { throw PaperError.invalidState }
  }
}

@Test func oneKeyReadPerOpenJournal() throws {
  try temporary { root in
    let keys = InterruptibleKeys()
    do {
      let delivery = try Delivery(directory: root, keys: keys)
      _ = try delivery.invite()
      for _ in 0..<10 { _ = try delivery.state() }
      #expect(throws: PaperError.storage) { _ = try Delivery(directory: root, keys: keys) }
      #expect(keys.reads == 1)
      guard case .invited = try delivery.state().link else { throw PaperError.invalidState }
    }
    let reopened = try Delivery(directory: root, keys: keys)
    guard case .invited = try reopened.state().link else { throw PaperError.invalidState }
    #expect(keys.reads == 2)
  }
}

@Test func interruptedResetRestoresOnlyVerifiedReplacement() throws {
  try temporary { root in
    let keys = MemoryKeys()
    let file = root.appendingPathComponent("delivery.sqlite")
    _ = try Delivery(directory: root, keys: keys)
    try FileManager.default.moveItem(at: file, to: file.appendingPathExtension("reset"))
    try Data(repeating: 7, count: 8192).write(to: file)
    let restored = try Delivery(directory: root, keys: keys)
    #expect(try restored.state().link == .empty)
    #expect(!FileManager.default.fileExists(atPath: file.path + ".reset"))
  }
}

@Test func refusedResetKeepsOriginalFile() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let keys = InterruptibleKeys()
  _ = try Delivery(directory: root, keys: keys)
  let file = root.appendingPathComponent("delivery.sqlite")
  let original = Data(repeating: 7, count: 8192)
  try original.write(to: file)
  keys.denied = true
  #expect(throws: KeyAccessError.refused) {
    _ = try Delivery(directory: root, keys: keys, startOver: true)
  }
  let preserved = try Data(contentsOf: file) == original
  #expect(preserved)
  keys.denied = false
  #expect(throws: PaperError.mismatch) { _ = try Delivery(directory: root, keys: keys) }
  _ = try Delivery(directory: root, keys: keys, startOver: true)
}
