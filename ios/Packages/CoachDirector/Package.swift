// swift-tools-version: 6.0
// SPDX-License-Identifier: AGPL-3.0-only
import PackageDescription

let package = Package(
    name: "CoachDirector",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "CoachDirector", targets: ["CoachDirector"]),
               .executable(name: "coachlint", targets: ["coachlint"])],
    targets: [.target(name: "CoachDirector", resources: [.process("Resources")]),
              .executableTarget(name: "coachlint", dependencies: ["CoachDirector"]),
              .testTarget(name: "CoachDirectorTests", dependencies: ["CoachDirector"])],
    swiftLanguageModes: [.v5]
)
