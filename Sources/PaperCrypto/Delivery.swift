import Foundation

public struct DeliveryState: Sendable {
  public enum Link: Sendable, Equatable {
    case empty
    case invited(String)
    case joining
    case compare(Data)
    case approved, active, blocked, removing
  }
  public let link: Link
  public let quietUntil: UInt64?
  public let waiting: Bool
  public let sent: Bool
  public let landing: Data?
  public let shown: Bool
}

public final class Delivery {
  private let journal: Journal
  private let client: PaperClient
  private let relay: Relay
  private let clock: () -> UInt64

  public init(
    directory: URL, keys: KeyStorage = KeychainKeys(), address: String = "http://127.0.0.1:8787",
    clock: @escaping () -> UInt64 = { UInt64(Date().timeIntervalSince1970) }
  ) throws {
    self.clock = clock
    relay = try Relay(address)
    journal = try Journal(directory, vault: keys, clock: clock)
    client = PaperClient(keys: journal, inbox: journal, clock: clock)
    try cleanup()
  }

  private func cleanup() throws {
    let now = clock()
    try journal.update { $0.purge(now) }
    guard let id = journal.ledger.friend else { return }
    do {
      let pair = try client.load(id)
      if pair.phase == .active, journal.ledger.blocked.contains(id) {
        _ = try client.revoke(id)
      }
    } catch PaperError.expired {}
    if let until = journal.ledger.revokeUntil, now >= until { try journal.remove(id) }
  }

  private func friend() throws -> Data {
    try cleanup()
    guard let id = journal.ledger.friend, !journal.ledger.suspended,
      !journal.ledger.blocked.contains(id)
    else {
      throw PaperError.invalidState
    }
    return id
  }

  public func invite() throws -> String {
    try cleanup()
    guard journal.ledger.friend == nil, let value = try client.invite().inviteString else {
      throw PaperError.invalidState
    }
    return value
  }

  public func join(_ value: String) throws {
    try cleanup()
    guard journal.ledger.friend == nil else { throw PaperError.invalidState }
    _ = try client.claim(Frame(invite: value))
  }

  public func approve(_ fingerprint: Data) throws {
    _ = try client.approve(friend(), matching: fingerprint)
  }

  public func revoke() throws {
    try cleanup()
    guard let id = journal.ledger.friend else { throw PaperError.invalidState }
    if try client.load(id).phase == .active {
      try journal.update { $0.block(id, until: clock() + 604800) }
      _ = try client.revoke(id)
    } else {
      try client.cancel(id)
    }
  }

  public func quiet(until deadline: UInt64?) throws {
    try journal.update { $0.quietUntil = deadline }
  }

  public func send(_ text: String) throws {
    let note = try client.seal(text, for: friend())
    try journal.update { $0.letters.append(Letter(note.bytes, sending: true, now: clock())) }
  }

  public func state() throws -> DeliveryState {
    try cleanup()
    let state = journal.ledger
    let link: DeliveryState.Link
    if state.suspended && state.revokeUntil == nil {
      link = .blocked
    } else if let id = state.friend {
      switch try client.load(id).phase {
      case .active: link = .active
      case .invited:
        guard let value = try client.resume(id, kind: .invite).inviteString else {
          throw PaperError.storage
        }
        link = .invited(value)
      case .claimed: link = .joining
      case .confirmed: link = .compare(try client.fingerprint(id))
      case .approved: link = .approved
      case .burned, .revoked: link = .removing
      }
    } else {
      link = .empty
    }
    let incoming = state.letters.first {
      $0.stage == .shown || ($0.stage == .received && state.landings.count < 3)
    }
    return DeliveryState(
      link: link, quietUntil: state.quietUntil,
      waiting: state.delay > 0 || state.letters.contains { $0.stage == .queued },
      sent: state.letters.contains { $0.stage == .sent },
      landing: link == .active && state.quietUntil == nil ? incoming?.id : nil,
      shown: state.quietUntil == nil && incoming?.stage == .shown)
  }

  public func landed(_ message: Data) throws {
    guard try state().landing == message else { throw PaperError.invalidState }
    try journal.update { state in
      guard let i = state.letters.firstIndex(where: { $0.id == message && $0.stage == .received })
      else { throw PaperError.invalidState }
      state.letters[i].stage = .shown
      state.landings.append(clock())
    }
  }

  public func read(_ message: Data) throws -> String {
    let id = try friend()
    guard journal.ledger.quietUntil == nil,
      let frame = journal.ledger.letters.first(where: { $0.id == message && $0.stage == .shown })?
        .frame
    else { throw PaperError.invalidState }
    return try client.decrypt(Frame(frame), from: id)
  }

  public func dismiss(_ message: Data) throws {
    _ = try friend()
    try journal.update { state in
      guard let i = state.letters.firstIndex(where: { $0.id == message && $0.stage == .shown })
      else { throw PaperError.invalidState }
      state.letters[i].stage = .opened
      state.letters[i].frame = nil
    }
  }

  public func sync() throws {
    try cleanup()
    guard let id = journal.ledger.friend, journal.ledger.retryAt <= clock() else { return }
    let pair = try client.load(id)
    do {
      switch pair.phase {
      case .revoked, .burned:
        if let bytes = pair.revocation { _ = try result(relay.post(Frame(bytes)), .revoke) }
        try journal.remove(id)
      case .active:
        if journal.ledger.suspended { return }
        try transfer(id)
      default: try pairStep(pair)
      }
      try journal.update {
        $0.delay = 0
        $0.retryAt = 0
      }
    } catch let error as RelayFailure {
      if error == .rejected, pair.phase == .active {
        try journal.update { $0.suspended = true }
        return
      }
      try journal.update {
        $0.delay = error == .full ? 60 : min(60, max(2, $0.delay * 2))
        $0.retryAt = clock() + $0.delay
      }
    }
  }

  private func result(_ response: Frame, _ op: RelayOperation) throws -> Frame {
    guard response.kind == .result, response.bytes[5] == op.rawValue else {
      throw PaperError.malformed
    }
    switch response.bytes[6] {
    case 0: return response
    case 4 where op == .fetch: return response
    case 2: throw RelayFailure.full
    case 1: throw RelayFailure.rejected
    default: throw RelayFailure.offline
    }
  }

  @discardableResult private func request(_ op: RelayOperation, _ id: Data, letter: Letter? = nil)
    throws -> Frame
  {
    guard try friend() == id else { throw PaperError.invalidState }
    let query = try client.challengeRequest(op, for: id)
    let challenge = try relay.post(query)
    if challenge.kind == .result {
      _ = try result(challenge, op)
      throw PaperError.malformed
    }
    let signed: Frame
    if let letter, op == .acknowledge {
      signed = try client.sign(
        query, challenge: challenge, direction: letter.direction, messageID: letter.id,
        digest: letter.digest)
    } else {
      signed = try client.sign(query, challenge: challenge, note: letter?.frame.map(Frame.init))
    }
    return try result(relay.post(signed), op)
  }

  private func pairStep(_ pair: Pair) throws {
    let id = pair.id
    switch pair.phase {
    case .invited: try request(.register, id)
    case .claimed: try request(.claim, id)
    case .confirmed where pair.role == 0: try request(.confirm, id)
    case .approved:
      if pair.role == 0 { try request(.confirm, id) }
      try request(.approve, id)
    default: break
    }
    let response = try request(.status, id)
    let d = response.bytes
    guard d.part(10, 122) == pair.registration, d[9] != 4,
      pair.claim == nil || pair.claim == d.part(122, 384),
      pair.confirmation == nil || pair.confirmation == d.part(384, 646)
    else {
      try client.cancel(id)
      throw PaperError.authentication
    }
    if pair.phase == .invited && d[9] == 1 {
      _ = try client.confirm(Frame(d.part(122, 384)))
      try request(.confirm, id)
    } else if pair.phase == .claimed && d[9] == 2 {
      try client.accept(Frame(d.part(384, 646)))
    } else if pair.phase == .approved && d[9] == 3 {
      try client.activate(id, status: response)
    }
  }

  private func transfer(_ id: Data) throws {
    if let ack = journal.ledger.letters.first(where: { $0.acknowledge }) {
      try acknowledge(ack, id)
    }
    if let outgoing = journal.ledger.letters.first(where: { $0.stage == .queued }) {
      try request(.enqueue, id, letter: outgoing)
      try journal.update { state in
        guard let i = state.letters.firstIndex(of: outgoing) else { throw PaperError.storage }
        state.letters[i].frame = nil
        state.letters[i].stage = .sent
      }
    }
    let response = try request(.fetch, id)
    if response.bytes[6] == 4 { return }
    let frame = try Frame(Data(response.bytes.dropFirst(9)))
    _ = try client.receive(frame, from: id)
    if let ack = journal.ledger.letters.first(where: { $0.acknowledge }) {
      try acknowledge(ack, id)
    }
  }

  private func acknowledge(_ letter: Letter, _ id: Data) throws {
    try request(.acknowledge, id, letter: letter)
    try journal.update { state in
      guard let i = state.letters.firstIndex(of: letter) else { throw PaperError.storage }
      state.letters[i].acknowledge = false
    }
  }
}
