// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import Foundation
import SwiftUI

/// b20 part B (founder 2026-11-29): a paired Apple Watch without BARKBELL on it gets a strong suggestion, always
/// skippable. Apple gives no way to install or open the Watch app for the user, so it is instructions only.
///
/// Two places: a paper at START (at most 3 times in a lifetime, once a calendar day) and a lime strip under the coach's
/// banner (until "×"). Neither in the first 3 minutes after the app's first launch (the system may still be installing
/// the watch app by itself), and neither ever again once the watch app was seen installed. Pure rules here; the memory
/// is `WatchInstallMemory` (device-only defaults).
enum WatchInstallPrompt {
    /// The grace after the first launch.
    static let grace: TimeInterval = 3 * 60
    /// Papers at START in a lifetime.
    static let lifetime = 3

    struct Facts: Equatable {
        var paired = false
        var installed = false
        /// The watch app was seen installed on this device at least once.
        var everInstalled = false
        /// Papers at START so far (HOW does not count).
        var shown = 0
        /// A paper at START was already shown today.
        var shownToday = false
        var firstLaunch: Date?
        var now = Date.distantFuture
        /// The strip's "×".
        var dismissed = false
    }

    /// The condition both places share: paired, not installed, never seen installed, past the grace.
    static func missing(_ f: Facts) -> Bool {
        guard f.paired, !f.installed, !f.everInstalled, let first = f.firstLaunch else { return false }
        return f.now >= first.addingTimeInterval(grace)
    }

    /// The paper at START.
    static func sheetDue(_ f: Facts) -> Bool { missing(f) && f.shown < lifetime && !f.shownToday }

    /// The strip (or its balloon) is showing or still can show: the condition holds and "×" was not tapped, the
    /// first-launch grace included. The courtesy watch hint reads it (one prompt about the watch at a time).
    static func stripPending(_ f: Facts) -> Bool { f.paired && !f.installed && !f.everInstalled && !f.dismissed }

    /// Whether the strip fits as its own row: the home's content without it plus the row stays within the scroll
    /// view's height (nothing under the links row). Before anything is measured it does not fit: the balloon variant
    /// adds no height.
    static func stripFits(contentWithoutRow: CGFloat, row: CGFloat, viewport: CGFloat) -> Bool {
        guard viewport > 0, contentWithoutRow > 0 else { return false }
        return contentWithoutRow + row <= viewport
    }
    /// The strip row's share of the home (40 pt strip, 2 pt above, the stack's 9 pt gap) until measured.
    static let rowHeight: CGFloat = 51

    /// The strip under the coach's banner.
    // DECISION: the strip also stays away for good once the watch app was seen installed (someone who later removed
    // it chose to), like the paper.
    static func stripShown(_ f: Facts) -> Bool { missing(f) && !f.dismissed }
}

/// What the suggestion remembers, in the app's own defaults on this device only (`DeviceOnlyState`: `watch.install.*`).
struct WatchInstallMemory {
    let defaults: UserDefaults
    var calendar: Calendar = .current
    static let firstLaunchKey = "watch.install.firstLaunch"
    static let shownKey = "watch.install.shown"
    static let lastDayKey = "watch.install.lastDay"
    static let dismissedKey = "watch.install.dismissed"
    static let seenKey = "watch.install.seen"

    static var standard: WatchInstallMemory { WatchInstallMemory(defaults: .standard) }

    private func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The first launch: the first time the app read this memory (this version's first launch on a phone that ran an
    /// older one). Written once.
    // DECISION: recorded at the first read (the first home), not in the app's start-up code: the grace then starts
    // no earlier than the first home, which only lengthens it.
    @discardableResult func noteLaunch(_ now: Date) -> Date {
        if let known = defaults.object(forKey: Self.firstLaunchKey) as? Date { return known }
        defaults.set(now, forKey: Self.firstLaunchKey)
        return now
    }

    /// The facts at `now` for a watch that is `paired` and has the app `installed`. Seeing it installed is
    /// remembered for good.
    func facts(paired: Bool, installed: Bool, now: Date) -> WatchInstallPrompt.Facts {
        if paired && installed { defaults.set(true, forKey: Self.seenKey) }
        return WatchInstallPrompt.Facts(
            paired: paired, installed: installed, everInstalled: defaults.bool(forKey: Self.seenKey),
            shown: defaults.integer(forKey: Self.shownKey), shownToday: defaults.string(forKey: Self.lastDayKey) == day(now),
            firstLaunch: noteLaunch(now), now: now, dismissed: defaults.bool(forKey: Self.dismissedKey))
    }

    /// The paper was shown at START (HOW never calls this).
    func noteShown(_ now: Date) {
        defaults.set(defaults.integer(forKey: Self.shownKey) + 1, forKey: Self.shownKey)
        defaults.set(day(now), forKey: Self.lastDayKey)
    }

    /// The strip's "×".
    func dismiss() { defaults.set(true, forKey: Self.dismissedKey) }
}

/// The paper: headline, one line, the three steps of Settings › Apple Watch, the status line (waiting, or installed
/// with a tick the moment the watch app appears), the lime key and "Not now". At START both go on to the workout;
/// opened from the strip's HOW the lime key just closes it ("Done") and there is no "Not now".
struct WatchInstallSheet: View {
    enum Mode { case start, how }
    let mode: Mode
    let presence: WatchPresence
    let go: () -> Void
    var later: () -> Void = {}
    @Environment(\.locale) private var locale
    @State private var height: CGFloat = 0
    private var copy: TrainingCopy { .init(locale: locale) }

    var body: some View {
        let installed = presence.isWatchAppInstalled
        LoggerPaperSheet(height: $height) {
            BBSwapTitle(copy.text("watch.install.title")).padding(.top, 6)
            Text(verbatim: copy.text("watch.install.line"))
                .font(BBFont.face(.barlow(800, italic: true), 18, relativeTo: .body)).foregroundStyle(BBColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6).padding(.bottom, 12)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(1...3, id: \.self) { n in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: String(n))
                            .font(BBFont.face(.anton, 14, relativeTo: .footnote)).foregroundStyle(BBColor.lime)
                            .frame(width: 24, height: 24).background(Circle().fill(BBColor.ink))
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                        Text(verbatim: copy.text("courtesy.watch.step\(n)"))
                            .font(BBFont.face(.barlow(700), 17, relativeTo: .body)).foregroundStyle(BBColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .accessibilityIdentifier("watch.install.steps")
            HStack(spacing: 6) {
                if installed { BBIcon(.check, size: 15, stroke: 3.2).foregroundStyle(BBColor.ink) }
                Text(verbatim: copy.text(installed ? "watch.install.installed" : "watch.install.waiting"))
                    .font(BBFont.face(.barlow(installed ? 800 : 600), 15, relativeTo: .callout)).tracking(15 * 0.03)
                    .foregroundStyle(installed ? BBColor.ink : BBColor.paperCaption)
            }
            .padding(.top, 12).padding(.bottom, 14)
            .accessibilityIdentifier(installed ? "watch.install.installed" : "watch.install.waiting")
            VStack(spacing: 12) {
                Button(action: go) {
                    BBSwapRow(Text(verbatim: copy.text(mode == .start ? "watch.install.go" : "Done")), lit: true,
                              leading: { EmptyView() }) {
                        if mode == .start { BBIcon(.arrow, size: 18, stroke: 3) }
                    }
                }
                // At START it starts the workout: START's bell is its sound. From HOW it only closes the paper.
                .buttonStyle(BBPressStyle()).bbKeySound(mode == .start ? .none : .back)
                .accessibilityIdentifier("watch.install.go")
                if mode == .start {
                    Button(action: later) {
                        Text(verbatim: copy.text("watch.install.later"))
                            .font(BBFont.face(.barlow(700), 16, relativeTo: .callout)).tracking(16 * 0.06)
                            .textCase(.uppercase).underline().foregroundStyle(BBColor.ink)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BBPressStyle()).bbKeySound(.none)
                    .accessibilityIdentifier("watch.install.later")
                }
            }
        }
    }
}

/// The strip carried by the coach's balloon where the home has no room for a row: the strip's line in the
/// balloon's lettering, the same small dark HOW key at its end and the "×". No height beyond the balloon's own.
struct WatchInstallBalloon: View {
    let how: () -> Void
    let dismiss: () -> Void
    @Environment(\.locale) private var locale
    private var copy: TrainingCopy { .init(locale: locale) }

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: copy.text("watch.install.strip"))
                .font(BBFont.face(.barlow(800, italic: true), 19, relativeTo: .body)).tracking(19 * 0.01)
                .textCase(.uppercase).foregroundStyle(BBColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("watch.balloon")
            Button(action: how) { WatchInstallHowFace(copy.text("watch.install.how")) }
                .buttonStyle(BBPressStyle())
                .accessibilityIdentifier("watch.strip.how")
            Button(action: dismiss) {
                BBIcon(.xmark, size: 13, stroke: 3).foregroundStyle(BBColor.ink)
                    .frame(width: 18, height: 22)
                    .bbHitArea(width: 36, height: 40)
            }
            .buttonStyle(BBPressStyle()).bbKeySound(.back)
            .accessibilityLabel(Text(verbatim: copy.text("Close")))
            .accessibilityIdentifier("watch.strip.dismiss")
        }
    }
}

/// The small dark HOW key of the strip and of its balloon.
struct WatchInstallHowFace: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(verbatim: text)
            .font(BBFont.face(.anton, 15, relativeTo: .subheadline)).tracking(15 * 0.04)
            .foregroundStyle(BBColor.lime)
            .padding(.horizontal, 9).padding(.top, 4).padding(.bottom, 2)
            .background(RoundedRectangle(cornerRadius: 8).fill(BBColor.ink))
            .bbHitArea(width: 44, height: 28)
    }
}

/// `.wbar`: the lime strip under the coach's banner — the words, a small dark HOW key and "×".
struct WatchInstallStrip: View {
    let how: () -> Void
    let dismiss: () -> Void
    @Environment(\.locale) private var locale
    private var copy: TrainingCopy { .init(locale: locale) }

    var body: some View {
        HStack(spacing: 9) {
            WatchSymbol(solid: false, size: 16, color: BBColor.ink).accessibilityHidden(true)
            Text(verbatim: copy.text("watch.install.strip"))
                .font(BBFont.face(.barlow(800), 16, relativeTo: .subheadline)).tracking(16 * 0.03).textCase(.uppercase)
                .foregroundStyle(BBColor.ink).lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: how) { WatchInstallHowFace(copy.text("watch.install.how")) }
            .buttonStyle(BBPressStyle())
            .accessibilityIdentifier("watch.strip.how")
            Button(action: dismiss) {
                BBIcon(.xmark, size: 14, stroke: 3).foregroundStyle(BBColor.ink)
                    .frame(width: 22, height: 22)
                    .bbHitArea(width: 44, height: 40)
            }
            .buttonStyle(BBPressStyle()).bbKeySound(.back)
            .accessibilityLabel(Text(verbatim: copy.text("Close")))
            .accessibilityIdentifier("watch.strip.dismiss")
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .frame(minHeight: 40)
        .bbBox(12, fill: BBColor.lime, border: BBColor.ink, width: 2, shadow: CGSize(width: 0, height: 3), shadowColor: .black)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("watch.strip")
    }
}
