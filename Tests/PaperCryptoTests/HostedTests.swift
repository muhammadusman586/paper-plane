import Foundation
import Testing

@testable import PaperCrypto

@Test func hostedAcrossOneRouter() async throws {
  guard let loopback = ProcessInfo.processInfo.environment["PAPER_TEST_EDGE"] else { return }
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: dir) }
  func mac(_ name: String) throws -> Delivery {
    let client = try Delivery(
      directory: dir.appendingPathComponent(name), keys: MemoryKeys(),
      address: "https://example.invalid")
    client.post = try Relay(loopback).post
    return client
  }
  let a = try mac("left")
  let b = try mac("right")
  let local = try Delivery(directory: dir.appendingPathComponent("local"), keys: MemoryKeys())
  let invite = try a.invite()
  var refused = false
  do { try local.join(invite) } catch PaperError.malformed { refused = true }
  try #require(refused)
  try await a.sync()
  try b.join(invite)
  try await b.sync()
  try await a.sync()
  try await b.sync()
  guard case .compare(let left) = try a.state().link,
    case .compare(let right) = try b.state().link, left == right
  else { throw PaperError.authentication }
  try a.approve(left)
  try b.approve(right)
  try await a.sync()
  try await b.sync()
  try await a.sync()
  try a.send("fixture")
  try await a.sync()
  try await b.sync()
  let id = try #require(try b.state().landing)
  try b.landed(id)
  let matches = try b.read(id) == "fixture"
  #expect(matches)
  try b.dismiss(id)
  try await b.sync()
  #expect(try b.state().landing == nil)
  try b.revoke()
  try await b.sync()
  try await a.sync()
  #expect(try a.state().link == .blocked)
}
