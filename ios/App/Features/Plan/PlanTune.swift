// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import OpenGymCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// b34 (`docs/02` §5.57, `b34_superset_dropset_v4.html` C1–C4, PL1c): a plan move's TUNE IT paper sheet — sets and reps,
// the optional finisher (a drop set on the last set) and the optional pair (superset with the next move). Values are
// the prototype's CSS (`tune()`, `stepBox()`, `choice()`, `SS_SUMMARY`, `SS_EXPLAIN`); 1 CSS px = 1 pt.

/// The words of the TUNE IT sheet and the linked pair in the workout list (the logic part, unit-tested).
struct PlanTuneWords {
    let copy: TrainingCopy
    let locale: Locale

    /// Stands in for a time inside a localized line, so the line can be cut around the tappable time.
    static let mark = "\u{2063}TIME\u{2063}"

    /// "1:30" (minutes and seconds; 0 → "0:00").
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(s / 60) + ":" + (s % 60 < 10 ? "0" : "") + String(s % 60)
    }

    /// What a tap on a dashed time steps to: the choice after `current` (wrapping round); a value off the list goes to
    /// the smallest choice above it, else the first.
    static func next(after current: Int, in choices: [Int]) -> Int {
        guard !choices.isEmpty else { return current }
        if let i = choices.firstIndex(of: current) { return choices[(i + 1) % choices.count] }
        return choices.filter { $0 > current }.min() ?? choices[0]
    }

    /// Why a pair is risky, from the COPY-008 pieces in their order (heavy, same, back): "Two heavy barbell lifts, same
    /// muscle, both on the lower back." The first piece starts with a capital.
    func riskReason(_ risk: SupersetRisk) -> String {
        var pieces: [String] = []
        if risk.heavyBarbell { pieces.append(copy.text("superset.risk.heavy")) }
        if risk.sameMuscle { pieces.append(copy.text("superset.risk.same")) }
        if risk.lowerBack { pieces.append(copy.text("superset.risk.back")) }
        guard let first = pieces.first else { return "" }
        pieces[0] = first.prefix(1).uppercased(with: locale) + first.dropFirst()
        return pieces.joined(separator: ", ") + "."
    }

    /// A catalogue name inside a sentence: the first one starts with a capital, a later one keeps the catalogue's
    /// lower case ("Lever leg extension, then lever lying leg curl").
    // DECISION: the app has no short exercise names, so the summary uses the catalogue name in sentence case (the
    // mockup's "Leg extension, then leg curl" reads the same way).
    func inline(_ raw: String, first: Bool) -> String {
        first ? raw.prefix(1).uppercased(with: locale) + raw.dropFirst() : raw
    }

    /// "100 → 80 → 65 lb": the main set and its drops in the user's unit.
    static func chain(mainKg: Double, dropKg: [Double], unit: MassUnit) -> String {
        ([mainKg] + dropKg).map { TrainingNumber.format(Mass.kilograms($0).value(in: unit)) }.joined(separator: " → ")
            + " " + unit.rawValue
    }

    /// "20%".
    static func percent(_ value: Int) -> String { String(value) + "%" }

    /// "After your last set: 2 drops, no rest, each about 20% lighter — 100 → 80 → 65 lb."
    func dropLine(drops: Int, percent: Int, chain: String) -> String {
        drops == 1 ? copy.text("plan.tune.dropLine.one", Self.percent(percent), chain)
            : copy.text("plan.tune.dropLine.other", String(drops), Self.percent(percent), chain)
    }

    /// The finisher's hint after a planned move's amount in the list: "3 × 8 · ↘ ×2" (nothing when off).
    static func finisherHint(_ drops: Int) -> String { drops > 0 ? " · ↘ ×" + String(drops) : "" }

    /// A localized line cut around its time: `key` formatted with `values` and the time placeholder last.
    func around(_ key: String, _ values: String...) -> (before: String, after: String) {
        let line: String
        switch values.count {
        case 0: line = copy.text(key, Self.mark)
        case 1: line = copy.text(key, values[0], Self.mark)
        default: line = copy.text(key, values[0], values[1], Self.mark)
        }
        guard let range = line.range(of: Self.mark) else { return (line, "") }
        return (String(line[..<range.lowerBound]), String(line[range.upperBound...]))
    }
}

// MARK: - Glyphs (the prototype's `ico()` paths, 24-unit box)

/// The b34 line icons the shared `BBGlyph` set does not have: the sheet's sliders, the drop arrow (↘, "lighter, no
/// rest") and the chain link.
enum PlanTuneGlyph {
    case sliders, drop, link

    /// Strokes. `M5 8 H19 M5 16 H19` + two dots; `M6 7 L17 18 M17 9.5 V18 H8.5`; the link's three strokes.
    func stroke() -> Path {
        var p = Path()
        func line(_ points: [(CGFloat, CGFloat)]) {
            p.move(to: CGPoint(x: points[0].0, y: points[0].1))
            for point in points.dropFirst() { p.addLine(to: CGPoint(x: point.0, y: point.1)) }
        }
        /// An SVG half-turn arc (radius 3.4) from `from` around `center`, `degrees` swept (negative: SVG sweep 0).
        func arc(center: CGPoint, from start: CGFloat, by degrees: CGFloat) {
            for k in 1...16 {
                let a = (start + degrees * CGFloat(k) / 16) * .pi / 180
                p.addLine(to: CGPoint(x: center.x + 3.4 * cos(a), y: center.y + 3.4 * sin(a)))
            }
        }
        switch self {
        case .sliders:
            line([(5, 8), (19, 8)]); line([(5, 16), (19, 16)])
            p.addEllipse(in: CGRect(x: 9 - 2.2, y: 8 - 2.2, width: 4.4, height: 4.4))
            p.addEllipse(in: CGRect(x: 15 - 2.2, y: 16 - 2.2, width: 4.4, height: 4.4))
        case .drop:
            line([(6, 7), (17, 18)]); line([(17, 9.5), (17, 18), (8.5, 18)])
        case .link:
            line([(10, 14), (14, 10)])
            // M8.5 11.5 L6.6 13.4 a3.4 3.4 0 0 0 4.8 4.8 L13.3 16.3
            line([(8.5, 11.5), (6.6, 13.4)]); arc(center: CGPoint(x: 9, y: 15.8), from: 225, by: -180)
            p.addLine(to: CGPoint(x: 13.3, y: 16.3))
            // M15.5 12.5 L17.4 10.6 a3.4 3.4 0 0 0 -4.8 -4.8 L10.7 7.7
            line([(15.5, 12.5), (17.4, 10.6)]); arc(center: CGPoint(x: 15, y: 8.2), from: 45, by: -180)
            p.addLine(to: CGPoint(x: 10.7, y: 7.7))
        }
        return p
    }

    /// Filled parts (the sliders' dots, `fill="currentColor"`).
    func fill() -> Path? {
        guard self == .sliders else { return nil }
        var p = Path()
        p.addEllipse(in: CGRect(x: 9 - 2.2, y: 8 - 2.2, width: 4.4, height: 4.4))
        p.addEllipse(in: CGRect(x: 15 - 2.2, y: 16 - 2.2, width: 4.4, height: 4.4))
        return p
    }
}

/// A `PlanTuneGlyph` drawn like `BBIcon` (round caps and joins, `stroke` in the 24-unit box, foreground colour).
struct PlanTuneIcon: View {
    let glyph: PlanTuneGlyph
    let size: CGFloat
    let stroke: CGFloat
    init(_ glyph: PlanTuneGlyph, size: CGFloat, stroke: CGFloat) {
        self.glyph = glyph; self.size = size; self.stroke = stroke
    }
    var body: some View {
        Canvas { context, canvas in
            context.scaleBy(x: canvas.width / 24, y: canvas.width / 24)
            if let fill = glyph.fill() { context.fill(fill, with: .foreground) }
            context.stroke(glyph.stroke(), with: .foreground,
                           style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

// MARK: - Sheet pieces

/// `.pcap`: a paper caption — Barlow 800 13, .1em, capitals, `#5A5445` (ink inside the explainer).
struct PlanTuneCaption: View {
    let text: String
    var color: Color = BBColor.paperCaption
    var body: some View {
        Text(verbatim: text).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.3).textCase(.uppercase)
            .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// `.liftlabel` with the sliders glyph: ink strip, Barlow 800 14 capitals .08em in paper, padding 2 8, −2°; 15 pt icon.
struct PlanTuneLabel: View {
    let text: String
    var body: some View {
        HStack(spacing: 5) {
            PlanTuneIcon(.sliders, size: 15, stroke: 2.6)
            Text(verbatim: text).font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(1.12)
                .textCase(.uppercase).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(BBColor.paper)
        .padding(.horizontal, 8).padding(.vertical, 2)
        .background(BBColor.ink)
        .rotationEffect(.degrees(-2))
    }
}

/// `.srow` as the switch rows draw it (`choice()`): `#FFF9EA` slip (lime when on), 2 pt ink, radius 6, `2 3 0` ink;
/// padding 6 12, at least 49 tall; the 20 pt icon, Barlow 700 20 / 1.1 with an optional Barlow 700 14 `#5A5445` line
/// under it, an optional (i), then the 30 pt key — lime "+" when off, ink with a lime tick when on.
struct PlanTuneSwitch: View {
    let glyph: PlanTuneGlyph
    let glyphStroke: CGFloat
    let title: String
    let sub: String?
    let on: Bool
    let id: String
    let toggle: () -> Void
    /// The (i) that reopens the explainer (shown only when set).
    var info: (() -> Void)? = nil
    var infoLabel = ""

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                PlanTuneIcon(glyph, size: 20, stroke: glyphStroke)
                VStack(alignment: .leading, spacing: 1) {
                    BBParagraph([BBRun(title, .barlow(700), 20, color: BBColor.ink)], lineHeight: 1.1, relativeTo: .title3)
                        .fixedSize(horizontal: false, vertical: true)
                    if let sub {
                        Text(verbatim: sub).font(BBFont.face(.barlow(700), 14, relativeTo: .subheadline))
                            .foregroundStyle(BBColor.paperCaption).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // The (i) is its own key laid over this place (a key inside a key would not take its own tap).
                if info != nil { Color.clear.frame(width: 22, height: 22) }
                key
            }
            .foregroundStyle(BBColor.ink)
            .padding(.horizontal, 12 + 2).padding(.vertical, 6 + 2)
            .frame(maxWidth: .infinity, minHeight: 49)
            .bbBox(6, fill: on ? BBColor.lime : BBColor.swapSlip, border: BBColor.ink, width: 2,
                   shadow: CGSize(width: 2, height: 3))
            .contentShape(Rectangle())
        }
        // TASK-031: switching an option on or off in place is a choice.
        .buttonStyle(BBPressStyle()).bbKeySound(.choice)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isSelected, .isToggle] : .isToggle)
        .accessibilityIdentifier(id)
        .overlay(alignment: .trailing) {
            if let info {
                Button(action: info) {
                    Text(verbatim: "i").font(BBFont.face(.barlow(800, italic: true), 13, relativeTo: .caption))
                        .foregroundStyle(BBColor.ink)
                        .frame(width: 22, height: 22)
                        .overlay { Circle().strokeBorder(BBColor.ink, lineWidth: 2) }
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                .accessibilityLabel(Text(verbatim: infoLabel))
                .accessibilityIdentifier(id + ".info")
                // Row padding 14 + the 30 pt key + 10 gap, less the 11 pt of hit area around the 22 pt circle.
                .padding(.trailing, 14 + 30 + 10 - 11)
            }
        }
    }

    private var key: some View {
        Group {
            if on {
                BBIcon(.check, size: 18, stroke: 3.4).foregroundStyle(BBColor.lime)
                    .frame(width: 30, height: 30).bbBox(8, fill: BBColor.ink)
            } else {
                BBIcon(.plus, size: 18, stroke: 3.4).foregroundStyle(BBColor.ink)
                    .frame(width: 30, height: 30).bbBox(8, fill: BBColor.lime, border: BBColor.ink, width: 2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A line of words with one tappable time in it (mono 800 14 with a 1.5 pt dashed underline), wrapping like CSS
/// inline text at a fixed line height: `SS_SUMMARY`, and the risky pair's "Keeping it? Then 0:30 …".
struct PlanTimeLine: View {
    let before: String
    let time: String
    let after: String
    var size: CGFloat = 15
    var lineHeight: CGFloat = 1.3
    var color: Color = BBColor.paperCaption
    var timeColor: Color = BBColor.ink
    var underline: Color = BBColor.ink
    /// The time in the words' own face (the keep line) instead of mono 800 14.
    var plainTime = false
    let a11y: String
    let id: String
    /// Inside a List row (a borderless key; the caller cues the click).
    var inList = false
    let tap: () -> Void

    private var timeLabel: some View {
        Text(verbatim: time)
            .font(plainTime ? BBFont.face(.barlow(700), size, relativeTo: .subheadline)
                  : BBFont.face(.mono(800), 14, relativeTo: .subheadline))
            .foregroundStyle(timeColor)
            .overlay(alignment: .bottom) {
                Line().stroke(underline, style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 1.5]))
                    .frame(height: 1.5).offset(y: plainTime ? -1 : 0.5)
            }
            .contentShape(Rectangle().inset(by: -10))
    }

    var body: some View {
        PlanWordFlow(lineHeight: size * lineHeight, space: Self.space(size)) {
            ForEach(Array(words(before).enumerated()), id: \.offset) { word($0.element) }
            Group {
                // In a List row a styled key would take the whole row's taps: there it is borderless and the list
                // cues its click (`PlanPairFooter`).
                if inList { Button(action: tap) { timeLabel }.buttonStyle(.borderless) }
                // A dashed time steps through its choices: a small key.
                else { Button(action: tap) { timeLabel }.buttonStyle(BBPressStyle()) }
            }
            .accessibilityLabel(Text(verbatim: a11y))
            .accessibilityIdentifier(id)
            .layoutValue(key: PlanWordFlow.Glued.self, value: !after.hasPrefix(" ") && !after.isEmpty)
            ForEach(Array(words(after).enumerated()), id: \.offset) { word($0.element) }
        }
    }

    private func words(_ text: String) -> [String] { text.split(separator: " ").map(String.init) }

    private func word(_ text: String) -> some View {
        Text(verbatim: text).font(BBFont.face(.barlow(700), size, relativeTo: .subheadline)).foregroundStyle(color)
            .fixedSize()
    }

    /// The width of a space in Barlow 700 at `size`.
    static func space(_ size: CGFloat) -> CGFloat {
        #if canImport(UIKit)
        if let font = UIFont(name: BBFont.resolvedName(.barlow(700)), size: size) {
            return (" " as NSString).size(withAttributes: [.font: font]).width
        }
        #endif
        return size * 0.2
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path(); p.move(to: CGPoint(x: 0, y: rect.midY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)); return p
        }
    }
}

/// Flows words like CSS inline text: `space` between them, lines `lineHeight` apart, every word's baseline on the
/// line's baseline (the first word's centred in the line box, as CSS centres the content area).
struct PlanWordFlow: Layout {
    let lineHeight: CGFloat
    let space: CGFloat

    /// The view sits against the next one with no space (the time before its "." or ",").
    struct Glued: LayoutValueKey { static let defaultValue = false }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal.width ?? .infinity, subviews)
        let width = rows.map { $0.width }.max() ?? 0
        // A CSS block: as wide as offered; alone (no width offered), as wide as its longest line.
        let offered = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        return CGSize(width: offered ?? width, height: CGFloat(rows.count) * lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(bounds.width, subviews)
        for (r, row) in rows.enumerated() {
            let top = bounds.minY + CGFloat(r) * lineHeight
            guard let first = row.items.first else { continue }
            let firstSize = subviews[first.index].sizeThatFits(.unspecified)
            let base = subviews[first.index].dimensions(in: .unspecified)[VerticalAlignment.firstTextBaseline]
            let baseline = top + (lineHeight - firstSize.height) / 2 + base
            for item in row.items {
                let d = subviews[item.index].dimensions(in: .unspecified)
                subviews[item.index].place(at: CGPoint(x: bounds.minX + item.x, y: baseline - d[VerticalAlignment.firstTextBaseline]),
                                           proposal: .unspecified)
            }
        }
    }

    private struct Row { var items: [(index: Int, x: CGFloat)] = []; var width: CGFloat = 0 }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows = [Row()]
        var glued = false
        for (i, view) in subviews.enumerated() {
            let w = view.sizeThatFits(.unspecified).width
            var row = rows[rows.count - 1]
            let gap = row.items.isEmpty || glued ? 0 : space
            if !row.items.isEmpty && !glued && row.width + gap + w > width + 0.5 {
                rows.append(Row()); row = Row()
                row.items.append((i, 0)); row.width = w
            } else {
                row.items.append((i, row.width + gap)); row.width += gap + w
            }
            rows[rows.count - 1] = row
            glued = view[Glued.self]
        }
        return rows
    }
}

/// `SS_EXPLAIN`: what a superset is and the catch — `#FFF9EA` slip, 2 pt ink, radius 8, `2 3 0` ink, padding 9 11 10;
/// ink captions and Barlow 700 14.5 / 1.28 ink text.
struct PlanSupersetExplainer: View {
    let copy: TrainingCopy
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PlanTuneCaption(text: copy.text("plan.tune.what"), color: BBColor.ink)
            body(copy.text("plan.tune.whatBody")).padding(.top, 2).padding(.bottom, 7)
            PlanTuneCaption(text: copy.text("plan.tune.catch"), color: BBColor.ink)
            body(copy.text("plan.tune.catchBody")).padding(.top, 2)
        }
        .padding(.top, 9 + 2).padding(.horizontal, 11 + 2).padding(.bottom, 10 + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bbBox(8, fill: BBColor.swapSlip, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 3))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plan.tune.explainer")
    }

    private func body(_ text: String) -> some View {
        // Barlow is set a little wider than in Chrome (`OnbScale.advanceFix`; −0.0022 em here): the lines break where the prototype's do.
        BBParagraph([BBRun(text, .barlow(700), 14.5, color: BBColor.ink, tracking: -0.0022)], lineHeight: 1.28,
                    relativeTo: .subheadline)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The `.psheet` paper body: grip 16 pt from the top edge (3 border + 13), content 32 pt down and 24 pt in (3 + 21),
/// at least `minHeight` tall (the prototype's sheet reaches up to just under the list), taller content scrolls.
/// Present it with `loggerPaperSheet(isPresented:onDismiss:content:)` (veil and paper face).
struct PlanTunePaper<Content: View>: View {
    @Binding var height: CGFloat
    var minHeight: CGFloat = 522
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.horizontal, 3 + 21).padding(.top, 3 + 13 + 4 + 12).padding(.bottom, 30)
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: height > 0 ? height : nil)
        .overlay(alignment: .top) {
            Capsule().fill(BBColor.swapGrip).frame(width: 36, height: 4).padding(.top, 3 + 13).accessibilityHidden(true)
        }
        .foregroundStyle(BBColor.ink)
    }
}

// MARK: - The sheet

/// TUNE IT: one plan move's sets × reps, finisher and pair, every change written at once for every week.
struct PlanTuneSheet: View {
    let slotID: UUID
    let routineID: UUID
    /// Called after every change (the workout page reloads its list).
    let changed: () -> Void
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    @State private var tuning: PlanMoveTuning?
    @State private var explain: Bool
    @State private var height: CGFloat = 0
    @State private var failed = false

    /// `explain` opens the superset explainer under the switch (the first link does it; fixtures too).
    init(slotID: UUID, routineID: UUID, explain: Bool = false, changed: @escaping () -> Void) {
        self.slotID = slotID; self.routineID = routineID; self.changed = changed
        _explain = State(initialValue: explain)
    }

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }
    private var words: PlanTuneWords { PlanTuneWords(copy: copy, locale: locale) }
    private var language: ExerciseLanguage { copy.spanish ? .spanish : .english }

    var body: some View {
        PlanTunePaper(height: $height) {
            if let tuning { content(tuning) }
            if failed {
                Text(verbatim: copy.text("plan.refusal.failed"))
                    .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.red)
                    .padding(.top, 8)
            }
        }
        .accessibilityIdentifier("plan.tune")
        .onAppear(perform: load)
    }

    @ViewBuilder private func content(_ t: PlanMoveTuning) -> some View {
        PlanTuneLabel(text: store.displayName(exerciseID: t.exerciseID, language: language))
        HStack(alignment: .center, spacing: 0) {
            BBSwapTitle(copy.text("plan.tune.title")).frame(maxWidth: .infinity, alignment: .leading)
            LibraryThumb(exercise: t.exerciseID)
                .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                .frame(width: 64, height: 64)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(BBColor.ink, lineWidth: 2.5) }
                .rotationEffect(.degrees(3))
                .accessibilityHidden(true)
        }
        .padding(.top, 8).padding(.bottom, 10)
        targets(t).padding(.bottom, 14)
        // DECISION: a drop set needs a load to drop from, so cardio, timed holds and moves without a weight (body
        // weight) show no finisher; the pair needs a strength move after this one (`nextExerciseID`).
        if !t.cardio && !t.timed && t.mainKg > 0 { finisher(t) }
        if let next = t.nextExerciseID { pair(t, next: next) }
    }

    private func targets(_ t: PlanMoveTuning) -> some View {
        HStack(spacing: 10) {
            if !t.cardio {
                PlanStepper(label: copy.text("plan.add.sets"), value: String(t.sets), id: "sets", less: t.sets > 1,
                            more: t.sets < 10, idPrefix: "plan.tune.", keyInset: 2) { step in
                    write { try store.setMoveTargets(slotID: slotID, routineID: routineID, sets: t.sets + step, amount: t.amount) }
                }
            }
            let unit = t.cardio ? 60 : t.timed ? 5 : 1
            let (low, high) = t.cardio ? (60, 5_400) : t.timed ? (5, 600) : (1, 50)
            PlanStepper(label: copy.text(t.cardio ? "plan.add.minutes" : t.timed ? "plan.add.seconds" : "plan.add.reps"),
                        value: String(t.cardio ? t.amount / 60 : t.amount), id: "amount",
                        less: t.amount > low, more: t.amount < high, idPrefix: "plan.tune.", keyInset: 2) { step in
                write {
                    try store.setMoveTargets(slotID: slotID, routineID: routineID, sets: t.sets,
                                             amount: min(high, max(low, t.amount + step * unit)))
                }
            }
        }
    }

    @ViewBuilder private func finisher(_ t: PlanMoveTuning) -> some View {
        let on = t.finisherDrops > 0
        PlanTuneCaption(text: copy.text("plan.tune.finisher")).padding(.bottom, 7)
        PlanTuneSwitch(glyph: .drop, glyphStroke: 3.2, title: copy.text("plan.tune.dropSet"), sub: nil, on: on,
                       id: "plan.tune.finisher") {
            // DECISION: switching the finisher on plans two drops (the prototype's default), at the move's percent.
            write { try store.setFinisher(slotID: slotID, routineID: routineID, drops: on ? 0 : 2, percent: t.finisherPercent) }
        }
        .padding(.bottom, 12)
        if on {
            HStack(spacing: 10) {
                PlanStepper(label: copy.text("plan.tune.drops"), value: String(t.finisherDrops), id: "drops",
                            less: t.finisherDrops > 1, more: t.finisherDrops < TrainingStore.dropLimit,
                            idPrefix: "plan.tune.", height: 42, size: 22, keyInset: 2) { step in
                    write {
                        try store.setFinisher(slotID: slotID, routineID: routineID,
                                              drops: min(TrainingStore.dropLimit, max(1, t.finisherDrops + step)),
                                              percent: t.finisherPercent)
                    }
                }
                PlanStepper(label: copy.text("plan.tune.lighter"), value: PlanTuneWords.percent(t.finisherPercent),
                            id: "percent", less: t.finisherPercent > 5, more: t.finisherPercent < 50,
                            idPrefix: "plan.tune.", height: 42, size: 22, keyInset: 2) { step in
                    write {
                        try store.setFinisher(slotID: slotID, routineID: routineID, drops: t.finisherDrops,
                                              percent: min(50, max(5, t.finisherPercent + step * 5)))
                    }
                }
            }
            .padding(.top, -2).padding(.bottom, 8)
            BBParagraph([BBRun(words.dropLine(drops: t.finisherDrops, percent: t.finisherPercent,
                                              chain: PlanTuneWords.chain(mainKg: t.mainKg,
                                                                         dropKg: Array(t.dropKg.prefix(t.finisherDrops)),
                                                                         unit: store.unit)),
                               .barlow(700), 15, color: BBColor.paperCaption)], lineHeight: 1.3, relativeTo: .subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("plan.tune.dropLine")
                .padding(.bottom, 12)
        }
    }

    @ViewBuilder private func pair(_ t: PlanMoveTuning, next: String) -> some View {
        PlanTuneCaption(text: copy.text("plan.tune.pair")).padding(.bottom, 7)
        PlanTuneSwitch(glyph: .link, glyphStroke: 2.8, title: copy.text("plan.tune.superset"),
                       sub: store.displayName(exerciseID: next, language: language), on: t.paired, id: "plan.tune.superset",
                       toggle: {
                           let linking = !t.paired
                           write {
                               let first = try store.setSuperset(slotID: slotID, routineID: routineID, linked: linking)
                               if first || !linking { withAnimation(.snappy) { explain = first } }
                           }
                       },
                       info: t.paired ? { withAnimation(.snappy) { explain.toggle() } } as (() -> Void)? : nil,
                       infoLabel: copy.text("plan.tune.info"))
            .padding(.bottom, 6)
        if t.paired {
            let raw = { (id: String) in store.catalogue[id]?.text(language).name ?? store.displayName(exerciseID: id, language: language) }
            let time = PlanTuneWords.clock(t.restSeconds)
            let cut = words.around("plan.tune.pairLine", words.inline(raw(t.exerciseID), first: true),
                                   words.inline(raw(next), first: false))
            PlanTimeLine(before: cut.before, time: time, after: cut.after, a11y: copy.text("plan.tune.restA11y", time),
                         id: "plan.tune.rest") {
                write {
                    try store.setSupersetRest(slotID: slotID, routineID: routineID,
                                              seconds: PlanTuneWords.next(after: t.restSeconds, in: TrainingStore.supersetRestChoices))
                }
            }
        }
        if explain {
            PlanSupersetExplainer(copy: copy).padding(.top, 9)
                .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    // MARK: Store

    private func load() {
        do { tuning = try store.planMoveTuning(slotID: slotID, routineID: routineID) } catch { failed = true }
    }

    private func write(_ edit: () throws -> Void) {
        do {
            try edit()
            withAnimation(.snappy(duration: 0.2)) { load() }
            changed()
        } catch { failed = true }
    }
}
