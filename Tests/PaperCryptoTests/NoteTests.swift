import Foundation
import Testing

@testable import PaperCrypto

@Test func notesAreBoundAndDeduplicated() throws {
  let f = try Friends()
  let other = try Friends()
  let first = try f.a.client.seal("A", for: f.id)
  let second = try f.a.client.seal("B", for: f.id)
  #expect(first.bytes.count == 1192)
  for index in [5, 21, 22, 54, 86, 118, 150, 1191] {
    #expect(throws: (any Error).self) { try f.b.client.receive(changed(first, index), from: f.id) }
  }
  #expect(throws: PaperError.authentication) { try other.b.client.receive(first, from: other.id) }
  #expect(throws: PaperError.authentication) { try f.a.client.receive(first, from: f.id) }
  #expect(try f.b.client.receive(second, from: f.id) == "B")
  #expect(try f.b.client.receive(first, from: f.id) == "A")
  #expect(throws: PaperError.duplicate) { try f.b.client.receive(first, from: f.id) }
  let answer = try f.b.client.seal("🍵", for: f.id)
  #expect(try f.a.client.receive(answer, from: f.id) == "🍵")
}

@Test func limitsAndExpiry() throws {
  let f = try Friends()
  for bad in [
    "", String(repeating: "x", count: 121), "a" + String(repeating: "\u{301}", count: 512),
  ] {
    #expect(throws: PaperError.malformed) { try f.a.client.seal(bad, for: f.id) }
  }
  let n = try f.a.client.seal(String(repeating: "a", count: 120), for: f.id, lifetime: 1)
  f.b.now += 1
  #expect(throws: PaperError.expired) { try f.b.client.receive(n, from: f.id) }
  #expect(throws: PaperError.malformed) { try f.a.client.seal("a", for: f.id, lifetime: 604801) }
  f.b.keys.remove(f.id)
  #expect(throws: PaperError.invalidState) { try f.b.client.seal("lost", for: f.id) }
}

@Test func invalidAuthenticatedBody() throws {
  let f = try Friends()
  let n = try f.a.client.seal("a", for: f.id)
  let p = try f.a.client.load(f.id)
  for prefix: [UInt8] in [[0, 0], [0, 1, 255], [0, 1, 97, 1], [4, 1]] {
    let malformed = try p.local.seal(
      Data(prefix) + Data(count: 1026 - prefix.count), header: n.bytes.part(0, 118),
      peer: #require(p.remote))
    #expect(throws: PaperError.malformed) { try f.b.client.receive(malformed, from: f.id) }
  }
  #expect(try f.b.client.receive(n, from: f.id) == "a")
}

@Test func signedRequestsRequireTheRightChallengeAndInbox() throws {
  let f = try Friends()
  let n = try f.a.client.seal("note", for: f.id)
  let a = f.invite.bytes.part(53, 117)
  let b = f.claim.bytes.part(117, 181)
  let q = try f.a.client.challengeRequest(.enqueue, for: f.id)
  let c = try Frame.challenge(now: f.a.now)
  let send = try f.a.client.sign(q, challenge: c, note: n)
  try q.verifyRequest(send, challenge: c, keys: a, now: f.a.now)
  #expect(throws: PaperError.authentication) {
    try q.verifyRequest(send, challenge: c, keys: b, now: f.a.now)
  }
  #expect(throws: PaperError.authentication) {
    try q.verifyRequest(send, challenge: changed(c, 10), keys: a, now: f.a.now)
  }
  #expect(throws: PaperError.expired) {
    try q.verifyRequest(send, challenge: c, keys: a, now: f.a.now + 60)
  }
  #expect(throws: PaperError.authentication) {
    try q.verifyRequest(changed(send, send.bytes.count - 1), challenge: c, keys: a, now: f.a.now)
  }
  let ack = try f.b.client.challengeRequest(.acknowledge, for: f.id)
  let other = try Frame.challenge(now: f.b.now)
  #expect(throws: PaperError.invalidState) { try f.b.client.sign(ack, challenge: other, note: n) }
  _ = try f.b.client.receive(n, from: f.id)
  let signed = try f.b.client.sign(ack, challenge: other, note: n)
  try ack.verifyRequest(signed, challenge: other, keys: b, now: f.b.now)
}

@Test func duplicateIDCannotReplaceTheOriginal() throws {
  let f = try Friends()
  let original = try f.a.client.seal("a", for: f.id)
  let sender = try f.a.client.load(f.id)
  let revised = try sender.local.seal(
    Data([0, 1, 98]) + Data(count: 1023), header: original.bytes.part(0, 118),
    peer: #require(sender.remote))
  #expect(try f.b.client.receive(original, from: f.id) == "a")
  #expect(throws: PaperError.duplicate) { try f.b.client.receive(revised, from: f.id) }
  let ack = try f.b.client.challengeRequest(.acknowledge, for: f.id)
  #expect(throws: PaperError.invalidState) {
    try f.b.client.sign(ack, challenge: Frame.challenge(now: f.b.now), note: revised)
  }
}

@Test func failedInboxWritesDoNotAuthorizeDeletion() throws {
  final class FullInbox: Inbox {
    func expiry(friend: Data, direction: UInt8, id: Data, digest: Data) -> UInt64? { nil }
    func insert(friend: Data, direction: UInt8, id: Data, frame: Data, expires: UInt64) throws {
      throw PaperError.storage
    }
  }
  let f = try Friends()
  let note = try f.a.client.seal("retry", for: f.id)
  let blocked = PaperClient(keys: f.b.keys, inbox: FullInbox(), clock: { f.b.now })
  #expect(throws: PaperError.storage) { try blocked.receive(note, from: f.id) }
  let ack = try blocked.challengeRequest(.acknowledge, for: f.id)
  #expect(throws: PaperError.invalidState) {
    try blocked.sign(ack, challenge: Frame.challenge(now: f.b.now), note: note)
  }
  #expect(try f.b.client.receive(note, from: f.id) == "retry")
}

@Test func retryAcknowledgementWithoutCiphertext() throws {
  final class DigestInbox: Inbox {
    var record: (Data, UInt8, Data, Data, UInt64)?
    func expiry(friend: Data, direction: UInt8, id: Data, digest: Data) -> UInt64? {
      guard let (f, d, m, h, expiry) = record, f == friend, d == direction, m == id, h == digest
      else { return nil }
      return expiry
    }
    func insert(friend: Data, direction: UInt8, id: Data, frame: Data, expires: UInt64) {
      record = (friend, direction, id, frame.hash256, expires)
    }
  }
  let f = try Friends()
  let inbox = DigestInbox()
  func client() -> PaperClient { PaperClient(keys: f.b.keys, inbox: inbox, clock: { f.b.now }) }
  let ask = try client().challengeRequest(.acknowledge, for: f.id)
  func retry(_ message: Data, _ digest: Data, direction: UInt8 = 0) throws -> Frame {
    let challenge = try Frame.challenge(now: f.b.now)
    let signed = try client().sign(
      ask, challenge: challenge, direction: direction, messageID: message, digest: digest)
    try ask.verifyRequest(
      signed, challenge: challenge, keys: f.claim.bytes.part(117, 181), now: f.b.now)
    return signed
  }
  do {
    let note = try f.a.client.seal("retry", for: f.id, lifetime: 5)
    #expect(throws: PaperError.invalidState) {
      try retry(note.bytes.part(86, 102), note.bytes.hash256)
    }
    _ = try client().receive(note, from: f.id)
  }
  let (_, _, message, digest, expiry) = try #require(inbox.record)
  for _ in 0..<2 {
    let signed = try retry(message, digest)
    #expect(signed.bytes.part(70, 119) == Data([0]) + message + digest)
  }
  #expect(throws: (any Error).self) { try retry(message, digest, direction: 1) }
  #expect(throws: (any Error).self) { try retry(Data(count: 16), digest) }
  #expect(throws: (any Error).self) { try retry(message, Data(count: 32)) }
  f.b.now = expiry
  #expect(throws: PaperError.expired) { try retry(message, digest) }
}
