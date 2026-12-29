// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "PaperPlane",
  platforms: [.macOS(.v14)],
  products: [.library(name: "Flight", targets: ["Flight"])],
  targets: [
    .target(name: "Flight"),
    .executableTarget(name: "PaperPlane", dependencies: ["Flight"]),
    .testTarget(name: "FlightTests", dependencies: ["Flight"]),
    .testTarget(name: "DesktopTests", dependencies: ["PaperPlane"]),
  ]
)
