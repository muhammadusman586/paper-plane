import AppKit

final class Sheet: NSView {
  var read = false { didSet { needsDisplay = true } }
  override var mouseDownCanMoveWindow: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    let c = NSGraphicsContext.current!.cgContext
    let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    c.translateBy(x: bounds.midX, y: bounds.midY)
    let card = CGPath(
      roundedRect: CGRect(x: -168, y: -106, width: 336, height: 212), cornerWidth: 15,
      cornerHeight: 15, transform: nil)

    c.saveGState()
    c.setShadow(
      offset: CGSize(width: 0, height: -8), blur: 22, color: color(0x070c16, dark ? 0.66 : 0.21))
    c.addPath(card)
    c.setFillColor(color(dark ? 0x27282b : 0xfffefd))
    c.fillPath()
    c.restoreGState()
    c.setStrokeColor(color(dark ? 0xffffff : 0x1f2531, dark ? 0.23 : 0.14))
    c.setLineWidth(0.8)
    c.addPath(card)
    c.strokePath()
    c.saveGState()
    c.addPath(card)
    c.clip()
    if read {
      for s in [-1.0, 1.0] {
        for slope in [1.0, Paper.slope, Paper.hinge, 0.0] {
          if slope == 0 && s < 0 { continue }
          let tip = P(x: 168, y: 0)
          let end = P(x: -168, y: s * slope * 336)
          let len = hypot(end.x - tip.x, end.y - tip.y)
          let normal = P(x: (end.y - tip.y) / len, y: (tip.x - end.x) / len)
          let strength = dark ? 0.082 : 0.067
          for side in [-1.0, 1.0] {
            let to = P(x: tip.x + side * normal.x * 9, y: tip.y + side * normal.y * 9)
            let tint = side > 0 ? 0x0b1220 : 0xffffff
            gradient(c, tip, to, [color(tint, strength), color(tint, 0)])
          }
          c.setLineWidth(0.55)
          c.setStrokeColor(color(0x101928, 0.11))
          c.addLines(between: [tip, end])
          c.strokePath()
        }
      }
    }

    c.restoreGState()
  }
}

final class FoldButton: NSButton {
  override func draw(_ dirtyRect: NSRect) {
    NSColor(cgColor: color(isHighlighted ? 0xf3be19 : 0xffd438))!.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
    let label = NSAttributedString(
      string: title,
      attributes: [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: NSColor(cgColor: color(0x252112))!,
      ])
    label.draw(
      at: P(x: bounds.midX - label.size().width / 2, y: bounds.midY - label.size().height / 2))
  }
}

final class Note: NSTextView {
  static let limit = 120
  var changed: (() -> Void)?
  var stringValue: String {
    get { string }
    set {
      string = String(newValue.prefix(Self.limit))
      fit()
    }
  }

  override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType)
    -> Bool
  {
    guard isEditable, let input = pasteboard.string(forType: .string) else { return false }
    insertText(input, replacementRange: selectedRange())
    return true
  }

  override func insertText(_ value: Any, replacementRange range: NSRange) {
    let target = range.location == NSNotFound ? selectedRange() : range
    guard !hasMarkedText(), let selection = Range(target, in: string),
      let input = (value as? NSAttributedString)?.string ?? (value as? String)
    else {
      super.insertText(value, replacementRange: range)
      return
    }
    let remaining = max(0, Self.limit - string.count + string[selection].count)
    if remaining == 0 && !input.isEmpty { return }
    super.insertText(String(input.prefix(remaining)), replacementRange: target)
  }

  override func didChangeText() {
    super.didChangeText()
    guard !hasMarkedText() else { return }
    if string.count > Self.limit {
      let caret = selectedRange().location
      string = String(string.prefix(Self.limit))
      setSelectedRange(NSRange(location: min(caret, utf16Length), length: 0))
    }
    fit()
  }

  private var utf16Length: Int { (string as NSString).length }
  var fits: Bool {
    guard let manager = layoutManager, let container = textContainer else { return false }
    manager.ensureLayout(for: container)
    let box = manager.usedRect(for: container)
    return box.maxY <= bounds.height && box.maxX <= bounds.width + 0.5
      && manager.glyphRange(for: container).length == manager.numberOfGlyphs
  }

  func fit() {
    for size in stride(from: 18, through: 10, by: -1) {
      font = .systemFont(ofSize: CGFloat(size))
      if fits { break }
    }
    if !fits && string.contains(where: { $0.isNewline }) {
      string = String(string.map { $0.isNewline ? " " : $0 })
      fit()
      return
    }
    changed?()
  }
}

final class NoteWindow: NSWindow {
  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { close() }
}

final class PlanePanel: NSPanel {
  override var canBecomeKey: Bool { true }
}
