import Foundation
import Testing

@testable import PaperCrypto

private let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/v1")

private struct Example: Codable {
  let file: String
  let length: Int
  let sha256: String
  let type: UInt8?
  let signer: String?
  let signedLength: Int?
  let signedSHA256: String?
}

private func hex(_ data: Data) -> String {
  data.map { String(format: "%02x", $0) }.joined()
}

private func examples() throws -> [String: Data] {
  let a = Device()
  let b = Device()
  let invite = try a.client.invite()
  let id = try #require(invite.friendshipID)
  var samples = ["invite": invite.bytes]
  let keysA = invite.bytes.part(53, 117)
  func request(_ client: PaperClient, _ op: RelayOperation, _ keys: Data, _ note: Frame? = nil)
    throws
  {
    let start = try client.challengeRequest(op, for: id)
    let challenge = try Frame.challenge(now: a.now)
    let signed = try client.sign(start, challenge: challenge, note: note)
    try start.verifyRequest(signed, challenge: challenge, keys: keys, now: a.now)
    let name = String(describing: op)
    samples["ask-" + name] = start.bytes
    samples["challenge-" + name] = challenge.bytes
    samples["request-" + name] = signed.bytes
  }
  try request(a.client, .register, keysA)
  try request(a.client, .cancel, keysA)
  let claim = try b.client.claim(invite)
  let keysB = claim.bytes.part(117, 181)
  try request(b.client, .claim, keysB)
  let confirmation = try a.client.confirm(claim)
  try request(a.client, .confirm, keysA)
  try b.client.accept(confirmation)
  let approvalA = try a.client.approve(id, matching: b.client.fingerprint(id))
  let approvalB = try b.client.approve(id, matching: a.client.fingerprint(id))
  try request(a.client, .approve, keysA)
  try request(b.client, .status, keysB)
  let active = try Frame.result(
    .status, status: 0,
    body: Data([3]) + invite.bytes.part(5, 117) + claim.bytes + confirmation.bytes + approvalA.bytes
      + approvalB.bytes)
  try a.client.activate(id, status: active)
  try b.client.activate(id, status: active)
  let note = try a.client.seal("Fixture only", for: id)
  try request(a.client, .enqueue, keysA, note)
  try request(b.client, .fetch, keysB)
  _ = try b.client.receive(note, from: id)
  try request(b.client, .acknowledge, keysB, note)
  samples["claim"] = claim.bytes
  samples["confirmation"] = confirmation.bytes
  samples["approval-a"] = approvalA.bytes
  samples["approval-b"] = approvalB.bytes
  samples["note"] = note.bytes
  samples["active"] = active.bytes
  samples["fetch"] = try Frame.result(.fetch, status: 0, body: note.bytes).bytes
  samples["empty"] = try Frame.result(.fetch, status: 4).bytes
  samples["revocation"] = try a.client.revoke(id).bytes
  samples["invalid-oversized"] = Data(count: 4097)
  samples["invalid-short"] = Data(note.bytes.dropLast())
  samples["invalid-extra"] = claim.bytes + Data([0])
  return samples
}

@Test func allSignedOperationsAndFrameBoundaries() throws {
  let frames = try examples()
  for (name, d) in frames where !name.hasPrefix("invalid-") {
    _ = try Frame(d)
    _ = try Frame((Data([42]) + d).dropFirst())
    #expect(throws: PaperError.malformed) { try Frame(d + Data([0])) }
    #expect(throws: PaperError.malformed) { try Frame(d.dropLast()) }
    for position in [0, 1, 2, 3, 4] {
      var bad = d
      bad[position] = 255
      #expect(throws: PaperError.malformed) { try Frame(bad) }
    }
  }
  for (name, offset) in [
    ("active", 9), ("active", 6), ("active", 5), ("active", 8), ("request-claim", 22),
    ("request-claim", 68), ("request-claim", 70), ("note", 21), ("approval-a", 21),
  ] {
    var bad = try #require(frames[name])
    bad[offset] = 255
    #expect(throws: PaperError.malformed) { try Frame(bad) }
  }
  let invite = try #require(frames["invite"])
  #expect(throws: PaperError.malformed) { try Frame(invite: invite.urlString + "=") }
  #expect(throws: PaperError.malformed) { try Frame(Data(count: 4097)) }
}

@Test func sharedFixtures() throws {
  let manifest = try Data(contentsOf: folder.appendingPathComponent("manifest.json"))
  let cases = try JSONDecoder().decode([Example].self, from: manifest)
  #expect(cases.count == 42)
  let claim = try Data(contentsOf: folder.appendingPathComponent("claim.bin"))
  let a = claim.part(53, 117)
  let b = claim.part(117, 181)
  for example in cases {
    let d = try Data(contentsOf: folder.appendingPathComponent(example.file))
    #expect(d.count == example.length && hex(d.hash256) == example.sha256)
    guard let type = example.type else {
      #expect(throws: PaperError.malformed) { try Frame(d) }
      continue
    }
    let frame = try Frame(d)
    #expect(frame.kind.rawValue == type)
    if let signer = example.signer {
      let size = try #require(example.signedLength)
      #expect(size == d.count - 64 && hex(d.part(0, size).hash256) == example.signedSHA256)
      try frame.verifySignature(keys: signer == "A" ? a : b)
    }
  }
}
