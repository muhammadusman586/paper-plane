import AppKit
import PaperCrypto
import Testing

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
      v.render(.joining, name: "Sky", waiting: true)
      try capture(v, "offline")
      d.editor.contentView = d.sheet
      d.count.stringValue = "Ash · 22 / 120"
      try capture(d.sheet, "write")
      d.note.stringValue = ""
      for status in ["Waiting", "Sent"] {
        d.count.stringValue = "Ash · " + status + " · 0 / 120"
        try capture(d.sheet, status.lowercased())
      }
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
}
