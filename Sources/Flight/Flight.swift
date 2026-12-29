import CoreGraphics
import Foundation

public struct Gesture {
  private var samples: [(CGPoint, Double)] = []
  public init() {}
  public mutating func record(_ point: CGPoint, at time: Double) {
    samples.removeAll { time - $0.1 > 0.105 }
    samples.append((point, time))
  }
  public var velocity: CGPoint {
    guard let first = samples.first, let last = samples.last else { return .zero }
    let dt = max(0.016, last.1 - first.1)
    return CGPoint(x: (last.0.x - first.0.x) / dt, y: (last.0.y - first.0.y) / dt)
  }
}

extension CGRect {
  public func fit(_ point: CGPoint) -> CGPoint {
    CGPoint(x: min(maxX, max(minX, point.x)), y: min(maxY, max(minY, point.y)))
  }

  public static func nearest(to point: CGPoint, in frames: [CGRect]) -> CGRect? {
    func distance(_ frame: CGRect) -> Double {
      let p = frame.fit(point)
      return hypot(point.x - p.x, point.y - p.y)
    }
    return frames.min { distance($0) < distance($1) }
  }
}

public struct Flight {
  public let delivered: Bool
  public let loop: Bool
  public let duration: Double
  private let start: CGPoint
  private let bounds: CGRect
  private let velocity: CGPoint
  private let exitTime: Double

  public init(start: CGPoint, velocity: CGPoint, screen: CGRect) {
    self.start = start
    bounds = screen
    self.velocity = velocity
    delivered = velocity.x >= 550 && velocity.y > -velocity.x * 0.85
    loop = delivered && velocity.x >= 1450
    exitTime = max(0.09, (screen.maxX + 64 - start.x) / min(2400, max(900, velocity.x)))
    duration = delivered ? exitTime + (loop ? 2.15 : 1.55) : 0.78
  }

  private func position(_ seconds: Double) -> CGPoint {
    let t = min(duration, max(0, seconds))
    let safe = bounds.insetBy(dx: 54, dy: 54)
    if !delivered {
      let u = t / duration
      let drift = min(160, max(-160, velocity.x * 0.24))
      let end = safe.fit(CGPoint(x: start.x + drift, y: safe.minY))
      return CGPoint(
        x: start.x + (end.x - start.x) * u * (2 - u) + 13 * sin(2 * .pi * u),
        y: start.y + (end.y - start.y) * u * u + min(60, max(-50, velocity.y * 0.08)) * sin(.pi * u)
      )
    }
    let lift = min(0.35, max(-0.3, velocity.y / velocity.x)) * safe.height
    let entry = safe.fit(CGPoint(x: 0, y: start.y + lift + 34)).y
    if t < exitTime {
      let u = t / exitTime
      return CGPoint(
        x: start.x + (bounds.maxX + 64 - start.x) * u,
        y: start.y + (entry - start.y) * u + min(35, max(0, safe.maxY - max(start.y, entry)))
          * sin(.pi * u))
    }
    let u = (t - exitTime) / (duration - exitTime)
    let origin = bounds.minX - 64
    let target = safe.minX + safe.width * 0.73
    let middle = safe.midY
    let radius = min(98, safe.height * 0.19, safe.width * 0.12)
    let circle = loop ? min(1, max(0, (u - 0.29) / 0.36)) : 0
    let glide = (u - 0.36 * circle) / (loop ? 0.64 : 1)
    let arc = 2 * Double.pi * circle
    let x = origin + (target - origin) * (1 - pow(1 - glide, 1.45)) + radius * sin(arc)
    let approach = min(1, glide / 0.45)
    let descent = max(0, (glide - 0.46) / 0.54)
    let y =
      entry + (middle - entry) * approach * (2 - approach)
      + radius * (1 - cos(arc)) - safe.height * 0.31 * descent * descent * (3 - 2 * descent)
      + 10 * sin(4 * .pi * glide)
    return CGPoint(x: x, y: y)
  }

  public func pose(at seconds: Double) -> (center: CGPoint, angle: Double) {
    let center = position(seconds)
    let next = position(seconds + 0.001)
    let dx = next.x - center.x
    let angle = dx < -150 ? 0 : atan2(next.y - center.y, dx)
    let settle = min(1, max(0, (duration - seconds) / 0.14))
    return (center, (delivered ? angle : max(-0.95, min(0.5, angle))) * settle)
  }
}
