// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest

@testable import BARKBELL

/// TASK-019: every identifier derives from the flavour, in one place.
final class BuildIdentityTests: XCTestCase {
    private static let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    func testEveryIdentifierDerivesFromTheFlavour() {
        let normal = BuildIdentity.derive(.normal), admin = BuildIdentity.derive(.admin)
        XCTAssertEqual(normal.bundleID, "app.barkbell.ios")
        XCTAssertEqual(admin.bundleID, normal.bundleID + ".admin")
        for ids in [normal, admin] {
            XCTAssertEqual(ids.widgetsBundleID, ids.bundleID + ".widgets")
            XCTAssertEqual(ids.watchBundleID, ids.bundleID + ".watchkitapp")
            XCTAssertEqual(ids.watchWidgetsBundleID, ids.watchBundleID + ".widgets")
        }
        XCTAssertEqual(admin.appGroup, normal.appGroup + ".admin")
        XCTAssertEqual(admin.watchGroup, normal.watchGroup + ".admin")
        XCTAssertEqual(BuildIdentity.displayName(.normal), "BARKBELL")
        XCTAssertEqual(BuildIdentity.displayName(.admin), "BB ADMIN")
        // Nothing of one flavour answers for the other.
        let all = { (i: BuildIdentity.Identifiers) in
            [i.bundleID, i.widgetsBundleID, i.watchBundleID, i.watchWidgetsBundleID, i.appGroup, i.watchGroup, i.urlScheme,
             i.watchURLScheme]
        }
        XCTAssertTrue(Set(all(normal)).isDisjoint(with: all(admin)))
        XCTAssertEqual(Set(all(normal)).count, 8)
    }

    /// The running build (the test host is the Debug normal app) reads its identifiers from its Info.plist.
    func testRunningBuildReadsItsInfoPlist() throws {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "BarkbellFlavor") as? String, "normal")
        XCTAssertEqual(BuildIdentity.flavor, .normal)
        let expected = BuildIdentity.derive(.normal)
        XCTAssertEqual(Bundle.main.bundleIdentifier, expected.bundleID)
        XCTAssertEqual(BuildIdentity.bundleID, expected.bundleID)
        XCTAssertEqual(BuildIdentity.appGroup, expected.appGroup)
        XCTAssertEqual(BuildIdentity.watchGroup, expected.watchGroup)
        XCTAssertEqual(BuildIdentity.urlScheme, expected.urlScheme)
        XCTAssertEqual(CoachWidgetSnapshot.appGroup, expected.appGroup)
        let types = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]])
        XCTAssertEqual(types.first?["CFBundleURLSchemes"] as? [String], [expected.urlScheme])
        XCTAssertEqual(types.first?["CFBundleURLName"] as? String, expected.bundleID + ".workout")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, BuildIdentity.displayName(.normal))
        XCTAssertEqual(BuildIdentity.url("train")?.absoluteString, expected.urlScheme + "://train")
    }

    /// `tools/release/Flavor.xcconfig` (what the build uses) and `BuildIdentity.derive` (the code's fallback) agree.
    func testFlavorFileMatchesTheRule() throws {
        let text = try String(contentsOf: Self.ios.appendingPathComponent("tools/release/Flavor.xcconfig"), encoding: .utf8)
        var settings: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.components(separatedBy: "//")[0].trimmingCharacters(in: .whitespaces)
            guard let equals = line.firstIndex(of: "=") else { continue }
            settings[line[..<equals].trimmingCharacters(in: .whitespaces)] =
                line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        func resolve(_ key: String, _ values: [String: String], depth: Int = 0) -> String {
            var text = values[key] ?? ""
            let pattern = try! NSRegularExpression(pattern: #"\$\(([A-Za-z0-9_]+)\)"#)
            while let match = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).last, depth < 20 {
                let name = String(text[Range(match.range(at: 1), in: text)!])
                text.replaceSubrange(Range(match.range, in: text)!, with: resolve(name, values, depth: depth + 1))
            }
            return text
        }
        for flavor in BuildIdentity.Flavor.allCases {
            var values = settings
            values["BARKBELL_FLAVOR"] = flavor.rawValue
            let ids = BuildIdentity.derive(flavor)
            XCTAssertEqual(resolve("BARKBELL_BUNDLE_ID", values), ids.bundleID)
            XCTAssertEqual(resolve("BARKBELL_WIDGETS_BUNDLE_ID", values), ids.widgetsBundleID)
            XCTAssertEqual(resolve("BARKBELL_WATCH_BUNDLE_ID", values), ids.watchBundleID)
            XCTAssertEqual(resolve("BARKBELL_WATCH_WIDGETS_BUNDLE_ID", values), ids.watchWidgetsBundleID)
            XCTAssertEqual(resolve("BARKBELL_APP_GROUP", values), ids.appGroup)
            XCTAssertEqual(resolve("BARKBELL_WATCH_GROUP", values), ids.watchGroup)
            XCTAssertEqual(resolve("BARKBELL_URL_SCHEME", values), ids.urlScheme)
            XCTAssertEqual(resolve("BARKBELL_WATCH_URL_SCHEME", values), ids.watchURLScheme)
            XCTAssertEqual(resolve("BARKBELL_DISPLAY_NAME", values), BuildIdentity.displayName(flavor))
            XCTAssertEqual(resolve("BARKBELL_FLAVOR_CONDITIONS", values), flavor == .admin ? "BARKBELL_ADMIN" : "")
        }
    }

    /// No bundle id, App Group or URL scheme is spelled anywhere under ios/ except the one source (the flavour file and
    /// BuildIdentity's fallback). Documentation (*.md) may name them.
    func testNoIdentifierLiteralLeftInTheTree() throws {
        let patterns = [
            #"(^|[^A-Za-z0-9_.])(group\.)?app\.barkbell\.(ios|watch)([^A-Za-z0-9_-]|$)"#,
            #"barkbell(watch)?://"#,
            #""barkbell(watch)?""#,
            #"<string>barkbell(watch)?</string>"#,
        ].map { try! NSRegularExpression(pattern: $0, options: [.anchorsMatchLines]) }
        let allowed: Set<String> = ["tools/release/Flavor.xcconfig", "Identity/BuildIdentity.swift",
                                    "App/AppTests/Unit/BuildIdentityTests.swift"]
        let skippedFolders: Set<String> = ["build", ".build", ".swiftpm", "Content", "Fonts", "DerivedData"]
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(
            at: Self.ios, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]))
        var scanned = 0
        var found: [String] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            let name = url.lastPathComponent
            if values.isDirectory == true {
                if skippedFolders.contains(name) || name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcassets") {
                    enumerator.skipDescendants()
                }
                continue
            }
            // Local.xcconfig holds the founder's private settings: never read it.
            if name == "Local.xcconfig" || name.hasSuffix(".md") || (values.fileSize ?? 0) > 2_000_000 { continue }
            let relative = String(url.path.dropFirst(Self.ios.path.count + 1))
            if allowed.contains(relative) { continue }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            scanned += 1
            for pattern in patterns {
                for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    let line = text[..<Range(match.range, in: text)!.lowerBound].filter { $0 == "\n" }.count + 1
                    found.append("\(relative):\(line)")
                }
            }
        }
        XCTAssertGreaterThan(scanned, 300, "the scan must cover the tree")
        XCTAssertEqual(found, [], "identifier literals outside tools/release/Flavor.xcconfig")
    }
}
