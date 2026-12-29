import AppKit
import Testing

@testable import PaperPlane

@MainActor
private final class HiddenDesktop: Desktop {
  var reduce = false
  override var reduced: Bool { reduce }
  override func showEditor() {}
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
