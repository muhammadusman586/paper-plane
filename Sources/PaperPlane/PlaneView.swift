import AppKit

@MainActor
final class PlaneView: NSView {
  var press: ((NSEvent) -> Void)?
  var drag: ((NSEvent) -> Void)?
  var release: ((NSEvent) -> Void)?
  var clip: CGRect?
  var angle = 0.0
  var folded = 1.0
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { press?(event) }
  override func mouseDragged(with event: NSEvent) { drag?(event) }
  override func mouseUp(with event: NSEvent) { release?(event) }

  private var faces: [NSBezierPath] {
    let flat = [
      CGPoint(x: -38, y: 28), CGPoint(x: 38, y: 28), CGPoint(x: 38, y: -28),
      CGPoint(x: -38, y: -28),
    ]
    let dart = [
      CGPoint(x: -44, y: 23), CGPoint(x: 49, y: 7), CGPoint(x: -14, y: -26), CGPoint(x: -23, y: -3),
    ]
    let points = zip(flat, dart).map { a, b in
      CGPoint(x: a.x + folded * (b.x - a.x), y: a.y + folded * (b.y - a.y))
    }
    let keel = CGPoint(x: -23, y: -3 - 22 * folded)
    var transform = AffineTransform()
    transform.translate(x: bounds.midX, y: bounds.midY)
    transform.rotate(byRadians: angle)
    return [
      [points[0], points[1], points[3]], [points[3], points[1], keel],
      [keel, points[1], points[2]],
    ].map { vertices in
      let path = NSBezierPath()
      path.move(to: vertices[0])
      vertices.dropFirst().forEach { path.line(to: $0) }
      path.close()
      path.transform(using: transform)
      return path
    }
  }

  func contains(_ point: CGPoint) -> Bool { faces.contains { $0.contains(point) } }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.clear.setFill()
    dirtyRect.fill(using: .copy)
    clip?.clip()
    let colors = [
      NSColor.white, NSColor(calibratedWhite: 0.52, alpha: 1),
      NSColor(calibratedWhite: 0.91, alpha: 1),
    ]
    for (face, color) in zip(faces, colors) {
      color.setFill()
      face.fill()
      NSColor(calibratedWhite: 0.18, alpha: 1).setStroke()
      face.stroke()
    }
  }
}
