import AppKit
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let message = "Tea on the roof at five?"
let flight = Flight(
  start: P(x: 188, y: 245), velocity: P(x: 1580, y: 190),
  screen: CGRect(x: 0, y: 0, width: 840, height: 500))

func text(
  _ c: CGContext, _ value: String, _ x: Double, _ y: Double, _ size: Double, _ tint: Int,
  mono: Bool = false, weight: NSFont.Weight = .regular, align: Double = 0
) -> Double {
  let font =
    mono
    ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    : NSFont.systemFont(ofSize: size, weight: weight)
  let run = NSAttributedString(
    string: value, attributes: [.font: font, .foregroundColor: NSColor(cgColor: color(tint))!])
  let line = CTLineCreateWithAttributedString(run)
  let width = CTLineGetTypographicBounds(line, nil, nil, nil)
  c.textMatrix = .identity
  c.textPosition = P(x: x - align * width, y: y)
  CTLineDraw(line, c)
  return width
}

func sheet(_ c: CGContext, dark: Bool, read: Bool, letters: Int, caret: Bool) {
  let card = CGPath(
    roundedRect: CGRect(x: -168, y: -106, width: 336, height: 212), cornerWidth: 15,
    cornerHeight: 15, transform: nil)
  let ink = dark ? 0xf4f4f6 : 0x1d1e21
  let faint = dark ? 0xb0b1b6 : 0x71747b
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
  let length = text(c, String(message.prefix(letters)), -145, 62, 18, ink)
  if !read {
    if caret {
      c.setFillColor(color(0xe6ac00))
      c.fill(CGRect(x: -143 + length, y: 58, width: 1.6, height: 22))
    }
    _ = text(c, "\(letters) / 120", -144, -77, 11, faint, mono: true)
    c.setFillColor(color(0xffd438))
    c.addPath(
      CGPath(
        roundedRect: CGRect(x: 79, y: -88, width: 69, height: 31), cornerWidth: 10,
        cornerHeight: 10, transform: nil))
    c.fillPath()
    _ = text(c, "Fold", 113.5, -77, 13, 0x252112, weight: .medium, align: 0.5)
  } else {
    _ = text(c, "Amina   4:32 PM", -144, -77, 11, faint, mono: true)
  }
  c.restoreGState()
}

@MainActor func image(_ w: Int, _ h: Int, dark: Bool, time: Double, stage: String = "") -> CGImage {
  let c = CGContext(
    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  let width = Double(w)
  let height = Double(h)
  gradient(
    c, P(x: 0, y: height), P(x: width, y: 0),
    dark ? [color(0x373942), color(0x18191f)] : [color(0xf1f1ee), color(0xd3d6da)])
  c.translateBy(x: width / 2, y: height / 2)
  let flyingTime = time - 3.25
  let landedTime = flyingTime - flight.duration
  let unfolding = ease((landedTime - 0.85) / 1.15)
  let folding = ease((time - 1.6) / 1.25)
  let t = folding - unfolding
  let pose = flight.pose(at: flyingTime)
  let airborne = ease((flyingTime + 0.26) / 0.26) * (1 - ease((landedTime + 0.28) / 0.28))
  let staticShot = !stage.isEmpty
  let resting = stage == "landed"
  let size = staticShot ? (w == 390 ? 0.98 : 1.72) : width / 840
  c.scaleBy(x: size, y: size)
  if !staticShot {
    let pickup = ease((time - 1.6) / 1.35)
    c.translateBy(
      x: (pose.center.x - 420) * (pickup - unfolding),
      y: (pose.center.y - 250) * (pickup - unfolding))
  }
  let angle =
    staticShot ? (resting ? 0.22 : 0) : (pose.angle - 0.39) * airborne + 0.22 * t * (1 - airborne)
  c.rotate(by: angle)
  let zoom = staticShot ? (resting ? 0.65 : 1) : 1 - t * 0.57
  c.scaleBy(x: zoom, y: zoom)
  if t > 0 {
    let bank = 0.17 * sin(flyingTime * 6) * airborne
    Paper(t: t, bank: bank).draw(c, lift: airborne)
  }
  if t < 0.035 {
    c.setAlpha(1 - ease(t / 0.035))
    sheet(
      c, dark: dark, read: unfolding > 0, letters: min(message.count, Int(time * 20)),
      caret: staticShot || Int(time * 3).isMultiple(of: 2))
  }
  return c.makeImage()!
}

func png(_ name: String, _ frame: CGImage) {
  let dest = CGImageDestinationCreateWithURL(
    output.appendingPathComponent(name + ".png") as CFURL, UTType.png.identifier as CFString, 1, nil
  )!
  CGImageDestinationAddImage(dest, frame, nil)
  precondition(CGImageDestinationFinalize(dest))
}

for w in [1280, 390] {
  for dark in [false, true] {
    for (name, time) in [("write", 1.5), ("landed", 3.05), ("opened", 9.0)] {
      let mode = dark ? "dark" : "light"
      png(
        "\(name)-\(mode)-\(w)", image(w, w == 390 ? 350 : 720, dark: dark, time: time, stage: name))
    }
  }
}

let frameCount = 235
let url = output.appendingPathComponent("Paper-Plane.gif")
let movie = CGImageDestinationCreateWithURL(
  url as CFURL, UTType.gif.identifier as CFString, frameCount, nil)!
CGImageDestinationSetProperties(
  movie, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for i in 0..<frameCount {
  autoreleasepool {
    let frame = image(840, 500, dark: false, time: Double(i) / 25)
    CGImageDestinationAddImage(
      movie, frame,
      [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.04]] as CFDictionary)
  }
}
precondition(CGImageDestinationFinalize(movie))
