import AppKit

@MainActor
final class PlaneView: NSView {
  var press: ((NSEvent) -> Void)?
  var drag: ((NSEvent) -> Void)?
  var release: ((NSEvent) -> Void)?
  var activate: (() -> Void)?
  var clip: CGRect?
  var angle = 0.0
  var folded = 1.0
  var lift = 0.0
  var bank = 0.0
  var snapshot: NSBitmapImageRep?
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { press?(event) }
  override func mouseDragged(with event: NSEvent) { drag?(event) }
  override func mouseUp(with event: NSEvent) { release?(event) }
  override func accessibilityPerformPress() -> Bool {
    guard let activate else { return false }
    activate()
    return true
  }
  var paper: Paper { Paper(t: folded, bank: bank) }
  var transform: CGAffineTransform {
    let scale = 1 - folded * (0.35 + 0.22 * lift)
    return CGAffineTransform(translationX: bounds.midX, y: bounds.midY)
      .rotated(by: (angle - 0.39) * lift + 0.22 * folded * (1 - lift))
      .scaledBy(x: scale, y: scale)
  }
  func contains(_ point: CGPoint) -> Bool {
    guard bounds.contains(point), clip?.contains(point) != false else { return false }
    let local = point.applying(transform.inverted())
    let model = paper
    return model.faces().contains { path($0.vertices.map(model.project)).contains(local) }
  }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.clear.setFill()
    dirtyRect.fill(using: .copy)
    clip?.clip()
    let c = NSGraphicsContext.current!.cgContext
    c.concatenate(transform)
    if folded > 0 { paper.draw(c, lift: lift, transform: transform) }
    if folded < 0.035, let snapshot {
      c.setAlpha(1 - ease(folded / 0.035))
      snapshot.draw(
        in: CGRect(
          x: -snapshot.size.width / 2, y: -snapshot.size.height / 2, width: snapshot.size.width,
          height: snapshot.size.height))
    }
  }
}
