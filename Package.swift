// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "MacManager", platforms: [.macOS(.v14)], targets: [
    .target(name: "Stats"),
    .executableTarget(name: "MacManager", dependencies: ["Stats"]),
    .testTarget(name: "MacManagerTests", dependencies: ["MacManager"])
])
