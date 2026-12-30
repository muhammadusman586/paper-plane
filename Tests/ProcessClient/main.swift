import Foundation
import PaperCrypto

final class TestVault: KeyStorage {
  let file: URL
  init(_ directory: URL) { file = directory.appendingPathComponent("test-vault") }
  func load(_ id: Data) throws -> Data? {
    FileManager.default.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil
  }
  func save(_ value: Data, for id: Data) throws { try value.write(to: file, options: .atomic) }
  func remove(_ id: Data) throws { throw PaperError.storage }
}

do {
  let args = CommandLine.arguments
  let root = URL(fileURLWithPath: args[1])
  let folder = root.appendingPathComponent(args[2])
  let invite = root.appendingPathComponent("invite")
  let comparison = root.appendingPathComponent("comparison")
  var time: UInt64 = 0
  let client = try Delivery(
    directory: folder, keys: TestVault(folder), address: args[3],
    clock: { UInt64(Date().timeIntervalSince1970) + time })
  for command in args.dropFirst(4) {
    switch command {
    case "invite": try client.invite().write(to: invite, atomically: true, encoding: .utf8)
    case "claim": try client.join(String(contentsOf: invite, encoding: .utf8))
    case "sync": try await client.sync()
    case "compare":
      guard case .compare(let hash) = try client.state().link else { throw PaperError.invalidState }
      try hash.write(to: comparison)
    case "approve": try client.approve(Data(contentsOf: comparison))
    case "active": guard try client.state().link == .active else { throw PaperError.invalidState }
    case "empty": guard try client.state().landing == nil else { throw PaperError.duplicate }
    case "sent":
      guard try client.state().sent, try !client.state().waiting else {
        throw PaperError.invalidState
      }
    case "waiting": guard try client.state().waiting else { throw PaperError.invalidState }
    case "land":
      guard let id = try client.state().landing, try !client.state().shown else {
        throw PaperError.invalidState
      }
      try client.landed(id)
    case "crash": _exit(77)
    case "quiet": try client.quiet(until: .max)
    case "held":
      guard try client.state().quietUntil == .max, try client.state().landing == nil else {
        throw PaperError.invalidState
      }
    case "resume": try client.quiet(until: nil)
    case "minute": time += 60
    case "week": time += 604800
    case "retry": time += 3
    case "removing":
      guard try client.state().removalPending else { throw PaperError.invalidState }
    case "refused":
      do {
        try client.send("fixture")
        throw PaperError.duplicate
      } catch PaperError.invalidState {}
    case "revoke": try client.revoke()
    case "blocked": guard try client.state().link == .blocked else { throw PaperError.invalidState }
    case "removed":
      guard try client.state().link == .empty, try !client.state().removalPending else {
        throw PaperError.invalidState
      }
    default:
      if command.hasPrefix("send") {
        try client.send("fixture-\(command.dropFirst(4))")
      } else if command.hasPrefix("read"), let id = try client.state().landing,
        try client.read(id) == "fixture-\(command.dropFirst(4))"
      {
        try client.dismiss(id)
      } else {
        throw PaperError.invalidState
      }
    }
  }
} catch { exit(1) }
