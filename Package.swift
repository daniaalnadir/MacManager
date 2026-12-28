// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "MacManager", platforms: [.macOS(.v14)],
  dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")],
  targets: [
    .target(name: "Stats"),
    .executableTarget(
      name: "MacManager", dependencies: ["Stats", "Sparkle"],
      linkerSettings: [
        .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
      ]),
    .testTarget(name: "MacManagerTests", dependencies: ["MacManager"]),
  ])
