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
  public let askFriendToRemove: Bool
  public let removalPending: Bool
  public let waiting: Bool
  public let retrying: Bool
  public let heldByClock: Int
  public let sent: Bool
  public let landing: Data?
  public let shown: Bool
}

public final class Delivery {
  private let journal: Journal
  private let client: PaperClient
  var post: (Frame) async throws -> Frame
  var cancel: (InviteCancellation) -> Void
  private var syncing = false
  private let clock: () -> UInt64

  public init(
    directory: URL, keys: KeyStorage = KeychainKeys(), address: String = "http://127.0.0.1:8787",
    startOver: Bool = false,
    clock: @escaping () -> UInt64 = { UInt64(Date().timeIntervalSince1970) }
  ) throws {
    self.clock = clock
    let relay = try Relay(address)
    post = relay.post
    cancel = { job in
      _ = Task {
        let challenge = try await relay.post(job.query)
        let signed = try job.sign(challenge, now: UInt64(Date().timeIntervalSince1970))
        _ = try await relay.post(signed)
      }
    }
    journal = try Journal(
      relay.environment == 0 ? directory : directory.appendingPathComponent("hosted-v1"),
      vault: keys, environment: relay.environment, startOver: startOver, clock: clock)
    client = PaperClient(
      keys: journal, inbox: journal, environment: relay.environment, clock: clock)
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
      } else if pair.phase == .revoked {
        try client.save(pair)
      }
    } catch PaperError.expired {}
    if journal.ledger.friend == nil {
      try journal.update { $0.purge(now) }
    } else if let until = journal.ledger.revokeUntil, now >= until {
      try journal.remove(id)
    }
  }

  private func friend(allowSuspended: Bool = false) throws -> Data {
    try cleanup()
    guard let id = journal.ledger.friend, allowSuspended || !journal.ledger.suspended,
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
    _ = try client.claim(Frame(invite: value, environment: client.environment))
  }

  public func approve(_ fingerprint: Data) throws {
    _ = try client.approve(friend(), matching: fingerprint)
  }

  public func revoke() throws {
    try cleanup()
    guard let id = journal.ledger.friend else { throw PaperError.invalidState }
    let phase = try client.load(id).phase
    if phase == .active {
      try journal.update { $0.block(id, until: clock() + 604800) }
      _ = try client.revoke(id)
    } else {
      let job =
        phase == .invited
        ? try InviteCancellation(
          query: client.challengeRequest(.cancel, for: id), signing: client.load(id).local.signing)
        : nil
      try client.cancel(id)
      if let job { cancel(job) }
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
    let now = clock()
    let incoming = state.letters.first {
      $0.stage == .shown || ($0.stage == .received && state.landings.count < 3)
    }
    return DeliveryState(
      link: link, quietUntil: state.quietUntil, askFriendToRemove: state.askFriendToRemove == true,
      removalPending: !state.pending.isEmpty,
      waiting: state.delay > 0 || state.ackRetry != nil
        || state.letters.contains { $0.stage == .queued },
      retrying: state.delay > 0 || state.sendRetry != nil || state.ackRetry != nil,
      heldByClock: state.letters.filter { $0.ahead(of: now) }.count,
      sent: state.letters.contains { $0.stage == .sent },
      landing: (link == .active || link == .blocked) && state.quietUntil == nil
        ? incoming?.id : nil,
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
    let id = try friend(allowSuspended: true)
    guard journal.ledger.quietUntil == nil,
      let frame = journal.ledger.letters.first(where: { $0.id == message && $0.stage == .shown })?
        .frame
    else { throw PaperError.invalidState }
    return try client.decrypt(Frame(frame, environment: client.environment), from: id)
  }

  public func dismiss(_ message: Data) throws {
    _ = try friend(allowSuspended: true)
    try journal.update { state in
      guard let i = state.letters.firstIndex(where: { $0.id == message && $0.stage == .shown })
      else { throw PaperError.invalidState }
      state.letters[i].stage = .opened
      state.letters[i].frame = nil
    }
  }

  private func exchange(_ frame: Frame, isolation: isolated (any Actor)? = #isolation) async throws
    -> Frame
  {
    let friend = journal.ledger.friend
    let blocked = journal.ledger.revokeUntil
    let response: Result<Frame, Error>
    do { response = .success(try await post(frame)) } catch { response = .failure(error) }
    guard journal.ledger.friend == friend, journal.ledger.revokeUntil == blocked else {
      throw CancellationError()
    }
    return try response.get()
  }

  public func sync(isolation: isolated (any Actor)? = #isolation) async throws {
    guard !syncing else { return }
    syncing = true
    defer { syncing = false }
    try cleanup()
    do {
      if let id = journal.ledger.friend {
        let pair = try client.load(id)
        if pair.phase == .active {
          try await transfer(id)
        } else {
          try await attempt(.pair(pair))
        }
      }
      try await retryRemoval()
    } catch RelayFailure.offline {} catch is CancellationError {}
  }

  private func retryRemoval(isolation: isolated (any Actor)? = #isolation) async throws {
    let now = clock()
    guard
      let removal = journal.ledger.pending.first(where: {
        guard let at = $0.retry?.at else { return true }
        return at <= now || at - now > 60
      })
    else { return }
    var retry: Retry?
    do {
      _ = try result(await exchange(Frame(removal.bytes, environment: client.environment)), .revoke)
    } catch {
      retry = Retry(removal.retry, full: (error as? RelayFailure) == .full, now: clock())
    }
    try journal.update { state in
      state.pending.removeAll { $0 == removal }
      if let retry, removal.deadline > clock() {
        state.pending.append(
          Removal(bytes: removal.bytes, deadline: removal.deadline, retry: retry))
      }
    }
  }

  private enum Operation {
    case pair(Pair)
    case send(Data, Letter)
    case fetch(Data)
    case acknowledge(Data, Letter)

    var retry: WritableKeyPath<Ledger, Retry?> {
      switch self {
      case .pair, .fetch: \.syncRetry
      case .send: \.sendRetry
      case .acknowledge: \.ackRetry
      }
    }
  }

  private func perform(_ operation: Operation, isolation: isolated (any Actor)?) async throws {
    switch operation {
    case .pair(let pair):
      let id = pair.id
      if pair.phase == .burned {
        if let bytes = pair.revocation {
          do {
            _ = try result(
              await exchange(Frame(bytes, environment: client.environment)), .revoke)
          } catch RelayFailure.rejected {}
        }
        try journal.remove(id)
      } else {
        try await pairStep(pair)
      }
    case .send(let id, let outgoing):
      try await request(.enqueue, id, letter: outgoing)
      try journal.update { state in
        guard
          let i = state.letters.firstIndex(where: {
            $0.id == outgoing.id && $0.direction == outgoing.direction && $0.stage == .queued
          })
        else { return }
        state.letters[i].frame = nil
        state.letters[i].stage = .sent
      }
    case .fetch(let id):
      let response: Frame
      do { response = try await request(.fetch, id) } catch RelayFailure.rejected {
        if journal.ledger.suspended { throw RelayFailure.rejected }
        do { response = try await request(.fetch, id) } catch RelayFailure.rejected {
          try journal.update { $0.suspended = true }
          throw RelayFailure.rejected
        }
      }
      if response.bytes[6] != 4 {
        let frame = try Frame(Data(response.bytes.dropFirst(9)), environment: client.environment)
        let discard = try client.authenticatedText(frame, from: id) == nil
        guard try friend(allowSuspended: true) == id else { throw PaperError.invalidState }
        let d = frame.bytes
        try journal.record(
          friend: id, direction: d[21], id: d.part(86, 102), frame: d, expires: d.number(110),
          discard: discard)
      }
      if journal.ledger.suspended { try journal.update { $0.suspended = false } }
    case .acknowledge(let id, let ack):
      try await acknowledge(ack, id)
    }
  }

  private func attempt(
    _ operation: Operation, isolation: isolated (any Actor)? = #isolation
  ) async throws {
    let path = operation.retry
    let previous = journal.ledger[keyPath: path]
    guard (previous?.at ?? 0) <= clock() else { return }
    do {
      try await perform(operation, isolation: isolation)
    } catch let error as KeyAccessError {
      throw error
    } catch is CancellationError { throw CancellationError() } catch let error as PaperError
      where error == .storage || error == .mismatch
    {
      throw error
    } catch {
      try journal.update {
        $0[keyPath: path] = Retry(
          previous, full: $0.suspended || (error as? RelayFailure) == .full, now: clock())
      }
      if error as? RelayFailure == .offline { throw RelayFailure.offline }
      return
    }
    if previous != nil { try journal.update { $0[keyPath: path] = nil } }
  }

  private func result(_ response: Frame, _ op: RelayOperation) throws -> Frame {
    guard response.environment == client.environment, response.kind == .result,
      response.bytes[5] == op.rawValue
    else {
      throw PaperError.malformed
    }
    switch response.bytes[6] {
    case 0: return response
    case 4 where op == .fetch: return response
    case 2: throw RelayFailure.full
    case 1: throw RelayFailure.rejected
    default: throw PaperError.malformed
    }
  }

  @discardableResult private func request(
    _ op: RelayOperation, _ id: Data, letter: Letter? = nil,
    isolation: isolated (any Actor)? = #isolation
  ) async throws -> Frame {
    guard try friend(allowSuspended: op == .fetch) == id else { throw PaperError.invalidState }
    let query = try client.challengeRequest(op, for: id)
    let challenge = try await exchange(query)
    if challenge.kind == .result {
      do { _ = try result(challenge, op) } catch RelayFailure.rejected {
        throw PaperError.malformed
      }
      throw PaperError.malformed
    }
    let signed: Frame
    if let letter, op == .acknowledge {
      signed = try client.sign(
        query, challenge: challenge, direction: letter.direction, messageID: letter.id,
        digest: letter.digest)
    } else {
      signed = try client.sign(
        query, challenge: challenge,
        note: letter?.frame.map { try Frame($0, environment: client.environment) })
    }
    return try result(await exchange(signed), op)
  }

  private func pairStep(_ pair: Pair, isolation: isolated (any Actor)? = #isolation) async throws {
    let id = pair.id
    switch pair.phase {
    case .invited: try await request(.register, id)
    case .claimed: try await request(.claim, id)
    case .confirmed where pair.role == 0: try await request(.confirm, id)
    case .approved:
      if pair.role == 0 { try await request(.confirm, id) }
      try await request(.approve, id)
    default: break
    }
    let response = try await request(.status, id)
    let d = response.bytes
    guard d.part(10, 122) == pair.registration, d[9] != 4,
      pair.claim == nil || pair.claim == d.part(122, 384),
      pair.confirmation == nil || pair.confirmation == d.part(384, 646)
    else {
      try client.cancel(id)
      throw PaperError.authentication
    }
    if pair.phase == .invited && d[9] == 1 {
      _ = try client.confirm(Frame(d.part(122, 384), environment: client.environment))
      try await request(.confirm, id)
    } else if pair.phase == .claimed && d[9] == 2 {
      try client.accept(Frame(d.part(384, 646), environment: client.environment))
    } else if pair.phase == .approved && d[9] == 3 {
      try client.activate(id, status: response)
    }
  }

  private func transfer(_ id: Data, isolation: isolated (any Actor)? = #isolation) async throws {
    if !journal.ledger.suspended {
      try await pendingAcknowledgement(id)
      let now = clock()
      if let outgoing = journal.ledger.letters.first(where: {
        $0.stage == .queued && !$0.ahead(of: now)
      }) {
        try await attempt(.send(id, outgoing))
      }
    }
    try await attempt(.fetch(id))
    if !journal.ledger.suspended { try await pendingAcknowledgement(id) }
  }

  private func pendingAcknowledgement(_ id: Data, isolation: isolated (any Actor)? = #isolation)
    async throws
  {
    if let ack = journal.ledger.letters.first(where: { $0.acknowledge }) {
      try await attempt(.acknowledge(id, ack))
    }
  }

  private func acknowledge(
    _ letter: Letter, _ id: Data, isolation: isolated (any Actor)? = #isolation
  ) async throws {
    try await request(.acknowledge, id, letter: letter)
    try journal.update { state in
      guard
        let i = state.letters.firstIndex(where: {
          $0.id == letter.id && $0.digest == letter.digest && $0.acknowledge
        })
      else { return }
      state.letters[i].acknowledge = false
    }
  }
}

struct InviteCancellation: Sendable {
  let query: Frame
  let signing: Data
  func sign(_ challenge: Frame, now: UInt64) throws -> Frame {
    guard query.kind == .challengeRequest, query.bytes[22] == RelayOperation.cancel.rawValue,
      challenge.environment == query.environment
    else { throw PaperError.malformed }
    try challenge.checkSigningTime(now)
    let signer = try Signing.PrivateKey(rawRepresentation: signing)
    let header =
      Kind.request.prefix(query.environment) + query.bytes.part(5, 23) + challenge.bytes
      + Data([0, 0])
    return try Frame(header + signer.signature(for: header), environment: query.environment)
  }
}
