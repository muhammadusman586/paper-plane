import AppKit

typealias P = CGPoint
func ink(_ hex: Int, _ alpha: Double = 1) -> NSColor {
  NSColor(
    srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
    blue: Double(hex & 255) / 255, alpha: alpha)
}

struct Paper {
  let c: CGContext
  let postal: Bool
  var gold: Int { postal ? 0xb33727 : 0xffda86 }
  var edge: Int { postal ? 0x835e41 : 0xe2b965 }
  var stock: Int { postal ? 0xfff2cf : 0x162742 }

  func local(_ x: Double, _ y: Double, _ size: Double = 1, _ angle: Double = 0, _ body: () -> Void)
  {
    c.saveGState()
    c.translateBy(x: x, y: y)
    c.rotate(by: angle)
    c.scaleBy(x: size, y: size)
    body()
    c.restoreGState()
  }
  func polygon(_ points: [P]) -> CGPath {
    let p = CGMutablePath()
    p.addLines(between: points)
    p.closeSubpath()
    return p
  }
  func line(_ points: [P], _ color: Int, _ width: Double = 1, _ opacity: Double = 1) {
    c.setStrokeColor(ink(color, opacity).cgColor)
    c.setLineWidth(width)
    c.addLines(between: points)
    c.strokePath()
  }
  func dot(_ x: Double, _ y: Double, _ r: Double, _ color: Int, _ opacity: Double = 1) {
    c.setFillColor(ink(color, opacity).cgColor)
    c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
  }
  func type(
    _ string: String, _ x: Double, _ y: Double, _ font: String, _ size: Double, _ color: Int,
    centered: Bool = false
  ) {
    let ct = CTFontCreateWithName(font as CFString, size, nil)
    let text = NSAttributedString(
      string: string, attributes: [.font: ct, .foregroundColor: ink(color)])
    let l = CTLineCreateWithAttributedString(text)
    c.textMatrix = .identity
    c.textPosition = P(
      x: x - (centered ? CTLineGetTypographicBounds(l, nil, nil, nil) / 2 : 0), y: y)
    CTLineDraw(l, c)
  }
  func face(_ pts: [P], _ light: Int, _ shade: Int, _ decorate: () -> Void = {}) {
    let path = polygon(pts)
    c.saveGState()
    c.addPath(path)
    c.clip()
    let box = path.boundingBox
    let colors = [ink(light).cgColor, ink(shade).cgColor] as CFArray
    c.drawLinearGradient(
      CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)!,
      start: P(x: box.minX, y: box.maxY), end: P(x: box.maxX, y: box.minY), options: [])
    var seed = UInt32(42)
    func unit() -> Double {
      seed = seed &* 1_664_525 &+ 1_013_904_223
      return Double(seed) / Double(UInt32.max)
    }
    for _ in 0..<Int(box.width * box.height / 17) {
      let x = box.minX + unit() * box.width
      let y = box.minY + unit() * box.height
      line(
        [P(x: x, y: y), P(x: x + unit() * 2.5, y: y + 0.5)], postal ? 0x573e22 : 0xbad5fe, 0.45,
        0.18)
    }
    decorate()
    c.restoreGState()
    c.addPath(path)
    c.setStrokeColor(ink(edge).cgColor)
    c.setLineWidth(postal ? 0.85 : 1.65)
    c.strokePath()
  }
  func braid(_ y: Double) {
    for i in -10...10 {
      let x = Double(i) * 14
      line(
        [P(x: x, y: y - 4), P(x: x + 6, y: y + 4)], i.isMultiple(of: 2) ? 0xbf402c : 0x245473, 6)
    }
  }
  func star(_ x: Double, _ y: Double, _ r: Double) {
    let points = (0..<8).map { i in
      let a = Double(i) * Double.pi / 4
      let size = i.isMultiple(of: 2) ? r : r * 0.22
      return P(x: x + cos(a) * size, y: y + sin(a) * size)
    }
    c.addPath(polygon(points))
    c.setFillColor(ink(gold).cgColor)
    c.fillPath()
  }
  func constellation() {
    let sky = [
      P(x: -68, y: 31), P(x: -43, y: 18), P(x: -24, y: 25), P(x: 3, y: 14), P(x: 19, y: 18),
    ]
    line(sky, gold, 0.55, 0.8)
    for (i, p) in sky.enumerated() { star(p.x, p.y, i == 1 ? 8 : 3) }
    for i in 0...28 {
      dot(Double(i * 73 % 160) - 80, Double(i * 47 % 92) - 46, 0.7, gold, 0.65)
    }
  }
  func stamp() {
    c.setFillColor(ink(0xbb412b).cgColor)
    c.fill(CGRect(x: -13, y: -15, width: 26, height: 30))
    for i in -3...3 {
      for side in [-1.0, 1.0] {
        dot(Double(i) * 4, 15 * side, 1.2, stock)
        dot(13 * side, Double(i) * 4, 1.2, stock)
      }
    }
    dot(4, 5, 4, stock)
    line(
      [P(x: -10, y: -7), P(x: -4, y: 4), P(x: 0, y: -3), P(x: 4, y: 0), P(x: 10, y: -7)], stock, 1.4
    )
    type("05", -9, -12, "Menlo-Bold", 5, stock)
  }
  func sheet(_ crease: Double, opened: Bool) {
    let cut = postal ? 0.0 : 12.0
    let tip = 84 - 86 * crease
    let side = 54 - 52 * crease
    let pts = [
      P(x: -84, y: 54 - cut), P(x: -84 + cut, y: 54), P(x: tip, y: 54), P(x: 84, y: side),
      P(x: 84, y: -side), P(x: tip, y: -54), P(x: -84 + cut, y: -54), P(x: -84, y: -54 + cut),
    ]
    face(pts, stock, postal ? 0xefd4a1 : 0x080f25) {
      if postal {
        braid(52)
        braid(-52)
        local(57, 25, 1, -0.06) { stamp() }
        type("PAR AVION", -69, 31, "Courier-Bold", 10, 0x1e5277)
        line([P(x: -69, y: 26), P(x: -15, y: 26)], 0x1e5277, 1)
        for y in [-10.0, -33.0] {
          line([P(x: -70, y: y), P(x: 68, y: y)], 0x476886, 0.6, 0.6)
        }
        local(-62, -5, 1, 0.065) {
          type("Tea at sunset?", 0, 0, "Noteworthy-Bold", 15, 0x203847)
          type("— M", 65, -24, "Noteworthy-Bold", 14, 0x203847)
        }
        if opened {
          local(39, 29, 1, -0.21) {
            c.setStrokeColor(ink(0x282935, 0.68).cgColor)
            c.setLineWidth(1.25)
            c.strokeEllipse(in: CGRect(x: -16, y: -16, width: 32, height: 32))
            type("17:40", 0, -3, "Menlo-Bold", 8, 0x282935, centered: true)
            for y in [-6.0, 0, 6] {
              line([P(x: 16, y: y), P(x: 45, y: y + 4)], 0x282935, 0.8, 0.7)
            }
          }
        }
      } else {
        constellation()
        dot(54, 26, 12, gold)
        dot(59, 30, 11, stock)
        type("Tea at sunset?", 0, -10, "Baskerville-Italic", 21, 0xffebbb, centered: true)
        type("M", 0, -35, "Baskerville", 12, gold, centered: true)
        for s in [-1.0, 1.0] { line([P(x: 12 * s, y: -31), P(x: 55 * s, y: -31)], gold, 0.65) }
      }
      if opened {
        line([P(x: -84, y: 54), P(x: 84, y: 0), P(x: -84, y: -54)], edge, 1, 0.35)
        line([P(x: -84, y: 0), P(x: 84, y: 0)], 0xffffff, 0.8, 0.35)
      }
    }
    if crease > 0 {
      for s in [-1.0, 1.0] {
        face(
          [
            P(x: tip, y: 54 * s), P(x: 84, y: side * s),
            P(x: 84 - 68 * crease, y: (54 - 69 * crease) * s),
          ], postal ? 0xfffae7 : 0x466290, postal ? 0xc9a571 : 0x16213b)
      }
    }
  }
  func dart() {
    let nose = P(x: 91, y: 6)
    if postal {
      let joint = P(x: -44, y: -2)
      face([joint, nose, P(x: -36, y: -39)], 0x9c6941, 0xf7ce89)
      face([P(x: -84, y: 41), nose, joint], 0xfffbe7, 0xeacf9f) {
        local(-30, 30, 1, -0.20) { braid(0) }
        type("AIR", -45, 9, "Courier-Bold", 10, 0x1e5277)
      }
      face([P(x: -36, y: -39), nose, P(x: -17, y: -25)], 0x855539, 0xe2bb80)
      face([joint, nose, P(x: -15, y: -32)], 0xfffae2, 0xe8bd80) {
        local(-13, -13, 0.52, 0.32) { stamp() }
      }
    } else {
      let tip = P(x: 78, y: 2)
      let joint = P(x: -28, y: 0)
      face([P(x: -62, y: 58), P(x: -16, y: 41), tip, joint, P(x: -53, y: 15)], 0x5075a5, 0x192644) {
        constellation()
        line([P(x: -60, y: 51), P(x: 49, y: 10)], gold, 1)
      }
      face([joint, tip, P(x: -51, y: -53)], 0x080d24, 0x426995)
      face([joint, tip, P(x: -71, y: -45), P(x: -50, y: -18)], 0x385a89, 0x151e42) {
        star(-20, -10, 7)
      }
      face([P(x: -28, y: 0), P(x: -56, y: -7), tip], 0xffdf86, 0xb98536)
      face([P(x: -53, y: 15), P(x: -62, y: 58), P(x: -31, y: 3)], 0x4f6983, 0x203555)
    }
  }
}
