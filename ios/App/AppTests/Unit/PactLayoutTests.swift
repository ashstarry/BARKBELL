// SPDX-License-Identifier: AGPL-3.0-only
import CoreText
import DesignSystem
import ImageIO
import SwiftUI
import UIKit
import XCTest
@testable import BARKBELL

/// TASK-020: the pact step fits one screen. The real `SetupPact` is hosted at a phone's size with its safe area
/// (iPhone 15 Pro 393 × 852, 59 / 34; 17 Pro 402 × 874, 62 / 34; 17 Pro Max 440 × 956, 62 / 34; and the 6.1-inch
/// 390 × 844, 47 / 34) for English and Spanish × three tiers × four coaches × the default text size and the two
/// above it. Each case checks that (a) the chosen page's natural height is not more than the height it has (no
/// scrolling), (b) the thumbprint's frame is inside the screen and below the status bar, (c) clause text is at
/// least 12 pt. Renders go to `ios/build/ui/onboarding_polish/` and a fit table to `fit_table.txt` there.
@MainActor final class PactLayoutTests: XCTestCase {
    private static let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build/ui/onboarding_polish")

    struct Phone {
        let name: String, size: CGSize, top: CGFloat, bottom: CGFloat
    }
    static let phones = [
        Phone(name: "393x852", size: CGSize(width: 393, height: 852), top: 59, bottom: 34),
        Phone(name: "390x844", size: CGSize(width: 390, height: 844), top: 47, bottom: 34),
        Phone(name: "402x874", size: CGSize(width: 402, height: 874), top: 62, bottom: 34),
        Phone(name: "440x956", size: CGSize(width: 440, height: 956), top: 62, bottom: 34),
    ]
    static let textSizes: [(DynamicTypeSize, String)] = [(.large, "default"), (.xLarge, "xl"), (.xxLarge, "xxl")]
    static let coaches = ["mack", "roxie", "rocco", "vera"]
    static let tiers = ["chill", "drill", "savage"]

    override func setUp() {
        super.setUp()
        guard let fonts = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = FileManager.default.enumerator(at: fonts, includingPropertiesForKeys: nil) else { return }
        for case let url as URL in files where ["ttf", "otf"].contains(url.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    private final class Probe { var report: PactLayoutReport? }

    private func pact(coach: String, tier: String, spanish: Bool, size: DynamicTypeSize, level: Int? = nil,
                      probe: Probe? = nil) -> some View {
        var setup = TrainingSetup()
        setup.coachID = coach; setup.tier = tier; setup.languageCode = spanish ? "es" : "en-US"
        return SetupPact(setup: .constant(setup), signed: {}, forcedLevel: level)
            .environment(\.onboardingChrome, OnboardingChrome(step: 2, back: {}))
            .environment(\.locale, Locale(identifier: spanish ? "es" : "en_US"))
            .environment(\.dynamicTypeSize, size)
            .environment(\.pactProbe, probe.map { p in { p.report = $0 } })
            .foregroundStyle(BBColor.text)
            .preferredColorScheme(.dark)
    }

    /// The page as it sits on the phone: status-bar and home-indicator insets as SwiftUI safe area.
    private func screen(_ content: some View, _ phone: Phone) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: phone.top) }
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: phone.bottom) }
            .frame(width: phone.size.width, height: phone.size.height)
            .background(BBColor.background)
            .id(UUID())   // a fresh page each time, so the probe reports again
    }

    private struct Hosted {
        let window: UIWindow, host: UIHostingController<AnyView>
    }

    private func host(_ phone: Phone) throws -> Hosted {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: phone.size)
        let host = UIHostingController(rootView: AnyView(EmptyView()))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = CGRect(origin: .zero, size: phone.size)
        return Hosted(window: window, host: host)
    }

    private func settle(_ hosted: Hosted, until probe: Probe? = nil) async {
        for _ in 0..<40 {
            hosted.host.view.setNeedsLayout()
            hosted.host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(25))
            if probe == nil || probe?.report != nil { break }
        }
        try? await Task.sleep(for: .milliseconds(25))
        hosted.host.view.layoutIfNeeded()
    }

    /// The natural height of one density level (what `ViewThatFits` compares with the height on offer).
    private func natural(coach: String, tier: String, spanish: Bool, size: DynamicTypeSize, level: Int, width: CGFloat) -> CGFloat {
        let measure = UIHostingController(rootView: pact(coach: coach, tier: tier, spanish: spanish, size: size, level: level)
            .frame(width: width).fixedSize(horizontal: false, vertical: true))
        measure.safeAreaRegions = []
        return measure.sizeThatFits(in: CGSize(width: width, height: 10_000)).height
    }

    private func png(_ hosted: Hosted, _ name: String, scale: CGFloat = 2) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: hosted.host.view.bounds.size, format: format).image { _ in
            hosted.host.view.drawHierarchy(in: hosted.host.view.bounds, afterScreenUpdates: true)
        }
        let file = Self.out.appendingPathComponent(name + ".png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: file)
    }

    struct Row {
        let phone: String, lang: String, text: String, coach: String, tier: String
        let level: Int, pinned: Bool, natural: CGFloat, available: CGFloat, clause: CGFloat, thumb: CGRect
        let natural0: CGFloat
    }

    func testPactFitsOneScreenEverywhere() async throws {
        var rows: [Row] = []
        for phone in Self.phones {
            let hosted = try host(phone)
            defer { hosted.window.isHidden = true }
            let available = phone.size.height - phone.top
            for spanish in [false, true] {
                for (size, sizeName) in Self.textSizes {
                    for coach in Self.coaches {
                        for tier in Self.tiers {
                            let probe = Probe()
                            hosted.host.rootView = AnyView(screen(pact(coach: coach, tier: tier, spanish: spanish, size: size, probe: probe), phone))
                            await settle(hosted, until: probe)
                            let label = "\(phone.name) \(spanish ? "es" : "en") \(sizeName) \(coach) \(tier)"
                            let report = try XCTUnwrap(probe.report, "no report: " + label)
                            let height = natural(coach: coach, tier: tier, spanish: spanish, size: size, level: report.level,
                                                 width: phone.size.width)
                            let height0 = natural(coach: coach, tier: tier, spanish: spanish, size: size, level: 0,
                                                  width: phone.size.width)
                            rows.append(Row(phone: phone.name, lang: spanish ? "es" : "en", text: sizeName, coach: coach, tier: tier,
                                            level: report.level, pinned: report.pinned, natural: height, available: available,
                                            clause: report.clausePoints, thumb: report.thumb, natural0: height0))
                            // (a) no scrolling: a fitted page was chosen and its natural height fits.
                            XCTAssertFalse(report.pinned, "scrolls: " + label)
                            XCTAssertLessThanOrEqual(height, available + 0.5, "too tall: " + label)
                            // The page tried every looser level first: the level above it did not fit.
                            if report.level > 0 {
                                let looser = natural(coach: coach, tier: tier, spanish: spanish, size: size,
                                                     level: report.level - 1, width: phone.size.width)
                                XCTAssertGreaterThan(looser, available - 0.5, "a looser level fits: " + label)
                            }
                            // (b) the thumbprint is fully on screen, below the status bar.
                            let screenRect = CGRect(x: 0, y: phone.top, width: phone.size.width, height: available)
                            XCTAssertTrue(screenRect.insetBy(dx: -0.5, dy: -0.5).contains(report.thumb),
                                          "thumb \(report.thumb) off screen: " + label)
                            // (c) clause text never below 12 pt.
                            XCTAssertGreaterThanOrEqual(report.clausePoints, 12 - 0.001, "clause type: " + label)
                        }
                    }
                }
            }
            try await renders(phone, hosted, rows: rows.filter { $0.phone == phone.name })
        }
        try table(rows)
    }

    /// PNGs: every coach × tier in both languages at the default size on 393 × 852; the longest combination per
    /// language at each text size on 393 × 852 (the one that needed the tightest level, then the tallest); the default look (Mack, drill) on the other phones.
    private func renders(_ phone: Phone, _ hosted: Hosted, rows: [Row]) async throws {
        func shoot(_ row: Row, _ name: String) async throws {
            hosted.host.rootView = AnyView(screen(pact(coach: row.coach, tier: row.tier, spanish: row.lang == "es",
                                                       size: Self.textSizes.first { $0.1 == row.text }!.0), phone))
            await settle(hosted)
            try? await Task.sleep(for: .milliseconds(80))
            try png(hosted, name)
        }
        if phone.name == "393x852" {
            for row in rows where row.text == "default" {
                try await shoot(row, "393x852/default/\(row.lang)_\(row.coach)_\(row.tier)")
            }
            for lang in ["en", "es"] {
                for (_, sizeName) in Self.textSizes {
                    let candidates = rows.filter { $0.lang == lang && $0.text == sizeName }
                    if let longest = candidates.max(by: { ($0.level, $0.natural0, $0.coach) < ($1.level, $1.natural0, $1.coach) }) {
                        try await shoot(longest, "393x852/longest_\(lang)_\(sizeName)_\(longest.coach)_\(longest.tier)_L\(longest.level)")
                    }
                }
            }
        } else {
            for lang in ["en", "es"] {
                if let row = rows.first(where: { $0.lang == lang && $0.text == "default" && $0.coach == "mack" && $0.tier == "drill" }) {
                    try await shoot(row, "\(phone.name)/default_\(lang)_mack_drill_L\(row.level)")
                }
                let longest = rows.filter { $0.lang == lang && $0.text == "xxl" }.max { ($0.level, $0.natural0) < ($1.level, $1.natural0) }
                if let longest { try await shoot(longest, "\(phone.name)/longest_\(lang)_xxl_\(longest.coach)_\(longest.tier)_L\(longest.level)") }
            }
        }
    }

    private func table(_ rows: [Row]) throws {
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
        var lines = ["phone    lang text    coach  tier    level  natural  available  spare  clause_pt  thumb_bottom_gap  natural_L0"]
        for r in rows {
            let gap = (CGFloat(Double(r.phone.split(separator: "x").last!)!) - r.thumb.maxY)
            let numbers = String(format: "%7.1f  %9.1f  %5.1f  %9.2f  %16.1f  %10.1f", r.natural, r.available,
                                 r.available - r.natural, r.clause, gap, r.natural0)
            lines.append(pad(r.phone, 9) + pad(r.lang, 5) + pad(r.text, 8) + pad(r.coach, 7) + pad(r.tier, 8)
                         + pad((r.pinned ? "P" : "L") + String(r.level), 5) + numbers)
        }
        // Summary per phone × language × text size: the worst case.
        lines.append("")
        lines.append("worst case per phone / language / text size (max level, min spare, min clause pt)")
        var keys: [String] = []
        for r in rows where !keys.contains("\(r.phone) \(r.lang) \(r.text)") { keys.append("\(r.phone) \(r.lang) \(r.text)") }
        for key in keys {
            let group = rows.filter { "\($0.phone) \($0.lang) \($0.text)" == key }
            let levels = Set(group.map(\.level)).sorted().map(String.init).joined(separator: ",")
            lines.append(key + "  levels " + levels + String(format: "  min spare %.1f  min clause %.2f pt  max natural_L0 %.1f / %.1f",
                                group.map { $0.available - $0.natural }.min()!, group.map(\.clause).min()!,
                                group.map(\.natural0).max()!, group[0].available))
        }
        let file = Self.out.appendingPathComponent("fit_table.txt")
        try FileManager.default.createDirectory(at: Self.out, withIntermediateDirectories: true)
        try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    /// Beyond the promise (the largest accessibility sizes, a 4.7-inch phone): the page scrolls, and the
    /// thumbprint is pinned on screen without scrolling.
    func testThumbStaysPinnedWhenNothingFits() async throws {
        let phone = Phone(name: "375x667", size: CGSize(width: 375, height: 667), top: 20, bottom: 0)
        let hosted = try host(phone)
        defer { hosted.window.isHidden = true }
        for (size, name) in [(DynamicTypeSize.accessibility2, "ax2"), (.xxxLarge, "xxxl")] {
            let probe = Probe()
            hosted.host.rootView = AnyView(screen(pact(coach: "rocco", tier: "savage", spanish: true, size: size, probe: probe), phone))
            await settle(hosted, until: probe)
            let report = try XCTUnwrap(probe.report)
            XCTAssertTrue(report.pinned, "expected the scrolling page at \(name)")
            XCTAssertTrue(CGRect(origin: .zero, size: phone.size).contains(report.thumb), "thumb \(report.thumb) at \(name)")
            XCTAssertGreaterThanOrEqual(report.clausePoints, 12)
            try png(hosted, "pinned/375x667_es_\(name)_rocco_savage")
        }
    }
}
