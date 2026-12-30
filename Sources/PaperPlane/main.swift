import AppKit
import Flight

@MainActor
class Desktop: NSObject, NSApplicationDelegate {
  enum State { case writing, folding, ready, flying, landed, opening, reading }
  let editor = NoteWindow(
    contentRect: NSRect(x: 0, y: 0, width: 388, height: 266), styleMask: [.borderless, .closable],
    backing: .buffered, defer: false)
  let sheet = Sheet()
  let count = NSTextField(labelWithString: "")
  let note = Note(frame: NSRect(x: 49, y: 77, width: 290, height: 138))
  let button = FoldButton()
  let plane = PlaneView(frame: NSRect(x: 0, y: 0, width: 448, height: 448))
  let panel = PlanePanel(
    contentRect: NSRect(x: 0, y: 0, width: 448, height: 448), styleMask: [.borderless],
    backing: .buffered, defer: false)
  private var previousDraft: String?
  private var localMouse: Any?
  private var globalMouse: Any?
  var friends: Friends?
  var hidden = false
  var sending = false
  var state = State.writing {
    didSet {
      clock?.invalidate()
      clock = nil
      panel.ignoresMouseEvents = state != .ready && state != .landed
      plane.setAccessibilityLabel(state == .landed ? "Landed plane, open note" : "Throw plane")
      trackPointer()
      guard state == .folding || state == .flying || state == .opening else { return }
      let timer = Timer(
        timeInterval: 1 / 60, target: self, selector: #selector(refresh), userInfo: nil,
        repeats: true)
      clock = timer
      RunLoop.main.add(timer, forMode: .common)
    }
  }
  var screenForLaunch = CGRect.zero
  var flight: Flight?
  var began = 0.0
  var gesture = Gesture()
  var grab: CGPoint?
  var offset = CGPoint.zero
  var moved = false
  var status: NSStatusItem?
  private(set) var clock: Timer?
  var now: Double { ProcessInfo.processInfo.systemUptime }
  var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
  var center: CGPoint { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }

  func applicationDidFinishLaunching(_ notification: Notification) {
    hidden = CommandLine.arguments.contains("--offscreen")
    configure()
    if !hidden {
      status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      status?.button?.image = NSImage(
        systemSymbolName: "paperplane", accessibilityDescription: "Paper Plane")
      status?.menu = NSApp.mainMenu?.items.first?.submenu?.copy() as? NSMenu
    }
    editor.center()
    friends = Friends(self)
    friends?.start()
    openInFront()
  }

  func openInFront() {
    guard !hidden else { return }
    NSApp.activate()
    if panel.isVisible {
      panel.orderFrontRegardless()
    } else {
      showEditor()
      editor.orderFrontRegardless()
    }
  }

  func showEditor() {
    guard !hidden else { return }
    editor.makeKeyAndOrderFront(nil)
    editor.makeFirstResponder(note)
  }
  func showPanel() { if !hidden { panel.orderFront(nil) } }

  func syncMouse(at point: CGPoint? = nil) {
    guard grab == nil, state == .ready || state == .landed else { return }
    panel.ignoresMouseEvents = !plane.contains(point ?? panel.mouseLocationOutsideOfEventStream)
  }

  func trackPointer() {
    if let localMouse { NSEvent.removeMonitor(localMouse) }
    if let globalMouse { NSEvent.removeMonitor(globalMouse) }
    localMouse = nil
    globalMouse = nil
    guard panel.isVisible, state == .ready || state == .landed else { return }
    syncMouse()
    localMouse = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
      self?.syncMouse()
      return event
    }
    globalMouse = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
      self?.syncMouse()
    }
  }

  @objc func addFriend() { friends?.present() }
  @objc func newNote() {
    guard !sending, editor.contentView === sheet else { return }
    if !note.string.isEmpty { previousDraft = note.string }
    note.stringValue = ""
    recoverDraft()
  }
  @objc func closeNote() {
    if let reader = friends?.incoming, reader.editor.isKeyWindow {
      reader.editor.close()
    } else if friends?.confirming == true {
      friends?.cancelRemoval()
    } else if editor.contentView !== sheet && friends?.name == "" {
      editor.contentView = sheet
      showEditor()
    } else {
      editor.close()
    }
  }
  func configure(menuEnabled: Bool = true) {
    if menuEnabled {
      let menu = NSMenu()
      let items = NSMenu()
      menu.addItem(withTitle: "Paper Plane", action: nil, keyEquivalent: "").submenu = items
      items.addItem(withTitle: "Add Friend", action: #selector(addFriend), keyEquivalent: "f")
        .target = self
      addFriendControls(to: items)
      items.addItem(.separator())
      items.addItem(withTitle: "New Note", action: #selector(newNote), keyEquivalent: "n").target =
        self
      items.addItem(withTitle: "Bring Back Note", action: #selector(recover), keyEquivalent: "b")
        .target = self
      items.addItem(
        withTitle: "Fold / Throw / Open", action: #selector(advance), keyEquivalent: "\r"
      )
      .target = self
      items.addItem(withTitle: "Close Note", action: #selector(closeNote), keyEquivalent: "w")
        .target = self
      items.addItem(.separator())
      items.addItem(
        withTitle: "Quit Paper Plane", action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q")
      let edit = NSMenu(title: "Edit")
      menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
      for (name, key) in [("Cut", "x"), ("Copy", "c"), ("Paste", "v"), ("Select All", "a")] {
        edit.addItem(
          withTitle: name,
          action: NSSelectorFromString(
            name == "Select All" ? "selectAll:" : name.lowercased() + ":"),
          keyEquivalent: key)
      }
      NSApp.mainMenu = menu
    }
    editor.title = "Paper Plane"
    editor.isReleasedWhenClosed = false
    editor.isOpaque = false
    editor.backgroundColor = .clear
    editor.hasShadow = false
    editor.isMovableByWindowBackground = true
    editor.contentView = sheet
    note.isRichText = false
    note.importsGraphics = false
    note.drawsBackground = false
    note.isVerticallyResizable = false
    note.isHorizontallyResizable = false
    note.textContainer?.lineFragmentPadding = 0
    note.textContainer?.containerSize = CGSize(width: 290, height: CGFloat.greatestFiniteMagnitude)
    note.textContainer?.widthTracksTextView = true
    note.textContainer?.heightTracksTextView = false
    note.insertionPointColor = NSColor(cgColor: color(0xe6ac00))!
    note.textColor = .labelColor
    note.setAccessibilityLabel("Note, up to 120 characters")
    count.frame = NSRect(x: 48, y: 53, width: 185, height: 16)
    count.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
    count.textColor = .secondaryLabelColor
    note.changed = { [weak self] in
      self?.friends?.saveFailed = false
      self?.updateCount()
    }
    note.fit()
    button.frame = NSRect(x: 273, y: 45, width: 69, height: 31)
    button.isBordered = false
    button.title = "Fold"
    button.setAccessibilityLabel("Fold note")
    button.target = self
    button.action = #selector(advance)
    button.keyEquivalent = "\r"
    button.keyEquivalentModifierMask = .command
    for view in [note, count, button] { sheet.addSubview(view) }
    editor.initialFirstResponder = note
    plane.setAccessibilityElement(true)
    plane.setAccessibilityRole(.button)
    plane.activate = { [weak self] in self?.advance() }
    panel.acceptsMouseMovedEvents = true
    panel.contentView = plane
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.level = .floating
    panel.ignoresMouseEvents = true
    panel.isMovable = false
    panel.isReleasedWhenClosed = false
    plane.press = { [weak self] e in self?.down(e) }
    plane.drag = { [weak self] e in self?.drag(e) }
    plane.release = { [weak self] e in self?.up(e) }
  }

  func updateCount() {
    let prefix = friends?.saveFailed == true ? "Couldn’t save · " : friends?.caption ?? ""
    let held = friends?.heldByClock ?? 0
    let showStatus = (friends?.retrying == true || held > 0) && friends?.saveFailed != true
    count.frame =
      showStatus
      ? NSRect(x: 48, y: 45, width: 218, height: 32) : NSRect(x: 48, y: 53, width: 185, height: 16)
    count.maximumNumberOfLines = showStatus ? 2 : 1
    count.usesSingleLineMode = !showStatus
    count.font =
      showStatus ? .systemFont(ofSize: 11) : .monospacedSystemFont(ofSize: 11, weight: .regular)
    var status = prefix
    if showStatus {
      if held > 0 {
        let notes = held == 1 ? "1 note" : "\(held) notes"
        status = "Clock was ahead. \(notes) waiting.\n"
      } else {
        status = "Can’t connect right now.\nWe’ll keep trying.    "
      }
    }
    count.stringValue = status + "\(note.string.count) / 120"
    button.isEnabled =
      !note.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && note.string.count <= Note.limit && note.string.utf8.count <= 1024
  }

  func captureSheet() {
    sheet.layoutSubtreeIfNeeded()
    if let image = sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds) {
      sheet.cacheDisplay(in: sheet.bounds, to: image)
      plane.snapshot = image
    }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if !flag { recover() }
    openInFront()
    return true
  }
  func applicationDidChangeScreenParameters(_ notification: Notification) {
    if ![.writing, .reading].contains(state) { recover() }
  }
  func screen(_ point: CGPoint) -> CGRect {
    CGRect.nearest(to: point, in: NSScreen.screens.map(\.visibleFrame)) ?? editor.frame
  }

  func place(_ point: CGPoint, angle: Double = 0, folded: Double = 1) {
    panel.setFrameOrigin(CGPoint(x: point.x - plane.bounds.midX, y: point.y - plane.bounds.midY))
    plane.angle = angle
    plane.folded = folded
    plane.needsDisplay = true
  }

  @objc func advance() {
    if let reader = friends?.incoming, reader.editor.isKeyWindow {
      reader.advance()
      return
    }
    guard !sending, editor.contentView === sheet else { return }
    switch state {
    case .writing:
      guard button.isEnabled, !note.hasMarkedText() else { return }
      friends?.saveFailed = false
      updateCount()
      captureSheet()
      let p = CGPoint(x: editor.frame.midX, y: editor.frame.midY)
      state = .folding
      began = now
      place(screen(p).insetBy(dx: 168, dy: 106).fit(p), folded: 0)
      editor.orderOut(nil)
      showPanel()
    case .ready: launch(CGPoint(x: 1100, y: 180))
    case .landed:
      sheet.read = true
      note.isEditable = false
      note.isSelectable = true
      note.setSelectedRange(NSRange(location: 0, length: 0))
      count.stringValue = Date.now.formatted(date: .omitted, time: .shortened)
      button.title = self is Incoming ? "Done" : "Edit"
      button.setAccessibilityLabel(self is Incoming ? "Close note" : "Edit note")
      captureSheet()
      state = .opening
      began = now
    case .reading: recover()
    default: break
    }
  }
  func readNote() {
    state = .reading
    panel.orderOut(nil)
    plane.snapshot = nil
    let frame = screen(center).insetBy(dx: editor.frame.width / 2, dy: editor.frame.height / 2)
    let p = frame.fit(center)
    editor.setFrameOrigin(
      CGPoint(x: p.x - editor.frame.width / 2, y: p.y - editor.frame.height / 2))
    showEditor()
  }

  @objc func recover() {
    guard !sending else { return }
    if editor.contentView !== sheet {
      showEditor()
      return
    }
    if note.string.isEmpty, let previousDraft {
      note.stringValue = previousDraft
      self.previousDraft = nil
    }
    recoverDraft()
  }

  func recoverDraft() {
    panel.orderOut(nil)
    grab = nil
    plane.clip = nil
    flight = nil
    plane.lift = 0
    plane.bank = 0
    state = .writing
    note.isEditable = true
    sheet.read = false
    plane.snapshot = nil
    button.title = "Fold"
    button.setAccessibilityLabel("Fold note")
    updateCount()
    showEditor()
  }

  func point(_ event: NSEvent) -> CGPoint { panel.convertPoint(toScreen: event.locationInWindow) }
  func down(_ event: NSEvent) {
    guard state == .ready || state == .landed, plane.contains(event.locationInWindow) else {
      return
    }
    let p = point(event)
    grab = p
    moved = false
    offset = CGPoint(x: center.x - p.x, y: center.y - p.y)
    gesture = Gesture()
    gesture.record(p, at: event.timestamp)
  }
  func drag(_ event: NSEvent) {
    guard let grab, state == .ready else { return }
    let p = point(event)
    gesture.record(p, at: event.timestamp)
    moved = moved || hypot(grab.x - p.x, grab.y - p.y) > 3
    place(CGPoint(x: p.x + offset.x, y: p.y + offset.y))
  }
  func up(_ event: NSEvent) {
    guard grab != nil else { return }
    defer {
      grab = nil
      if panel.isVisible { syncMouse() }
    }
    if state == .landed {
      advance()
      return
    }
    drag(event)
    if moved { launch(gesture.velocity) } else { advance() }
  }
  func launch(_ velocity: CGPoint) {
    grab = nil
    state = .flying
    began = now
    screenForLaunch = screen(center)
    flight = Flight(start: center, velocity: velocity, screen: screenForLaunch)
  }

  @objc func refresh() { tick(now) }
  func tick(_ time: Double) {
    guard state != .writing && state != .reading else { return }
    let elapsed = time - began
    if state == .opening {
      let u = reduced ? 1 : min(1, elapsed / 0.85)
      place(center, folded: 1 - ease(u))
      if u == 1 { readNote() }
      return
    }
    if state == .folding {
      let u = reduced ? 1 : min(1, elapsed / 0.92)
      place(center, folded: ease(u))
      if u == 1 {
        plane.snapshot = nil
        state = .ready
      }
    }
    if let flight {
      if flight.delivered, let friends, friends.connected, reduced || elapsed >= flight.exitTime {
        self.flight = nil
        plane.clip = nil
        panel.orderOut(nil)
        sending = true
        state = .writing
        friends.send(note.string)
        return
      }
      let pose = flight.pose(at: reduced ? flight.duration : elapsed)
      plane.lift = reduced ? 0 : ease(elapsed / 0.26) * ease((flight.duration - elapsed) / 0.28)
      plane.bank = 0.17 * sin(elapsed * 6) * plane.lift
      let safe = screenForLaunch.insetBy(dx: 116, dy: 76)
      let end = safe.fit(pose.center)
      let settle = reduced ? 1 : ease(1 - (flight.duration - elapsed) / 0.28)
      place(
        CGPoint(
          x: pose.center.x + (end.x - pose.center.x) * settle,
          y: pose.center.y + (end.y - pose.center.y) * settle), angle: pose.angle)
      plane.clip = screenForLaunch.offsetBy(dx: -panel.frame.minX, dy: -panel.frame.minY)
      if reduced || elapsed >= flight.duration {
        plane.clip = nil
        self.flight = nil
        state = flight.delivered ? .landed : .ready
      }
    }

  }
}

let app = NSApplication.shared
let desktop = Desktop()
app.setActivationPolicy(CommandLine.arguments.contains("--offscreen") ? .prohibited : .accessory)
app.delegate = desktop
app.run()
