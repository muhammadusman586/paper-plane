import AppKit
import Testing
import os

@testable import PaperCrypto
@testable import PaperPlane

@MainActor @Test func compareEveryGroup() {
  _ = NSApplication.shared
  let view = FriendSheet()
  view.render(.compare(Data(0..<32)), name: "", waiting: false)
  #expect(
    view.code.stringValue
      == "00010203 04050607 08090A0B 0C0D0E0F\n10111213 14151617 18191A1B 1C1D1E1F")
  #expect(view.primary.title == "Approve")
  view.render(.approved, name: "", waiting: false)
  #expect(view.code.stringValue.isEmpty && view.primary.isHidden)
}

@MainActor @Test func friendPictures() throws {
  guard let output = ProcessInfo.processInfo.environment["PAPER_PICTURES"] else { return }
  _ = NSApplication.shared
  let root = URL(fileURLWithPath: output)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  let d = Desktop()
  d.hidden = true
  d.configure()
  let v = FriendSheet()
  let samples: [(String, DeliveryState.Link)] = [
    ("add", .empty), ("invite", .invited("")), ("join", .joining),
    ("compare", .compare(Data((0..<32).map { UInt8(($0 * 71 + 37) % 256) }))),
    ("approve", .approved), ("blocked", .blocked),
  ]
  for dark in [false, true] {
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
    d.editor.appearance = appearance
    d.panel.appearance = appearance
    func capture(_ view: NSView, _ name: String) throws {
      view.layoutSubtreeIfNeeded()
      let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: rep)
      let image = NSImage(size: view.bounds.size)
      image.addRepresentation(rep)
      for width in [390, 1280] {
        let height = width == 390 ? 300 : 720
        let bitmap = try #require(
          NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor(calibratedWhite: dark ? 0.105 : 0.94, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.draw(
          at: NSPoint(
            x: (CGFloat(width) - image.size.width) / 2, y: (CGFloat(height) - image.size.height) / 2
          ), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(
          to: root.appendingPathComponent("\(name)-\(dark ? "dark" : "light")-\(width).png"))
      }
    }
    do {
      d.editor.contentView = d.sheet
      d.note.isEditable = true
      d.sheet.read = false
      d.note.stringValue = "Coffee after the rain?"
      d.button.title = "Fold"
      try capture(d.sheet, "before")
      d.editor.contentView = v
      for (name, link) in samples {
        v.render(link, name: "Ash", waiting: false)
        try capture(v, name)
      }
      v.render(.blocked, name: "", waiting: false, confirmingReset: true)
      try capture(v, "confirm-reset")
      v.render(.joining, name: "Sky", waiting: true)
      try capture(v, "offline")
      v.render(
        .empty, name: "", waiting: false,
        error: "Can’t access this store. Unlock your Mac or use the local trial.")
      v.primary.isEnabled = false
      v.secondary.isEnabled = false
      try capture(v, "before-access")
      v.primary.isEnabled = true
      v.secondary.isEnabled = true
      for (name, problem) in [
        ("refused", KeyAccessError.refused), ("cancelled", .cancelled), ("locked", .locked),
        ("unavailable", .unavailable),
      ] {
        v.offerRetry(problem)
        try capture(v, name)
      }
      v.offerReset()
      try capture(v, "start-over")
      d.editor.contentView = d.sheet
      d.count.stringValue = "Ash · 22 / 120"
      try capture(d.sheet, "write")
      d.note.stringValue = ""
      for status in ["Waiting", "Sent"] {
        d.count.stringValue = "Ash · " + status + " · 0 / 120"
        try capture(d.sheet, status.lowercased())
      }
      func menuPreview(_ menu: NSMenu, _ name: String) throws {
        let panel = NSView(frame: d.sheet.bounds)
        d.editor.contentView = panel
        let height = menu.items.reduce(16) { $0 + ($1.isSeparatorItem ? 10 : 23) }
        var y = 133 + height / 2 - 8
        let box = NSBox(frame: NSRect(x: 32, y: 133 - height / 2, width: 324, height: height))
        box.boxType = .custom
        box.cornerRadius = 12
        box.fillColor = .windowBackgroundColor
        box.borderColor = .separatorColor
        panel.addSubview(box)
        for item in menu.items {
          y -= item.isSeparatorItem ? 10 : 23
          if item.isSeparatorItem {
            let line = NSBox(frame: NSRect(x: 46, y: y + 5, width: 296, height: 1))
            line.boxType = .separator
            panel.addSubview(line)
            continue
          }
          let label = NSTextField(labelWithString: item.title)
          label.font = .menuFont(ofSize: 14)
          label.frame = NSRect(x: 58, y: y, width: 282, height: 21)
          if !item.isEnabled { label.textColor = .secondaryLabelColor }
          panel.addSubview(label)
          let key = item.keyEquivalent
          let shortcut = NSTextField(
            labelWithString: item.submenu != nil
              ? "›" : key.isEmpty ? "" : "⌘" + (key == "\r" ? "↩" : key.uppercased()))
          shortcut.frame = NSRect(x: 292, y: y, width: 46, height: 21)
          shortcut.alignment = .right
          shortcut.textColor = .secondaryLabelColor
          panel.addSubview(shortcut)
        }
        try capture(panel, name)
      }
      let commands = try #require(NSApp.mainMenu?.items.first?.submenu)
      let quietMenu = try #require(commands.item(withTitle: "Quiet Time")?.submenu)
      try menuPreview(commands, "menu")
      quietMenu.items.first(where: { $0.tag == QuietChoice.off.rawValue })?.isEnabled = false
      try menuPreview(quietMenu, "choices")
      let tomorrow = try #require(QuietChoice.morning.deadline())
      d.updateQuietMenu(tomorrow)
      try menuPreview(commands, "timed")
      d.updateQuietMenu(.max)
      try menuPreview(commands, "quiet")
      quietMenu.items.first(where: { $0.tag == QuietChoice.off.rawValue })?.isEnabled = true
      try menuPreview(quietMenu, "resume")
      d.updateQuietMenu(nil)
      d.editor.contentView = v
      v.confirmRemoval(error: nil)
      try capture(v, "remove")
      v.confirmRemoval(error: "Couldn’t save the change. Unlock your Mac and try again.")
      try capture(v, "retry")
      v.render(.removing, name: "", waiting: true)
      try capture(v, "removing")
      v.render(.empty, name: "", waiting: false, removalPending: true)
      try capture(v, "pending")
      v.render(.empty, name: "", waiting: false, askFriendToRemove: true)
      try capture(v, "missing-keys")
      d.editor.contentView = d.sheet
      d.note.stringValue = "Coffee after the rain?"
      let friends = Friends(d)
      d.friends = friends
      friends.saveFailed = true
      d.updateCount()
      try capture(d.sheet, "failed")
      friends.caption = "Friend · "
      d.updateCount()
      try capture(d.sheet, "refresh")
      friends.saveFailed = false
      friends.caption = "Friend · Waiting · "
      d.updateCount()
      try capture(d.sheet, "before-retry")
      friends.retrying = true
      d.updateCount()
      try capture(d.sheet, "retrying")
      friends.retrying = false
      for count in [1, 2] {
        friends.heldByClock = count
        d.updateCount()
        try capture(d.sheet, "clock-\(count)")
      }
      d.friends = nil
      d.updateCount()
      try capture(d.plane, "landed")
      d.note.stringValue = "Coffee after the rain?"
      d.note.isEditable = false
      d.sheet.read = true
      d.count.stringValue = "4:15 PM"
      d.button.title = "Done"
      try capture(d.sheet, "opened")
    }
  }
}

@MainActor @Test func twoDesktops() async throws {
  guard let address = ProcessInfo.processInfo.environment["PAPER_TEST_RELAY"] else { return }
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  func setup(_ name: String) -> Desktop {
    let d = Desktop()
    d.hidden = true
    d.configure()
    d.editor.center()
    d.friends = Friends(
      d,
      environment: [
        "PAPER_TRIAL_DIR": root.appendingPathComponent(name).path, "PAPER_TRIAL_NAME": name,
        "PAPER_RELAY": address,
      ])
    d.friends?.present()
    return d
  }
  let ash = setup("Ash")
  let sky = setup("Sky")
  let a = try #require(ash.friends)
  let b = try #require(sky.friends)
  _ = try await a.mailbox.load()
  _ = try await b.mailbox.load()
  _ = try await a.mailbox.change(.invite)
  guard case .invited(let invite) = try await a.mailbox.sync().link else {
    throw PaperError.invalidState
  }
  _ = try await b.mailbox.change(.join(invite))
  _ = try await b.mailbox.sync()
  guard case .compare(let first) = try await a.mailbox.sync().link,
    case .compare(let second) = try await b.mailbox.sync().link, first == second
  else { throw PaperError.authentication }
  _ = try await a.mailbox.change(.approve(first))
  a.apply(try await a.mailbox.sync())
  #expect(!a.connected)
  _ = try await b.mailbox.change(.approve(second))
  b.apply(try await b.mailbox.sync())
  a.apply(try await a.mailbox.sync())
  #expect(a.connected && b.connected)
  sky.note.stringValue = "draft"
  ash.note.stringValue = "synthetic"
  ash.advance()
  ash.tick(ash.began + 2)
  ash.advance()
  ash.tick(ash.began + 5)
  #expect(ash.sending)
  await a.sending?.value
  a.apply(try await a.mailbox.sync())
  #expect(a.caption.contains("Sent"))
  b.apply(try await b.mailbox.sync())
  let arrival = try #require(b.incoming)
  arrival.tick(arrival.began + 2)
  await arrival.operation?.value
  #expect(arrival.state == .landed)
  #expect(arrival.plane.accessibilityPerformPress())
  await arrival.operation?.value
  arrival.tick(arrival.began + 2)
  #expect(arrival.state == .reading)
  #expect(arrival.note.string == "synthetic")
  #expect(sky.note.string == "draft")
  arrival.windowWillClose(Notification(name: NSWindow.willCloseNotification))
  await arrival.operation?.value
  let final = try await b.mailbox.sync()
  #expect(final.landing == nil)
  b.ready = true
  b.send("")
  await b.sending?.value
  b.apply(try await b.mailbox.sync())
  #expect(sky.count.stringValue.hasPrefix("Couldn’t save"))
  sky.note.stringValue = "draft"
  #expect(!b.saveFailed)
  try await a.mailbox.send("fixture")
  a.apply(try await a.mailbox.sync())
  b.apply(try await b.mailbox.sync())
  let flight = try #require(b.incoming)
  #expect(flight.state == .flying)
  let item = NSMenuItem()
  item.tag = QuietChoice.indefinite.rawValue
  sky.setQuiet(item)
  #expect(b.incoming == nil && flight.clock == nil)
  await b.changing?.value
  b.apply(try await b.mailbox.sync())
  #expect(b.incoming == nil && b.quietUntil == .max)
  item.tag = QuietChoice.off.rawValue
  sky.setQuiet(item)
  await b.changing?.value
  #expect(b.incoming?.message == flight.message)
  sky.removeFriend()
  b.apply(try await b.mailbox.sync())
  #expect(b.confirming && b.view.primary.title == "Remove")
  b.secondary()
  #expect(b.connected && !b.confirming && sky.note.string == "draft")
  try await b.mailbox.send("fixture")
  b.apply(try await b.mailbox.sync())
  let received = try await a.mailbox.sync()
  a.ready = true
  try await a.mailbox.send("fixture")
  let paused = DeliveryState(
    link: .blocked, quietUntil: nil, askFriendToRemove: false, removalPending: false, waiting: true,
    retrying: true, heldByClock: 0, sent: true, landing: received.landing, shown: false)
  a.apply(paused)
  a.secondary()
  #expect(!a.editing)
  #expect(a.view.primary.title == "Cancel")
  guard !a.editing else {
    await a.changing?.value
    return
  }
  a.apply(paused)
  #expect(a.view.primary.title == "Cancel")
  a.primary()
  #expect(a.view.heading.stringValue == "Connection paused")
  let kept = try await a.mailbox.load()
  #expect(kept.waiting && kept.landing != nil && kept.landing == received.landing)
  a.secondary()
  a.apply(kept)
  #expect(ash.editor.contentView === ash.sheet && a.connected)
  a.secondary()
  #expect(!a.editing)
  a.apply(paused)
  #expect(a.view.primary.title == "Close")
  a.secondary()
  a.secondary()
  await a.changing?.value
  #expect(a.connected)
  a.apply(try await a.mailbox.sync())
  #expect(a.connected && !a.waiting)
  sky.removeFriend()
  b.primary()
  await b.changing?.value
  #expect(b.link == .empty && b.incoming == nil)
  b.apply(try await b.mailbox.sync())
  #expect(b.link == .empty && sky.note.string == "draft")
  a.apply(try await a.mailbox.sync())
  #expect(a.link == .blocked)
  let saved = try #require(a.incoming)
  saved.tick(saved.began + 2)
  await saved.operation?.value
  saved.advance()
  await saved.operation?.value
  saved.tick(saved.began + 2)
  #expect(saved.state == .reading)
  saved.windowWillClose(Notification(name: NSWindow.willCloseNotification))
  await saved.operation?.value
  a.secondary()
  #expect(!a.editing && a.link == .blocked)
  #expect(a.view.primary.title == "Cancel")
  #expect(a.view.secondary.keyEquivalent.isEmpty)
  a.secondary()
  await a.changing?.value
  #expect(a.link == .empty && a.removalPending)
}

@MainActor @Test func quietOptions() throws {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
  let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 7)))
  let hour = try #require(QuietChoice.hour.deadline(now: now))
  #expect(hour == UInt64(now.timeIntervalSince1970) + 3600)
  let morning = try #require(QuietChoice.morning.deadline(now: now, calendar: calendar))
  #expect(morning == UInt64(now.timeIntervalSince1970) + 24 * 3600)
  #expect(QuietChoice.indefinite.deadline() == .max)
  #expect(QuietChoice.off.deadline() == nil)
}

@MainActor @Test func pastedInviteClearsOnlyWhenUnchanged() async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let source = try Delivery(directory: root, keys: MemoryKeys())
  let value = try source.invite()
  for replace in [true, false] {
    let desktop = Desktop()
    desktop.hidden = true
    desktop.configure()
    let friends = Friends(
      desktop, board: board,
      environment: ["PAPER_TRIAL_DIR": root.appendingPathComponent(UUID().uuidString).path])
    desktop.friends = friends
    _ = try await friends.mailbox.load()
    board.clearContents()
    board.setString(value, forType: .string)
    friends.secondary()
    if replace {
      board.clearContents()
      board.setString("replacement", forType: .string)
    }
    await friends.changing?.value
    #expect(friends.link == .joining)
    let correct =
      replace
      ? board.string(forType: .string) == "replacement" : board.string(forType: .string) == nil
    #expect(correct)
  }
}

@MainActor @Test func mismatchRequiresExplicitReset() async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let keys = MemoryKeys()
  do {
    let store = try Delivery(directory: root, keys: keys)
    _ = try store.invite()
  }
  let desktop = Desktop()
  desktop.hidden = true
  desktop.configure()
  let friends = Friends(desktop, environment: ["PAPER_TRIAL_DIR": root.path])
  desktop.friends = friends
  await friends.refresh()
  #expect(friends.needsReset && friends.view.primary.title == "Start over")
  friends.secondary()
  await friends.refresh()
  do {
    let original = try Delivery(directory: root, keys: keys)
    guard case .invited = try original.state().link else { throw PaperError.invalidState }
  }
  friends.present()
  friends.primary()
  await friends.changing?.value
  #expect(!friends.needsReset && friends.ready && friends.link == .empty)
  #expect(friends.view.detail.stringValue.contains("couldn’t close"))
  #expect(friends.view.detail.stringValue.contains("old friend"))
  _ = try await friends.mailbox.change(.invite)
}

@MainActor @Test func badReplyLeavesInviteUsable() async throws {
  guard let address = ProcessInfo.processInfo.environment["PAPER_TEST_BAD_RELAY"] else { return }
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let desktop = Desktop()
  desktop.hidden = true
  desktop.configure()
  let friends = Friends(
    desktop, environment: ["PAPER_TRIAL_DIR": root.path, "PAPER_RELAY": address])
  desktop.friends = friends
  await friends.refresh()
  friends.present()
  friends.primary()
  await friends.changing?.value
  await friends.refresh()
  #expect(friends.ready && friends.waiting && !friends.needsReset)
  #expect(friends.view.primary.isEnabled && friends.view.secondary.isEnabled)
  #expect(friends.view.detail.stringValue == "Can’t connect right now. We’ll keep trying.")
  friends.secondary()
  await friends.changing?.value
  #expect(friends.link == .empty)
}

@MainActor @Test func pausedCloseAndReturnAreSafe() async throws {
  _ = NSApplication.shared
  let desktop = Desktop()
  desktop.hidden = true
  desktop.configure()
  let friends = Friends(
    desktop, environment: ["PAPER_TRIAL_DIR": FileManager.default.temporaryDirectory.path])
  desktop.friends = friends
  friends.ready = true
  friends.link = .blocked
  friends.present()
  let view = friends.view
  #expect(view.primary.title == "Close")
  #expect(view.secondary.title == "Reset…")
  #expect(view.secondary.keyEquivalent.isEmpty)
  #expect(!view.detail.stringValue.contains("Reset"))
  let enter = try #require(
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
      windowNumber: desktop.editor.windowNumber,
      context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
      keyCode: 36))
  #expect(view.performKeyEquivalent(with: enter))
  #expect(!friends.editing && friends.link == .blocked)
  friends.present()
  friends.secondary()
  #expect(view.primary.title == "Cancel" && view.primary.keyEquivalent == "\r")
  #expect(view.secondary.title == "Reset" && view.secondary.keyEquivalent.isEmpty)
  #expect(view.detail.stringValue.contains("saved and waiting notes"))
  #expect(view.detail.stringValue.contains("friendship"))
  #expect(view.performKeyEquivalent(with: enter))
  #expect(view.primary.title == "Close" && !friends.editing)
  friends.secondary()
  desktop.closeNote()
  #expect(view.primary.title == "Close")
  await friends.changing?.value
  withExtendedLifetime(desktop) {}
}

@Test func packagedRelayWins() {
  let override = ["PAPER_RELAY": "http://127.0.0.1:4000"]
  let packaged = ["PaperRelayURL": "https://example.invalid"]
  #expect(Mailbox.address(info: packaged, env: override) == "https://example.invalid")
  #expect(Mailbox.address(info: [:], env: [:]) == "http://127.0.0.1:8787")
  #expect(Mailbox.address(info: [:], env: override) == override["PAPER_RELAY"])
  #expect(Mailbox.address(info: ["PaperRelayURL": 42], env: override).isEmpty)
}

private final class CountingKeys: KeyStorage, Sendable {
  struct State {
    var reads = 0
    var failure: KeyAccessError?
    var writeFailure: KeyAccessError?
    var marker: Data?
  }
  let state = OSAllocatedUnfairLock(initialState: State())
  func load(_ id: Data) throws -> Data? {
    try state.withLock {
      $0.reads += 1
      if let failure = $0.failure { throw failure }
      return $0.marker
    }
  }
  func checkAccess() throws {
    if state.withLock({ $0.failure == .locked }) { throw KeyAccessError.locked }
  }
  func save(_ value: Data, for id: Data) throws {
    try state.withLock {
      if let failure = $0.writeFailure { throw failure }
      $0.marker = value
    }
  }
  func remove(_ id: Data) { state.withLock { $0.marker = nil } }
}

@MainActor @Test(arguments: [KeyAccessError.refused, .cancelled, .unavailable])
func refusedKeyAccessPausesRefresh(_ problem: KeyAccessError) async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let keys = CountingKeys()
  _ = try Delivery(directory: root, keys: keys)
  let initial = keys.state.withLock { state in
    state.failure = problem
    state.reads = 0
    return state.marker
  }
  let desktop = Desktop()
  desktop.hidden = true
  desktop.configure()
  let friends = Friends(desktop, environment: ["PAPER_TRIAL_DIR": root.path], vault: keys)
  desktop.friends = friends
  for _ in 0..<30 { await friends.refresh() }
  let count = keys.state.withLock { $0.reads }
  #expect(count == 1)
  #expect(!friends.ready && !friends.needsReset)
  #expect(friends.view.primary.title == "Try again" && friends.view.primary.isEnabled)
  #expect(desktop.editor.contentView === friends.view)
  #expect(friends.view.secondary.title == "Not now")
  let message = friends.view.detail.stringValue
  #expect(!message.contains("store") && !message.contains("local trial"))
  switch problem {
  case .refused: #expect(message.contains("Choose Always Allow"))
  case .cancelled: #expect(message.contains("cancelled"))
  case .locked: Issue.record("Unexpected lock")
  case .unavailable: #expect(message.contains("other copy"))
  }
  #expect(keys.state.withLock { $0.marker == initial })
  friends.primary()
  await friends.changing?.value
  for _ in 0..<30 { await friends.refresh() }
  #expect(!friends.ready && !friends.needsReset)
  #expect(keys.state.withLock { $0.reads == 2 && $0.marker == initial })
  keys.state.withLock { $0.failure = nil }
  for _ in 0..<30 { await friends.refresh() }
  #expect(!friends.ready && keys.state.withLock { $0.reads == 2 })
  friends.primary()
  await friends.changing?.value
  #expect(friends.ready && !friends.needsReset)
  for _ in 0..<30 { await friends.refresh() }
  #expect(keys.state.withLock { $0.reads == 3 && $0.marker == initial })
}

@MainActor @Test func deniedWriteDoesNotPromptForReadback() async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let keys = CountingKeys()
  let desktop = Desktop()
  desktop.hidden = true
  desktop.configure()
  let friends = Friends(desktop, environment: ["PAPER_TRIAL_DIR": root.path], vault: keys)
  desktop.friends = friends
  await friends.refresh()
  keys.state.withLock { $0.writeFailure = .refused }
  friends.primary()
  await friends.changing?.value
  for _ in 0..<30 { await friends.refresh() }
  #expect(keys.state.withLock { $0.reads == 1 })
  #expect(!friends.ready && !friends.needsReset && friends.view.primary.title == "Try again")
  keys.state.withLock { $0.writeFailure = nil }
  friends.primary()
  await friends.changing?.value
  #expect(friends.ready && friends.link == .empty)
  #expect(keys.state.withLock { $0.reads == 2 })
}

@MainActor @Test(arguments: [true, false])
func lockRecoversAutomatically(atLaunch: Bool) async throws {
  _ = NSApplication.shared
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let keys = CountingKeys()
  let desktop = Desktop()
  desktop.hidden = true
  desktop.configure()
  let friends = Friends(desktop, environment: ["PAPER_TRIAL_DIR": root.path], vault: keys)
  desktop.friends = friends
  if !atLaunch { await friends.refresh() }
  let before = atLaunch ? 0 : 1
  keys.state.withLock { $0.failure = .locked }
  for _ in 0..<30 { await friends.refresh() }
  #expect(!friends.ready && !friends.needsReset)
  #expect(friends.view.detail.stringValue.contains("Unlock your Mac"))
  #expect(keys.state.withLock { $0.reads == before })
  keys.state.withLock { $0.failure = nil }
  for _ in 0..<30 { await friends.refresh() }
  #expect(friends.ready && keys.state.withLock { $0.reads == before + 1 })
}
