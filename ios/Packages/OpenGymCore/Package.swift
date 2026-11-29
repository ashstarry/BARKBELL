// SPDX-License-Identifier: AGPL-3.0-only
// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "OpenGymCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "OpenGymCore", targets: ["OpenGymCore"])],
    targets: [
        .target(name: "OpenGymCore", resources: [.process("Resources")]),
        .testTarget(name: "OpenGymCoreTests", dependencies: ["OpenGymCore"], resources: [.copy("Golden")])
    ],
    swiftLanguageModes: [.v5]
)
