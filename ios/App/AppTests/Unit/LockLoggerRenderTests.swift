// SPDX-License-Identifier: AGPL-3.0-only
import CoreText
import SwiftUI
import XCTest
@testable import BARKBELL

/// Renders the lock-screen logger (the same SwiftUI views the extension shows) for every state, two coaches and both
/// languages, at the default and two larger text sizes and in the dimmed Always-On look, into
/// `ios/build/ui/lock_logger/render/` at @3x. Checks the system's 160 pt height limit holds at every size.
@MainActor final class LockLoggerRenderTests: XCTestCase {
    private static let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build/ui/lock_logger/render")

    override func setUp() {
        super.setUp()
        guard let fonts = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = FileManager.default.enumerator(at: fonts, includingPropertiesForKeys: nil) else { return }
        for case let url as URL in files where ["ttf", "otf"].contains(url.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    private func render(_ state: LockState, size: DynamicTypeSize, dim: Bool, name: String, to folder: URL = out) throws -> CGSize {
        let card = LockLoggerCard(workoutID: UUID(), state: state)
            .frame(width: 373)
            .fixedSize(horizontal: false, vertical: true)
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .environment(\.dynamicTypeSize, size)
            .environment(\.isLuminanceReduced, dim)
            .environment(\.lockStillImage, true)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.cgImage, name)
        let file = folder.appendingPathComponent(name + ".png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest), name)
        return CGSize(width: CGFloat(image.width) / 3, height: CGFloat(image.height) / 3)
    }

    func testRenderEveryStateWithinTheHeightLimit() throws {
        let people = [("mack", "en", "drill"), ("vera", "es", "chill")]
        let sizes: [(DynamicTypeSize, String)] = [(.large, "default"), (.xxLarge, "xxl"), (.accessibility2, "ax2")]
        var count = 0
        for (coach, lang, tier) in people {
            for state in LockLoggerFixture.State.allCases {
                for (size, label) in sizes {
                    let s = LockLoggerFixture.make(state, coach: coach, language: lang, tier: tier, now: Date())
                    let box = try render(s, size: size, dim: false, name: "\(label)/\(lang)_\(coach)_\(state.rawValue)")
                    XCTAssertLessThanOrEqual(box.height, 160, "\(state) \(lang) \(label) is \(box.height) pt high")
                    count += 1
                }
                let s = LockLoggerFixture.make(state, coach: coach, language: lang, tier: tier, now: Date())
                _ = try render(s, size: .large, dim: true, name: "aod/\(lang)_\(coach)_\(state.rawValue)")
            }
        }
        for (coach, lang, tier) in [("mack", "en", "chill"), ("roxie", "en", "savage"), ("rocco", "es", "drill")] {
            let s = LockLoggerFixture.make(.over, coach: coach, language: lang, tier: tier, now: Date())
            _ = try render(s, size: .large, dim: false, name: "default/\(lang)_\(coach)_\(tier)_over")
        }
        XCTAssertGreaterThan(count, 60)
    }

    /// b34: the superset and drop cards as the mock-up's tiles (`ui-screens-v2/b34_superset_dropset_v4/L*.png`), into
    /// `ui-screens-v2/b35_superset_dropset_app/` for the side-by-side comparison.
    func testRenderSupersetAndDropCards() throws {
        // ios/App/AppTests/Unit/ → the repository.
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ui-screens-v2/b35_superset_dropset_app")
        let tiles: [(String, LockLoggerFixture.State)] = [
            ("L1", .supersetA1), ("L2", .supersetA2), ("L3", .roundRest), ("L4c", .dropOffer), ("L5", .drop),
        ]
        for (id, state) in tiles {
            let s = LockLoggerFixture.make(state, coach: "mack", language: "en", tier: "drill", now: Date())
            let box = try render(s, size: .large, dim: false, name: id, to: folder)
            XCTAssertLessThanOrEqual(box.height, 160, id)
            let es = LockLoggerFixture.make(state, coach: "vera", language: "es", tier: "chill", now: Date())
            _ = try render(es, size: .large, dim: false, name: id + "-es", to: folder)
        }
    }
}
