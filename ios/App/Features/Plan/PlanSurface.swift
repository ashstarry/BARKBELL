// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// Everything the PLAN tab (screen 06) shows, already formatted. `PlanScreen` builds it from the stores;
/// `PlanFixture` builds it from the mockup's content.
struct PlanModel {
    struct Day {
        /// "THU" — the locale's short weekday, capitals, no period.
        let name: String
        let kind: BBWeekDay.Kind
        let cardio: Bool
        /// VoiceOver: "Thursday 26, Today, Lower body".
        let spoken: String
        /// The session sitting here was moved or shifted from another day (the small arrow tab).
        var moved = false
    }
    struct Session {
        /// "THU · TODAY · 50 MIN".
        let meta: String
        let title: String
        /// "5 lifts".
        let lifts: String
        /// "+10 cardio", nil without a finisher.
        let cardio: String?
        let today: Bool
        /// "MOVED" or "FROM MON" after the meta line, in yellow; nil for a session on its own day.
        var tag: String? = nil
        /// The strip index of the day it sits on (nil for a session of next week, which cannot move).
        var day: Int? = nil
        /// Strip indexes it may move to this week (`PlanWeekDay.targets`); empty = it cannot move.
        var targets: [Int] = []
    }
    /// TASK-028 A4: a compact row under the cards — a session done this week, or one that comes next week.
    struct Row {
        /// "MON" — the day it was done on, or the day it comes next week.
        let day: String
        let title: String
        /// "6 lifts"; next week's rows add "+20 cardio".
        let lifts: String
        let cardio: String?
        /// The workout it opens (nil: nothing to open).
        let routineID: UUID?
    }
    /// One row of the move list: one day of the week, the session may go there or not.
    struct Target: Identifiable {
        var id: Int { day }
        let day: Int
        /// "FRI 27".
        let title: String
        /// "Rest day" or "Swap with Upper body"; for a day it may not go to, the reason ("Already past").
        let detail: String
        /// TASK-026: false = shown dimmed with its reason, not tappable.
        var open = true
        /// The weekday in full ("Saturday" / "sábado"), for the sheet's summary line.
        var weekday = ""
    }
    let days: [Day]
    let cardioDone: Int
    let cardioTarget: Int
    let sessions: [Session]
    let coachID: String
    let line: String
    let shareText: String
    /// The whole roster for the LIBRARY half, indexed by muscle group and gear (nil while it loads).
    let library: LibraryIndex?
    /// One short sentence under the strip (a refused move), or nil.
    var note: String? = nil
    /// The move list of each card of this week (all seven days, open or dimmed), by the strip day it sits on.
    var targets: [Int: [Target]] = [:]
    /// TASK-028 A4: "DONE THIS WEEK" and "NEXT WEEK", by day.
    var done: [Row] = []
    var next: [Row] = []
}

/// Every user action of the PLAN tab; the host owns sheets, navigation and the stores.
struct PlanActions {
    var new: () -> Void = {}
    var open: (Int) -> Void = { _ in }
    var swap: (Int) -> Void = { _ in }
    var quick: () -> Void = {}
    var detail: (String) -> Void = { _ in }
    /// Move the session on strip day `from` to strip day `to` (a drop on a day square, or a pick in the move list).
    var move: (_ from: Int, _ to: Int) -> Void = { _, _ in }
    /// The share sheet is opening (card #040).
    var shared: () -> Void = {}
    /// TASK-026 item 4: a library row's "+" key (nil: no key).
    var add: ((LibraryMove) -> Void)? = nil
    /// TASK-028 A4: a compact row opens its workout's page.
    var workout: (UUID?) -> Void = { _ in }
}

/// Screen 06, laid out from `b5_plan_log.html` (left phone) and `v2.css`. Element numbers refer to
/// `ios/build/ui/06_plan/INVENTORY.md`.
struct PlanSurface: View {
    let model: PlanModel
    let actions: PlanActions
    @State private var library: Bool
    /// The strip day a dragged session card is over.
    @State private var hovered: Int?
    private let libraryFilter: LibraryFilter
    private let librarySearching: Bool
    private let railPreview: LibraryRail.Preview?
    @Environment(\.locale) private var locale
    @SoundFX private var effects

    init(model: PlanModel, actions: PlanActions, library: Bool = false, libraryFilter: LibraryFilter = LibraryFilter(),
         librarySearching: Bool = false, railPreview: LibraryRail.Preview? = nil) {
        self.model = model; self.actions = actions; _library = State(initialValue: library)
        self.libraryFilter = libraryFilter; self.librarySearching = librarySearching; self.railPreview = railPreview
    }

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }

    var body: some View {
        if library {
            // The library owns its scroll view (sticky group heads, the section index, the keyboard rules).
            PlanLibraryView(index: model.library, filter: libraryFilter, searching: librarySearching, railPreview: railPreview,
                            detail: actions.detail, add: actions.add) {
                title
                segment
            }
        } else {
            planPage
        }
    }

    private var planPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                title
                segment
                plan
            }
            .frame(maxWidth: 650)
            .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 44)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(BBColor.text)
    }

    // MARK: 1 · .title

    private var title: some View {
        HStack(spacing: 10) {
            BBPageTitle(Text(verbatim: copy.text("tab.plan")))
            Spacer(minLength: 0)
            Button(action: actions.new) {
                BBGhostLabel(glyph: .plus, iconSize: 15, stroke: 3, gap: 6, text: Text(verbatim: copy.text("plan.new")))
            }
            .buttonStyle(BBButtonStyle(ghost: .init(height: 40, fontSize: 14, expands: false)))
            .accessibilityIdentifier("plan.new")
        }
        .frame(minHeight: 40)
    }

    // MARK: 2 · .seg

    private var segment: some View {
        HStack(spacing: 8) {
            segmentButton("MY PLAN", on: !library) { library = false }.accessibilityIdentifier("plan.segment.plan")
            segmentButton("LIBRARY", on: library) { library = true }.accessibilityIdentifier("plan.segment.library")
        }
        .zIndex(1)
    }

    private func segmentButton(_ key: String, on: Bool, action: @escaping () -> Void) -> some View {
        // TASK-031: a segment key is a choice (its click and light haptic replace the old selection tick).
        Button(action: action) { BBSegmentFace(Text(verbatim: copy.text(key)), on: on) }
            .buttonStyle(BBPressStyle()).bbKeySound(.choice)
            .accessibilityLabel(Text(verbatim: copy.text(key)))
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: 3–7 · my plan

    @ViewBuilder private var plan: some View {
        week
        if let note = model.note {
            PlanNote(text: note).accessibilityIdentifier("plan.note")
        }
        cardio
        ForEach(Array(model.sessions.enumerated()), id: \.offset) { index, session in
            sessionCard(session, index: index)
        }
        if model.sessions.isEmpty && model.done.isEmpty && model.next.isEmpty {
            Text(verbatim: copy.text("Your plan has no upcoming sessions.")).font(BBFont.face(.barlow(700), 16, relativeTo: .body))
                .foregroundStyle(BBColor.dim).padding(.vertical, 8)
        }
        rows(model.done, label: "plan.group.done", done: true)
        rows(model.next, label: "plan.group.next", done: false)
        twoButtons
        BBPlanSay(face: TrainingArt.coach(model.coachID, "avatar"), line: model.line)
            .padding(.top, 8)
            .accessibilityIdentifier("plan.coachLine")
    }

    // 3 · .week
    private var week: some View {
        HStack(spacing: 5) {
            ForEach(Array(model.days.enumerated()), id: \.offset) { index, day in
                BBWeekDay(name: Text(verbatim: day.name), kind: day.kind, cardio: day.cardio, moved: day.moved,
                          targeted: hovered == index)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: day.spoken))
                    .accessibilityIdentifier("plan.day." + String(index))
                    // A session card dropped here moves (or swaps) onto this day; the store decides.
                    .dropDestination(for: String.self) { items, _ in
                        defer { hovered = nil }
                        guard let from = items.first.flatMap(Self.draggedDay) else { return false }
                        actions.move(from, index)
                        return true
                    } isTargeted: { inside in
                        if inside { hovered = index } else if hovered == index { hovered = nil }
                    }
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: model.days.map(\.spoken))
    }

    /// The drag payload of a session card: "plan.session.<strip day>".
    static func draggedDay(_ payload: String) -> Int? {
        payload.hasPrefix("plan.session.") ? Int(payload.dropFirst("plan.session.".count)) : nil
    }

    // 4 · .cweek
    @ViewBuilder private var cardio: some View {
        if model.cardioTarget > 0 || model.cardioDone > 0 {
            let target = model.cardioTarget
            BBCardioWeek(label: Text(verbatim: copy.text("CARDIO")),
                         done: Text(verbatim: TrainingNumber.count(model.cardioDone)),
                         rest: Text(verbatim: target > 0 ? " / " + TrainingNumber.count(target) + " MIN" : " MIN"),
                         progress: target > 0 ? Double(model.cardioDone) / Double(target) : 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: copy.text("CARDIO THIS WEEK")))
                .accessibilityValue(Text(verbatim: target > 0 ? copy.text("%@ / %@ min", TrainingNumber.count(model.cardioDone), TrainingNumber.count(target))
                                         : copy.text("%@ min of cardio", TrainingNumber.count(model.cardioDone))))
                .accessibilityIdentifier("plan.cardio")
        }
    }

    // 5 · .sess
    @ViewBuilder private func sessionCard(_ session: PlanModel.Session, index: Int) -> some View {
        let card = sessionFace(session, index: index)
        if let day = session.day, !session.targets.isEmpty {
            card.draggable("plan.session." + String(day)) {
                sessionFace(session, index: index).frame(width: 300).opacity(0.9)
            }
            .accessibilityActions {
                ForEach(session.targets, id: \.self) { target in
                    Button(copy.text("plan.move.to", model.days.indices.contains(target) ? model.days[target].spoken : "")) {
                        actions.move(day, target)
                    }
                }
            }
        } else {
            card
        }
    }

    private func meta(_ session: PlanModel.Session) -> Text {
        guard let tag = session.tag else { return Text(verbatim: session.meta) }
        return Text(verbatim: session.meta + " · ") + Text(verbatim: tag).foregroundColor(BBColor.yellow)
    }

    private func sessionFace(_ session: PlanModel.Session, index: Int) -> some View {
        BBSessionCard(meta: meta(session), title: session.title, lifts: session.lifts, cardio: session.cardio,
                      today: session.today) {
            Button { actions.swap(index) } label: {
                // TASK-026 item 5: the ⇄ glyph alone was not understood; its words go under it.
                VStack(spacing: 3) {
                    BBSessionKey()
                    if session.day != nil {
                        // TASK-028 A4: one line in every language ("CAMBIAR DÍA" took two and the page no longer fit).
                        Text(verbatim: copy.text("plan.move.label").uppercased(with: locale))
                            .font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(0.6)
                            .foregroundStyle(BBColor.steel).lineLimit(1).fixedSize()
                    }
                }
                .frame(minWidth: 62)
                .contentShape(Rectangle())
            }
                .buttonStyle(BBPressStyle())
                .accessibilityLabel(Text(verbatim: copy.text(session.targets.isEmpty ? "Workout preview" : "plan.move.key")))
                .accessibilityIdentifier("plan.swap." + String(index))
        } sticker: {
            if session.today { BBTagSticker(Text(verbatim: copy.text("plan.here"))).allowsHitTesting(false) }
        }
        .contentShape(Rectangle())
        // Not a key style: the card's tap answers with the small key's click itself (TASK-031).
        .onTapGesture { effects.cue(.smallKey); actions.open(index) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { actions.open(index) }
        .accessibilityIdentifier("plan.session." + String(index))
        .zIndex(session.today ? 1 : 0)
    }

    // TASK-028 A4: the compact rows (`b12_plan.png`), under a small caps caption; a group with no rows shows nothing.
    @ViewBuilder private func rows(_ rows: [PlanModel.Row], label: String, done: Bool) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: copy.text(label).uppercased(with: locale))
                    .font(BBFont.face(.barlow(800), 12, relativeTo: .caption)).tracking(12 * 0.14)
                    .foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.top, 3).padding(.leading, 2)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    Button {
                        actions.workout(row.routineID)
                    } label: {
                        PlanRow(row: row, done: done, doneTag: copy.text("plan.row.done").uppercased(with: locale))
                    }
                    .buttonStyle(BBPressStyle())
                    .accessibilityIdentifier((done ? "plan.done." : "plan.next.") + String(index))
                }
            }
        }
    }

    // 6 · .two
    private var twoButtons: some View {
        HStack(spacing: 9) {
            Button(action: actions.quick) {
                BBGhostLabel(mark: .clock, iconSize: 16, gap: 7, text: Text(verbatim: copy.text("plan.quick")),
                             accent: Text(verbatim: "20/40/60"))
            }
            .buttonStyle(BBButtonStyle(ghost: .init(height: 44, fontSize: 14)))
            .accessibilityIdentifier("plan.quick")
            ShareLink(item: model.shareText) {
                BBGhostLabel(mark: .share, iconSize: 16, gap: 7, text: Text(verbatim: copy.text("plan.share")))
            }
            .buttonStyle(BBButtonStyle(ghost: .init(height: 44, fontSize: 14)))
            // The share sheet opens on this tap (card #040 counts a plan shared this month).
            .simultaneousGesture(TapGesture().onEnded { actions.shared() })
            .accessibilityIdentifier("plan.share")
        }
    }

}

/// TASK-028 A4: one compact row (`b12_plan.png`): a small box (a lime tick for done, a dashed bolt for next week), the
/// day over the title, the lift count and a quiet chevron. Done rows say "· DONE" in lime after the day.
struct PlanRow: View {
    let row: PlanModel.Row
    let done: Bool
    let doneTag: String

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if done {
                    BBIcon(.check, size: 16, stroke: 3.4).foregroundStyle(BBColor.lime)
                        .frame(width: 28, height: 28)
                        .bbBox(8, fill: Color(bbRGB: 0x151A05), border: BBColor.lime.opacity(0.7), width: 1.5)
                } else {
                    BBMarkIcon(.bolt, size: 15).foregroundStyle(BBColor.grip)
                        .frame(width: 28, height: 28)
                        .bbBox(8, fill: .clear, border: BBColor.line, width: 1.5, dash: [3, 3])
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                (Text(verbatim: row.day) + Text(verbatim: done ? " · " + doneTag : "").foregroundColor(BBColor.lime))
                    .font(BBFont.face(.barlow(800), 12, relativeTo: .caption)).tracking(12 * 0.1)
                    .foregroundStyle(BBColor.dim).lineLimit(1)
                Text(verbatim: row.title)
                    .font(BBFont.face(.anton, 18, relativeTo: .headline)).tracking(18 * 0.02).textCase(.uppercase)
                    .foregroundStyle(BBColor.text).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            (Text(verbatim: row.lifts) + Text(verbatim: row.cardio.map { " " + $0 } ?? "").foregroundColor(BBColor.rose))
                .font(BBFont.face(.barlow(600), 13.5, relativeTo: .footnote)).foregroundStyle(BBColor.quiet)
                .lineLimit(1).fixedSize()
            BBMarkIcon(.right, size: 14, stroke: 2.6).foregroundStyle(BBColor.steel)
        }
        .padding(.leading, 9).padding(.trailing, 12).padding(.vertical, 6)
        .frame(minHeight: 46)
        .bbBox(14, fill: BBColor.card, border: BBColor.line, width: 1.5)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The one short sentence under the strip when a move is refused (designed: Barlow 700 15 yellow beside a small
/// ink-on-yellow "!" tab). Not an alert: it stays until the next move or the next visit.
struct PlanNote: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "!").font(BBFont.face(.anton, 13, relativeTo: .caption)).foregroundStyle(BBColor.ink)
                .frame(width: 18, height: 18).bbBox(4, fill: BBColor.yellow, border: BBColor.ink, width: 1.5)
                .rotationEffect(.degrees(-4))
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
            Text(verbatim: text).font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.yellow)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }
}
