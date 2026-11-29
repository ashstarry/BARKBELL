// swift-tools-version: 6.0
// SPDX-License-Identifier: AGPL-3.0-only
import PackageDescription

let package = Package(
  name: "WatchLink",
  platforms: [.macOS(.v14), .iOS(.v17), .watchOS(.v10)],
  products: [
    .library(name: "WatchLink", targets: ["WatchLink"]),
    .library(name: "WatchLinkLab", targets: ["WatchLinkLab"]),
    .executable(name: "WatchScenarios", targets: ["WatchScenarios"]),
  ],
  targets: [
    .target(name: "WatchLink"),
    .target(name: "WatchLinkLab", dependencies:["WatchLink"], swiftSettings:[.define("WATCH_LAB")]),
    .executableTarget(name:"WatchScenarios",dependencies:["WatchLink","WatchLinkLab"]),
    .testTarget(name:"WatchLinkTests",dependencies:["WatchLink","WatchLinkLab"]),
  ]
)
