// SPDX-License-Identifier: AGPL-3.0-only
import CoachDirector
import CoreText
import SwiftUI
import WidgetKit
import XCTest
@testable import BARKBELL

/// Renders the widget faces (the same SwiftUI views the extension shows) for every state, family, coach and
/// language into `ios/build/ui/widgets/render/` at @3x, and checks that each face really carries its state colour.
/// Lock-screen faces are drawn white on a dark backdrop, the way the system's vibrant rendering shows them.
@MainActor final class WidgetRenderTests: XCTestCase {
    private static let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build/ui/widgets/render")

    override func setUp() {
        super.setUp()
        guard let fonts = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = FileManager.default.enumerator(at: fonts, includingPropertiesForKeys: nil) else { return }
        for case let url as URL in files where ["ttf", "otf"].contains(url.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    private func lines(_ coach: String, _ tier: String, _ language: String) -> [String: [String]]? {
        LocalCoachState.pack.map {
            WidgetSnapshotWriter.lines(pack: $0, coach: Coach(rawValue: coach)!, tier: Tier(rawValue: tier)!,
                                       language: language == "es" ? .es : .en, address: .neutral)
        }
    }

    @discardableResult
    private func render(_ view: some View, size: CGSize, lock: Bool, name: String) throws -> CGImage {
        let framed = ZStack {
            if lock {
                LinearGradient(colors: [WidgetInk.rgb(0x31406B), WidgetInk.rgb(0x121626)], startPoint: .top, endPoint: .bottom)
                // AccessoryWidgetBackground draws nothing outside a widget: stand in for the system's backing disc.
                if size.width == size.height { Circle().fill(.white.opacity(0.16)).frame(width: size.width, height: size.height) }
            } else {
                WidgetInk.rgb(0x16161F)
                RoundedRectangle(cornerRadius: 22).fill(WidgetInk.background).frame(width: size.width, height: size.height)
            }
            view.frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: lock ? 0 : 22))
                .foregroundStyle(lock ? Color.white : Color.primary)
        }
        .frame(width: size.width + 16, height: size.height + 16)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: framed)
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.cgImage, name)
        let file = Self.out.appendingPathComponent(name + ".png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest), name)
        return image
    }

    /// Share of pixels within a small distance of a colour, inside a rectangle given in points.
    private func share(of color: Color, in image: CGImage, rect: CGRect) -> Double {
        let r = rect.applying(.init(scaleX: 3, y: 3)).integral
        guard let crop = image.cropping(to: r) else { return 0 }
        var data = [UInt8](repeating: 0, count: crop.width * crop.height * 4)
        let ctx = CGContext(data: &data, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: crop.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        let target = UIColor(color).cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)!.components!
        var hits = 0
        for i in stride(from: 0, to: data.count, by: 4) {
            let d = abs(Double(data[i]) / 255 - target[0]) + abs(Double(data[i + 1]) / 255 - target[1]) + abs(Double(data[i + 2]) / 255 - target[2])
            if d < 0.12 { hits += 1 }
        }
        return Double(hits) / Double(max(1, data.count / 4))
    }

    func testRenderEveryState() throws {
        let small = CGSize(width: 170, height: 170), medium = CGSize(width: 364, height: 170)
        let circular = CGSize(width: 76, height: 76), rectangular = CGSize(width: 172, height: 76)
        var count = 0
        for kind in WidgetFixtures.Kind.allCases {
            for language in ["en", "es"] {
                let coaches = language == "en" ? WidgetArt.coaches : ["mack", "vera"]
                for coach in coaches {
                    for tier in kind == .furious ? ["drill", "chill"] : ["drill"] {
                        let state = WidgetFixtures.state(kind, coach: coach, tier: tier, language: language, lines: lines(coach, tier, language))
                        let tag = "\(kind.rawValue)\(tier == "chill" ? "-chill" : "")_\(coach)_\(language)"
                        let s = try render(CoachSmallView(state: state), size: small, lock: false, name: "small/" + tag)
                        try render(CoachMediumView(state: state), size: medium, lock: false, name: "medium/" + tag)
                        count += 2
                        // The panel's ground carries the state: its colour shows around the coach.
                        if kind != .invite {
                            let panel = CGRect(x: 8 + 12, y: 8 + 35, width: 146, height: 123)
                            let ground = WidgetLook(state: state).ground
                            XCTAssertGreaterThan(share(of: ground, in: s, rect: panel), 0.02, tag)
                        }
                    }
                }
                for tier in kind == .furious ? ["drill", "chill"] : ["drill"] {
                    let state = WidgetFixtures.state(kind, tier: tier, language: language)
                    let tag = "\(kind.rawValue)\(tier == "chill" ? "-chill" : "")_\(language)"
                    try render(CoachCircularView(state: state), size: circular, lock: true, name: "circular/" + tag)
                    try render(CoachRectangularView(state: state), size: rectangular, lock: true, name: "rectangular/" + tag)
                    count += 2
                }
            }
        }
        print("WIDGET_RENDERS \(count) in \(Self.out.path)")
        XCTAssertGreaterThan(count, 150)
    }
}
