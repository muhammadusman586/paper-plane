import AppKit
import Flight

@MainActor
class Desktop: NSObject, NSApplicationDelegate {
  enum State { case writing, folding, ready, flying, landed, opening, reading }
  let editor = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 360, height: 190), styleMask: [.titled, .closable],
    backing: .buffered, defer: false)
  let note = NSTextField()
  let button = NSButton()
  let plane = PlaneView(frame: NSRect(x: 0, y: 0, width: 112, height: 112))
  let panel = NSPanel(
    contentRect: NSRect(x: 0, y: 0, width: 112, height: 112),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  var state = State.writing
  var screenForLaunch = CGRect.zero
  var flight: Flight?
  var began = 0.0
  var gesture = Gesture()
  var grab: CGPoint?
  var offset = CGPoint.zero
  var moved = false
  var status: NSStatusItem?
  var clock: Timer?
  var now: Double { ProcessInfo.processInfo.systemUptime }
  var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
  var center: CGPoint { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }

  func applicationDidFinishLaunching(_ notification: Notification) {
    configure()
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    status?.button?.image = NSImage(
      systemSymbolName: "paperplane", accessibilityDescription: "Paper Plane")
    status?.menu = NSApp.mainMenu?.items.first?.submenu?.copy() as? NSMenu
    editor.center()
    showEditor()
    clock = Timer(
      timeInterval: 1 / 60, target: self, selector: #selector(refresh), userInfo: nil, repeats: true
    )
    RunLoop.main.add(clock!, forMode: .common)
  }

  func showEditor() { editor.makeKeyAndOrderFront(nil) }
  func showPanel() { panel.orderFrontRegardless() }
  func configure() {
    let menu = NSMenu()
    let items = NSMenu()
    menu.addItem(withTitle: "Paper Plane", action: nil, keyEquivalent: "").submenu = items
    items.addItem(withTitle: "Fold / Throw / Open", action: #selector(advance), keyEquivalent: "\r")
      .target = self
    items.addItem(withTitle: "Bring Back Note", action: #selector(recover), keyEquivalent: "b")
      .target = self
    items.addItem(
      withTitle: "Quit Paper Plane", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    let edit = NSMenu(title: "Edit")
    menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
    for (name, key) in [("Cut", "x"), ("Copy", "c"), ("Paste", "v"), ("Select All", "a")] {
      edit.addItem(
        withTitle: name,
        action: NSSelectorFromString(name == "Select All" ? "selectAll:" : name.lowercased() + ":"),
        keyEquivalent: key)
    }
    NSApp.mainMenu = menu
    editor.title = "Paper Plane · One Mac"
    editor.isReleasedWhenClosed = false
    let hint = NSTextField(
      labelWithString: "Flick right or press ⌘↩ to throw. Click to open.   ⌘Q quits.")
    hint.frame = NSRect(x: 18, y: 16, width: 332, height: 20)
    hint.font = .systemFont(ofSize: 12)
    note.frame = NSRect(x: 18, y: 96, width: 324, height: 88)
    note.placeholderString = "A short note, up to 120 characters"
    note.cell?.wraps = true
    button.frame = NSRect(x: 105, y: 45, width: 150, height: 32)
    button.title = "Fold"
    button.target = self
    button.action = #selector(advance)
    button.bezelStyle = .rounded
    for view in [hint, note, button] { editor.contentView?.addSubview(view) }
    editor.initialFirstResponder = note
    panel.contentView = plane
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.level = .floating
    panel.ignoresMouseEvents = true
    panel.isMovable = false
    plane.press = { [weak self] e in self?.down(e) }
    plane.drag = { [weak self] e in self?.drag(e) }
    plane.release = { [weak self] e in self?.up(e) }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if !flag { recover() }
    return true
  }
  func applicationDidChangeScreenParameters(_ notification: Notification) {
    if ![.writing, .reading].contains(state) { recover() }
  }
  func screen(_ point: CGPoint) -> CGRect {
    CGRect.nearest(to: point, in: NSScreen.screens.map(\.visibleFrame)) ?? editor.frame
  }

  func place(_ point: CGPoint, angle: Double = 0, folded: Double = 1) {
    panel.setFrameOrigin(CGPoint(x: point.x - 56, y: point.y - 56))
    plane.angle = angle
    plane.folded = folded
    plane.needsDisplay = true
  }

  @objc func advance() {
    switch state {
    case .writing:
      guard !note.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        note.stringValue.count <= 120
      else {
        editor.title = "Write 1–120 characters"
        return
      }
      let p = CGPoint(x: editor.frame.midX, y: editor.frame.midY)
      panel.ignoresMouseEvents = true
      state = .folding
      began = now
      place(screen(p).insetBy(dx: 56, dy: 56).fit(p), folded: 0)
      editor.orderOut(nil)
      showPanel()
    case .ready: launch(CGPoint(x: 1100, y: 180))
    case .landed:
      panel.ignoresMouseEvents = true
      state = .opening
      began = now
    case .reading: recover()
    default: break
    }
  }
  func readNote() {
    state = .reading
    panel.orderOut(nil)
    note.isEditable = false
    note.isSelectable = true
    button.title = "Edit & rethrow"
    editor.title = "Delivered on this Mac"
    let frame = screen(center).insetBy(dx: editor.frame.width / 2, dy: editor.frame.height / 2)
    let p = frame.fit(center)
    editor.setFrameOrigin(
      CGPoint(x: p.x - editor.frame.width / 2, y: p.y - editor.frame.height / 2))
    showEditor()
  }

  @objc func recover() {
    panel.orderOut(nil)
    grab = nil
    plane.clip = nil
    flight = nil
    state = .writing
    note.isEditable = true
    button.title = "Fold"
    editor.title = "Paper Plane · One Mac"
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
    defer { grab = nil }
    if state == .landed {
      advance()
      return
    }
    drag(event)
    if moved { launch(gesture.velocity) }
  }
  func launch(_ velocity: CGPoint) {
    grab = nil
    panel.ignoresMouseEvents = true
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
      let u = reduced ? 1 : min(1, elapsed / 0.32)
      place(center, folded: 1 - u)
      if u == 1 { readNote() }
      return
    }
    if state == .folding {
      let u = reduced ? 1 : min(1, elapsed / 0.42)
      place(center, folded: u)
      if u == 1 { state = .ready }
    }
    if let flight {
      let pose = flight.pose(at: reduced ? flight.duration : elapsed)
      place(pose.center, angle: pose.angle)
      plane.clip = screenForLaunch.offsetBy(dx: -panel.frame.minX, dy: -panel.frame.minY)
      if reduced || elapsed >= flight.duration {
        plane.clip = nil
        self.flight = nil
        state = flight.delivered ? .landed : .ready
      }
    }
    let interactive = state == .ready || state == .landed
    let ignore =
      !interactive || (grab == nil && !plane.contains(panel.mouseLocationOutsideOfEventStream))
    if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
  }
}

let app = NSApplication.shared
let desktop = Desktop()
app.setActivationPolicy(.regular)
app.delegate = desktop
app.run()
