import CryptoKit
import Foundation

public enum PaperError: Error {
  case malformed, expired, invalidState, authentication, duplicate, storage, mismatch
}

func requireWire(_ test: Bool) throws {
  guard test else { throw PaperError.malformed }
}

extension Data {
  func part(_ a: Int, _ b: Int) -> Data { subdata(in: a..<b) }
  func number(_ index: Int, _ size: Int = 8) -> UInt64 {
    self[index..<(index + size)].reduce(0) { ($0 << 8) | UInt64($1) }
  }
  var hash256: Data { Data(SHA256.hash(data: self)) }
  var urlString: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(
      of: "/", with: "_"
    ).replacingOccurrences(of: "=", with: "")
  }
}

func integer<T: FixedWidthInteger>(_ n: T) -> Data {
  withUnsafeBytes(of: n.bigEndian) { Data($0) }
}

public enum Kind: UInt8, Sendable {
  case invite = 1
  case claim, confirmation
  case approval = 5
  case note, challengeRequest, challenge, request, revocation, result
  var prefix: Data { prefix(0) }
  func prefix(_ environment: UInt8) -> Data { Data([80, 80, 1, environment, rawValue]) }
}

public enum RelayOperation: UInt8, Sendable {
  case register = 1
  case claim, confirm, approve, status, enqueue, fetch, acknowledge, cancel, revoke
  var length: Int {
    switch self {
    case .register: return 112
    case .claim, .confirm: return 262
    case .approve: return 118
    case .enqueue: return 1192
    case .acknowledge: return 49
    default: return 0
    }
  }
}

public struct Frame: Sendable, Equatable {
  public let bytes: Data
  public let kind: Kind

  var environment: UInt8 { bytes[3] }
  public init(_ raw: Data, environment: UInt8 = 0) throws {
    guard (5...4096).contains(raw.count) else { throw PaperError.malformed }
    let d = Data(raw)
    guard let k = Kind(rawValue: d[4]), environment < 2, d.prefix(5) == k.prefix(environment) else {
      throw PaperError.malformed
    }
    bytes = d
    kind = k
    switch k {
    case .invite:
      try requireWire(d.count == 149)
      try Self.registration(d.part(5, 117))
    case .claim, .confirmation:
      try requireWire(d.count == 262 && d[181] == (k == .claim ? 1 : 0))
      try Self.registration(d.part(5, 117))
    case .approval: try requireWire(d.count == 118 && d[21] < 2)
    case .note:
      try requireWire(d.count == 1192 && d[21] < 2)
      let start = d.number(102)
      let end = d.number(110)
      try requireWire(end > start && end - start <= 604800)
    case .challenge: try requireWire(d.count == 45)
    case .revocation: try requireWire(d.count == 214 && d[21] < 2)
    case .request, .challengeRequest:
      guard d.count >= 23, d[21] < 2, let op = RelayOperation(rawValue: d[22]), op != .revoke else {
        throw PaperError.malformed
      }
      if op == .register || op == .confirm { try requireWire(d[21] == 0) }
      if op == .claim { try requireWire(d[21] == 1) }
      if k == .challengeRequest {
        try requireWire(d.count == 23)
        return
      }
      try requireWire(d.count == 134 + op.length && d.number(68, 2) == UInt64(op.length))
      try Self.nested(d.part(23, 68), .challenge, environment)
      let body = d.part(70, d.count - 64)
      switch op {
      case .register:
        try Self.registration(body)
        try requireWire(body.part(16, 32) == d.part(5, 21))
      case .claim, .confirm:
        try Self.nested(body, op == .claim ? .claim : .confirmation, environment)
        try requireWire(body.part(21, 37) == d.part(5, 21))
      case .approve, .enqueue:
        try Self.nested(body, op == .approve ? .approval : .note, environment)
        try requireWire(body.part(5, 22) == d.part(5, 22))
      case .acknowledge: try requireWire(body[0] == 1 - d[21])
      default: break
      }
    case .result:
      guard d.count >= 9, let op = RelayOperation(rawValue: d[5]), d[6] <= 4,
        d.number(7, 2) == UInt64(d.count - 9)
      else { throw PaperError.malformed }
      if d[6] == 0 && op == .fetch {
        try Self.nested(d.part(9, d.count), .note, environment)
      } else if d[6] == 0 && op == .status {
        try Self.status(d.part(9, d.count), environment)
      } else {
        try requireWire(d.count == 9)
      }
    }
  }

  static func nested(_ data: Data, _ type: Kind, _ environment: UInt8) throws {
    try requireWire(data.prefix(5) == type.prefix(environment))
    _ = try Frame(data, environment: environment)
  }

  static func registration(_ data: Data) throws {
    try requireWire(data.count == 112)
    let start = data.number(32)
    let end = data.number(40)
    try requireWire(end > start && end - start == 600)
  }

  static func status(_ data: Data, _ environment: UInt8) throws {
    try requireWire(data.count == 873 && data[0] <= 4)
    let state = data[0]
    let i = data.part(1, 113)
    try registration(i)
    let claim = data.part(113, 375)
    let confirmation = data.part(375, 637)
    let approvals = [data.part(637, 755), data.part(755, 873)]
    let present = [claim, confirmation] + approvals
    let flags = present.map { !$0.allSatisfy { $0 == 0 } }
    try requireWire(!flags[1] || flags[0])
    try requireWire(!(flags[2] || flags[3]) || flags[1])
    switch state {
    case 0: try requireWire(!flags[0])
    case 1: try requireWire(flags[0] && !flags[1])
    case 2: try requireWire(flags[1] && !(flags[2] && flags[3]))
    case 3: try requireWire(flags.allSatisfy { $0 })
    default: break
    }
    if flags[0] {
      try nested(claim, .claim, environment)
      try requireWire(claim.part(5, 117) == i)
    }
    if flags[1] {
      try nested(confirmation, .confirmation, environment)
      try requireWire(claim.part(5, 181) == confirmation.part(5, 181))
    }
    for (index, a) in approvals.enumerated() where flags[index + 2] {
      try nested(a, .approval, environment)
      try requireWire(a.part(5, 21) == i.part(16, 32) && a[21] == UInt8(index))
    }
  }

  public init(invite: String, environment: UInt8 = 0) throws {
    try requireWire(invite.utf8.count == 199)
    let s =
      invite.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="
    guard let binary = Data(base64Encoded: s), binary.urlString == invite else {
      throw PaperError.malformed
    }
    try self.init(binary, environment: environment)
    try requireWire(kind == .invite)
  }

  public var inviteString: String? { kind == .invite ? bytes.urlString : nil }

  func checkSigningTime(_ now: UInt64) throws {
    guard kind == .challenge else { throw PaperError.malformed }
    let expiry = bytes.number(37)
    guard expiry > now ? expiry - now <= 180 : now - expiry < 120 else { throw PaperError.expired }
  }

  func current(_ now: UInt64) throws {
    let start: UInt64
    let end: UInt64
    switch kind {
    case .note:
      start = bytes.number(102)
      end = bytes.number(110)
    case .invite, .claim, .confirmation:
      start = bytes.number(37)
      end = bytes.number(45)
    case .challenge:
      let expiry = bytes.number(37)
      guard now < expiry && expiry - now <= 60 else { throw PaperError.expired }
      return
    default: throw PaperError.invalidState
    }
    guard now < end && (start <= now || start - now <= 120) else { throw PaperError.expired }
  }

  public func verifySignature(keys: Data) throws {
    guard [.approval, .request, .revocation].contains(kind), keys.count == 64 else {
      throw PaperError.malformed
    }
    let key = try Curve25519.Signing.PublicKey(rawRepresentation: keys.suffix(32))
    guard key.isValidSignature(bytes.suffix(64), for: bytes.dropLast(64)) else {
      throw PaperError.authentication
    }
  }
}
