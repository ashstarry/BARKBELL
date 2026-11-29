// SPDX-License-Identifier: AGPL-3.0-only
import CoachDirector
import DesignSystem
import SwiftUI

/// The coach's balloon on a done day: the coach's own delivered `widgetDone` line for their tier (words only, never
/// spoken), the same pool and the same day's pick as the home-screen widget (`WidgetPlanner.line`).
enum HomeDoneLine {
    @MainActor static func line(pack: LinePack?, coachID: String, tier: String, languageCode: String, addressMode: String,
                     day: Date, calendar: Calendar) -> String? {
        guard let pack else { return nil }
        let lines = WidgetSnapshotWriter.lines(
            pack: pack, coach: Coach(rawValue: coachID) ?? .mack, tier: Tier(rawValue: tier) ?? .chill,
            language: languageCode.hasPrefix("es") ? .es : .en, address: Address(rawValue: addressMode) ?? .neutral)["done"] ?? []
        guard !lines.isEmpty else { return nil }
        let ordinal = calendar.ordinality(of: .day, in: .era, for: day) ?? 0
        return lines[((ordinal % lines.count) + lines.count) % lines.count]
    }
}

// b20_home_done (founder-approved 2026-11-29): the home after today's workout, on a planned rest day, and after a
// workout that was cut short.

/// A start made inside `LowSleepGate`'s builder, kept for a later tap (the "Start anyway" key of `AgainSheet`).
final class GatedStart {
    private(set) var run: () -> Void = {}
    /// Returns nothing useful; called as `let _ = …` inside the view builder.
    @discardableResult func set(_ start: @escaping () -> Void) -> Bool { run = start; return true }
}

/// `.tag`: the small lime label on the card's corner ("✓ TODAY'S DONE", "REST DAY"), tilted −2°, 2 2 hard drop.
struct HomeDayTag: View {
    let text: String
    let tick: Bool
    var body: some View {
        HStack(spacing: 4) {
            if tick { BBIcon(.check, size: 12, stroke: 3.2) }
            Text(verbatim: text).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.1)
                .textCase(.uppercase).lineLimit(1)
        }
        .foregroundStyle(BBColor.ink)
        .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 1)
        .bbBox(3, fill: BBColor.lime, shadow: CGSize(width: 2, height: 2), shadowColor: .black)
        .rotationEffect(.degrees(-2))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.dayTag")
    }
}

/// `.again`: the ghost key in the card (46 pt, Anton 19 capitals, a 2.5 pt white outline on the dark, radius 13,
/// 0 3 black drop, the arrow): visibly a key, but not the lime START.
// DECISION: the brief names the logger's FINISH ghost (`BBButtonStyle(ghost:)`), whose outline is the dim `#4A4B58`;
// the approved mock-up and the brief's own words ("white outline, white word") draw it white, so it is drawn here in
// the FINISH key's shape with the white outline.
struct HomeGhostKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(BBFont.face(.anton, 19, relativeTo: .body)).textCase(.uppercase).tracking(19 * 0.04)
            .foregroundStyle(BBColor.text)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 46)
            .bbBox(13, fill: Color(bbRGB: 0x101015), border: BBColor.text, width: 2.5,
                   shadow: CGSize(width: 0, height: 3), shadowColor: .black)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
            .bbKeyClick(pressed: configuration.isPressed, .small)
    }
}

/// The cut-short mark: a yellow sticky note at a casual 6° on START's top-right corner, in the logger's pinned-note
/// hand (Permanent Marker, ink on yellow, hard drop), with a strip of tape. Two short lines; it sits on the key's
/// empty top band, clear of the words and the arrow.
struct HomeStickyNote: View {
    let text: String
    /// The note's fixed size: START places it by its height (its foot 9 pt into the key).
    static let height: CGFloat = 44
    static let width: CGFloat = 128
    var body: some View {
        Text(verbatim: text)
            .font(BBFont.face(.marker, 12, relativeTo: .caption)).foregroundStyle(BBColor.ink)
            .lineSpacing(-3).multilineTextAlignment(.leading)
            .lineLimit(2).minimumScaleFactor(0.7)
            .padding(.horizontal, 8).padding(.top, 3)
            .frame(width: Self.width, height: Self.height, alignment: .leading)
            .bbBox(1, fill: BBColor.yellow, shadow: CGSize(width: 2, height: 3), shadowColor: .black)
            .overlay(alignment: .top) {
                Rectangle().fill(BBColor.paper.opacity(0.75)).frame(width: 34, height: 9)
                    .rotationEffect(.degrees(-5)).offset(y: -4).accessibilityHidden(true)
            }
            .rotationEffect(.degrees(6))
            .allowsHitTesting(false)
            .accessibilityIdentifier("home.cutShort")
    }
}

/// The paper behind the ghost key ("Train again today", "Train anyway"): the coach asks first. The lime key is rest
/// (closes the paper); the outlined key starts the workout exactly as START does.
struct AgainSheet: View {
    struct Model {
        /// Done today (else: a planned rest day).
        let done: Bool
        /// The next planned day's weekday, e.g. "Thursday", "jueves".
        let weekday: String
        /// Workouts that can still pay a pack today; nil leaves the pack sentence out.
        let packsLeft: Int?
    }
    let model: Model
    let rest: () -> Void
    let start: () -> Void
    @Environment(\.locale) private var locale
    @State private var height: CGFloat = 0
    private var copy: TrainingCopy { .init(locale: locale) }

    /// "Starting now does Thursday's workout today." plus the pack sentence, when known.
    static func note(_ model: Model, copy: TrainingCopy) -> String {
        let first = copy.text("home.again.note", model.weekday)
        guard let left = model.packsLeft else { return first }
        return first + " " + copy.text(left > 0 ? "home.again.pack" : "home.again.nopack")
    }

    var body: some View {
        LoggerPaperSheet(height: $height) {
            BBSwapTitle(copy.text(model.done ? "home.again.title.done" : "home.again.title.rest")).padding(.top, 6)
            Text(verbatim: copy.text(model.done ? "home.again.line.done" : "home.again.line.rest"))
                .font(BBFont.face(.barlow(800, italic: true), 19, relativeTo: .body)).foregroundStyle(BBColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            Text(verbatim: Self.note(model, copy: copy))
                .font(BBFont.face(.barlow(700), 15, relativeTo: .callout)).foregroundStyle(BBColor.paperCaption)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6).padding(.bottom, 14)
                .accessibilityIdentifier("home.again.note")
            VStack(spacing: 7) {
                Button(action: rest) {
                    BBSwapRow(Text(verbatim: copy.text("home.again.rest", model.weekday)), lit: true,
                              leading: { EmptyView() }) { EmptyView() }
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.back).accessibilityIdentifier("home.again.rest")
                Button(action: start) {
                    BBSwapRow(Text(verbatim: copy.text("home.again.start")), leading: { EmptyView() }) {
                        BBIcon(.arrow, size: 18, stroke: 3)
                    }
                }
                // A fresh start: START's bell is its sound.
                .buttonStyle(BBPressStyle()).bbKeySound(.none).accessibilityIdentifier("home.again.start")
            }
        }
    }
}
