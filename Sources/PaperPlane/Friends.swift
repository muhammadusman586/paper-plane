import AppKit
import PaperCrypto

actor Mailbox {
  enum Change: Sendable {
    case retry
    case startOver
    case invite
    case join(String)
    case approve(Data)
    case cancel
    case resetPaused
    case quiet(UInt64?)
  }
  private let directory: URL
  private let keys: KeyStorage
  private let address: String
  private var client: Delivery?
  private var nextPoll: ContinuousClock.Instant?
  static func address(info: [String: Any], env: [String: String]) -> String {
    if let value = info["PaperRelayURL"] { return value as? String ?? "" }
    return env["PAPER_RELAY"] ?? "http://127.0.0.1:8787"
  }
  init(directory: URL, trial: Bool, address: String, vault: sending KeyStorage? = nil) {
    self.directory = directory
    keys = vault ?? (trial ? MemoryKeys() : KeychainKeys())
    self.address = address
  }
  func load(startOver: Bool = false) throws -> DeliveryState {
    if startOver { client = nil }
    if client == nil {
      try keys.checkAccess()
      client = try Delivery(
        directory: directory, keys: keys, address: address, startOver: startOver)
    }
    return try current().state()
  }
  func resumeIfUnlocked() throws -> DeliveryState? {
    do { try keys.checkAccess() } catch KeyAccessError.locked { return nil }
    return try change(.retry)
  }
  private func current() throws -> Delivery {
    guard let client else { throw PaperError.storage }
    return client
  }
  func sync() async throws -> DeliveryState {
    try await current().sync()
    return try current().state()
  }
  func poll(at now: ContinuousClock.Instant = .now) async throws -> DeliveryState {
    let state = try current().state()
    if state.link == .active {
      if let nextPoll, now < nextPoll { return state }
      nextPoll = now.advanced(by: .seconds(14))
    } else {
      nextPoll = nil
    }
    return try await sync()
  }
  func change(_ action: Change) throws -> DeliveryState {
    nextPoll = nil
    switch action {
    case .retry:
      client = nil
      return try load()
    case .startOver: return try load(startOver: true)
    case .invite: _ = try current().invite()
    case .join(let value): try current().join(value)
    case .approve(let hash): try current().approve(hash)
    case .cancel: try current().revoke()
    case .resetPaused:
      let delivery = try current()
      let state = try delivery.state()
      guard state.link == .blocked else { return state }
      try delivery.revoke()
    case .quiet(let deadline): try current().quiet(until: deadline)
    }
    return try current().state()
  }
  func send(_ text: String) throws {
    try current().send(text)
    nextPoll = nil
  }
  func landed(_ id: Data) throws { try current().landed(id) }
  func read(_ id: Data) throws -> String { try current().read(id) }
  func dismiss(_ id: Data) throws { try current().dismiss(id) }
}

@MainActor final class Friends {
  unowned let desktop: Desktop
  let mailbox: Mailbox
  let board: NSPasteboard
  let name: String
  let view = FriendSheet()
  var link = DeliveryState.Link.empty
  var waiting = false
  var retrying = false
  var heldByClock = 0
  var removalPending = false
  var askFriendToRemove = false
  var caption = ""
  var connected: Bool { link == .active }
  var incoming: Incoming?
  var ready = false
  var needsReset = false
  private var accessProblem: KeyAccessError?
  private var refreshing = false
  var error: String?
  private var revision = 0
  var editing = false
  var confirming = false
  var quietUntil: UInt64?
  var saveFailed = false
  private(set) var changing: Task<Void, Never>?
  var copied: Int?

  init(
    _ desktop: Desktop, board: NSPasteboard = .general,
    environment env: [String: String] = ProcessInfo.processInfo.environment,
    vault: sending KeyStorage? = nil
  ) {
    self.desktop = desktop
    self.board = board
    let trial = env["PAPER_TRIAL_DIR"]
    name = trial == nil ? "" : (env["PAPER_TRIAL_NAME"] ?? "")
    let directory =
      trial.map { URL(fileURLWithPath: $0) }
      ?? URL.applicationSupportDirectory.appendingPathComponent("Paper Plane")
    mailbox = Mailbox(
      directory: directory, trial: trial != nil,
      address: Mailbox.address(info: Bundle.main.infoDictionary ?? [:], env: env), vault: vault)
    view.action = { [weak self] in self?.primary() }
    view.alternate = { [weak self] in self?.secondary() }
  }

  func start() {
    if !name.isEmpty {
      let shift = name == "Ash" ? -200.0 : 200.0
      desktop.editor.setFrameOrigin(
        CGPoint(x: desktop.editor.frame.minX + shift, y: desktop.editor.frame.minY))
      desktop.editor.title = "Paper Plane · " + name
      present()
    }
    Task {
      while !Task.isCancelled {
        await refresh()
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }

  func refresh() async {
    guard !editing, !needsReset, !refreshing else { return }
    if let accessProblem, accessProblem != .locked { return }
    refreshing = true
    defer { refreshing = false }
    let started = revision
    do {
      if !ready {
        let state: DeliveryState
        if accessProblem == .locked {
          guard let resumed = try await mailbox.resumeIfUnlocked() else { return }
          state = resumed
        } else {
          state = try await mailbox.load()
        }
        guard started == revision else { return }
        accessProblem = nil
        ready = true
        self.error = nil
        if state.link != .empty && state.link != .active { present() }
        apply(state)
        if !name.isEmpty { FileHandle.standardOutput.write(Data("ready\n".utf8)) }
      }
      let state = try await mailbox.poll()
      if started == revision { apply(state) }
    } catch {
      guard started == revision else { return }
      if !pauseForAccess(error) {
        self.error = "Can’t connect right now. We’ll keep trying."
        render()
      }
    }
  }

  private func pauseForAccess(_ problem: Error) -> Bool {
    let failure = problem as? PaperError
    guard problem is KeyAccessError || failure == .storage || failure == .mismatch else {
      return false
    }
    revision += 1
    ready = false
    needsReset = failure == .mismatch
    accessProblem = needsReset ? nil : (problem as? KeyAccessError ?? .unavailable)
    confirming = false
    link = .empty
    caption = ""
    retrying = false
    heldByClock = 0
    error = nil
    incoming?.retire()
    if let copied, board.changeCount == copied { board.clearContents() }
    copied = nil
    desktop.recoverDraft()
    present()
    return true
  }

  func present() {
    guard desktop.state == .writing, !desktop.sending else { return }
    if !connected {
      desktop.editor.contentView = view
      render()
    }
    if !desktop.hidden { desktop.editor.orderFront(nil) }
  }

  func render() {
    guard desktop.editor.contentView === view else { return }
    if let accessProblem {
      view.offerRetry(accessProblem)
    } else if needsReset {
      view.offerReset()
    } else if confirming && connected {
      view.confirmRemoval(error: error)
    } else {
      view.render(
        link, name: name, waiting: waiting, error: error, removalPending: removalPending,
        askFriendToRemove: askFriendToRemove, confirmingReset: confirming)
    }
    let enabled = (ready || needsReset || accessProblem != nil) && !editing
    view.primary.isEnabled = enabled
    view.secondary.isEnabled = enabled
    if copied != nil, case .invited = link { view.primary.title = "Copied" }
  }

  func apply(_ state: DeliveryState) {
    let previous = link
    link = state.link
    waiting = state.waiting
    retrying = state.retrying && connected
    heldByClock = connected ? state.heldByClock : 0
    removalPending = state.removalPending
    askFriendToRemove = state.askFriendToRemove
    if state.quietUntil != quietUntil {
      quietUntil = state.quietUntil
      desktop.updateQuietMenu(quietUntil)
    }
    if previous != link {
      confirming = false
      self.error = nil
      if let copied, board.changeCount == copied {
        board.clearContents()
      }
      copied = nil
    }
    if let incoming, incoming.message != state.landing { incoming.retire() }
    if !confirming, incoming == nil, let id = state.landing {
      let arrival = Incoming(id, mailbox: mailbox, hidden: desktop.hidden)
      incoming = arrival
      arrival.finished = { [weak self] in self?.incoming = nil }
      arrival.arrive(shown: state.shown, left: name == "Ash")
    }
    guard connected else {
      caption = ""
      if previous == .active {
        desktop.recover()
        present()
      }
      render()
      return
    }
    if confirming {
      render()
      return
    }
    if desktop.editor.contentView === view {
      desktop.editor.contentView = desktop.sheet
      desktop.editor.makeFirstResponder(desktop.note)
    }
    let label = name.isEmpty ? "Friend" : name
    caption = label + (waiting ? " · Waiting · " : state.sent ? " · Sent · " : " · ")
    if desktop.state == .writing && !desktop.sending { desktop.updateCount() }

  }

  func askToRemove() {
    guard connected, !editing, !desktop.sending else { return }
    confirming = true
    error = nil
    desktop.recoverDraft()
    desktop.editor.contentView = view
    render()
    if !desktop.hidden { desktop.editor.makeKeyAndOrderFront(nil) }
  }

  func cancelRemoval() {
    guard !editing else { return }
    confirming = false
    error = nil
    if link == .blocked {
      render()
      return
    }
    desktop.editor.contentView = desktop.sheet
    desktop.recoverDraft()
  }

  func change(_ action: Mailbox.Change, pastedAt: Int? = nil) {
    guard !editing else { return }
    if accessProblem != nil {
      guard case .retry = action else { return }
    }
    revision += 1
    editing = true
    switch action {
    case .cancel, .quiet(.some): incoming?.retire()
    default: break
    }
    self.error = nil
    render()
    changing = Task {
      defer {
        editing = false
        render()
      }
      do {
        let state = try await mailbox.change(action)
        switch action {
        case .retry, .startOver:
          accessProblem = nil
          needsReset = false
          ready = true
        default: break
        }
        if case .join(let value) = action, let pastedAt,
          board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) == value,
          board.changeCount == pastedAt
        {
          board.clearContents()
        }
        apply(state)
      } catch {
        if pauseForAccess(error) { return }
        switch action {
        case .retry, .startOver:
          _ = pauseForAccess(KeyAccessError.unavailable)
        case .quiet:
          desktop.updateQuietMenu(quietUntil)
          NSSound.beep()
        case .cancel, .resetPaused:
          self.error = "Couldn’t save the change. Unlock your Mac and try again."
        default: self.error = "That didn’t work. Check the invite or try a new one."
        }
      }
    }
  }

  func primary() {
    if accessProblem != nil {
      guard !refreshing else { return }
      change(.retry)
      return
    }
    if needsReset {
      change(.startOver)
      return
    }
    if link == .blocked {
      if confirming { cancelRemoval() } else { desktop.editor.close() }
      return
    }
    if confirming {
      change(.cancel)
      return
    }
    switch link {
    case .empty: change(.invite)
    case .invited(let value):
      board.clearContents()
      board.declareTypes(
        [.string, NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")], owner: nil)
      if board.setString(value, forType: .string) {
        copied = board.changeCount
        render()
      }
    case .compare(let hash): change(.approve(hash))
    default: break
    }
  }
  func secondary() {
    if needsReset || accessProblem != nil {
      desktop.editor.close()
    } else if link == .blocked {
      if confirming {
        if let event = NSApp.currentEvent, event.type == .leftMouseUp, event.clickCount > 1 {
          return
        }
        change(.resetPaused)
      } else {
        confirming = true
        error = nil
        render()
      }
    } else if confirming {
      cancelRemoval()
    } else if link == .empty {
      let pastedAt = board.changeCount
      guard let content = board.string(forType: .string) else {
        self.error = "Copy your friend’s invite first."
        render()
        return
      }
      change(.join(content.trimmingCharacters(in: .whitespacesAndNewlines)), pastedAt: pastedAt)
    } else if !connected && link != .removing {
      change(.cancel)
    }
  }

  private(set) var sending: Task<Void, Never>?
  func send(_ text: String) {
    sending = Task {
      do {
        try await mailbox.send(text)
        desktop.note.stringValue = ""
        caption = (name.isEmpty ? "Friend" : name) + " · Waiting · "
      } catch {
        saveFailed = true
        desktop.sending = false
        if pauseForAccess(error) { return }
      }
      desktop.sending = false
      desktop.recoverDraft()
    }
  }
}
