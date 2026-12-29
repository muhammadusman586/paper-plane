import AppKit
import ImageIO
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func render(_ w: Int, _ h: Int, _ postal: Bool, _ dark: Bool, _ draw: (Paper) -> Void) -> CGImage {
  let c = CGContext(
    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  let painter = Paper(c: c, postal: postal)
  let colors =
    (dark ? [0x141729, 0x283953, 0x141e2f] : [0xfdf5df, 0xc4d9dd, 0x8fabb9]).map { ink($0).cgColor }
    as CFArray
  c.drawLinearGradient(
    CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)!,
    start: P(x: 0, y: h), end: P(x: w, y: 0), options: [])
  for i in 0...2 {
    let path = CGMutablePath()
    path.move(to: .zero)
    let high = Double(h) * (0.12 + 0.11 * Double(i))
    path.addLine(to: P(x: 0, y: high))
    path.addCurve(
      to: P(x: Double(w), y: high * 1.6), control1: P(x: Double(w) * 0.48, y: -high),
      control2: P(x: Double(w) * 0.63, y: high * 2.3))
    path.addLine(to: P(x: w, y: 0))
    c.addPath(path)
    c.setFillColor(ink(dark ? 0x040820 : 0x426483, 0.16).cgColor)
    c.fillPath()
  }
  draw(painter)
  return c.makeImage()!
}

func png(_ name: String, _ image: CGImage) {
  let dest = CGImageDestinationCreateWithURL(
    folder.appendingPathComponent(name + ".png") as CFURL, UTType.png.identifier as CFString, 1, nil
  )!
  CGImageDestinationAddImage(dest, image, nil)
  precondition(CGImageDestinationFinalize(dest))
}

extension Paper {
  func object(_ fold: Double, _ altitude: Double, _ opened: Bool = false) {
    c.saveGState()
    c.setShadow(
      offset: CGSize(width: 3, height: -4 - altitude * 20), blur: 6 + altitude * 11,
      color: ink(0x04051a, 0.46).cgColor)
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    if fold < 0.64 {
      sheet(fold / 0.64, opened: opened)
    } else if fold < 1 {
      let k = (fold - 0.64) / 0.36
      local(0, 0, 1) {
        c.scaleBy(x: 1, y: 1 - k)
        sheet(1, opened: false)
      }
      local(0, 0, 1) {
        c.scaleBy(x: 1, y: k)
        dart()
      }
    } else {
      dart()
    }
    c.endTransparencyLayer()
    c.restoreGState()
  }
}

@MainActor
func board(_ w: Int, _ dark: Bool, _ postal: Bool, _ baseline: Bool) -> CGImage {
  let small = w == 390
  let h = small ? 1090 : 394
  let text = dark ? 0xf9eccf : 0x172a40
  return render(w, h, postal, dark) { p in
    let title = baseline ? "First throw" : postal ? "Air Letter" : "Night Atlas"
    p.type(title, Double(w) / 2, Double(h) - 59, "Baskerville-Italic", 38, text, centered: true)
    for (i, label) in ["Write", "Fold", "Fly", "Land", "Open"].enumerated() {
      let x = small ? 195 : 138 + 251 * Double(i)
      let y = small ? 915 - 198 * Double(i) : 202
      let angle = [0.045, -0.12, 0.32, -0.13, -0.045][i]
      p.local(x, y, small ? 1.1 : 1.21, angle) {
        if i == 2 {
          for j in 0..<6 {
            let t = Double(j)
            p.dot(-99 + t * 7, -8 + t * t * 0.45, 1.3, text, 0.35 + t * 0.08)
          }
        }
        if baseline {
          if i == 0 || i == 4 {
            p.c.setFillColor(ink(0xffffff).cgColor)
            p.c.fill(CGRect(x: -85, y: -42, width: 170, height: 84))
            p.type("Tea at sunset? — M", -75, 12, "Helvetica", 12, 0x222222)
            p.type(
              i == 0 ? "Fold" : "Edit & rethrow", 0, -30, "Helvetica", 11, 0x222222, centered: true)
          } else {
            let v = PlaneView(frame: NSRect(x: 0, y: 0, width: 112, height: 112))
            v.folded = i == 1 ? 0.4 : 1
            p.local(-56, -56) {
              NSGraphicsContext.saveGraphicsState()
              NSGraphicsContext.current = NSGraphicsContext(cgContext: p.c, flipped: false)
              p.c.beginTransparencyLayer(auxiliaryInfo: nil)
              v.draw(v.bounds)
              p.c.endTransparencyLayer()
              NSGraphicsContext.restoreGraphicsState()
            }
          }
        } else {
          p.object([0, 0.48, 1, 1, 0][i], i == 2 ? 1 : 0, i == 4)
        }
      }
      p.type(
        "0\(i+1)   " + label.uppercased(), x, y - (small ? 97 : 125), "Menlo-Bold", 13, text,
        centered: true)
    }
  }
}

func movie(_ postal: Bool) {
  let name = postal ? "Air-Letter" : "Night-Atlas"
  let frames = 108
  let dest = CGImageDestinationCreateWithURL(
    folder.appendingPathComponent(name + ".gif") as CFURL, UTType.gif.identifier as CFString,
    frames, nil)!
  CGImageDestinationSetProperties(
    dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
  let flight = Flight(
    start: P(x: 150, y: 165), velocity: P(x: 1650, y: 190),
    screen: CGRect(x: 0, y: 0, width: 760, height: 420))
  for i in 0..<frames {
    autoreleasepool {
      let t = Double(i) / 20
      let elapsed = t - 1.35
      let open = max(0, min(1, (elapsed - flight.duration - 0.5) / 0.6))
      let fold = min(1, max(0, (t - 0.42) / 0.65)) - open
      let pose = flight.pose(at: elapsed)
      let image = render(760, 420, postal, !postal) { p in
        let flying = elapsed > 0 && elapsed < flight.duration
        if flying {
          for j in 1...10 {
            let past = flight.pose(at: elapsed - Double(j) * 0.019)
            p.dot(
              past.center.x, past.center.y, 2 - Double(j) * 0.12, postal ? 0x243954 : 0xffda86,
              0.66 - Double(j) * 0.06)
          }
        }
        let scale = 1.37 - fold * 0.76
        p.local(pose.center.x, pose.center.y, scale, pose.angle) {
          p.object(fold, flying ? 1 : 0, open > 0)
        }
      }
      CGImageDestinationAddImage(
        dest, image,
        [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.05]] as CFDictionary)
    }
  }
  precondition(CGImageDestinationFinalize(dest))
}

for w in [1280, 390] {
  for dark in [false, true] {
    let suffix = "-\(w)-" + (dark ? "dark" : "light")
    png("Before" + suffix, render(w, w == 390 ? 1090 : 394, true, dark) { _ in })
    png("First-throw" + suffix, board(w, dark, true, true))
    png("Air-Letter" + suffix, board(w, dark, true, false))
    png("Night-Atlas" + suffix, board(w, dark, false, false))
  }
}
if !CommandLine.arguments.contains("--stills") {
  movie(true)
  movie(false)
}
