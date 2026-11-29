// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// Components for the LOG tab (screen 07B, `b5_plan_log.html` right phone), one per prototype CSS class.
// Values are the CSS values as written; 1 CSS px = 1 pt.

// MARK: - .month

/// `.month`: the month bar — yellow, 3 pt ink, radius 12, 0 4 hard black drop, −0.6°, 44 pt, padding 0 10, 8 pt gaps.
/// The month (Anton 21, .04em) sits between the two 17 pt chevrons (stroke 3.2; the caller dims the one it cannot
/// use); the tally plate on the right counts the trained days.
public struct BBMonthBar<Previous: View, Next: View>: View {
    let month: Text
    let count: Int
    let countText: Text
    let previous: Previous
    let next: Next
    @ScaledMetric(relativeTo: .title3) private var scale: CGFloat = 1
    public init(month: Text, count: Int, countText: Text, @ViewBuilder previous: () -> Previous, @ViewBuilder next: () -> Next) {
        self.month = month; self.count = count; self.countText = countText; self.previous = previous(); self.next = next()
    }
    public var body: some View {
        HStack(spacing: 8) {
            previous
            month.font(BBFont.face(.anton, 21, relativeTo: .title3)).tracking(21 * 0.04).lineLimit(1).minimumScaleFactor(0.7)
                .layoutPriority(1)
            next
            Spacer(minLength: 0)
            BBTallyPlate(count: count, label: countText)
        }
        .foregroundStyle(BBColor.ink)
        .padding(.horizontal, 10 + 3)
        .frame(height: 44 * min(scale, 1.3))
        .bbBox(12, fill: BBColor.yellow, border: BBColor.ink, width: 3, shadow: CGSize(width: 0, height: 4), shadowColor: .black)
        .rotationEffect(.degrees(-0.6))
    }
}

/// `.month .tally`: the ink plate (radius 8, padding 4 10 4 9) with the hand-cut tally marks and the count (Mono 800
/// 17, lime), 7 pt apart.
public struct BBTallyPlate: View {
    let count: Int
    let label: Text
    public init(count: Int, label: Text) { self.count = count; self.label = label }
    public var body: some View {
        HStack(spacing: 7) {
            BBTallyMarks(count: count)
            label.font(BBFont.face(.mono(800), 17, relativeTo: .headline)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(BBColor.lime)
        .padding(.leading, 9).padding(.trailing, 10).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8).fill(BBColor.ink))
        .accessibilityElement(children: .ignore).accessibilityLabel(label)
    }
}

/// The tally svg (view box 62 × 17, stroke 2.2, round caps): groups of four strokes struck through by a fifth, 21
/// units apart, then the remainder. Draws at most 15 marks (three gates); the plate's number carries the count.
public struct BBTallyMarks: View {
    let count: Int
    public init(count: Int) { self.count = max(0, count) }
    static func width(for count: Int) -> CGFloat {
        let shown = min(count, 15), groups = shown / 5, rest = shown % 5
        if shown == 0 { return 0 }
        return rest > 0 ? CGFloat(groups) * 21 + 3 + CGFloat(rest - 1) * 4 + 5 : CGFloat(groups) * 21 - 2
    }
    public var body: some View {
        let shown = min(count, 15)
        Canvas { context, _ in
            var p = Path()
            func stroke(_ x: CGFloat, _ k: Int) {
                let (top, bottom): (CGFloat, CGFloat) = k % 2 == 0 ? (2.5, 14.5) : (2, 14.5)
                p.move(to: CGPoint(x: x, y: top)); p.addLine(to: CGPoint(x: x, y: bottom))
            }
            for g in 0..<(shown / 5) {
                let o = CGFloat(g) * 21
                for k in 0..<4 { stroke(o + 3 + CGFloat(k) * 4, k) }
                p.move(to: CGPoint(x: o + 1, y: 13)); p.addLine(to: CGPoint(x: o + 17, y: 3.5))
            }
            for k in 0..<(shown % 5) { stroke(CGFloat(shown / 5) * 21 + 3 + CGFloat(k) * 4, k) }
            context.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        }
        .frame(width: Self.width(for: count), height: 17)
        .accessibilityHidden(true)
    }
}

// MARK: - .dow

/// `.dow`: the weekday initials over the grid (Barlow 800 13, .14em, `#6D6E7C`, centred in seven columns, 4 pt gaps).
public struct BBWeekdayRow: View {
    let letters: [String]
    public init(_ letters: [String]) { self.letters = letters }
    public var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(letters.enumerated()), id: \.offset) { _, letter in
                Text(verbatim: letter).frame(maxWidth: .infinity)
            }
        }
        .font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.14)
        .foregroundStyle(Color(bbRGB: 0x6D6E7C)).lineLimit(1).frame(height: 16)
        .accessibilityHidden(true)
    }
}

// MARK: - .cal .d

/// `.d`: one day of the tally wall (50 pt tall, radius 9). The date (Mono 800 13) sits 5 / 2 pt inside the border;
/// the hand-drawn mark (26 pt) sits 6 pt right and down of the centre. `selected` (`.d.sel`) lifts it: 3 pt white
/// outline 1 pt outside, −3°, ×1.06, 3 4 hard black drop.
public struct BBCalendarDay: View {
    public enum Kind: Sendable {
        /// A past day with nothing planned: dashed `#2F303B`, dark date.
        case rest
        /// A day still to come: dashed, date `#8A8B99`.
        case future
        /// Trained: `#12160A`, 1.5 pt `#34430A`, lime tick (3.3).
        case trained
        /// Trained on the day that made up a missed session (designed): the trained cell and tick, plus a small lime
        /// arrow curling back in the top-right corner (the legend folds it under "trained").
        case madeUp
        /// Personal record: `#1C1803`, 2 pt yellow, "PR!" (Bangers 17, 1 pt ink stroke, 2 2 ink drop, −9°).
        case record
        /// Cardio only: 1.5 pt `#3A2424`, rose running shoe (2.6).
        case cardio
        /// Rest Shield: `#0F1D27`, 1.5 pt `#27506B`, blue shield (2.3).
        case shield
        /// Missed: `#230808`, 2 pt red, red cross (3.4), rose date.
        case missed
        /// Today: 2.5 pt lime, lime date and bolt; a tick once trained (designed).
        case today(trained: Bool)
    }
    let day: Int
    let kind: Kind
    let selected: Bool
    let record: Text
    @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1
    public init(day: Int, kind: Kind, selected: Bool, record: Text) {
        self.day = day; self.kind = kind; self.selected = selected; self.record = record
    }

    public var body: some View {
        let style = self.style
        ZStack(alignment: .topLeading) {
            mark.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(verbatim: String(day)).font(BBFont.face(.mono(800), 13, relativeTo: .caption))
                .foregroundStyle(style.date).lineLimit(1).fixedSize()
                // Chrome lays the border out at whole points (1.5 → 1, 2.5 → 2).
                .frame(height: 17).padding(.leading, style.border.rounded(.down) + 5).padding(.top, style.border.rounded(.down) + 2)
        }
        .frame(maxWidth: .infinity).frame(height: 50 * max(1, min(scale, 1.3)))
        .background {
            let shape = RoundedRectangle(cornerRadius: 9)
            ZStack {
                if selected { shape.fill(Color.black).offset(x: 3, y: 4) }
                shape.fill(style.fill)
                if style.dashed {
                    shape.inset(by: style.border / 2).stroke(style.edge, style: StrokeStyle(lineWidth: style.border, dash: [2.5, 2]))
                } else {
                    shape.strokeBorder(style.edge, lineWidth: style.border)
                }
            }
        }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 13).strokeBorder(Color.white, lineWidth: 3).padding(-4)
            }
        }
        .scaleEffect(selected ? 1.06 : 1).rotationEffect(.degrees(selected ? -3 : 0))
        .zIndex(selected ? 2 : 0)
    }

    private struct Style { var fill: Color; var edge: Color; var border: CGFloat; var dashed: Bool; var date: Color }
    private var style: Style {
        let dash = Color(bbRGB: 0x2F303B), date = Color(bbRGB: 0x8A8B99)
        switch kind {
        case .rest: return Style(fill: .clear, edge: dash, border: 1.5, dashed: true, date: BBColor.grip)
        case .future: return Style(fill: .clear, edge: dash, border: 1.5, dashed: true, date: date)
        case .trained, .madeUp: return Style(fill: Color(bbRGB: 0x12160A), edge: Color(bbRGB: 0x34430A), border: 1.5, dashed: false, date: date)
        case .record: return Style(fill: Color(bbRGB: 0x1C1803), edge: BBColor.yellow, border: 2, dashed: false, date: date)
        case .cardio: return Style(fill: .clear, edge: Color(bbRGB: 0x3A2424), border: 1.5, dashed: false, date: date)
        case .shield: return Style(fill: Color(bbRGB: 0x0F1D27), edge: Color(bbRGB: 0x27506B), border: 1.5, dashed: false, date: date)
        case .missed: return Style(fill: Color(bbRGB: 0x230808), edge: BBColor.red, border: 2, dashed: false, date: BBColor.rose)
        case .today: return Style(fill: .clear, edge: BBColor.lime, border: 2.5, dashed: false, date: BBColor.lime)
        }
    }
    @ViewBuilder private var mark: some View {
        switch kind {
        case .rest, .future: Color.clear
        case .trained: BBMarkIcon(.tick, size: 26, stroke: 3.3).foregroundStyle(BBColor.lime).offset(x: 6, y: 6)
        case .madeUp:
            ZStack {
                BBMarkIcon(.tick, size: 26, stroke: 3.3).offset(x: 6, y: 6)
                BBMarkIcon(.madeUp, size: 14, stroke: 2.2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 5).padding(.trailing, 5)
            }
            .foregroundStyle(BBColor.lime)
        case .record:
            BBStrokedLettering(record, face: .bangers, size: 17, fill: BBColor.yellow, stroke: 1, drop: CGSize(width: 2, height: 2))
                .rotationEffect(.degrees(-9)).offset(x: 4, y: 7)
        case .cardio: BBMarkIcon(.run, size: 26, stroke: 2.6).foregroundStyle(BBColor.rose).offset(x: 6, y: 6)
        case .shield: BBMarkIcon(.shield, size: 26, stroke: 2.3).foregroundStyle(Color(bbRGB: 0x7CC7F0)).offset(x: 6, y: 6)
        case .missed: BBMarkIcon(.cross, size: 26, stroke: 3.4).foregroundStyle(BBColor.red).offset(x: 6, y: 6)
        case .today(let trained):
            if trained { BBMarkIcon(.tick, size: 26, stroke: 3.3).foregroundStyle(BBColor.lime).offset(x: 6, y: 6) }
            else { BBMarkIcon(.bolt, size: 26).foregroundStyle(BBColor.lime).offset(x: 6, y: 6) }
        }
    }
}

// MARK: - .legend

/// `.legend`: the key under the grid — 8 pt swatches (radius 2) 4 pt before each label (Barlow 700 13, .04em,
/// capitals, `#8F90A0`), spread with `space-between` over six slots (the sixth is empty), 2 pt side padding.
public struct BBLogLegend: View {
    let items: [(Color, Text)]
    public init(_ items: [(Color, Text)]) { self.items = items }
    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(item.0).frame(width: 8, height: 8)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                    item.1.lineLimit(1).fixedSize()
                }
                Spacer(minLength: 4)
            }
        }
        .font(BBFont.face(.barlow(700), 13, relativeTo: .caption)).tracking(13 * 0.04).textCase(.uppercase)
        .foregroundStyle(BBColor.slate)
        .padding(.horizontal, 2).frame(minHeight: 16)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - .perfect

/// `.pip`: one week of the perfect-month row (30 × 34, radius 7, 2 pt ink, 0 3 black drop). `.clean` lime with an ink
/// tick (15 pt, 3.6), `.missed` red with a white cross, `.now` the current week (`#23232C`, `#3D5200` border, no drop,
/// the week number in lime Mono 800 14); `.later` (designed) a week still to come (dashed `#3A3B48`, mute number).
public struct BBWeekPip: View {
    public enum Kind: Sendable { case clean, missed, now, later }
    let kind: Kind
    let number: Int
    @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1
    public init(_ kind: Kind, number: Int) { self.kind = kind; self.number = number }
    public var body: some View {
        Group {
            switch kind {
            case .clean: BBIcon(.check, size: 15, stroke: 3.6).foregroundStyle(BBColor.ink)
            case .missed: BBMarkIcon(.pipCross, size: 15, stroke: 3.6).foregroundStyle(Color.white)
            case .now, .later:
                Text(verbatim: String(number)).font(BBFont.face(.mono(800), 14, relativeTo: .caption))
                    .foregroundStyle(kind == .now ? BBColor.lime : BBColor.mute)
            }
        }
        .frame(width: 30 * min(scale, 1.2), height: 34 * min(scale, 1.2))
        .background {
            let shape = RoundedRectangle(cornerRadius: 7)
            switch kind {
            case .clean, .missed:
                ZStack {
                    shape.fill(Color.black).offset(y: 3)
                    shape.fill(kind == .clean ? BBColor.lime : BBColor.red)
                    shape.strokeBorder(BBColor.ink, lineWidth: 2)
                }
            case .now: ZStack { shape.fill(BBColor.chip); shape.strokeBorder(BBColor.limeLine, lineWidth: 2) }
            case .later: shape.inset(by: 1).stroke(Color(bbRGB: 0x3A3B48), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            }
        }
    }
}

/// `.darkcard.perfect`: the pips (5 pt apart) and the caption — `small` (Barlow 800 13, .1em, dim) over `b` (Barlow
/// 700 15 / 1.15, the second sentence yellow); padding 8 12 9, columns auto · 1fr, 12 pt apart.
public struct BBPerfectMonth: View {
    let pips: [(BBWeekPip.Kind, Int)]
    let title: Text
    let lead: String
    let rest: String
    public init(pips: [(BBWeekPip.Kind, Int)], title: Text, lead: String, rest: String) {
        self.pips = pips; self.title = title; self.lead = lead; self.rest = rest
    }
    public var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                ForEach(Array(pips.enumerated()), id: \.offset) { _, pip in BBWeekPip(pip.0, number: pip.1) }
            }
            VStack(alignment: .leading, spacing: 0) {
                title.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.3).foregroundStyle(BBColor.dim)
                    .lineLimit(1).bbLineBox(16, relativeTo: .caption)
                BBParagraph([BBRun(rest.isEmpty ? lead : lead + " ", .barlow(700), 15, color: BBColor.text),
                             BBRun(rest, .barlow(700), 15, color: BBColor.yellow)], lineHeight: 1.15, relativeTo: .subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12 + 1).padding(.top, 8 + 1).padding(.bottom, 9 + 1)
        .bbBox(16, fill: BBColor.card, border: BBColor.line, width: 1.5)
    }
}

// MARK: - .paper.dots.detail

/// `.paper.dots.detail`: the chosen day on newsprint (3 pt ink, radius 14, 0 6 black drop, +0.7°, padding 9 12 10) —
/// the date tag (ink, paper Barlow 800 13 .12em, padding 2 8, radius 5), the length (Mono 800 13 `#3D382C`, 6 pt
/// after), the session (Anton 21 / 1.08, capitals, 4 pt down) and the facts (Barlow 700 14.5 / 1.22, `#3D382C`, labels
/// `#9A1C12`); the dropped card (50 × 70, radius 6, 2.5 pt ink, 3 3 drop, +5°) in a 50 pt column 10 pt to the right.
public struct BBDayDetail: View {
    let tag: Text
    let length: Text?
    let title: String?
    let facts: [(label: String, value: String)]
    let note: String?
    let card: Image?
    let sticker: Text?
    /// `sticker` (designed): a small `.sticker` after the length, e.g. "Imported" on a workout brought in from another app.
    public init(tag: Text, length: Text?, title: String?, facts: [(label: String, value: String)], note: String? = nil, card: Image?,
                sticker: Text? = nil) {
        self.tag = tag; self.length = length; self.title = title; self.facts = facts; self.note = note; self.card = card
        self.sticker = sticker
    }
    public var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    tag.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.12)
                        .foregroundStyle(BBColor.paper).lineLimit(1).fixedSize()
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(BBColor.ink))
                    if let length {
                        length.font(BBFont.face(.mono(800), 13, relativeTo: .caption)).foregroundStyle(Color(bbRGB: 0x3D382C))
                            .lineLimit(1)
                    }
                    if let sticker {
                        BBSticker(sticker, tint: .white, size: 11, angle: -3).padding(.leading, 2)
                    }
                }
                if let title {
                    BBParagraph([BBRun(title, .anton, 21, color: BBColor.ink, uppercase: true)], lineHeight: 1.08,
                                relativeTo: .title3, lines: 2)
                        .padding(.top, 4)
                }
                if !facts.isEmpty || note != nil {
                    BBParagraph(facts.enumerated().flatMap { i, fact -> [BBRun] in
                        [BBRun((i > 0 ? "\n" : "") + fact.label + " ", .barlow(800), 14.5, color: Color(bbRGB: 0x9A1C12)),
                         BBRun(fact.value, .barlow(700), 14.5, color: Color(bbRGB: 0x3D382C))]
                    } + (note.map { [BBRun((facts.isEmpty ? "" : "\n") + $0, .barlow(700), 14.5, color: Color(bbRGB: 0x3D382C))] } ?? []),
                                lineHeight: 1.22, relativeTo: .subheadline)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let card {
                card.resizable().scaledToFill().frame(width: 45, height: 65).clipShape(RoundedRectangle(cornerRadius: 3.5))
                    .frame(width: 50, height: 70)
                    .background(RoundedRectangle(cornerRadius: 6).fill(BBColor.ink))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(BBColor.ink, lineWidth: 2.5) }
                    .background { RoundedRectangle(cornerRadius: 6).fill(Color.black).offset(x: 3, y: 3) }
                    .rotationEffect(.degrees(5))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12 + 3).padding(.top, 9 + 3).padding(.bottom, 10 + 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color.black).offset(y: 6)
                BBDots(origin: 3).background(BBColor.paper).clipShape(RoundedRectangle(cornerRadius: 14))
                RoundedRectangle(cornerRadius: 14).strokeBorder(BBColor.ink, lineWidth: 3)
            }
        }
        .rotationEffect(.degrees(0.7))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - .say

/// `.say`: the coach's small round face (40 pt, 2.5 pt ink, lime, 2 3 black drop, 4 pt down) 46 pt left of a white
/// `.balloon` (radius 18, 3 pt ink, 4 5 ink drop, Barlow 700 15.5 / 1.12, .01em, padding 6 11 7) pointing left at it
/// (`::after` left −9, bottom 14, 135°). The row is at least 52 pt tall.
public struct BBSay: View {
    let face: Image
    let line: String
    public init(face: Image, line: String) { self.face = face; self.line = line }
    public var body: some View {
        BBBalloonBox(fill: .white, radius: 18, padding: EdgeInsets(top: 6, leading: 11, bottom: 7, trailing: 11),
                     tail: BBTailSpec(x: .left(-9), y: .bottom(14), rotate: 135)) {
            BBParagraph([BBRun(line, .barlow(700), 15.5, color: BBColor.ink, tracking: 0.01)], lineHeight: 1.12,
                        relativeTo: .subheadline)
        }
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
        .padding(.leading, 46)
        .overlay(alignment: .topLeading) {
            BBRoundFace(face, size: 40, border: 2.5, drop: CGSize(width: 2, height: 3)).padding(.top, 4)
        }
    }
}
