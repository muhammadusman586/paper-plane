import Foundation
import Testing

@testable import PaperCrypto

final class Device {
  var now: UInt64 = 1_700_000_000
  let keys = MemoryKeys()
  let inbox = MemoryInbox()
  var client: PaperClient { PaperClient(keys: keys, inbox: inbox, clock: { self.now }) }
}

struct Friends {
  let a = Device(), b = Device()
  let invite: Frame, id: Data, claim: Frame, confirmation: Frame, approvalA: Frame,
    approvalB: Frame, status: Frame

  init(activate: Bool = true) throws {
    invite = try a.client.invite()
    id = try #require(invite.friendshipID)
    claim = try b.client.claim(invite)
    confirmation = try a.client.confirm(claim)
    try b.client.accept(confirmation)
    approvalA = try a.client.approve(id, matching: b.client.fingerprint(id))
    approvalB = try b.client.approve(id, matching: a.client.fingerprint(id))
    let pair = Data([3]) + invite.bytes.part(5, 117) + claim.bytes + confirmation.bytes
    status = try Frame.result(.status, status: 0, body: pair + approvalA.bytes + approvalB.bytes)
    if activate {
      try a.client.activate(id, status: status)
      try b.client.activate(id, status: status)
    }
  }
}

func changed(_ frame: Frame, _ position: Int) throws -> Frame {
  var data = frame.bytes
  data[position] ^= 1
  return try Frame(data)
}

@Test func resumeAndActivateOnlyOnce() throws {
  let f = try Friends(activate: false)
  let id = f.id
  #expect(try Frame(invite: #require(f.invite.inviteString)) == f.invite)
  #expect(try f.a.client.resume(id, kind: .confirmation) == f.confirmation)
  #expect(try f.b.client.resume(id, kind: .claim) == f.claim)
  #expect(try f.a.client.resume(id, kind: .approval) == f.approvalA)
  #expect(throws: PaperError.duplicate) { try f.b.client.claim(f.invite) }
  #expect(throws: PaperError.invalidState) { try f.a.client.confirm(f.claim) }
  #expect(throws: PaperError.invalidState) { try f.a.client.seal("hold", for: id) }
  var half = f.status.bytes
  half[9] = 2
  half.replaceSubrange(764..., with: Data(count: 118))
  #expect(throws: PaperError.invalidState) { try f.a.client.activate(id, status: Frame(half)) }
  try f.a.client.activate(id, status: f.status)
  try f.b.client.activate(id, status: f.status)
  #expect(try f.a.client.load(id).secret == nil)
  #expect(throws: PaperError.invalidState) { try f.a.client.activate(id, status: f.status) }
  #expect(throws: PaperError.duplicate) { try f.b.client.claim(f.invite) }
  let outsider = Device()
  let later = try outsider.client.claim(f.invite)
  #expect(throws: PaperError.invalidState) { try f.a.client.confirm(later) }
}

@Test func expiryAndClockBoundaries() throws {
  let a = Device()
  let b = Device()
  let i = try a.client.invite()
  let id = try #require(i.friendshipID)
  #expect(try a.client.resume(id, kind: .invite) == i)
  b.now = a.now - 121
  #expect(throws: PaperError.expired) { try b.client.claim(i) }
  b.now = a.now + 600
  #expect(throws: PaperError.expired) { try b.client.claim(i) }
  b.now = a.now - 120
  let claim = try b.client.claim(i)
  a.now += 600
  #expect(throws: PaperError.expired) { try a.client.confirm(claim) }
  a.now -= 1
  #expect(throws: PaperError.invalidState) { try a.client.confirm(claim) }
  let f = try Friends(activate: false)
  f.a.now += 600
  #expect(throws: PaperError.expired) { try f.a.client.activate(f.id, status: f.status) }
  #expect(try f.a.client.resume(f.id, kind: .revocation).kind == .revocation)
}

@Test func alteredPairingBurnsInvite() throws {
  let a = Device()
  let b = Device()
  let i = try a.client.invite()
  let claim = try b.client.claim(i)
  #expect(throws: PaperError.authentication) { try a.client.confirm(changed(claim, 261)) }
  #expect(throws: PaperError.invalidState) { try a.client.confirm(claim) }
  let next = try a.client.invite()
  let c = try a.client.confirm(b.client.claim(next))
  #expect(throws: PaperError.authentication) { try b.client.accept(changed(c, 261)) }
  #expect(throws: PaperError.invalidState) { try b.client.accept(c) }
  let id = try #require(next.friendshipID)
  #expect(throws: PaperError.authentication) { try a.client.approve(id, matching: Data(count: 32)) }
  let f = try Friends(activate: false)
  #expect(throws: PaperError.authentication) {
    try f.a.client.activate(f.id, status: changed(f.status, 881))
  }
  #expect(throws: PaperError.invalidState) { try f.a.client.activate(f.id, status: f.status) }
}

@Test func cancellationAndRevocation() throws {
  let f = try Friends()
  let i = try f.a.client.invite()
  let id = try #require(i.friendshipID)
  try f.a.client.cancel(id)
  #expect(throws: PaperError.invalidState) { try f.a.client.confirm(f.b.client.claim(i)) }
  let n = try f.a.client.seal("pending", for: f.id)
  let r = try f.b.client.revoke(f.id)
  let a = f.invite.bytes.part(53, 117)
  let b = f.claim.bytes.part(117, 181)
  try r.verifyRevocation(friend: f.id, a: a, b: b)
  #expect(throws: PaperError.authentication) { try r.verifyRevocation(friend: f.id, a: b, b: a) }
  #expect(throws: PaperError.authentication) {
    try changed(r, 213).verifyRevocation(friend: f.id, a: a, b: b)
  }
  #expect(try f.b.client.resume(f.id, kind: .revocation) == r)
  #expect(try f.b.client.load(f.id).identity == nil)
  #expect(throws: PaperError.invalidState) { try f.b.client.seal("blocked", for: f.id) }
  #expect(throws: PaperError.authentication) { try f.b.client.receive(n, from: f.id) }
}

@Test func damagedSavedClaimFailsClosed() throws {
  let a = Device()
  let b = Device()
  let invite = try a.client.invite()
  let id = try #require(invite.friendshipID)
  let confirmation = try a.client.confirm(b.client.claim(invite))
  var damaged = try b.client.load(id)
  damaged.claim = Data(count: 3)
  try b.client.save(damaged)
  #expect(throws: PaperError.malformed) { try b.client.accept(confirmation) }
}

@Test func unrelatedStatusPreservesApproval() throws {
  let other = try Friends()
  for state: UInt8 in [3, 4] {
    let f = try Friends(activate: false)
    let saved = f.a.keys.load(f.id)
    var data = other.status.bytes
    data[9] = state
    let status = try Frame(data)
    #expect(throws: PaperError.authentication) { try f.a.client.activate(f.id, status: status) }
    #expect(f.a.keys.load(f.id) == saved)
    try f.a.client.activate(f.id, status: f.status)
  }
}

@Test func failedClaimAndClaimantCancellationSaveRevocations() throws {
  let a = Device()
  let b = Device()
  let invite = try a.client.invite()
  let id = try #require(invite.friendshipID)
  let claim = try b.client.claim(invite)
  #expect(throws: PaperError.authentication) { try a.client.confirm(changed(claim, 261)) }
  try b.client.cancel(id)
  for device in [a, b] {
    #expect(try device.client.load(id).identity == nil)
    let frame = try device.client.resume(id, kind: .revocation)
    try frame.verifyRevocation(
      friend: id, a: invite.bytes.part(53, 117), b: claim.bytes.part(117, 181))
  }
}

@Test func confirmedCancellationSavesRevocation() throws {
  let a = Device()
  let b = Device()
  let invite = try a.client.invite()
  let id = try #require(invite.friendshipID)
  let claim = try b.client.claim(invite)
  _ = try a.client.confirm(claim)
  try a.client.cancel(id)
  let frame = try a.client.resume(id, kind: .revocation)
  try frame.verifyRevocation(
    friend: id, a: invite.bytes.part(53, 117), b: claim.bytes.part(117, 181))
}
