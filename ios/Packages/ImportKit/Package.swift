// swift-tools-version: 6.0
// SPDX-License-Identifier: AGPL-3.0-only
import PackageDescription

let package = Package(
    name: "ImportKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "ImportKit", targets: ["ImportKit"])],
    dependencies: [.package(path: "../OpenGymCore"), .package(path: "../BarkbellData")],
    targets: [
        .target(name: "ImportKit", dependencies: ["OpenGymCore", "BarkbellData"]),
        .testTarget(name: "ImportKitTests", dependencies: ["ImportKit", "OpenGymCore", "BarkbellData"])
    ],
    swiftLanguageModes: [.v5]
)
