import AppKit
import Testing

@testable import PaperPlane

@MainActor @Test func guidePictures() throws {
  guard let output = ProcessInfo.processInfo.environment["PAPER_GUIDE"] else { return }
  _ = NSApplication.shared
  let root = URL(fileURLWithPath: output)
  let d = Desktop()
  d.hidden = true
  d.configure()
  d.editor.appearance = NSAppearance(named: .aqua)

  func canvas(_ size: NSSize) throws -> NSBitmapImageRep {
    let rep = try #require(
      NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    rep.size = size
    return rep
  }
  func picture(_ view: NSView) throws -> NSImage {
    view.layoutSubtreeIfNeeded()
    let rep = try canvas(view.bounds.size)
    view.cacheDisplay(in: view.bounds, to: rep)
    let image = NSImage(size: view.bounds.size)
    image.addRepresentation(rep)
    return image
  }
  func save(_ name: String, _ size: NSSize, _ draw: () throws -> Void) throws {
    let rep = try canvas(size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(calibratedWhite: 0.94, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    try draw()
    NSGraphicsContext.restoreGraphicsState()
    let data = try #require(rep.representation(using: .png, properties: [:]))
    try data.write(to: root.appendingPathComponent(name + ".png"))
  }

  let view = FriendSheet()
  d.editor.contentView = view
  view.render(.empty, name: "", waiting: false)
  let add = try picture(view)
  try save("add", NSSize(width: 390, height: 270)) {
    add.draw(at: NSPoint(x: 1, y: 2), from: .zero, operation: .sourceOver, fraction: 1)
  }
  view.render(
    .compare(Data((0..<32).map { UInt8(($0 * 71 + 37) % 256) })), name: "", waiting: false)
  let compare = try picture(view)
  try save("compare", NSSize(width: 390, height: 270)) {
    compare.draw(at: NSPoint(x: 1, y: 2), from: .zero, operation: .sourceOver, fraction: 1)
  }

  d.editor.contentView = d.sheet
  d.note.stringValue = "Coffee after the rain?"
  d.count.stringValue = "Friend · 22 / 120"
  let note = try picture(d.sheet)
  let plane = try picture(d.plane)
  try save("paper-plane", NSSize(width: 780, height: 300)) {
    note.draw(at: NSPoint(x: 16, y: 17), from: .zero, operation: .sourceOver, fraction: 1)
    plane.draw(at: NSPoint(x: 356, y: -74), from: .zero, operation: .sourceOver, fraction: 1)
  }
}
