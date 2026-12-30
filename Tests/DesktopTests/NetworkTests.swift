import Foundation
import Testing
import os

@testable import PaperCrypto
@testable import PaperPlane

@Test func slowConnectionLeavesMailboxUsable() async throws {
  guard let address = ProcessInfo.processInfo.environment["PAPER_TEST_SLOW"] else { return }
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  func probe(_ path: String) async throws -> String {
    let (data, _) = try await URLSession.shared.data(from: URL(string: address + path)!)
    return String(decoding: data, as: UTF8.self)
  }
  let a = Mailbox(directory: root.appendingPathComponent("a"), trial: true, address: address)
  let b = Mailbox(directory: root.appendingPathComponent("b"), trial: true, address: address)
  _ = try await a.load()
  _ = try await b.load()
  _ = try await a.change(.invite)
  guard case .invited(let invite) = try await a.sync().link else { throw PaperError.invalidState }
  _ = try await b.change(.join(invite))
  _ = try await b.sync()
  guard case .compare(let hash) = try await a.sync().link else { throw PaperError.invalidState }
  _ = try await b.sync()
  _ = try await a.change(.approve(hash))
  _ = try await b.change(.approve(hash))
  _ = try await a.sync()
  _ = try await b.sync()
  _ = try await a.sync()
  _ = try await probe("/reset")
  let now = ContinuousClock.now
  for seconds in 0..<14 { _ = try await a.poll(at: now.advanced(by: .seconds(seconds))) }
  #expect(try await probe("/count") == "1")
  _ = try await a.poll(at: now.advanced(by: .seconds(14)))
  #expect(try await probe("/count") == "2")
  #expect(try await probe("/sockets") == "1")
  _ = try await probe("/redirect")
  let refused = try await a.sync()
  #expect(refused.retrying)
  try await Task.sleep(for: .seconds(2))
  try await b.send("fixture")
  _ = try await b.sync()
  let id = try #require(try await a.sync().landing)
  try await a.landed(id)
  _ = try await probe("/delay")
  let pending = Task { try await a.sync() }
  try await Task.sleep(for: .milliseconds(200))
  #expect(try await probe("/count") == "1")
  let start = ContinuousClock.now
  let matches = try await a.read(id) == "fixture"
  #expect(matches)
  try await a.dismiss(id)
  try await a.send("fixture")
  #expect(try await a.load().waiting)
  _ = try await a.change(.cancel)
  #expect(start.duration(to: .now) < .milliseconds(500))
  let after = try await pending.value
  #expect(after.link == .empty)
  #expect(after.landing == nil)
  #expect(!after.waiting)
  _ = try await a.change(.invite)
  _ = try await a.sync()
  let cancel = ContinuousClock.now
  _ = try await a.change(.cancel)
  #expect(cancel.duration(to: .now) < .milliseconds(500))
  try await Task.sleep(for: .milliseconds(2400))
  #expect(try await probe("/cancelled") == "true")
}

private final class SlowVault: KeyStorage, Sendable {
  struct State {
    var marker: Data?
    var slow = false
    var writing = false
  }
  let state = OSAllocatedUnfairLock(initialState: State())
  let started = AsyncStream<Bool>.makeStream()
  struct Overlap: Error {}
  func load(_ id: Data) throws -> Data? {
    try state.withLock {
      if $0.writing { throw Overlap() }
      return $0.marker
    }
  }
  func save(_ value: Data, for id: Data) {
    let slow = state.withLock {
      $0.writing = true
      return $0.slow
    }
    if slow {
      started.continuation.yield(true)
      Thread.sleep(forTimeInterval: 0.08)
    }
    state.withLock {
      $0.writing = false
      $0.marker = value
    }
  }
  func remove(_ id: Data) { state.withLock { $0.marker = nil } }
}

@Test(.timeLimit(.minutes(1))) func mailboxSerializesSlowCommits() async throws {
  guard let address = ProcessInfo.processInfo.environment["PAPER_TEST_RELAY"] else { return }
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let keys = SlowVault()
  let a = Mailbox(directory: root, trial: true, address: address, vault: keys)
  let b = Mailbox(directory: root.appendingPathComponent("other"), trial: true, address: address)
  _ = try await a.load()
  _ = try await b.load()
  _ = try await a.change(.invite)
  guard case .invited(let invite) = try await a.sync().link else { throw PaperError.invalidState }
  _ = try await b.change(.join(invite))
  _ = try await b.sync()
  guard case .compare(let hash) = try await a.sync().link else { throw PaperError.invalidState }
  _ = try await b.sync()
  _ = try await a.change(.approve(hash))
  _ = try await b.change(.approve(hash))
  _ = try await b.sync()
  _ = try await a.sync()
  _ = try await b.sync()
  try await a.send("fixture")
  var writes = keys.started.stream.makeAsyncIterator()
  for _ in 0..<4 {
    keys.state.withLock { $0.slow = true }
    let sync = Task {
      defer { keys.started.continuation.yield(false) }
      return try await a.sync()
    }
    try #require(await writes.next() == true)
    keys.state.withLock { $0.slow = false }
    let state = try await a.load()
    #expect(state.link == .active)
    try await a.send("another")
    _ = try await a.change(.quiet(.max))
    _ = try await a.change(.quiet(nil))
    _ = try await sync.value
    #expect(await writes.next() == false)
  }
  let reopened = try await a.change(.retry)
  #expect(reopened.link == .active && reopened.waiting && reopened.quietUntil == nil)
}
