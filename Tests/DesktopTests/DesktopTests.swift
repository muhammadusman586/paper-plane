import AppKit
import Testing

@testable import PaperPlane

@MainActor
private final class HiddenDesktop: Desktop {
  var reduce = false
  override var reduced: Bool { reduce }
  var editorRequests = 0
  override func showEditor() { editorRequests += 1 }
  override func showPanel() {}

  func mouse(_ type: NSEvent.EventType, _ x: Double, _ time: Double) -> NSEvent {
    NSEvent.mouseEvent(
      with: type, location: NSPoint(x: plane.bounds.midX + x, y: plane.bounds.midY + 3),
      modifierFlags: [], timestamp: time,
      windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
  }
}

@MainActor @Test func hiddenRoundTrip() {
  _ = NSApplication.shared
  let d = HiddenDesktop()
  d.configure()
  d.editor.center()
  d.advance()
  #expect(d.state == .writing)
  d.note.stringValue = "test"
  d.advance()
  #expect(d.panel.ignoresMouseEvents)
  d.tick(d.began + 1)
  #expect(d.state == .ready)
  #expect(!d.plane.contains(CGPoint(x: 12, y: 8)))
  #expect(d.plane.contains(CGPoint(x: d.plane.bounds.midX, y: d.plane.bounds.midY + 3)))
  d.plane.mouseDown(with: d.mouse(.leftMouseDown, 0, 1))
  d.plane.mouseUp(with: d.mouse(.leftMouseUp, 9, 1.08))
  #expect(d.state == .flying)
  #expect(d.panel.ignoresMouseEvents)
  d.tick(d.began + 1)
  #expect(d.state == .ready)
  d.plane.mouseDown(with: d.mouse(.leftMouseDown, 0, 2))
  d.plane.mouseDragged(with: d.mouse(.leftMouseDragged, 54, 2.03))
  d.plane.mouseUp(with: d.mouse(.leftMouseUp, 52, 2.06))
  #expect(d.flight?.loop == true)
  d.tick(d.began + 10)
  #expect(d.state == .landed)
  d.plane.mouseDown(with: d.mouse(.leftMouseDown, 0, 3))
  d.plane.mouseUp(with: d.mouse(.leftMouseUp, 0, 3.05))
  #expect(d.state == .opening)
  d.tick(d.began + 1)
  #expect(d.state == .reading)
  #expect(d.note.stringValue == "test")
  d.recover()
  d.reduce = true
  d.advance()
  d.tick(d.began)
  d.advance()
  d.tick(d.began)
  #expect(d.state == .landed)
  #expect(!d.panel.isVisible && !d.editor.isVisible)
}

@MainActor @Test func timerOnlyRunsDuringAnimation() throws {
  _ = NSApplication.shared
  let d = HiddenDesktop()
  d.configure()
  defer { d.recover() }
  #expect(d.clock == nil)
  d.note.stringValue = "test"
  d.advance()
  let fold = try #require(d.clock)
  #expect(fold.isValid && d.panel.ignoresMouseEvents)
  d.tick(d.began + 1)
  #expect(!fold.isValid && d.clock == nil)
  #expect(!d.panel.isOpaque && d.panel.backgroundColor == .clear && !d.panel.ignoresMouseEvents)
  d.launch(.zero)
  let drop = try #require(d.clock)
  d.tick(d.began + 1)
  #expect(!drop.isValid && d.clock == nil && d.state == .ready)
  d.advance()
  let flight = try #require(d.clock)
  #expect(flight.isValid && d.panel.ignoresMouseEvents)
  d.tick(d.began + 10)
  #expect(!flight.isValid && d.clock == nil && !d.panel.ignoresMouseEvents)
  d.advance()
  let opening = try #require(d.clock)
  d.tick(d.began + 1)
  #expect(!opening.isValid && d.clock == nil && d.state == .reading)
  d.recover()
  d.advance()
  let interrupted = try #require(d.clock)
  d.recover()
  #expect(!interrupted.isValid && d.clock == nil)
}

@MainActor @Test func closingKeepsDraftForMenuRecovery() throws {
  let app = NSApplication.shared
  let d = HiddenDesktop()
  d.configure()
  d.note.stringValue = "unsent"
  d.editor.close()
  #expect(!d.applicationShouldTerminateAfterLastWindowClosed(app))
  #expect(!d.editor.isReleasedWhenClosed)
  let commands = try #require(app.mainMenu?.items.first?.submenu?.copy() as? NSMenu)
  let bringBack = try #require(commands.item(withTitle: "Bring Back Note"))
  commands.performActionForItem(at: commands.index(of: bringBack))
  #expect(d.editorRequests == 1)
  #expect(d.note.stringValue == "unsent" && d.note.isEditable)
  #expect(
    commands.item(withTitle: "Quit Paper Plane")?.action == #selector(NSApplication.terminate(_:)))
}

@MainActor @Test func projectedFacesMatchClicks() {
  _ = NSApplication.shared
  let d = HiddenDesktop()
  d.configure()
  let view = d.plane
  for turn in 0..<16 {
    view.lift = turn == 0 ? 0 : 1
    view.angle = Double(turn) * .pi / 8
    view.bank = 0.17 * sin(view.angle)
    let model = view.paper
    let paths = model.faces().map { face in
      path(face.vertices.map { model.project($0).applying(view.transform) })
    }
    var inside = 0
    var outside = 0
    for x in stride(from: 125, through: 325, by: 13) {
      for y in stride(from: 125, through: 325, by: 13) {
        let point = CGPoint(x: x, y: y)
        let expected = paths.contains { $0.contains(point) }
        if expected { inside += 1 } else { outside += 1 }
        #expect(view.contains(point) == expected)
      }
    }
    #expect(inside > 0 && outside > inside)
  }
}

@MainActor @Test func multilingualNotesFit() {
  _ = NSApplication.shared
  let d = HiddenDesktop()
  d.configure()
  for sample in [
    String(repeating: "W", count: 120), String(repeating: "👨‍👩‍👧‍👦", count: 120),
    String(String(repeating: "کیا ہم آج مل سکتے ہیں؟ ", count: 8).prefix(120)),
    "first\nsecond\nthird\nfourth\nfifth",
  ] {
    d.note.stringValue = sample
    #expect(d.note.string == sample)
    #expect(d.note.fits)
    #expect(d.count.stringValue == "\(sample.count) / 120")
    #expect(!d.note.frame.intersects(d.button.frame))
  }
  d.note.stringValue = String(repeating: "a\n", count: 60)
  #expect(d.note.fits)
  #expect(d.note.string.filter { $0 == "a" }.count == 60)
}

@MainActor @Test func pasteLimitCountsWholeCharacters() {
  _ = NSApplication.shared
  let d = HiddenDesktop()
  d.configure()
  d.note.insertText(
    String(repeating: "👩🏽‍💻", count: 123), replacementRange: NSRange(location: 0, length: 0))
  #expect(d.note.string == String(repeating: "👩🏽‍💻", count: 120))
  #expect(d.count.stringValue == "120 / 120")
  #expect(d.note.fits)
}

@MainActor @Test func pointerRoutingAndAccessibleActions() {
  _ = NSApplication.shared
  let d = HiddenDesktop()
  d.configure()
  d.note.stringValue = "Draft"
  d.newNote()
  #expect(d.note.string.isEmpty)
  d.recover()
  #expect(d.note.string == "Draft")
  d.reduce = true
  d.advance()
  d.tick(d.began)
  let center = CGPoint(x: d.plane.bounds.midX, y: d.plane.bounds.midY)
  for state in [Desktop.State.ready, .landed] {
    #expect(d.state == state)
    d.syncMouse(at: CGPoint(x: center.x + 60, y: center.y - 35))
    #expect(d.panel.ignoresMouseEvents)
    d.syncMouse(at: center)
    #expect(!d.panel.ignoresMouseEvents)
    #expect(d.clock == nil)
    #expect(d.plane.accessibilityPerformPress())
    d.tick(d.began)
  }
  #expect(d.state == .reading && d.note.string == "Draft")
  #expect(d.button.accessibilityLabel() == "Edit note")
}

@MainActor @Test func insertionKeepsExistingSuffix() {
  _ = NSApplication.shared
  let d = HiddenDesktop()
  d.configure()
  d.note.stringValue = "AB"
  d.note.insertText(
    String(repeating: "X", count: 125), replacementRange: NSRange(location: 1, length: 0))
  #expect(d.note.string == "A" + String(repeating: "X", count: 118) + "B")
}

@MainActor @Test func pasteboardPreservesBreaksAndSuffix() {
  _ = NSApplication.shared
  let d = HiddenDesktop()
  d.configure()
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  d.note.stringValue = "AB"
  d.note.setSelectedRange(NSRange(location: 1, length: 0))
  let value = "Line one\nLine two\n" + String(repeating: "🙂", count: 120)
  board.setString(value, forType: .string)
  #expect(d.note.readSelection(from: board, type: .string))
  #expect(d.note.string == "A" + value.prefix(118) + "B")
  #expect(d.note.fits)
}
