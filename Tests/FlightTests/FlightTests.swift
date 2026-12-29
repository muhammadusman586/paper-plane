import CoreGraphics
import Flight
import Foundation
import Testing

let screen = CGRect(x: -1440, y: 250, width: 1440, height: 900)
let start = CGPoint(x: -1200, y: 640)

func launch(_ x: Double, _ y: Double = 0) -> Flight {
  Flight(start: start, velocity: CGPoint(x: x, y: y), screen: screen)
}

@Test func releaseUsesRecentMotion() {
  var hand = Gesture()
  hand.record(.zero, at: 0)
  hand.record(start, at: 1)
  hand.record(CGPoint(x: -1100, y: 620), at: 1.1)
  #expect(abs(hand.velocity.x - 1000) < 0.01)
  #expect(abs(hand.velocity.y + 200) < 0.01)
  hand.record(start, at: 1.3)
  #expect(hand.velocity == .zero)
}

@Test func dropsStayReachable() {
  for flight in [launch(0), launch(-2000), launch(549), launch(900, -900)] {
    #expect(!flight.delivered)
    let end = flight.pose(at: 3)
    #expect(end.center.y == screen.minY + 54)
    #expect(screen.contains(end.center))
    #expect(end.angle == 0)
  }
}

@Test func directionAndSpeed() {
  #expect(launch(900, 250).pose(at: 0.4).center.y > launch(900, -250).pose(at: 0.4).center.y)
  #expect(launch(1300).duration < launch(600).duration)
  #expect(!launch(1300).loop)
  #expect(launch(1600).loop)
}

@Test func crossesBothEdgesAndSettles() {
  for speed in [550, 1100, 2100] {
    let flight = launch(Double(speed))
    let points = (0...500).map { flight.pose(at: flight.duration * Double($0) / 500) }
    #expect(points.first?.center == start)
    #expect(points.contains { $0.center.x > screen.maxX })
    #expect(points.contains { $0.center.x < screen.minX })
    #expect(points.contains { abs($0.angle) > 2.7 } == flight.loop)
    let end = flight.pose(at: flight.duration + 1)
    #expect(screen.contains(end.center))
    #expect(end.angle == 0)
  }
}

@Test func displayOffsetsAndGaps() {
  let primary = CGRect(x: 0, y: 0, width: 1280, height: 800)
  #expect(CGRect.nearest(to: start, in: [primary, screen]) == screen)
  #expect(CGRect.nearest(to: CGPoint(x: -2, y: 10), in: [primary, screen]) == primary)
  #expect(CGRect.nearest(to: start, in: []) == nil)
}
