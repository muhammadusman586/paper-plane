import Foundation

struct Pair: Codable {
  enum Phase: String, Codable {
    case invited, claimed, confirmed, approved, active, burned, revoked
  }
  let role: UInt8
  var identity: Identity?
  let registration: Data
  var secret: Data?
  var phase: Phase
  var challenge: Data?
  var claim: Data?
  var confirmation: Data?
  var approval: Data?
  var remote: Data?
  var revocation: Data?
  var wireEnvironment: UInt8?
  var environment: UInt8 { wireEnvironment ?? 0 }

  var id: Data { registration.part(16, 32) }
  var a: Data { registration.part(48, 112) }
  var b: Data {
    get throws {
      guard let remote else { throw PaperError.invalidState }
      return role == 0 ? remote : try local.keys
    }
  }
  var local: Identity {
    get throws {
      guard let identity else { throw PaperError.invalidState }
      return identity
    }
  }
  var psk: Data {
    get throws {
      guard let secret else { throw PaperError.invalidState }
      return secret
    }
  }
  var fingerprint: Data {
    get throws {
      guard let claim, let confirmation else { throw PaperError.invalidState }
      let transcript = try Data([80, 80, 1, environment, 4]) + registration + b
      return (transcript + claim + confirmation).hash256
    }
  }
  mutating func erasePending() {
    secret = nil
    challenge = nil
    claim = nil
    confirmation = nil
    approval = nil
  }
}

public final class PaperClient {
  let environment: UInt8
  let store: KeyStorage
  let inbox: Inbox
  let clock: () -> UInt64

  public init(keys: KeyStorage, inbox: Inbox, environment: UInt8 = 0, clock: @escaping () -> UInt64)
  {
    self.environment = environment
    store = keys
    self.inbox = inbox
    self.clock = clock
  }

  func save(_ pair: Pair) throws {
    try store.save(PropertyListEncoder().encode(pair), for: pair.id)
  }

  func load(_ id: Data) throws -> Pair {
    guard id.count == 16, let data = try store.load(id) else { throw PaperError.invalidState }
    let p = try PropertyListDecoder().decode(Pair.self, from: data)
    guard p.environment == environment, p.registration.count == 112, p.id == id, p.role < 2 else {
      throw PaperError.storage
    }
    if let claim = p.claim { try Frame.nested(claim, .claim, environment) }
    if let confirmation = p.confirmation {
      try Frame.nested(confirmation, .confirmation, environment)
    }
    if let approval = p.approval { try Frame.nested(approval, .approval, environment) }
    if p.phase == .active {
      guard p.remote?.count == 64, p.identity != nil else { throw PaperError.storage }
    } else if p.phase != .burned && p.phase != .revoked {
      guard p.secret?.count == 32 else { throw PaperError.storage }
      let now = clock()
      let start = p.registration.number(32)
      guard now < p.registration.number(40), start <= now || start - now <= 120 else {
        try burn(p)
        throw PaperError.expired
      }
    }
    return p
  }

  func burn(_ p: Pair) throws {
    var ended = p
    if p.remote != nil {
      ended.revocation = try Self.revocation(p).bytes
    }
    ended.phase = .burned
    ended.erasePending()
    ended.identity = nil
    try save(ended)
  }

  public func cancel(_ id: Data) throws {
    let p = try load(id)
    guard [.invited, .claimed, .confirmed, .approved].contains(p.phase) else {
      throw PaperError.invalidState
    }
    try burn(p)
  }

  public func invite() throws -> Frame {
    let identity = Identity()
    let id = randomBytes(.bits128)
    let now = clock()
    guard now <= UInt64.max - 600, try store.load(id) == nil else { throw PaperError.invalidState }
    let dates = integer(now) + integer(now + 600)
    let i = try randomBytes(.bits128) + id + dates + identity.keys
    let secret = randomBytes()
    let frame = try Frame(Kind.invite.prefix(environment) + i + secret, environment: environment)
    try save(
      Pair(
        role: 0, identity: identity, registration: i, secret: secret, phase: .invited,
        wireEnvironment: environment))
    return frame
  }

  public func claim(_ invite: Frame) throws -> Frame {
    guard invite.environment == environment, invite.kind == .invite else {
      throw PaperError.malformed
    }
    try invite.current(clock())
    let d = invite.bytes
    let id = d.part(21, 37)
    guard try store.load(id) == nil else { throw PaperError.duplicate }
    let identity = Identity()
    let challenge = randomBytes()
    let i = d.part(5, 117)
    let secret = d.part(117, 149)
    let header = try Kind.claim.prefix(environment) + i + identity.keys + Data([1])
    let a = i.part(48, 112)
    let claim = try identity.seal(challenge, header: header, peer: a, secret: secret)
    try save(
      Pair(
        role: 1, identity: identity, registration: i, secret: secret, phase: .claimed,
        challenge: challenge, claim: claim.bytes, remote: a, wireEnvironment: environment))
    return claim
  }

  public func confirm(_ claim: Frame) throws -> Frame {
    guard claim.environment == environment, claim.kind == .claim else { throw PaperError.malformed }
    var p = try load(claim.bytes.part(21, 37))
    guard p.phase == .invited else { throw PaperError.invalidState }
    let b = claim.bytes.part(117, 181)
    p.remote = b
    guard claim.bytes.part(5, 117) == p.registration,
      let challenge = try? p.local.open(claim, peer: b, secret: p.psk)
    else {
      try burn(p)
      throw PaperError.authentication
    }
    let header = Kind.confirmation.prefix(environment) + claim.bytes.part(5, 181) + Data([0])
    let confirmation = try p.local.seal(challenge, header: header, peer: b, secret: p.psk)
    p.claim = claim.bytes
    p.confirmation = confirmation.bytes
    p.phase = .confirmed
    try save(p)
    return confirmation
  }

  public func accept(_ confirmation: Frame) throws {
    guard confirmation.environment == environment, confirmation.kind == .confirmation else {
      throw PaperError.malformed
    }
    var p = try load(confirmation.bytes.part(21, 37))
    guard p.phase == .claimed else { throw PaperError.invalidState }
    guard confirmation.bytes.part(5, 181) == p.claim?.part(5, 181),
      let echo = try? p.local.open(confirmation, peer: p.a, secret: p.psk), echo == p.challenge
    else {
      try burn(p)
      throw PaperError.authentication
    }
    p.phase = .confirmed
    p.challenge = nil
    p.confirmation = confirmation.bytes
    try save(p)
  }

  public func fingerprint(_ id: Data) throws -> Data { try load(id).fingerprint }

  public func approve(_ id: Data, matching fingerprint: Data) throws -> Frame {
    var p = try load(id)
    guard p.phase == .confirmed else { throw PaperError.invalidState }
    guard try p.fingerprint == fingerprint else {
      try burn(p)
      throw PaperError.authentication
    }
    let signed = try p.local.signed(
      Kind.approval.prefix(environment) + id + Data([p.role]) + fingerprint)
    p.approval = signed.bytes
    p.phase = .approved
    try save(p)
    return signed
  }

  public func activate(_ id: Data, status: Frame) throws {
    var p = try load(id)
    guard p.phase == .approved, status.environment == environment, status.kind == .result,
      status.bytes[5] == RelayOperation.status.rawValue, status.bytes[6] == 0
    else { throw PaperError.invalidState }
    let d = status.bytes
    guard d.part(10, 122) == p.registration else { throw PaperError.authentication }
    guard d[9] == 3 else {
      if d[9] == 4 { try burn(p) }
      throw PaperError.invalidState
    }
    do {
      guard d.part(122, 384) == p.claim,
        d.part(384, 646) == p.confirmation
      else { throw PaperError.authentication }
      let hash = try p.fingerprint
      for (role, start) in [646, 764].enumerated() {
        let a = try Frame(d.part(start, start + 118), environment: environment)
        guard a.bytes.part(22, 54) == hash, role != Int(p.role) || a.bytes == p.approval else {
          throw PaperError.authentication
        }
        try a.verifySignature(keys: role == 0 ? p.a : p.b)
      }
    } catch {
      try burn(p)
      throw PaperError.authentication
    }
    p.phase = .active
    p.erasePending()
    try save(p)
  }

  public func resume(_ id: Data, kind: Kind) throws -> Frame {
    let p = try load(id)
    let data: Data?
    switch kind {
    case .invite where p.phase == .invited:
      data = try Kind.invite.prefix(environment) + p.registration + p.psk
    case .claim where p.role == 1: data = p.claim
    case .confirmation where p.role == 0: data = p.confirmation
    case .approval: data = p.approval
    case .revocation: data = p.revocation
    default: throw PaperError.invalidState
    }
    guard let data else { throw PaperError.invalidState }
    return try Frame(data, environment: environment)
  }

  static func revocation(_ p: Pair) throws -> Frame {
    try p.local.signed(Kind.revocation.prefix(p.environment) + p.id + Data([p.role]) + p.a + p.b)
  }

  public func revoke(_ id: Data) throws -> Frame {
    var p = try load(id)
    guard p.phase == .active else { throw PaperError.invalidState }
    let frame = try Self.revocation(p)
    p.phase = .revoked
    p.identity = nil
    p.revocation = frame.bytes
    try save(p)
    return frame
  }
}
