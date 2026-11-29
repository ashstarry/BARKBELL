// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// Components for the PLAN tab (screen 06, `b5_plan_log.html` left phone), one per prototype CSS class.
// Values are the CSS values as written; 1 CSS px = 1 pt.

public extension BBColor {
    /// `#FF8A80` — cardio text and marks (the tally wall's running shoe, "+10 cardio").
    static let rose = Color(bbRGB: 0xFF8A80)
    /// `#8F90A0` — day names, segment labels, legend text.
    static let slate = Color(bbRGB: 0x8F90A0)
    /// `#B9BAC6` — session details.
    static let quiet = Color(bbRGB: 0xB9BAC6)
    /// `#55566A` — drag grip and rest-day numbers.
    static let grip = Color(bbRGB: 0x55566A)
}

// MARK: - .ico glyphs of batch 5

/// The batch-5 prototype glyphs (`#i-rest`, `#i-bolt`, `#i-grip`, `#i-clock`, `#i-share`, `#i-left`, `#i-right`,
/// `#i-shield`) and the hand-drawn tally-wall marks (`#m-check`, `#m-x`, `#m-run`), transcribed from the SVG.
/// `madeUp` (designed, no mockup): a small hand-drawn arrow curling back to the left, the "made up" sign the tally
/// wall puts beside the tick of a day that made up a missed session.
public enum BBMark: CaseIterable, Sendable {
    case rest, bolt, grip, clock, share, left, right, shield, tick, cross, run, pipCross, madeUp

    /// The SVG view box.
    var box: CGSize {
        switch self {
        case .grip: CGSize(width: 18, height: 22)
        case .tick, .cross, .run: CGSize(width: 26, height: 26)
        case .madeUp: CGSize(width: 14, height: 14)
        default: CGSize(width: 24, height: 24)
        }
    }
    /// Drawn with `fill: currentColor` rather than a stroke.
    var filled: Bool { self == .bolt || self == .grip }

    func path() -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func line(_ points: [(CGFloat, CGFloat)]) {
            p.move(to: pt(points[0].0, points[0].1))
            for q in points.dropFirst() { p.addLine(to: pt(q.0, q.1)) }
        }
        switch self {
        case .rest: line([(7, 7), (15, 7), (7, 17), (15, 17)])
        case .bolt:
            line([(13.5, 2.5), (6, 13.5), (11, 13.5), (10, 21.5), (18, 10), (13, 10)]); p.closeSubpath()
        case .grip:
            for (x, y) in [(5.0, 5.0), (13, 5), (5, 11), (13, 11), (5, 17), (13, 17)] {
                p.addEllipse(in: CGRect(x: x - 1.9, y: y - 1.9, width: 3.8, height: 3.8))
            }
        case .clock:
            p.addEllipse(in: CGRect(x: 4.5, y: 5.5, width: 15, height: 15))
            line([(12, 9), (12, 13.2), (14.8, 15)]); line([(9.5, 3), (14.5, 3)])
        case .share:
            line([(12, 15), (12, 4)]); line([(8, 7.5), (12, 3.5), (16, 7.5)])
            p.move(to: pt(5, 12.5)); p.addLine(to: pt(5, 18))
            p.addArc(center: pt(7, 18), radius: 2, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
            p.addLine(to: pt(17, 20))
            p.addArc(center: pt(17, 18), radius: 2, startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
            p.addLine(to: pt(19, 12.5))
        case .left: line([(15, 5), (8, 12), (15, 19)])
        case .right: line([(9, 5), (16, 12), (9, 19)])
        case .shield:
            p.move(to: pt(12, 3.5)); p.addLine(to: pt(5, 6)); p.addLine(to: pt(5, 11.5))
            p.addCurve(to: pt(12, 20.5), control1: pt(5, 15.8), control2: pt(7.9, 18.9))
            p.addCurve(to: pt(19, 11.5), control1: pt(16.1, 18.9), control2: pt(19, 15.8))
            p.addLine(to: pt(19, 6)); p.closeSubpath()
            line([(9, 12), (15, 12)]); line([(12, 9), (12, 15)])
        case .tick:
            p.move(to: pt(4.5, 13.8))
            p.addCurve(to: pt(9.8, 20.2), control1: pt(6.8, 15.2), control2: pt(8.4, 17.5))
            p.addCurve(to: pt(22, 4.6), control1: pt(12.6, 13.9), control2: pt(16.4, 8.3))
        case .cross:
            p.move(to: pt(5.5, 5)); p.addCurve(to: pt(21.3, 20.6), control1: pt(9.8, 9.9), control2: pt(15.3, 15.8))
            p.move(to: pt(21, 4.6)); p.addCurve(to: pt(5, 21.3), control1: pt(16, 9.8), control2: pt(10.3, 15.4))
        case .run:
            p.move(to: pt(3.5, 19.5))
            p.addCurve(to: pt(11.1, 18.3), control1: pt(6, 19.8), control2: pt(8.7, 19.7))
            p.addCurve(to: pt(16.5, 13.9), control1: pt(13.1, 17.1), control2: pt(14.5, 14.5))
            p.addCurve(to: pt(22.5, 16.5), control1: pt(18.8, 13.2), control2: pt(21, 14.5))
            p.addLine(to: pt(22.5, 19.5)); p.addLine(to: pt(3.5, 19.5)); p.closeSubpath()
            line([(10, 13.5), (12.5, 15.5)]); line([(13, 11.5), (15.5, 13.5)])
            p.move(to: pt(9, 6.5)); p.addCurve(to: pt(14, 6.5), control1: pt(10.5, 5), control2: pt(12.5, 5))
        case .pipCross: line([(6, 6), (18, 18)]); line([(18, 6), (6, 18)])
        case .madeUp:
            // A loop that starts low right, swings over the top and comes back down on the left, with its head.
            p.move(to: pt(11.5, 11))
            p.addCurve(to: pt(7.6, 2.6), control1: pt(13.4, 7.4), control2: pt(11.6, 3))
            p.addCurve(to: pt(2.6, 7.4), control1: pt(4.6, 2.3), control2: pt(2.8, 4.4))
            line([(0.6, 5.2), (2.6, 7.6), (5.1, 5.9)])
        }
        return p
    }
}

/// Draws a `BBMark` at `width` × `height` in the foreground colour; `stroke` is in view-box units, as in the SVG
/// (round caps and joins).
public struct BBMarkIcon: View {
    let mark: BBMark
    let width: CGFloat
    let height: CGFloat
    let stroke: CGFloat
    public init(_ mark: BBMark, size: CGFloat = 22, stroke: CGFloat = 2.4) {
        self.mark = mark; self.width = size * mark.box.width / max(mark.box.width, mark.box.height)
        self.height = size * mark.box.height / max(mark.box.width, mark.box.height); self.stroke = stroke
    }
    public init(_ mark: BBMark, width: CGFloat, height: CGFloat, stroke: CGFloat = 2.4) {
        self.mark = mark; self.width = width; self.height = height; self.stroke = stroke
    }
    public var body: some View {
        Canvas { context, canvas in
            context.scaleBy(x: canvas.width / mark.box.width, y: canvas.height / mark.box.height)
            if mark.filled { context.fill(mark.path(), with: .foreground) }
            else {
                context.stroke(mark.path(), with: .foreground,
                               style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: width, height: height).accessibilityHidden(true)
    }
}

// MARK: - .title

/// `.title h1`: the tab title (Anton 31, line-height 1, tracking .03em).
public struct BBPageTitle: View {
    let text: Text
    public init(_ text: Text) { self.text = text }
    public var body: some View {
        text.font(BBFont.face(.anton, 31, relativeTo: .title)).tracking(31 * 0.03)
            .lineLimit(1).fixedSize().bbLineBox(31, relativeTo: .title)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - .seg

/// `.seg div`: one half of the MY PLAN / LIBRARY switch (44 pt, radius 12, Anton 19, tracking .06em). Off: card fill,
/// 2 pt `#292934`, label `#8F90A0`. On: yellow, 3 pt ink, 0 4 hard black drop, −1.2°.
public struct BBSegmentFace: View {
    let text: Text
    let on: Bool
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    public init(_ text: Text, on: Bool) { self.text = text; self.on = on }
    public var body: some View {
        text.font(BBFont.face(.anton, 19, relativeTo: .body)).tracking(19 * 0.06)
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(on ? BBColor.ink : BBColor.slate)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity).frame(height: 44 * min(scale, 1.3))
            .bbBox(12, fill: on ? BBColor.yellow : BBColor.card, border: on ? BBColor.ink : BBColor.line,
                   width: on ? 3 : 2, shadow: on ? CGSize(width: 0, height: 4) : .zero, shadowColor: .black)
            .rotationEffect(.degrees(on ? -1.2 : 0))
            .contentShape(Rectangle())
    }
}

// MARK: - .week .day

/// `.day`: one of the seven big day squares (64 pt tall, radius 12, padding 7 0 9; the name on top, the glyph at the
/// bottom). `.cdot` marks a day with a cardio finisher (9 pt coral dot, 1.5 pt ink, 4 pt from the top-right corner).
public struct BBWeekDay: View {
    public enum Kind: Sendable {
        /// Dashed outline, Z glyph.
        case rest
        /// Trained: dark lime, lime tick.
        case done
        /// Today: lime square, 3 pt ink, 0 4 drop, −3° and 3 pt up; bolt (tick once trained, designed).
        case today(trained: Bool)
        /// A planned day still to come: card, faint bolt.
        case next
        /// Designed: a planned day that passed without a workout (card, muted cross — red stays on the LOG tab).
        case missed
        /// Designed: under the Rest Shield — the LOG tab's calm blue (`#0F1D27`, `#27506B`, blue shield).
        case shield
        /// Designed: a missed day whose session was done the next day — dark lime with a faint tick, dashed edge.
        case madeUp
        /// Designed: a past day whose session moved on to a later day of this week (card, faint arrow).
        case pending
    }
    let name: Text
    let kind: Kind
    let cardio: Bool
    let moved: Bool
    let targeted: Bool
    @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1
    /// `moved` (designed): the session sitting here was moved or shifted from another day — a small yellow arrow tab
    /// at the bottom-left corner. `targeted` (designed): a session card is being dragged over this day and may land
    /// here — a lime dashed ring.
    public init(name: Text, kind: Kind, cardio: Bool, moved: Bool = false, targeted: Bool = false) {
        self.name = name; self.kind = kind; self.cardio = cardio; self.moved = moved; self.targeted = targeted
    }

    public var body: some View {
        let border: CGFloat = isToday ? 3 : 2
        VStack(spacing: 0) {
            name.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.08)
                .foregroundStyle(nameColor).lineLimit(1).minimumScaleFactor(0.6).frame(height: 16 * scale)
            Spacer(minLength: 0)
            glyph
        }
        .padding(.top, 7 + border).padding(.bottom, 9 + border)
        .frame(maxWidth: .infinity).frame(height: 64 * max(1, min(scale, 1.25)))
        .background { face(border: border) }
        .overlay(alignment: .topTrailing) {
            if cardio {
                Circle().fill(BBColor.coral).overlay { Circle().strokeBorder(BBColor.ink, lineWidth: 1.5) }
                    .frame(width: 9, height: 9).padding(.top, border + 4).padding(.trailing, border + 4)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if moved {
                // A tiny yellow tab with an ink arrow, hanging off the corner like a sticker.
                BBMarkIcon(.right, size: 9, stroke: 4).foregroundStyle(BBColor.ink)
                    .frame(width: 14, height: 12)
                    .bbBox(3, fill: BBColor.yellow, border: BBColor.ink, width: 1.5)
                    .rotationEffect(.degrees(-6)).offset(x: -3, y: 3)
            }
        }
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 14).stroke(BBColor.lime, style: StrokeStyle(lineWidth: 2.5, dash: [5, 3]))
                    .padding(-3)
            }
        }
        .rotationEffect(.degrees(isToday ? -3 : 0)).offset(y: isToday ? -3 : 0)
        .zIndex(isToday ? 1 : 0)
    }

    private var isToday: Bool { if case .today = kind { true } else { false } }
    private var nameColor: Color {
        switch kind {
        case .done: BBColor.lime
        case .today: BBColor.ink
        case .shield: Color(bbRGB: 0x7CC7F0)
        case .madeUp: BBColor.lime.opacity(0.7)
        default: BBColor.slate
        }
    }
    @ViewBuilder private var glyph: some View {
        switch kind {
        case .rest: BBMarkIcon(.rest, size: 24).foregroundStyle(Color(bbRGB: 0x5D5E6C))
        case .done: BBIcon(.check, size: 24, stroke: 3.2).foregroundStyle(BBColor.lime)
        case .today(let trained):
            if trained { BBIcon(.check, size: 24, stroke: 3.2).foregroundStyle(BBColor.ink) }
            else { BBMarkIcon(.bolt, size: 24).foregroundStyle(BBColor.ink) }
        case .next: BBMarkIcon(.bolt, size: 24).foregroundStyle(BBColor.bright).opacity(0.45)
        case .missed: BBIcon(.xmark, size: 24, stroke: 2.4).foregroundStyle(Color(bbRGB: 0x6B6C7A))
        case .shield: BBMarkIcon(.shield, size: 24, stroke: 2.3).foregroundStyle(Color(bbRGB: 0x7CC7F0))
        case .madeUp: BBIcon(.check, size: 24, stroke: 3.2).foregroundStyle(BBColor.lime).opacity(0.55)
        case .pending: BBMarkIcon(.right, size: 22, stroke: 2.6).foregroundStyle(BBColor.bright).opacity(0.45)
        }
    }
    @ViewBuilder private func face(border: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        switch kind {
        case .rest:
            shape.inset(by: 1).stroke(BBColor.line, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
        case .done:
            Color.clear.bbBox(12, fill: Color(bbRGB: 0x151A05), border: BBColor.limeLine, width: 2)
        case .today:
            Color.clear.bbBox(12, fill: BBColor.lime, border: BBColor.ink, width: 3, shadow: CGSize(width: 0, height: 4),
                              shadowColor: .black)
        case .next, .missed, .pending:
            Color.clear.bbBox(12, fill: BBColor.card, border: BBColor.line, width: 2)
        case .shield:
            Color.clear.bbBox(12, fill: Color(bbRGB: 0x0F1D27), border: Color(bbRGB: 0x27506B), width: 2)
        case .madeUp:
            ZStack {
                shape.fill(Color(bbRGB: 0x151A05))
                shape.inset(by: 1).stroke(BBColor.limeLine, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            }
        }
    }
}

// MARK: - .cweek

/// `.cweek`: "CARDIO" (Barlow 800 13, .14em, rose), the 11 pt bar (`#1C1C24`, 1.5 pt `#30303B`, coral fill) and
/// "20 / 40 MIN" (Mono 800 13, `#CFD0D8`, the done minutes rose); 10 pt gaps, 2 pt side padding.
public struct BBCardioWeek: View {
    let label: Text
    let done: Text
    let rest: Text
    let progress: Double
    public init(label: Text, done: Text, rest: Text, progress: Double) {
        self.label = label; self.done = done; self.rest = rest
        self.progress = progress.isFinite ? min(1, max(0, progress)) : 0
    }
    public var body: some View {
        HStack(spacing: 10) {
            label.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.14)
                .foregroundStyle(BBColor.rose).lineLimit(1).fixedSize()
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6).fill(Color(bbRGB: 0x1C1C24))
                    RoundedRectangle(cornerRadius: 5).fill(BBColor.coral)
                        .frame(width: max(0, (box.size.width - 3) * progress)).padding(1.5)
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color(bbRGB: 0x30303B), lineWidth: 1.5)
                }
            }
            .frame(height: 11)
            (done.foregroundColor(BBColor.rose) + rest.foregroundColor(BBColor.steel))
                .font(BBFont.face(.mono(800), 13, relativeTo: .caption)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 2)
        .frame(minHeight: 17)
    }
}

// MARK: - .sess

/// `.darkcard.sess`: a session card — grip (18 × 22), the text column and a trailing key, 10 pt apart; padding
/// 11 11 12 9. `.today`: 2.5 pt lime border on `#151A05` with the lime meta line; otherwise `.darkcard`. Meta (Barlow
/// 800 13, .1em), title (Anton 22 / 1.08, capitals, .02em; two lines at most), details (Barlow 600 14.5, `#B9BAC6`,
/// the cardio tag rose). `sticker` is placed 54 pt from the right edge, 9 pt above the top (`.sess .sticker`).
public struct BBSessionCard<Key: View, Sticker: View>: View {
    let meta: Text
    let title: String
    let lifts: String
    let cardio: String?
    let today: Bool
    let key: Key
    let sticker: Sticker
    public init(meta: Text, title: String, lifts: String, cardio: String?, today: Bool,
                @ViewBuilder key: () -> Key, @ViewBuilder sticker: () -> Sticker) {
        self.meta = meta; self.title = title; self.lifts = lifts; self.cardio = cardio; self.today = today
        self.key = key(); self.sticker = sticker()
    }
    public var body: some View {
        let border: CGFloat = today ? 2.5 : 1.5
        // Chrome lays the border out at whole points (2.5 → 2, 1.5 → 1); the stroke keeps the CSS width.
        let layout = border.rounded(.down)
        HStack(spacing: 10) {
            BBMarkIcon(.grip, width: 18, height: 22).foregroundStyle(BBColor.grip)
            VStack(alignment: .leading, spacing: 0) {
                meta.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.3)
                    .foregroundStyle(today ? BBColor.lime : BBColor.dim).lineLimit(1).minimumScaleFactor(0.75)
                    .bbLineBox(16, relativeTo: .caption)
                BBParagraph([BBRun(title, .anton, 22, color: BBColor.text, tracking: 0.02, uppercase: true)],
                            lineHeight: 1.08, relativeTo: .title3, lines: 2)
                    .padding(.top, 1)
                    .accessibilityAddTraits(.isHeader)
                (Text(verbatim: lifts + (cardio == nil ? "" : " ")).foregroundColor(BBColor.quiet)
                 + Text(verbatim: cardio ?? "").foregroundColor(BBColor.rose))
                    .bbFont(.barlow(600), 14.5, relativeTo: .subheadline).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(minHeight: 18).padding(.top, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            key
        }
        .padding(.leading, 9 + layout).padding(.trailing, 11 + layout).padding(.top, 11 + layout).padding(.bottom, 12 + layout)
        .bbBox(16, fill: today ? Color(bbRGB: 0x151A05) : BBColor.card, border: today ? BBColor.lime : BBColor.line,
               width: border)
        .overlay(alignment: .topTrailing) { sticker.padding(.trailing, 54).offset(y: -9) }
    }
}

public extension BBSessionCard where Sticker == EmptyView {
    init(meta: Text, title: String, lifts: String, cardio: String?, today: Bool, @ViewBuilder key: () -> Key) {
        self.init(meta: meta, title: title, lifts: lifts, cardio: cardio, today: today, key: key, sticker: { EmptyView() })
    }
}

/// `.sess .icobtn`: the 44 pt swap key (radius 10, 2 pt `#292934`, fill `#0F0F13`, `#CFD0D8` 22 pt icon).
public struct BBSessionKey: View {
    public init() {}
    public var body: some View {
        BBIcon(.swap).foregroundStyle(BBColor.steel)
            .frame(width: 44, height: 44)
            .bbBox(10, fill: Color(bbRGB: 0x0F0F13), border: BBColor.line, width: 2)
    }
}

// MARK: - .sticker

/// `.sticker` as `v2.css` writes it — the one `BBSticker` (Controls.swift), kept under its PLAN name.
public struct BBTagSticker: View {
    let text: Text
    public init(_ text: Text) { self.text = text }
    public var body: some View { BBSticker(text) }
}

// MARK: - .btn.ghost content

/// The content of a batch-5 `.btn.ghost` (inside `BBButtonStyle(ghost:)`): a line icon then the label, `gap` apart;
/// `accent` is the lime `b` run ("20/40/60", Anton 400).
public struct BBGhostLabel: View {
    let mark: BBMark?
    let glyph: BBGlyph?
    let iconSize: CGFloat
    let stroke: CGFloat
    let gap: CGFloat
    let text: Text
    let accent: Text?
    public init(mark: BBMark, iconSize: CGFloat, stroke: CGFloat = 2.4, gap: CGFloat, text: Text, accent: Text? = nil) {
        self.mark = mark; self.glyph = nil; self.iconSize = iconSize; self.stroke = stroke; self.gap = gap; self.text = text
        self.accent = accent
    }
    public init(glyph: BBGlyph, iconSize: CGFloat, stroke: CGFloat = 2.4, gap: CGFloat, text: Text, accent: Text? = nil) {
        self.mark = nil; self.glyph = glyph; self.iconSize = iconSize; self.stroke = stroke; self.gap = gap; self.text = text
        self.accent = accent
    }
    public var body: some View {
        HStack(spacing: gap) {
            if let mark { BBMarkIcon(mark, size: iconSize, stroke: stroke) }
            if let glyph { BBIcon(glyph, size: iconSize, stroke: stroke) }
            text.lineLimit(1).minimumScaleFactor(0.7)
            // The `b` is its own flex item, `gap` after the label.
            if let accent { accent.foregroundStyle(BBColor.lime).lineLimit(1).minimumScaleFactor(0.7) }
        }
    }
}

// MARK: - .plansay

/// `.plansay`: the coach's round face (54 pt, 3 pt ink, lime behind, 3 4 hard drop) and a `.balloon.care` (paper,
/// radius 24, 3 pt ink, 4 5 ink drop, Barlow 700 18 / 1.12, .01em, padding 10 14 11) pointing left at it; 12 pt apart.
public struct BBPlanSay: View {
    let face: Image
    let line: String
    public init(face: Image, line: String) { self.face = face; self.line = line }
    public var body: some View {
        HStack(spacing: 12) {
            BBRoundFace(face, size: 54, border: 3, drop: CGSize(width: 3, height: 4))
            BBBalloonBox(fill: BBColor.paper, radius: 24, padding: EdgeInsets(top: 10, leading: 14, bottom: 11, trailing: 14),
                         tail: BBTailSpec(x: .left(-10), y: .bottom(16), rotate: 135)) {
                BBParagraph([BBRun(line, .barlow(700), 18, color: BBColor.ink, tracking: 0.01)], lineHeight: 1.12,
                            relativeTo: .body)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// A coach's face in a lime circle with an ink ring and a hard black drop (`.plansay img`, `.say .who`). The art is
/// the face crop (`coach_*_avatar`), filling the circle inside the ring.
public struct BBRoundFace: View {
    let image: Image
    let size: CGFloat
    let border: CGFloat
    let drop: CGSize
    public init(_ image: Image, size: CGFloat, border: CGFloat, drop: CGSize) {
        self.image = image; self.size = size; self.border = border; self.drop = drop
    }
    public var body: some View {
        image.resizable().scaledToFill().frame(width: size - 2 * border, height: size - 2 * border).clipShape(Circle())
            .frame(width: size, height: size)
            .background {
                ZStack { Circle().fill(Color.black).offset(x: drop.width, y: drop.height); Circle().fill(BBColor.lime) }
            }
            .overlay { Circle().strokeBorder(BBColor.ink, lineWidth: border) }
            .accessibilityHidden(true)
    }
}

// MARK: - Library rows (`.lib`)

/// `.lib`: a library row on paper — 42 pt picture (radius 8, 2 pt ink), the name (Barlow 700 17 / 1.1) with a small
/// line (Barlow 700 13.5, `#B3261E`) and a trailing note (Mono 800 13, `#3D382C`); 7 pt padding, a dashed rule.
public struct BBLibraryRow: View {
    let picture: AnyView
    let name: Text
    let detail: Text?
    let trailing: Text?
    public init(image: Image, name: Text, detail: Text? = nil, trailing: Text? = nil) {
        self.init(picture: AnyView(image.resizable().scaledToFill()), name: name, detail: detail, trailing: trailing)
    }
    /// `picture` fills the 38 pt square inside the frame (a view that loads its art lazily, for long lists).
    public init(picture: AnyView, name: Text, detail: Text? = nil, trailing: Text? = nil) {
        self.picture = picture; self.name = name; self.detail = detail; self.trailing = trailing
    }
    public var body: some View {
        HStack(spacing: 10) {
            picture.frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 6))
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(BBColor.ink, lineWidth: 2) }
            VStack(alignment: .leading, spacing: 0) {
                name.font(BBFont.face(.barlow(700), 17, relativeTo: .body)).foregroundStyle(BBColor.ink)
                if let detail {
                    detail.bbFont(.barlow(700), 13.5, relativeTo: .footnote).foregroundStyle(Color(bbRGB: 0xB3261E))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let trailing {
                trailing.font(BBFont.face(.mono(800), 13, relativeTo: .caption)).foregroundStyle(Color(bbRGB: 0x3D382C))
            }
        }
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.clear).frame(height: 1.5)
                .overlay { Line().stroke(BBColor.ink.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])) }
        }
    }
    private struct Line: Shape {
        func path(in rect: CGRect) -> Path { Path { $0.move(to: CGPoint(x: 0, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) } }
    }
}

/// `.drawer`: the library on paper (`.paper` with the top corners rounded 16, padding 9 12, rotated .5°) with its
/// header (`.hd b` Anton 18 .05em, `.hd small` Barlow 800 13 .1em `#5A5445`).
public struct BBLibraryDrawer<Content: View>: View {
    let title: Text
    let count: Text
    let content: Content
    let tilt: Double
    /// `tilt` is the CSS .5°; a long list passes 0 (a 0.5° turn of a page-long sheet shifts its top and bottom ends
    /// sideways by tens of points).
    public init(title: Text, count: Text, tilt: Double = 0.5, @ViewBuilder content: () -> Content) {
        self.title = title; self.count = count; self.tilt = tilt; self.content = content()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                title.font(BBFont.face(.anton, 18, relativeTo: .headline)).tracking(18 * 0.05)
                count.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.3).foregroundStyle(BBColor.paperCaption)
            }
            .foregroundStyle(BBColor.ink)
            content
        }
        .padding(.horizontal, 12 + 3).padding(.top, 9 + 3).padding(.bottom, 12 + 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color.black).offset(y: 6)
                BBDots(origin: 3).background(BBColor.paper).clipShape(RoundedRectangle(cornerRadius: 14))
                RoundedRectangle(cornerRadius: 14).strokeBorder(BBColor.ink, lineWidth: 3)
            }
        }
        .rotationEffect(.degrees(tilt))
    }
}

// MARK: - Library search, filter and groups (designed from `.lib` / `.drawer .hd`)

/// Designed: the library's search field on the drawer's paper — white, 2 pt ink, radius 10, a magnifier, Barlow 700
/// 17 ink (the `.lib b` face), a clear key when there is text. 44 pt tall.
public struct BBLibrarySearch: View {
    @Binding var text: String
    let prompt: Text
    let clearLabel: Text
    public init(text: Binding<String>, prompt: Text, clearLabel: Text) {
        _text = text; self.prompt = prompt; self.clearLabel = clearLabel
    }
    public var body: some View {
        HStack(spacing: 8) {
            BBSearchGlyph().frame(width: 18, height: 18).foregroundStyle(BBColor.ink.opacity(0.7))
            TextField(text: $text, prompt: prompt.foregroundColor(Color(bbRGB: 0x8A8371))) { prompt }
                .font(BBFont.face(.barlow(700), 17, relativeTo: .body))
                .foregroundStyle(BBColor.ink).tint(BBColor.ink)
                .autocorrectionDisabled().bbNoAutoCapitals().submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: {
                    BBIcon(.xmark, size: 14, stroke: 3).foregroundStyle(BBColor.ink)
                        .frame(width: 26, height: 26).background(Circle().fill(Color(bbRGB: 0xE4DCC4)))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(BBPressStyle())
                .accessibilityLabel(clearLabel)
            }
        }
        .padding(.leading, 12).padding(.trailing, text.isEmpty ? 12 : 0)
        .frame(minHeight: 44)
        .bbBox(10, fill: .white, border: BBColor.ink, width: 2, shadow: CGSize(width: 0, height: 3), shadowColor: .black)
    }
}

/// A round magnifier, stroked in the foreground colour.
struct BBSearchGlyph: View {
    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 24
            var p = Path()
            p.addEllipse(in: CGRect(x: 3.5 * s, y: 3.5 * s, width: 13 * s, height: 13 * s))
            p.move(to: CGPoint(x: 15 * s, y: 15 * s)); p.addLine(to: CGPoint(x: 20.5 * s, y: 20.5 * s))
            context.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 2.6 * s, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}

/// Designed: a one-word filter on paper (the `.sticker` language): on = lime face, ink border, 2 2 ink drop, a tick;
/// off = paper face, dashed ink edge. Barlow 800 13 capitals, .08em. 44 pt hit area.
public struct BBPaperToggle: View {
    let title: Text
    let on: Bool
    public init(_ title: Text, on: Bool) { self.title = title; self.on = on }
    public var body: some View {
        HStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 4).fill(on ? BBColor.ink : .clear)
                RoundedRectangle(cornerRadius: 4).strokeBorder(BBColor.ink, lineWidth: 2)
                if on { BBIcon(.check, size: 12, stroke: 3.4).foregroundStyle(BBColor.lime) }
            }
            .frame(width: 18, height: 18)
            title.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.08).textCase(.uppercase)
                .lineLimit(1).fixedSize()
        }
        .foregroundStyle(BBColor.ink)
        .padding(.horizontal, 9).frame(height: 32)
        .background {
            if on {
                Color.clear.bbBox(8, fill: BBColor.lime, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 2),
                                  shadowColor: .black)
            } else {
                RoundedRectangle(cornerRadius: 8).inset(by: 1).stroke(BBColor.ink.opacity(0.6), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
            }
        }
        .frame(minHeight: 44).contentShape(Rectangle())
    }
}

/// Designed: a muscle-group heading inside the library drawer — `.drawer .hd small` (Barlow 800 13, .1em, `#5A5445`)
/// with the count after it and a 2 pt ink rule under the pair.
public struct BBLibraryGroupHead: View {
    let title: Text
    let count: Text
    public init(title: Text, count: Text) { self.title = title; self.count = count }
    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            title.font(BBFont.face(.anton, 16, relativeTo: .headline)).tracking(16 * 0.05).textCase(.uppercase)
                .foregroundStyle(BBColor.ink)
            count.font(BBFont.face(.mono(800), 12, relativeTo: .caption)).foregroundStyle(BBColor.paperCaption)
            Spacer(minLength: 0)
        }
        .padding(.top, 14).padding(.bottom, 3)
        .overlay(alignment: .bottom) { Rectangle().fill(BBColor.ink).frame(height: 2) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private extension View {
    @ViewBuilder func bbNoAutoCapitals() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}
