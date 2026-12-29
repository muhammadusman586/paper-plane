import AppKit
import simd

typealias V = SIMD3<Double>
typealias P = CGPoint

func ease(_ value: Double) -> Double {
  let t = min(1, max(0, value))
  return t * t * (3 - 2 * t)
}

func color(_ rgb: Int, _ alpha: Double = 1) -> CGColor {
  CGColor(
    srgbRed: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
    blue: Double(rgb & 255) / 255, alpha: alpha)
}

func path(_ points: [P]) -> CGPath {
  let p = CGMutablePath()
  p.addLines(between: points)
  p.closeSubpath()
  return p
}

func gradient(_ c: CGContext, _ a: P, _ b: P, _ colors: [CGColor]) {
  let g = CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: nil)!
  c.drawLinearGradient(g, start: a, end: b, options: [.drawsAfterEndLocation])
}

struct Paper {
  static let halfWidth = 168.0
  static let halfHeight = 106.0
  static let slope = tan(Double.pi / 8)
  static let hinge = 0.125
  let t: Double
  let bank: Double

  struct Face {
    var vertices: [V]
    var layer = 0
    var wing = false

    func clipped(_ slope: Double, outside: Bool) -> [V] {
      func distance(_ v: V) -> Double {
        (v.y - (Paper.halfWidth - v.x) * slope) * (outside ? 1 : -1)
      }
      var result: [V] = []
      var previous = vertices.last!
      for current in vertices {
        let a = distance(previous)
        let b = distance(current)
        if (a > 0 && b < 0) || (a < 0 && b > 0) {
          result.append(previous + (current - previous) * (a / (a - b)))
        }
        if b >= 0 { result.append(current) }
        previous = current
      }
      return result
    }
  }

  func faces() -> [Face] {
    let w = Self.halfWidth
    let h = Self.halfHeight
    let tip = V(w, 0, 0)
    var result = [Face(vertices: [V(-w, 0, 0), tip, V(w, h, 0), V(-w, h, 0)])]
    let steps = [
      (1.0, ease(t / 0.30)), (Self.slope, ease((t - 0.30) / 0.30)),
      (Self.hinge, ease((t - 0.67) / 0.33)),
    ]
    for (i, step) in steps.enumerated() {
      let (slope, fraction) = step
      if fraction == 0 { break }
      let axis = simd_normalize(V(1, -slope, 0))
      let turn = simd_quatd(angle: -(i == 2 ? 1.25 : .pi) * fraction, axis: axis)
      var next: [Face] = []
      for face in result {
        for outside in [false, true] {
          var vertices = face.clipped(slope, outside: outside)
          guard vertices.count >= 3 else { continue }
          if outside { vertices = vertices.map { tip + turn.act($0 - tip) } }
          let layer = outside && i < 2 ? (1 << i) * 2 - 1 - face.layer : face.layer
          next.append(Face(vertices: vertices, layer: layer, wing: i == 2 && outside))
        }
      }
      result = next
    }
    let rise = simd_quatd(angle: 1.38 * ease((t - 0.57) / 0.32), axis: V(1, 0, 0))
    return [-1.0, 1.0].flatMap { side in
      result.map { face in
        let vertices = face.vertices.map { point in
          let p = rise.act(point)
          return V(p.x, side * p.y, p.z)
        }
        return Face(vertices: vertices, layer: face.layer, wing: face.wing)
      }
    }
  }

  func project(_ v: V) -> P {
    let blend = ease(t)
    let azimuth = 0.63 * blend
    let pitch = 0.91 * blend + bank
    let x = cos(azimuth) * v.x - sin(azimuth) * v.y
    let y = sin(azimuth) * v.x + cos(azimuth) * v.y
    return P(x: x, y: y * cos(pitch) + v.z * sin(pitch) - 21 * blend)
  }

  func draw(_ c: CGContext, lift: Double, transform: CGAffineTransform) {
    let panels = faces().sorted { a, b in
      if a.layer != b.layer { return a.layer > b.layer }
      return a.vertices.map(\.y).reduce(0, +) > b.vertices.map(\.y).reduce(0, +)
    }
    let cast = CGMutablePath()
    for face in panels where face.layer == 0 {
      let points = face.vertices.map { v -> P in
        project(V(v.x + 0.25 * v.z, v.y - 0.48 * v.z, 0))
      }
      let signed = points.indices.reduce(0.0) { sum, i in
        let a = points[i]
        let b = points[(i + 1) % points.count]
        return sum + a.x * b.y - b.x * a.y
      }
      cast.addPath(path(signed < 0 ? Array(points.reversed()) : points))
    }
    c.saveGState()
    let shift = CGSize(width: -2400, height: 0).applying(transform.inverted())
    c.translateBy(x: shift.width, y: shift.height)
    c.setShadow(
      offset: CGSize(width: 2400 + 5 + lift * 12, height: -4 - lift * 38), blur: 23 + lift * 22,
      color: color(0x0b1023, 0.26 - 0.11 * lift))
    c.addPath(cast)
    c.setFillColor(color(0x172038, 0.86))
    c.fillPath()
    c.restoreGState()

    if t > 0.68 {
      c.saveGState()
      c.setAlpha(ease((t - 0.68) / 0.32) * (1 - lift))
      c.setShadow(offset: CGSize(width: 2, height: -2), blur: 5, color: color(0x0a0c1b, 0.5))
      c.setStrokeColor(color(0x101421, 0.4))
      c.setLineWidth(2)
      c.addLines(between: [project(V(-168, 0, 0)), project(V(168, 0, 0))])
      c.strokePath()
      c.restoreGState()
    }
    for face in panels {
      let pts = face.vertices.map(project)
      let shape = path(pts)
      let box = shape.boundingBox
      let far = face.vertices.map(\.y).reduce(0, +) > 0
      let wing = face.wing
      let base = ease((t - 0.50) / 0.42)
      let light = wing ? (far ? 1.0 : 0.94) : (far ? 0.77 : 0.55)
      let brightness =
        face.layer == 0 ? (1 - base) * 0.99 + base * light : 0.78 - Double(face.layer) * 0.04
      func white(_ n: Double) -> CGColor {
        let v = min(1, brightness * n)
        return CGColor(srgbRed: v * 0.987, green: v * 0.993, blue: min(1, v + 0.012), alpha: 1)
      }
      c.saveGState()
      c.addPath(shape)
      c.clip()
      gradient(
        c, P(x: box.midX, y: box.maxY), P(x: box.midX, y: box.minY),
        [white(1.05), white(1), white(0.91)])
      if wing && face.layer == 0 {
        let crease = face.vertices.sorted { abs($0.y) < abs($1.y) }
        if let tail = crease.filter({ $0.x < -100 }).min(by: { abs($0.y) < abs($1.y) }) {
          let a = project(tail)
          let b = project(V(Self.halfWidth, 0, 0))
          let d = hypot(b.x - a.x, b.y - a.y)
          let s = far ? 1.0 : -1.0
          gradient(
            c, a, P(x: a.x - s * (b.y - a.y) * 14 / d, y: a.y + s * (b.x - a.x) * 14 / d),
            [color(0x26364e, 0.17), color(0x324661, 0)])
        }
      }
      c.restoreGState()
      c.setLineWidth(0.85)
      c.setStrokeColor(white(1.07))
      c.addPath(shape)
      c.strokePath()
    }
  }
}
