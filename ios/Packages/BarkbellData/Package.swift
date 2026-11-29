// swift-tools-version: 6.0
// SPDX-License-Identifier: AGPL-3.0-only
import PackageDescription

let package = Package(
    name: "BarkbellData",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "BarkbellData", targets: ["BarkbellData"])],
    // TASK-018: the gym-merge tests decode merged reward ledgers with the real engine. Test-only; the library itself
    // depends on nothing.
    dependencies: [.package(path: "../CardEngine")],
    targets: [
        .target(name: "BarkbellData"),
        .testTarget(name: "BarkbellDataTests", dependencies: ["BarkbellData", .product(name: "CardEngine", package: "CardEngine")])
    ],
    swiftLanguageModes: [.v5]
)
