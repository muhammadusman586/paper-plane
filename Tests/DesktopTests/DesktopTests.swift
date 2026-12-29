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
      with: type, location: NSPoint(x: x, y: 59), modifierFlags: [], timestamp: time,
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
  #expect(d.plane.contains(CGPoint(x: 56, y: 59)))
  d.plane.mouseDown(with: d.mouse(.leftMouseDown, 56, 1))
  d.plane.mouseUp(with: d.mouse(.leftMouseUp, 65, 1.08))
  #expect(d.state == .flying)
  #expect(d.panel.ignoresMouseEvents)
  d.tick(d.began + 1)
  #expect(d.state == .ready)
  d.plane.mouseDown(with: d.mouse(.leftMouseDown, 56, 2))
  d.plane.mouseDragged(with: d.mouse(.leftMouseDragged, 110, 2.03))
  d.plane.mouseUp(with: d.mouse(.leftMouseUp, 108, 2.06))
  #expect(d.flight?.loop == true)
  d.tick(d.began + 10)
  #expect(d.state == .landed)
  d.plane.mouseDown(with: d.mouse(.leftMouseDown, 56, 3))
  d.plane.mouseUp(with: d.mouse(.leftMouseUp, 56, 3.05))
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
