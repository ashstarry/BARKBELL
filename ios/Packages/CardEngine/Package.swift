// swift-tools-version: 6.0
// SPDX-License-Identifier: AGPL-3.0-only
import PackageDescription

let package = Package(
    name: "CardEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "CardEngine", targets: ["CardEngine"]), .executable(name: "cardsim", targets: ["cardsim"])],
    dependencies: [.package(path: "../OpenGymCore")],
    targets: [
        .target(name: "CardEngine", resources: [.process("Resources")]),
        .executableTarget(name: "cardsim", dependencies: ["CardEngine", "OpenGymCore"]),
        .testTarget(name: "CardEngineTests", dependencies: ["CardEngine"], resources: [.copy("Golden")])
    ],
    swiftLanguageModes: [.v5]
)
