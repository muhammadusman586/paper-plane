import Foundation
import Testing

@testable import PaperCrypto

private final class Exchange {
  let friends: Friends
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  var now: UInt64
  var delivery: Delivery!
  var replies: [RelayOperation: [UInt8]] = [:]
  var calls: [RelayOperation] = []
  var notes: [Frame] = []
  var malformed = false
  var duringUpload: (() throws -> Void)?
  init() throws {
    let pair = try Friends()
    friends = pair
    now = pair.a.now
    let keys = MemoryKeys()
    do {
      let journal = try Journal(root, vault: keys, clock: { pair.a.now })
      try journal.save(#require(pair.a.keys.load(pair.id)), for: pair.id)
    }
    delivery = try Delivery(directory: root, keys: keys, clock: { [unowned self] in now })
    delivery.post = { [unowned self] frame in
      if malformed { throw PaperError.malformed }
      if frame.kind == .challengeRequest { return try .challenge(now: now) }
      let op: RelayOperation =
        frame.kind == .revocation
        ? .revoke : try #require(RelayOperation(rawValue: frame.bytes[22]))
      calls.append(op)
      if op == .enqueue { try duringUpload?() }
      if let code = replies[op]?.first {
        replies[op]?.removeFirst()
        return try .result(op, status: code)
      }
      if op == .fetch {
        if notes.isEmpty { return try .result(op, status: 4) }
        return try .result(op, status: 0, body: notes.removeFirst().bytes)
      }
      return try .result(op, status: 0)
    }
  }
  func note() throws -> Frame { try friends.b.client.seal("fixture", for: friends.id) }
  deinit {
    delivery = nil
    try? FileManager.default.removeItem(at: root)
  }
}

@Test func challengeClockTolerance() throws {
  let f = try Friends()
  let q = try f.a.client.challengeRequest(.fetch, for: f.id)
  for seconds: UInt64 in [1, 120] {
    let challenge = try Frame.challenge(now: f.a.now + seconds)
    _ = try f.a.client.sign(q, challenge: challenge)
  }
  let behind = try Frame.challenge(now: f.a.now - 120)
  _ = try f.a.client.sign(q, challenge: behind)
  let far = try Frame.challenge(now: f.a.now + 121)
  #expect(throws: PaperError.expired) { _ = try f.a.client.sign(q, challenge: far) }
}

@Test func activeRemovalSurvivesFullExpiredAndRejected() async throws {
  let e = try Exchange()
  try e.delivery.revoke()
  e.replies[.revoke] = [2, 3, 1]
  try await e.delivery.sync()
  #expect(try e.delivery.state().removalPending)
  e.now += 60
  try await e.delivery.sync()
  #expect(try e.delivery.state().removalPending)
  e.now += 60
  try await e.delivery.sync()
  #expect(try e.delivery.state().link == .empty)
  #expect(try e.delivery.state().removalPending)
  _ = try e.delivery.invite()
}

@Test func freshChallengeBeforeSuspending() async throws {
  let e = try Exchange()
  e.replies[.fetch] = [1]
  try await e.delivery.sync()
  #expect(e.calls == [.fetch, .fetch])
  #expect(try e.delivery.state().link == .active)
  e.replies[.fetch] = [1]
  try await e.delivery.sync()
  #expect(try e.delivery.state().link == .active)
  e.replies[.fetch] = [1, 1]
  try await e.delivery.sync()
  #expect(try e.delivery.state().link == .blocked)
}

@Test func malformedBackoff() async throws {
  let e = try Exchange()
  e.malformed = true
  try await e.delivery.sync()
  #expect(try e.delivery.state().waiting)
  e.malformed = false
  try await e.delivery.sync()
  #expect(e.calls.isEmpty)
  e.now += 2
  try await e.delivery.sync()
  #expect(e.calls == [.fetch])
  #expect(try !e.delivery.state().waiting)
}

@Test func independentTransferBackoff() async throws {
  let e = try Exchange()
  e.replies = [.enqueue: [2], .acknowledge: [2]]
  e.notes = try [e.note(), e.note(), e.note()]
  try e.delivery.send("fixture")
  try await e.delivery.sync()
  try await e.delivery.sync()
  try await e.delivery.sync()
  #expect(e.calls.filter { $0 == .fetch }.count == 3)
  #expect(e.calls.filter { $0 == .enqueue }.count == 1)
  #expect(e.calls.filter { $0 == .acknowledge }.count == 1)
  #expect(try e.delivery.state().landing != nil)
  e.now += 60
  try await e.delivery.sync()
  #expect(try e.delivery.state().sent)
}

@Test func authenticatedInvalidContentIsDiscarded() async throws {
  let e = try Exchange()
  let p = try e.friends.b.client.load(e.friends.id)
  let good = try e.note()
  let invalid = try p.local.seal(
    Data(count: 1026), header: e.note().bytes.part(0, 118), peer: #require(p.remote))
  e.notes = [invalid, invalid, good]
  try await e.delivery.sync()
  #expect(e.calls.last == .acknowledge)
  #expect(try e.delivery.state().landing == nil)
  try await e.delivery.sync()
  try await e.delivery.sync()
  #expect(try e.delivery.state().landing == good.bytes.part(86, 102))
}

@Test func unauthenticatedContentNeverAcknowledged() async throws {
  let e = try Exchange()
  e.notes = try [changed(e.note(), 200), e.note()]
  try await e.delivery.sync()
  #expect(!e.calls.contains(.acknowledge))
  e.now += 2
  try await e.delivery.sync()
  #expect(try e.delivery.state().landing != nil)
  #expect(e.calls.filter { $0 == .acknowledge }.count == 1)
}

@Test func correctedClockRestoresWork() async throws {
  var ledger = Ledger()
  ledger.landings = [500, 501, 502]
  ledger.retryAt = 500
  ledger.purge(100)
  #expect(ledger.retryAt == 0 && ledger.landings.isEmpty)
  let e = try Exchange()
  e.now += 3600
  try e.delivery.send("fixture")
  e.now -= 3600
  e.notes = try [e.note()]
  try await e.delivery.sync()
  #expect(try e.delivery.state().landing != nil)
}

@Test func invitingMacCancelsOnRelay() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: dir) }
  let d = try Delivery(directory: dir, keys: MemoryKeys())
  _ = try d.invite()
  var cancelled = false
  d.cancel = { job in
    let now = UInt64(Date().timeIntervalSince1970)
    let signed = try? job.sign(.challenge(now: now), now: now)
    cancelled = signed?.bytes[22] == RelayOperation.cancel.rawValue
  }
  try d.revoke()
  #expect(cancelled)
  _ = try d.invite()
  d.post = { _ in throw RelayFailure.offline }
  try d.revoke()
  _ = try d.invite()
}

@Test func cancelledClaimsAndLostRelay() async throws {
  guard let address = ProcessInfo.processInfo.environment["PAPER_TEST_RELAY"] else { return }
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  func mac() throws -> Delivery {
    try Delivery(
      directory: root.appendingPathComponent(UUID().uuidString), keys: MemoryKeys(),
      address: address)
  }
  for scenario in 0..<3 {
    let inviter = try mac()
    let invite = try inviter.invite()
    if scenario != 1 { try await inviter.sync() }
    if scenario == 2 {
      let first = try mac()
      try first.join(invite)
      try await first.sync()
    }
    let other = try mac()
    try other.join(invite)
    if scenario != 0 { try await other.sync() }
    try other.revoke()
    try await other.sync()
    #expect(try other.state().link == .empty)
    if try other.state().link == .empty { _ = try other.invite() }
  }
  let e = try Exchange()
  e.now = UInt64(Date().timeIntervalSince1970)
  e.delivery.post = try Relay(address).post
  try await e.delivery.sync()
  #expect(try e.delivery.state().link == .blocked)
  try e.delivery.revoke()
  try await e.delivery.sync()
  #expect(try e.delivery.state().link == .empty)
}

@Test func challengeFailuresDoNotEndFriendships() async throws {
  let e = try Exchange()
  e.delivery.post = { _ in try .result(.fetch, status: 1) }
  try await e.delivery.sync()
  #expect(try e.delivery.state().link == .active)
  e.now += 60
  let now = e.now
  e.delivery.post = { frame in
    if frame.kind == .challengeRequest { return try .challenge(now: now) }
    return try .result(.fetch, status: 3)
  }
  try await e.delivery.sync()
  #expect(try e.delivery.state().link == .active)
  try e.delivery.revoke()
  e.delivery.post = { _ in try .result(.fetch, status: 1) }
  try await e.delivery.sync()
  #expect(try e.delivery.state().removalPending)
}

@Test func correctedRetryRestoresFetching() async throws {
  let e = try Exchange()
  e.now += 3600
  e.malformed = true
  try await e.delivery.sync()
  e.malformed = false
  e.now -= 3600
  e.notes = try [e.note()]
  try await e.delivery.sync()
  #expect(try e.delivery.state().landing != nil)
}

@Test func expiredAcknowledgementClearsWaiting() async throws {
  let e = try Exchange()
  e.notes = [try e.note()]
  e.replies[.acknowledge] = [2]
  try await e.delivery.sync()
  #expect(try e.delivery.state().waiting)
  e.now += 604800
  try await e.delivery.sync()
  #expect(try !e.delivery.state().waiting)
}

@Test func silentRelayStopsAfterOneTimeout() async throws {
  guard let address = ProcessInfo.processInfo.environment["PAPER_TEST_SILENT"] else { return }
  let e = try Exchange()
  e.notes = [try e.note()]
  e.replies[.acknowledge] = [2]
  try await e.delivery.sync()
  e.now += 60
  try e.delivery.send("fixture")
  let relay = try Relay(address)
  var posts = 0
  e.delivery.post = { frame in
    posts += 1
    return try await relay.post(frame)
  }
  let start = ContinuousClock.now
  try await e.delivery.sync()
  #expect(start.duration(to: .now) < .seconds(5))
  #expect(posts == 1)
}

@Test(arguments: [3600, 86400]) func clockAheadKeepsOrder(offset: UInt64) async throws {
  let e = try Exchange()
  let base = e.now
  e.now += offset
  try e.delivery.send("fixture")
  e.now = base
  try e.delivery.send("fixture")
  e.now += 1
  try e.delivery.send("fixture")
  var sent = [UInt64]()
  let post = e.delivery.post
  e.delivery.post = { frame in
    if frame.kind == .request && frame.bytes[22] == RelayOperation.enqueue.rawValue {
      sent.append(frame.bytes.number(172) - base)
    }
    return try await post(frame)
  }
  try await e.delivery.sync()
  try await e.delivery.sync()
  #expect(sent == [0, 1])
  #expect(try e.delivery.state().heldByClock == 1)
  #expect(try !e.delivery.state().retrying)
  e.now = base + offset - 120
  try await e.delivery.sync()
  #expect(sent == [0, 1, offset])
  #expect(try e.delivery.state().heldByClock == 0)
}

@Test func suspendedReadsAndRecovers() async throws {
  let e = try Exchange()
  e.notes = [try e.note()]
  try await e.delivery.sync()
  let id = try #require(e.delivery.state().landing)
  e.replies = [.enqueue: [1], .fetch: [1, 1]]
  try e.delivery.send("fixture")
  try await e.delivery.sync()
  #expect(try e.delivery.state().link == .blocked)
  #expect(try e.delivery.state().landing == id)
  let count = e.calls.count
  e.now += 59
  try await e.delivery.sync()
  #expect(e.calls.count == count)
  e.now += 1
  try await e.delivery.sync()
  #expect(try e.delivery.state().link == .active)
  #expect(Array(e.calls.dropFirst(count)) == [.fetch])
  try await e.delivery.sync()
  #expect(try e.delivery.state().sent)
}

@Test func suspendedNotesRemainReadable() async throws {
  let e = try Exchange()
  e.notes = [try e.note()]
  try await e.delivery.sync()
  let id = try #require(e.delivery.state().landing)
  try e.delivery.landed(id)
  e.replies[.fetch] = [1, 1, 1, 1]
  try await e.delivery.sync()
  _ = try e.delivery.read(id)
  try e.delivery.dismiss(id)
  e.now += 60
  try await e.delivery.sync()
  #expect(try e.delivery.state().link == .blocked)
  #expect(throws: PaperError.invalidState) { try e.delivery.send("fixture") }
}

@Test func rejectedActiveRemovalRetries() async throws {
  let e = try Exchange()
  try e.delivery.revoke()
  e.replies[.revoke] = [1, 1, 1]
  try await e.delivery.sync()
  try await e.delivery.sync()
  #expect(e.calls == [.revoke])
  e.now += 2
  try await e.delivery.sync()
  #expect(e.calls == [.revoke, .revoke])
  e.now += 604798
  try await e.delivery.sync()
  #expect(e.calls.count == 2)
}

@Test func failureSkipsOldRemovalUntilNextSync() async throws {
  let e = try Exchange()
  try e.delivery.revoke()
  _ = try e.delivery.invite()
  var calls = 0
  e.delivery.post = { _ in
    calls += 1
    throw RelayFailure.offline
  }
  try await e.delivery.sync()
  #expect(calls == 1)
  #expect(try e.delivery.state().removalPending)
  try await e.delivery.sync()
  #expect(calls == 2)
}

@Test func rejectedSendStillFetches() async throws {
  let e = try Exchange()
  try e.delivery.send("fixture")
  e.notes = [try e.note()]
  e.replies[.enqueue] = [1]
  try await e.delivery.sync()
  #expect(try e.delivery.state().landing != nil)
}

@Test(arguments: [604800, 604921]) func expiredDuringUpload(seconds: UInt64) async throws {
  let e = try Exchange()
  try e.delivery.send("fixture")
  e.duringUpload = { [unowned e] in
    e.now += seconds
    _ = try e.delivery.state()
  }
  try await e.delivery.sync()
  let state = try e.delivery.state()
  #expect(state.link == .active && !state.waiting && !state.sent)
  #expect(e.calls.contains(.fetch))
}
