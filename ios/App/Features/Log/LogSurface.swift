// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import DesignSystem
import SwiftUI

/// Everything the LOG tab (screen 07B) shows, already formatted. `LogScreen` builds it from the journal;
/// `LogFixture` builds it from the mockup's content.
struct LogModel {
    struct Day: Identifiable {
        var id: Int { number }
        let number: Int
        let date: Date
        let kind: BBCalendarDay.Kind
        /// VoiceOver value: "Trained", "Record", …
        let spoken: String
        /// TASK-028 B2: a day before the first day: no square, only a faint number.
        var beforeStart = false
        /// TASK-028 B2: the next planned training day after today: a faint outlined bolt in its square.
        var nextTraining = false
    }
    struct Detail {
        /// "TUE NOV 24".
        let tag: String
        /// "52 MIN".
        let length: String?
        let title: String?
        let facts: [(label: String, value: String)]
        let note: String?
        let card: Image?
        /// "Imported" on a workout brought in from another app's history.
        var sticker: String? = nil
    }
    /// "NOVEMBER".
    let month: String
    /// TASK-028 B1: "2026", after the month, one step dimmer.
    var year: String = ""
    let trained: Int
    let canGoBack: Bool
    let canGoForward: Bool
    let weekdays: [String]
    /// Empty cells before the 1st (the week starts on Sunday).
    let leading: Int
    let days: [Day]
    let selected: Int?
    let pips: [(BBWeekPip.Kind, Int)]
    /// The perfect-month caption (`perfectLine(_:copy:locale:)`): first sentence plain, the second in yellow.
    let perfect: String
    let detail: Detail
    let coachID: String
    let line: String
    /// TASK-022: the selected day's finished workouts, each a way into its page (the day card opens the first).
    var workouts: [Workout] = []
    /// TASK-028 B2: no workout logged yet and this month holds today: the chalk note, where whole blank rows allow it.
    var dayOne = false

    /// One finished workout of the selected day.
    struct Workout: Identifiable {
        let id: UUID
        /// "Upper A: Bench & Rows".
        let title: String
        /// "52 MIN · 6:42 PM".
        let meta: String
    }

    /// The perfect-month caption, true to the rule (docs/06 §5.5 v1.3): no missed day and at least 8 trained days.
    static func perfectLine(_ month: MonthProgress, copy: TrainingCopy, locale: Locale) -> String {
        let days = month.trainedDays
        let key: String
        if month.hasMissedDay { return copy.text("log.perfect_month.broken") }
        if month.isOver { key = month.isPerfect ? "log.perfect_month.done" : "log.perfect_month.short" }
        else { key = days >= MonthProgress.minimumTrainedDays ? "log.perfect_month.on_track" : "log.perfect_month.progress" }
        return String(format: copy.text(key), locale: locale, days)
    }
}

/// What one workout dropped (`CardStore.workoutDrops(for:)`), told in the LOG day card's "Dropped:" line: the names
/// of the cards from opened packs, two at most and "+N more" for the rest, then any pack still waiting to be opened.
/// The picture is the first card pulled, or a face-down card while everything is still sealed.
struct LogDrops {
    struct Pack {
        let opened: Bool
        /// Card names in reveal order (empty while sealed).
        let names: [String]
        /// Artwork of the first card (nil while sealed).
        let art: String?
    }
    let packs: [Pack]

    func line(_ copy: TrainingCopy) -> String? {
        guard !packs.isEmpty else { return nil }
        var names: [String] = []
        for name in packs.flatMap(\.names) where !names.contains(name) { names.append(name) }
        var parts: [String] = []
        if !names.isEmpty {
            let shown = names.prefix(2).joined(separator: ", ")
            parts.append(names.count > 2 ? shown + " " + copy.text("+%@ more", String(names.count - 2)) : shown)
        } else if packs.contains(where: { $0.opened }) {
            // Opened on a device whose reveal receipt did not sync: the pack is known, its cards are not.
            parts.append(copy.text("Opened pack"))
        }
        let waiting = packs.filter { !$0.opened }.count
        if waiting == 1 { parts.append(copy.text("1 pack waiting to be opened")) }
        if waiting > 1 { parts.append(copy.text("%@ packs waiting to be opened", String(waiting))) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var picture: Image? {
        if let art = packs.lazy.compactMap(\.art).first { return Image(art) }
        return packs.isEmpty ? nil : Image("card_back")
    }
}

/// Every user action of the LOG tab.
struct LogActions {
    var previous: () -> Void = {}
    var next: () -> Void = {}
    var select: (Date) -> Void = { _ in }
    /// TASK-022: open a finished workout's page.
    var open: (UUID) -> Void = { _ in }
    /// TASK-022: open a finished workout's page straight at its delete confirmation (the row's long press).
    var delete: (UUID) -> Void = { _ in }
}

/// Screen 07B, laid out from `b5_plan_log.html` (right phone) and `v2.css`. Element numbers refer to
/// `ios/build/ui/07_log/INVENTORY.md`.
struct LogSurface: View {
    let model: LogModel
    let actions: LogActions
    @Environment(\.locale) private var locale
    @SoundFX private var effects
    /// Bumped by the month keys: the grid's rows slam in one after another.
    @State private var flips = 0
    private var copy: TrainingCopy { TrainingCopy(locale: locale) }

    /// TASK-026: prepared densities, loosest first. The page takes the first that fits the screen above the TRAIN key
    /// without scrolling (iPhone 15 Pro and Pro Max at the default text size); a phone where none fits scrolls.
    struct Density: Equatable {
        /// Calendar cell height (the design's 50 pt).
        let cell: CGFloat
        /// The page's vertical rhythm (the design's 9 pt).
        let gap: CGFloat
        /// The page title and the month bar share one row (the title is three letters wide).
        var inlineTitle = false
        static let regular = Density(cell: 50, gap: 9)
        static let compact = Density(cell: 46, gap: 7)
        static let tight = Density(cell: 46, gap: 6, inlineTitle: true)
        static let tightest = Density(cell: 42, gap: 5, inlineTitle: true)
    }

    /// The TRAIN key hangs about 30 pt over the bottom of the page: the fitted page stops above it.
    static let knobClearance: CGFloat = 30

    var body: some View {
        ViewThatFits(in: .vertical) {
            page(.regular)
            page(.compact)
            page(.tight)
            page(.tightest)
            scrolling
        }
        .padding(.bottom, Self.knobClearance)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(BBColor.text)
    }

    /// Smaller phones and large text: the tight page in a scroll view.
    private var scrolling: some View {
        ScrollView {
            page(.tightest).padding(.bottom, 44)
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(.bottom, -Self.knobClearance)
        // The TRAIN key hangs over the bottom of the page: what rests under it fades out instead of colliding with it,
        // and the 44 pt bottom padding lets the last line scroll clear of it.
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 32)
            }
        }
    }

    private func page(_ density: Density) -> some View {
        VStack(alignment: .leading, spacing: density.gap) {
            if density.inlineTitle {
                HStack(spacing: 12) {
                    BBPageTitle(Text(verbatim: copy.text("tab.log"))).fixedSize()
                    monthBar(compact: true)
                }
            } else {
                BBPageTitle(Text(verbatim: copy.text("tab.log")))
                monthBar(compact: false)
            }
            BBWeekdayRow(model.weekdays).padding(.bottom, -5)
            grid(density)
            legend.padding(.top, -3)
            perfect
            detail
            if model.workouts.count > 1 { workoutKeys }
            BBSay(face: TrainingArt.coach(model.coachID, "avatar"), line: model.line)
                .accessibilityIdentifier("log.coachLine")
        }
        .frame(maxWidth: 650)
        .padding(.horizontal, 16).padding(.top, 2)
        .frame(maxWidth: .infinity)
        // Without a scroll view around it the page is a container of its own, so an identifier set on a host
        // (a fixture's) never replaces the identifiers of the elements inside.
        .accessibilityElement(children: .contain)
    }

    // 2 · .month
    /// `compact`: the title shares the row; the count drops its tally marks so month and year keep their room.
    private func monthBar(compact: Bool) -> some View {
        // TASK-028 B1: the year after the month in the same face, one step dimmer (the prototype's 45 % ink).
        let title = model.year.isEmpty ? Text(verbatim: model.month)
            : Text(verbatim: model.month + " ") + Text(verbatim: model.year).foregroundStyle(BBColor.ink.opacity(0.45))
        return LogMonthBar(month: title, count: model.trained,
                           countText: Text(verbatim: TrainingNumber.count(model.trained)), compact: compact) {
            Button { flips -= 1; actions.previous() } label: { BBMarkIcon(.left, size: 17, stroke: 3.2) }
                .buttonStyle(BBPressStyle()).bbHitArea(width: 17, height: 17)
                .disabled(!model.canGoBack).opacity(model.canGoBack ? 1 : 0.35)
                .accessibilityLabel(Text(verbatim: copy.text("Previous month")))
                .accessibilityIdentifier("log.month.previous")
        } next: {
            Button { flips += 1; actions.next() } label: { BBMarkIcon(.right, size: 17, stroke: 3.2) }
                .buttonStyle(BBPressStyle()).bbHitArea(width: 17, height: 17)
                .disabled(!model.canGoForward).opacity(model.canGoForward ? 1 : 0.35)
                .accessibilityLabel(Text(verbatim: copy.text("Next month")))
                .accessibilityIdentifier("log.month.next")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: model.year.isEmpty ? model.month : model.month + " " + model.year))
        .comicSlam(model.month + model.year, scale: 1.06, angle: -1.5)
        .zIndex(1)
    }

    // 3 · .cal
    private func grid(_ density: Density) -> some View {
        let cells = Array(repeating: nil, count: model.leading) + model.days.map { Optional($0) }
        let rows = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0 + 7, cells.count)]) }
        return VStack(spacing: 4) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { column in
                        if column < row.count, let day = row[column] {
                            Group {
                                if day.beforeStart { blankDay(day, height: density.cell) } else { dayCell(day, height: density.cell) }
                            }
                            .anchorPreference(key: LogCellBounds.self, value: .bounds) { [day.number: $0] }
                        } else { Color.clear.frame(maxWidth: .infinity).frame(height: 1).accessibilityHidden(true) }
                    }
                }
                // A new month: the rows slam in one after another, 45 ms apart.
                .comicSlam(flips, delay: Double(index) * 0.045, scale: 1.08, angle: flips >= 0 ? 1.5 : -1.5)
                .zIndex(row.contains { $0?.number == model.selected } ? 1 : 0)
            }
        }
        .overlayPreferenceValue(LogCellBounds.self) { cells in
            if model.dayOne { GeometryReader { proxy in dayOneNote(cells, in: proxy) } }
        }
    }

    private func dayCell(_ day: LogModel.Day, height: CGFloat) -> some View {
        let chosen = day.number == model.selected
        return Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.55)) { actions.select(day.date) }
        } label: {
            LogDayCell(day: day.number, kind: day.kind, selected: chosen, record: Text(verbatim: copy.text("log.day.pr")),
                       height: height, nextTraining: day.nextTraining)
                .contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.choice)
        .zIndex(chosen ? 2 : 0)
        .accessibilityLabel(Text(day.date, format: .dateTime.locale(locale).month().day()))
        .accessibilityValue(Text(verbatim: day.spoken))
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("log.day." + String(day.number))
    }

    /// TASK-028 B2: a day before the first day: no square and nothing to open, only a faint number where the date sits.
    // DECISION: not a button (nothing can have happened there); VoiceOver still reads its date.
    private func blankDay(_ day: LogModel.Day, height: CGFloat) -> some View {
        LogDayCell.Blank(day: day.number, height: height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(day.date, format: .dateTime.locale(locale).month().day()))
            .accessibilityIdentifier("log.day." + String(day.number))
    }

    // 3b · TASK-028 B2: "DAY ONE / starts here" in chalk across the whole blank rows above today's row, with one arrow
    // to today's square. Laid out from the real cell frames; with no whole blank row there is no note.
    @ViewBuilder
    private func dayOneNote(_ cells: [Int: Anchor<CGRect>], in proxy: GeometryProxy) -> some View {
        let today = model.days.first { if case .today = $0.kind { true } else { false } }
        let rows = LogFirstMonth.blankRows(leading: model.leading, beforeStart: model.days.map(\.beforeStart),
                                           today: today?.number)
        // The last day of the last blank row, and the first day of the month (always in the first row).
        let lastBlank = rows * 7 - model.leading
        if rows > 0, let today, let target = cells[today.number].map({ proxy[$0] }),
           let first = cells[1].map({ proxy[$0] }), let bottom = cells[lastBlank].map({ proxy[$0].maxY }) {
            let area = CGRect(x: 0, y: first.minY, width: proxy.size.width, height: bottom - first.minY)
            // The arrow comes in from the left only over number-only days.
            let rowStart = max(1, (model.leading + today.number - 1) / 7 * 7 - model.leading + 1)
            let clearLeft = model.days.filter { $0.number >= rowStart && $0.number < today.number }.allSatisfy(\.beforeStart)
            LogDayOneNote(title: copy.text("log.dayOne.title"), subtitle: copy.text("log.dayOne.sub"),
                          area: area, target: target, fromLeft: clearLeft, rows: rows)
                .accessibilityIdentifier("log.dayOne")
        }
    }

    // 4 · .legend
    private var legend: some View {
        BBLogLegend([
            (BBColor.lime, Text(verbatim: copy.text("Trained"))),
            (BBColor.yellow, Text(verbatim: copy.text("Record"))),
            (BBColor.rose, Text(verbatim: copy.text("Cardio"))),
            (Color(bbRGB: 0x7CC7F0), Text(verbatim: copy.text("log.legend.shield"))),
            (BBColor.red, Text(verbatim: copy.text("log.legend.missed"))),
        ])
    }

    // 5 · .perfect
    private var perfect: some View {
        let parts = BBLettering.split(model.perfect)
        return BBPerfectMonth(pips: model.pips, title: Text(verbatim: copy.text("log.perfect_month.title")),
                              lead: parts.lead, rest: parts.rest)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("log.perfectMonth")
    }

    // 6 · .detail
    private var detail: some View {
        BBDayDetail(tag: Text(verbatim: model.detail.tag), length: model.detail.length.map { Text(verbatim: $0) },
                    title: model.detail.title, facts: model.detail.facts, note: model.detail.note, card: model.detail.card,
                    sticker: model.detail.sticker.map { Text(verbatim: $0) })
            .contentShape(Rectangle())
            // Not a key style: the card's tap answers with the small key's click itself (TASK-031).
            .onTapGesture { if let first = model.workouts.first { effects.cue(.smallKey); open(first.id) } }
            .accessibilityAddTraits(model.workouts.isEmpty ? [] : .isButton)
            .accessibilityAction { if let first = model.workouts.first { open(first.id) } }
            .accessibilityIdentifier("log.detail")
            // TASK-026: one workout's "Details" key is a sticker on the card's corner (it was a row of its own).
            .overlay(alignment: .bottomTrailing) {
                if model.workouts.count == 1, let only = model.workouts.first { detailsSticker(only) }
            }
            .padding(.bottom, model.workouts.count == 1 ? 10 : 0)
            .comicSlam(model.selected, scale: 1.05, angle: 1.2)
    }

    private func open(_ id: UUID) { actions.open(id) }

    // DECISION: the sticker sits on the card's bottom-right edge, under the dropped card's picture, tilted −4°.
    private func detailsSticker(_ workout: LogModel.Workout) -> some View {
        Button { open(workout.id) } label: {
            HStack(spacing: 4) {
                Text(verbatim: copy.text("log.workout.details")).font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline))
                    .tracking(14 * 0.08).textCase(.uppercase).lineLimit(1).fixedSize()
                BBMarkIcon(.right, size: 13, stroke: 3.2)
            }
            .foregroundStyle(BBColor.ink)
            .padding(.horizontal, 10).frame(height: 28)
            .bbBox(0, fill: BBColor.lime, border: BBColor.ink, width: 2.5, shadow: CGSize(width: 3, height: 3))
            .rotationEffect(.degrees(-4))
            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle())
        .contextMenu {
            Button(role: .destructive) { actions.delete(workout.id) } label: { Text(verbatim: copy.text("log.workout.delete")) }
        }
        .accessibilityLabel(Text(verbatim: copy.text("log.workout.details") + ", " + workout.title + ", " + workout.meta))
        .accessibilityIdentifier("log.workout.open.0")
        .offset(x: 6, y: 20)
    }

    // 6b · TASK-022: one key per finished workout of the day ("Details"); a long press offers the delete.
    private var workoutKeys: some View {
        VStack(spacing: 6) {
            ForEach(Array(model.workouts.enumerated()), id: \.element.id) { index, workout in
                Button { open(workout.id) } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            if model.workouts.count > 1 {
                                Text(verbatim: workout.title).font(BBFont.face(.barlow(800), 15, relativeTo: .subheadline))
                                    .foregroundStyle(BBColor.text).lineLimit(1)
                            }
                            Text(verbatim: workout.meta).font(BBFont.face(.mono(700), 12, relativeTo: .caption))
                                .foregroundStyle(BBColor.dim).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text(verbatim: copy.text("log.workout.details")).font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline))
                            .tracking(0.84).textCase(.uppercase).foregroundStyle(BBColor.lime)
                        BBMarkIcon(.right, size: 14, stroke: 3).foregroundStyle(BBColor.lime)
                    }
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .bbBox(12, fill: BBColor.card, border: BBColor.line, width: 1.5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(BBPressStyle())
                .contextMenu {
                    Button(role: .destructive) { actions.delete(workout.id) } label: {
                        Text(verbatim: copy.text("log.workout.delete"))
                    }
                }
                .accessibilityLabel(Text(verbatim: copy.text("log.workout.details") + ", " + workout.title + ", " + workout.meta))
                .accessibilityIdentifier("log.workout.open." + String(index))
            }
        }
    }
}
