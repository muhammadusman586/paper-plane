import Foundation

extension Frame {
  public var friendshipID: Data? {
    switch kind {
    case .invite, .claim, .confirmation: return bytes.part(21, 37)
    case .challenge, .result: return nil
    default: return bytes.part(5, 21)
    }
  }

  public static func result(_ op: RelayOperation, status: UInt8, body: Data = Data()) throws
    -> Frame
  {
    try requireWire(body.count <= 4087)
    return try Frame(
      Kind.result.prefix + Data([op.rawValue, status]) + integer(UInt16(body.count)) + body)
  }

  public static func challenge(now: UInt64) throws -> Frame {
    try requireWire(now <= UInt64.max - 60)
    return try Frame(Kind.challenge.prefix + randomBytes() + integer(now + 60))
  }

  public func verifyRequest(_ request: Frame, challenge: Frame, keys: Data, now: UInt64) throws {
    guard request.environment == environment, challenge.environment == environment,
      kind == .challengeRequest, challenge.kind == .challenge, request.kind == .request,
      bytes.part(5, 23) == request.bytes.part(5, 23), challenge.bytes == request.bytes.part(23, 68),
      let op = RelayOperation(rawValue: bytes[22])
    else { throw PaperError.authentication }
    try challenge.current(now)
    let body = request.bytes.part(70, request.bytes.count - 64)
    switch op {
    case .register:
      guard body.suffix(64) == keys else { throw PaperError.authentication }
      let start = body.number(32)
      guard body.number(40) > now, start <= now || start - now <= 120 else {
        throw PaperError.expired
      }
    case .claim, .confirm:
      let offset = op == .claim ? 117 : 53
      guard body.part(offset, offset + 64) == keys else { throw PaperError.authentication }
      try Frame(body, environment: environment).current(now)
    case .enqueue:
      guard body.part(22, 54) == keys.hash256 else { throw PaperError.authentication }
      try Frame(body, environment: environment).current(now)
    case .approve: try Frame(body, environment: environment).verifySignature(keys: keys)
    default: break
    }
    try request.verifySignature(keys: keys)
  }

  public func verifyRevocation(friend: Data, a: Data, b: Data) throws {
    guard kind == .revocation, friend == friendshipID, a == bytes.part(22, 86),
      b == bytes.part(86, 150)
    else { throw PaperError.authentication }
    try verifySignature(keys: bytes[21] == 0 ? a : b)
  }
}

extension PaperClient {
  public func challengeRequest(_ op: RelayOperation, for id: Data) throws -> Frame {
    let p = try load(id)
    guard p.identity != nil else { throw PaperError.invalidState }
    return try Frame(
      Kind.challengeRequest.prefix(environment) + id + Data([p.role, op.rawValue]),
      environment: environment)
  }

  public func sign(_ request: Frame, challenge: Frame, note: Frame? = nil) throws -> Frame {
    guard request.environment == environment, challenge.environment == environment,
      request.kind == .challengeRequest, challenge.kind == .challenge,
      let id = request.friendshipID,
      let op = RelayOperation(rawValue: request.bytes[22])
    else { throw PaperError.malformed }
    try challenge.checkSigningTime(clock())
    let p = try load(id)
    guard p.role == request.bytes[21], p.identity != nil else { throw PaperError.invalidState }
    let body: Data
    switch op {
    case .register where p.phase == .invited: body = p.registration
    case .claim: body = try resume(id, kind: .claim).bytes
    case .confirm: body = try resume(id, kind: .confirmation).bytes
    case .approve: body = try resume(id, kind: .approval).bytes
    case .status: body = Data()
    case .cancel where p.phase != .active: body = Data()
    case .fetch where p.phase == .active: body = Data()
    case .enqueue, .acknowledge:
      guard p.phase == .active, let note, note.kind == .note, note.friendshipID == id,
        let remote = p.remote
      else { throw PaperError.invalidState }
      let d = note.bytes
      try note.current(clock())
      let local = try p.local.keys
      let sending = op == .enqueue
      guard sending == (d[21] == p.role), d.part(22, 54) == (sending ? local : remote).hash256,
        d.part(54, 86) == (sending ? remote : local).hash256
      else { throw PaperError.authentication }
      if sending {
        body = d
      } else {
        return try sign(
          request, challenge: challenge, direction: d[21], messageID: d.part(86, 102),
          digest: d.hash256)
      }
    default: throw PaperError.invalidState
    }
    return try signedRequest(request, challenge, body, p)
  }

  private func signedRequest(_ request: Frame, _ challenge: Frame, _ body: Data, _ p: Pair) throws
    -> Frame
  {
    let header = Kind.request.prefix(environment) + request.bytes.part(5, 23) + challenge.bytes
    return try p.local.signed(header + integer(UInt16(body.count)) + body)
  }

  public func sign(
    _ request: Frame, challenge: Frame, direction: UInt8, messageID: Data, digest: Data
  ) throws -> Frame {
    guard request.environment == environment, challenge.environment == environment,
      request.kind == .challengeRequest,
      request.bytes[22] == RelayOperation.acknowledge.rawValue,
      let id = request.friendshipID, challenge.kind == .challenge, messageID.count == 16,
      digest.count == 32
    else { throw PaperError.malformed }
    let p = try load(id)
    guard p.phase == .active, request.bytes[21] == p.role, direction == 1 - p.role,
      let expiry = try inbox.expiry(friend: id, direction: direction, id: messageID, digest: digest)
    else { throw PaperError.invalidState }
    let now = clock()
    try challenge.checkSigningTime(now)
    guard now < expiry else { throw PaperError.expired }
    return try signedRequest(request, challenge, Data([direction]) + messageID + digest, p)
  }
}
