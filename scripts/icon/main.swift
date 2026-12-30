import AppKit
import ImageIO
import SwiftUI

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let backdrop = (top: 0xee6f5e, bottom: 0xbf353f)

func canvas(_ size: Int) -> CGContext {
  let c = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  c.interpolationQuality = .high
  return c
}

func icon(length: Double, angle: Double, bank: Double) -> CGImage {
  let c = canvas(1024)
  let tile = RoundedRectangle(cornerRadius: 185, style: .continuous)
    .path(in: CGRect(x: 100, y: 100, width: 824, height: 824)).cgPath
  c.saveGState()
  c.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: color(0x000000, 0.28))
  c.addPath(tile)
  c.setFillColor(color(backdrop.bottom))
  c.fillPath()
  c.restoreGState()
  c.addPath(tile)
  c.clip()
  gradient(
    c, P(x: 512, y: 924), P(x: 512, y: 100), [color(backdrop.top), color(backdrop.bottom)])

  let paper = Paper(t: 1, bank: bank)
  let outline = CGMutablePath()
  for face in paper.faces() { outline.addPath(path(face.vertices.map(paper.project))) }
  let turned = outline.copy(using: [CGAffineTransform(rotationAngle: angle)])!.boundingBoxOfPath
  let scale = length / max(turned.width, turned.height)
  let place = CGAffineTransform(
    translationX: 512 - turned.midX * scale, y: 512 - turned.midY * scale
  ).scaledBy(x: scale, y: scale).rotated(by: angle)

  c.saveGState()
  c.setShadow(offset: CGSize(width: 34, height: -62), blur: 74, color: color(0x3a0a18, 0.5))
  c.beginTransparencyLayer(auxiliaryInfo: nil)
  c.concatenate(place)
  c.addPath(outline)
  c.setFillColor(color(0xffffff))
  c.fillPath()
  c.endTransparencyLayer()
  c.restoreGState()
  c.concatenate(place)
  paper.draw(c, lift: 0, transform: place)
  return c.makeImage()!
}

func shrink(_ image: CGImage, to size: Int) -> CGImage {
  var image = image
  while image.width > size {
    let half = image.width / 2
    let c = canvas(half)
    c.draw(image, in: CGRect(x: 0, y: 0, width: half, height: half))
    image = c.makeImage()!
  }
  return image
}

func save(_ image: CGImage, _ file: URL) {
  let output = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)!
  CGImageDestinationAddImage(output, image, nil)
  guard CGImageDestinationFinalize(output) else { fatalError("Could not save \(file.path)") }
}

func preview(_ icon: CGImage) -> CGImage {
  let c = CGContext(
    data: nil, width: 800, height: 330, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  c.interpolationQuality = .none
  for (y, back) in [(165, 0xf0f0f2), (0, 0x1e1f22)] {
    c.setFillColor(color(back))
    c.fill(CGRect(x: 0, y: y, width: 800, height: 165))
    var x = 20
    for (size, shown) in [(128, 128), (64, 64), (32, 32), (16, 16), (32, 144), (16, 144)] {
      let image = shrink(size < 128 ? small : icon, to: size)
      c.draw(image, in: CGRect(x: x, y: y + (165 - shown) / 2, width: shown, height: shown))
      x += shown + 34
    }
  }
  return c.makeImage()!
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let pictures = URL(fileURLWithPath: CommandLine.arguments[2])
for place in [folder, pictures] {
  try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
}
let large = icon(length: 650, angle: 0.36, bank: -0.08)
let small = icon(length: 720, angle: 0.4, bank: -0.22)
for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    save(
      shrink(points < 128 ? small : large, to: points * scale), folder.appendingPathComponent(name))
  }
}
save(shrink(large, to: 512), pictures.appendingPathComponent("large.png"))
save(preview(large), pictures.appendingPathComponent("sizes.png"))
