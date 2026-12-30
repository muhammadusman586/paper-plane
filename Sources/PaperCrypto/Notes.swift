import Foundation

extension PaperClient {
  public func seal(_ text: String, for id: Data, lifetime: UInt64 = 604800) throws -> Frame {
    try requireWire((1...1024).contains(text.utf8.count) && text.count <= 120)
    let now = clock()
    try requireWire((1...604800).contains(lifetime) && now <= UInt64.max - lifetime)
    let p = try load(id)
    guard p.phase == .active, let remote = p.remote else { throw PaperError.invalidState }
    let route = Kind.note.prefix(environment) + id + Data([p.role])
    let pins = try p.local.keys.hash256 + remote.hash256
    let header = route + pins + randomBytes(.bits128) + integer(now) + integer(now + lifetime)
    let payload =
      integer(UInt16(text.utf8.count)) + Data(text.utf8) + Data(count: 1024 - text.utf8.count)
    return try p.local.seal(payload, header: header, peer: remote)
  }

  public func receive(_ note: Frame, from id: Data) throws -> String {
    let text = try decrypt(note, from: id)
    let d = note.bytes
    try inbox.insert(
      friend: id, direction: d[21], id: d.part(86, 102), frame: d, expires: d.number(110))
    return text
  }

  func decrypt(_ note: Frame, from id: Data) throws -> String {
    guard let text = try authenticatedText(note, from: id) else { throw PaperError.malformed }
    return text
  }

  func authenticatedText(_ note: Frame, from id: Data) throws -> String? {
    guard note.environment == environment, note.kind == .note else { throw PaperError.malformed }
    try note.current(clock())
    let d = note.bytes
    let p = try load(id)
    guard p.phase == .active, let remote = p.remote, d.part(5, 21) == id, d[21] != p.role,
      d.part(22, 54) == remote.hash256, try d.part(54, 86) == p.local.keys.hash256
    else { throw PaperError.authentication }
    let body = try p.local.open(note, peer: remote)
    guard try load(id).phase == .active else { throw PaperError.invalidState }
    try note.current(clock())
    let length = Int(body.number(0, 2))
    guard (1...1024).contains(length), body.dropFirst(length + 2).allSatisfy({ $0 == 0 }),
      let text = String(data: body.part(2, 2 + length), encoding: .utf8), text.count <= 120
    else { return nil }
    return text
  }
}
