import Foundation
import SQLite3

struct Letter: Codable, Equatable {
  enum Stage: String, Codable { case queued, sent, received, shown, opened, expired, discarded }
  let direction: UInt8
  let id: Data
  let digest: Data
  let expiry: UInt64
  let deadline: UInt64
  var frame: Data?
  var stage: Stage
  var acknowledge: Bool
  func ahead(of now: UInt64) -> Bool {
    guard stage == .queued, let frame else { return false }
    let created = frame.number(102)
    return created > now && created - now > 120
  }
  init(_ bytes: Data, sending: Bool, now: UInt64) {
    direction = bytes[21]
    id = bytes.part(86, 102)
    digest = bytes.hash256
    expiry = bytes.number(110)
    deadline = min(expiry, now + 604800)
    frame = bytes
    stage = sending ? .queued : .received
    acknowledge = !sending
  }
}

struct Retry: Codable, Equatable {
  var at: UInt64
  var delay: UInt64
  init(at: UInt64, delay: UInt64) {
    self.at = at
    self.delay = delay
  }
  init(_ previous: Retry?, full: Bool, now: UInt64) {
    delay = full ? 60 : min(60, max(2, (previous?.delay ?? 0) * 2))
    at = now + delay
  }
}

struct Removal: Codable, Equatable {
  let bytes: Data
  let deadline: UInt64
  var retry: Retry?
}

struct Ledger: Codable, Equatable {
  var generation: UInt64 = 0
  var friend: Data?
  var letters = [Letter]()
  var landings = [UInt64]()
  var blocked = [Data]()
  var revokeUntil: UInt64?
  var removals: [Removal]?
  var pending: [Removal] {
    get { removals ?? [] }
    set { removals = newValue.isEmpty ? nil : newValue }
  }
  var askFriendToRemove: Bool?
  var quietUntil: UInt64?
  var suspended = false
  var retryAt: UInt64 = 0
  var delay: UInt64 = 0
  var syncRetry: Retry? {
    get { retryAt == 0 ? nil : Retry(at: retryAt, delay: delay) }
    set {
      retryAt = newValue?.at ?? 0
      delay = newValue?.delay ?? 0
    }
  }
  var sendRetry: Retry?
  var ackRetry: Retry?

  mutating func block(_ id: Data, until deadline: UInt64) {
    if !blocked.contains(id) { blocked.append(id) }
    letters = []
    landings = []
    if revokeUntil == nil { revokeUntil = deadline }
    retryAt = 0
    delay = 0
    sendRetry = nil
    ackRetry = nil
  }

  mutating func detach(_ bytes: Data, until deadline: UInt64) {
    pending.append(Removal(bytes: bytes, deadline: deadline))
    friend = nil
    revokeUntil = nil
    suspended = false
    syncRetry = nil
  }

  mutating func purge(_ now: UInt64) {
    pending.removeAll { $0.deadline <= now }
    if let quietUntil, quietUntil <= now { self.quietUntil = nil }
    if let at = sendRetry?.at, at > now && at - now > 60 { sendRetry = nil }
    if let at = ackRetry?.at, at > now && at - now > 60 { ackRetry = nil }
    if retryAt > now && retryAt - now > 60 {
      retryAt = 0
      delay = 0
    }
    landings.removeAll { $0 > now || now - $0 >= 60 }
    letters.removeAll { $0.expiry + 120 <= now }
    for i in letters.indices where letters[i].deadline <= now {
      letters[i].frame = nil
      letters[i].stage = .expired
      letters[i].acknowledge = false
    }
    if ackRetry != nil && !letters.contains(where: { $0.acknowledge }) { ackRetry = nil }
    if sendRetry != nil && !letters.contains(where: { $0.stage == .queued }) { sendRetry = nil }
  }
}

private struct Marker: Codable {
  let generation: UInt64
  let digest: Data
  let pair: Data?
}

final class Journal: KeyStorage, Inbox {
  private let vault: KeyStorage
  private let slot: Data
  private var db: OpaquePointer?
  private let ownership: FileHandle
  private let clock: () -> UInt64
  private var marker: Marker?
  private(set) var ledger = Ledger()
  private var accessFailure: KeyAccessError?
  private var ready = false
  private var damaged = false

  init(
    _ directory: URL, vault: KeyStorage, environment: UInt8 = 0, startOver: Bool = false,
    clock: @escaping () -> UInt64
  )
    throws
  {
    self.clock = clock
    slot = Data((environment == 0 ? "delivery.v1" : "delivery.hosted.v1").utf8)
    self.vault = vault
    var root = directory
    try FileManager.default.createDirectory(
      at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try root.setResourceValues(values)
    let file = root.appendingPathComponent("delivery.sqlite")
    let lock = Darwin.open(
      file.path + ".lock", O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard lock >= 0 else { throw PaperError.storage }
    ownership = FileHandle(fileDescriptor: lock, closeOnDealloc: true)
    let initial = try vault.load(slot)
    let staged = file.appendingPathExtension("reset")
    if FileManager.default.fileExists(atPath: staged.path) {
      do {
        try open(staged)
        try restore(initial)
      } catch PaperError.mismatch {
        sqlite3_close(db)
        db = nil
        damaged = false
        try FileManager.default.removeItem(at: staged)
      }
      if ready {
        try installReset(staged, at: file)
        return
      }
    }
    do {
      try open(file)
      if initial == nil, try snapshot(0) == nil {
        if let pending = try snapshot(1) {
          let first = try? PropertyListDecoder().decode(Ledger.self, from: pending)
          guard first == Ledger(generation: 1) else { throw PaperError.mismatch }
        }
        ready = true
        try commit(ledger, pair: nil)
      } else {
        try restore(initial)
      }
    } catch PaperError.mismatch where startOver {
      let replacement = resetLedger(initial)
      if damaged {
        sqlite3_close(db)
        db = nil
        try open(staged)
        ready = true
        try commit(replacement, pair: nil)
        try installReset(staged, at: file)
      } else {
        ready = true
        try commit(replacement, pair: nil)
      }
    }
  }

  private func installReset(_ staged: URL, at file: URL) throws {
    sqlite3_close(db)
    db = nil
    for suffix in ["-wal", "-shm", "-journal"] {
      let path = file.path + suffix
      if FileManager.default.fileExists(atPath: path) {
        try FileManager.default.removeItem(atPath: path)
      }
    }
    guard rename(staged.path, file.path) == 0 else { throw PaperError.storage }
    try open(file)
  }

  private func resetLedger(_ stored: Data?) -> Ledger {
    var fresh = Ledger()
    let decoder = PropertyListDecoder()
    guard let stored, let marker = try? decoder.decode(Marker.self, from: stored) else {
      fresh.askFriendToRemove = true
      return fresh
    }
    if marker.generation < UInt64.max - 1 { fresh.generation = marker.generation }
    guard let value = marker.pair else { return fresh }
    guard let old = try? decoder.decode(Pair.self, from: value),
      old.registration.count == 112, old.role <= 1
    else {
      fresh.askFriendToRemove = true
      return fresh
    }
    let removal = old.revocation ?? (try? PaperClient.revocation(old).bytes)
    if let removal {
      fresh.blocked.append(old.id)
      fresh.detach(removal, until: clock() + 604800)
    } else if old.phase != .invited {
      fresh.askFriendToRemove = true
    }
    return fresh
  }

  private func open(_ file: URL) throws {
    let result = sqlite3_open(file.path, &db)
    guard result == SQLITE_OK else { throw databaseError() }
    try execute("PRAGMA locking_mode=EXCLUSIVE")
    try execute("PRAGMA fullfsync=ON")
    try execute("PRAGMA synchronous=FULL")
    try execute("BEGIN EXCLUSIVE")
    try execute(
      "CREATE TABLE IF NOT EXISTS snapshots(slot INTEGER PRIMARY KEY, body BLOB NOT NULL)")
    try execute("COMMIT")
  }

  static func sqliteError(_ code: Int32) -> PaperError {
    switch code & 0xff {
    case SQLITE_CORRUPT, SQLITE_NOTADB: .mismatch
    default: .storage
    }
  }

  private func databaseError() -> PaperError {
    let error = Self.sqliteError(sqlite3_errcode(db))
    if error == .mismatch { damaged = true }
    return error
  }

  deinit { sqlite3_close(db) }

  private func execute(_ sql: String) throws {
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw databaseError() }
  }

  private func snapshot(_ index: Int) throws -> Data? {
    var query: OpaquePointer?
    guard
      sqlite3_prepare_v2(db, "SELECT body FROM snapshots WHERE slot=\(index)", -1, &query, nil)
        == SQLITE_OK
    else { throw databaseError() }
    defer { sqlite3_finalize(query) }
    let code = sqlite3_step(query)
    if code == SQLITE_DONE { return nil }
    guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(query, 0) else {
      throw databaseError()
    }
    return Data(bytes: bytes, count: Int(sqlite3_column_bytes(query, 0)))
  }

  private func prepare(_ data: Data) throws {
    var query: OpaquePointer?
    guard
      sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO snapshots VALUES(1,?)", -1, &query, nil)
        == SQLITE_OK
    else { throw databaseError() }
    defer { sqlite3_finalize(query) }
    try data.withUnsafeBytes { bytes in
      guard
        sqlite3_bind_blob(
          query, 1, bytes.baseAddress, Int32(data.count),
          unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK,
        sqlite3_step(query) == SQLITE_DONE
      else { throw databaseError() }
    }
  }

  private func suspend(_ error: KeyAccessError) {
    accessFailure = error
    marker = nil
    ready = false
  }

  func recover() throws {
    if let accessFailure { throw accessFailure }
    do {
      if ready {
        try vault.checkAccess()
      } else {
        try restore(vault.load(slot))
      }
    } catch let error as KeyAccessError {
      suspend(error)
      throw error
    }
  }

  private func restore(_ stored: Data?) throws {
    guard let stored,
      let current = try? PropertyListDecoder().decode(Marker.self, from: stored)
    else { throw PaperError.mismatch }
    let pending = try snapshot(1)
    let replay = pending?.hash256 == current.digest
    let data = try replay ? pending : snapshot(0)
    guard let data, data.hash256 == current.digest,
      let saved = try? PropertyListDecoder().decode(Ledger.self, from: data),
      saved.generation == current.generation, (saved.friend == nil) == (current.pair == nil)
    else { throw PaperError.mismatch }
    if replay {
      try execute("UPDATE OR REPLACE snapshots SET slot=0 WHERE slot=1")
    } else if pending != nil {
      try execute("DELETE FROM snapshots WHERE slot=1")
    }
    ledger = saved
    marker = current
    ready = true
  }

  private func commit(_ next: Ledger, pair: Data?) throws {
    guard ready else { throw PaperError.storage }
    var next = next
    next.generation += 1
    let data = try PropertyListEncoder().encode(next)
    let growing = next.letters.count > ledger.letters.count
    guard data.count + next.letters.count * 256 + 8192 <= (growing ? 63 : 64) * 1_048_576 else {
      throw PaperError.storage
    }
    let change = Marker(generation: next.generation, digest: data.hash256, pair: pair)
    ready = false
    marker = nil
    try prepare(data)
    let encoded = try PropertyListEncoder().encode(change)
    do {
      try vault.save(encoded, for: slot)
    } catch let error as KeyAccessError {
      suspend(error)
      throw error
    } catch {
      guard try vault.load(slot) == encoded else { throw error }
    }
    try execute("UPDATE OR REPLACE snapshots SET slot=0 WHERE slot=1")
    ledger = next
    marker = change
    ready = true
  }

  func update(_ edit: (inout Ledger) throws -> Void) throws {
    try recover()
    var next = ledger
    try edit(&next)
    if next != ledger { try commit(next, pair: marker?.pair) }
  }

  func load(_ id: Data) throws -> Data? {
    try recover()
    if ledger.blocked.contains(id) && ledger.friend != id { throw PaperError.invalidState }
    return ledger.friend == id ? marker?.pair : nil
  }
  func save(_ value: Data, for id: Data) throws {
    try recover()
    guard ledger.friend == nil || ledger.friend == id else { throw PaperError.invalidState }
    var next = ledger
    next.friend = id
    next.askFriendToRemove = nil
    let pair = try PropertyListDecoder().decode(Pair.self, from: value)
    if pair.phase == .burned || pair.phase == .revoked {
      next.block(id, until: pair.revocation == nil ? clock() : clock() + 604800)
    }
    if pair.phase == .revoked {
      guard let bytes = pair.revocation, let deadline = next.revokeUntil else {
        throw PaperError.storage
      }
      next.detach(bytes, until: deadline)
      try commit(next, pair: nil)
    } else {
      try commit(next, pair: value)
    }
  }
  func remove(_ id: Data) throws {
    try recover()
    guard ledger.friend == id, ledger.blocked.contains(id) else { throw PaperError.invalidState }
    var next = ledger
    next.suspended = false
    next.friend = nil
    next.revokeUntil = nil
    next.retryAt = 0
    next.delay = 0
    try commit(next, pair: nil)
  }

  func expiry(friend: Data, direction: UInt8, id: Data, digest: Data) throws -> UInt64? {
    try recover()
    guard ledger.friend == friend else { return nil }
    return ledger.letters.first { $0.direction == direction && $0.id == id && $0.digest == digest }?
      .deadline
  }
  func insert(friend: Data, direction: UInt8, id: Data, frame: Data, expires: UInt64) throws {
    try record(
      friend: friend, direction: direction, id: id, frame: frame, expires: expires, discard: false)
  }

  func record(friend: Data, direction: UInt8, id: Data, frame: Data, expires: UInt64, discard: Bool)
    throws
  {
    try update { state in
      guard state.friend == friend, !state.blocked.contains(friend), clock() < expires else {
        throw PaperError.invalidState
      }
      if let i = state.letters.firstIndex(where: { $0.direction == direction && $0.id == id }) {
        guard state.letters[i].digest == frame.hash256, state.letters[i].deadline > clock() else {
          throw PaperError.duplicate
        }
        state.letters[i].acknowledge = true
      } else {
        var letter = Letter(frame, sending: false, now: clock())
        if discard {
          letter.frame = nil
          letter.stage = .discarded
        }
        state.letters.append(letter)
      }
    }
  }
}
