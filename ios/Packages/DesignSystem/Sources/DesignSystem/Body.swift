// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// Components for the BODY tab (screen 07A, `b5_body_settings.html` left phone), one per prototype CSS class.
// Values are the CSS values as written; 1 CSS px = 1 pt.

/// Hex colours the BODY page's CSS names directly (kept out of `BBColor` so parallel pages never collide).
public enum BBBodyInk {
    /// `#B3140C` — the lettering on the figure's blank wooden sign.
    public static let signRed = Color(bbRGB: 0xB3140C)
    /// `#1C1C24` — the track of a progress bar and a locked tile.
    public static let well = Color(bbRGB: 0x1C1C24)
    /// `#30303B` — the 1.5 pt ring around a progress bar or a switch.
    public static let wellRing = Color(bbRGB: 0x30303B)
}

// MARK: - Shared drawing helpers

/// `radial-gradient(rgba(9,9,11,.13) 1.6px, transparent 1.9px)` on a `spacing` grid: one dot in the middle of each
/// tile, tiles starting at `origin` (the padding-box origin, i.e. the border width).
struct BBBodyDots: View {
    let spacing: CGFloat
    let origin: CGFloat
    var body: some View {
        Canvas { context, size in
            var p = Path()
            var y = origin + spacing / 2 - spacing
            while y < size.height + 2 {
                var x = origin + spacing / 2 - spacing
                while x < size.width + 2 { p.addEllipse(in: CGRect(x: x - 1.75, y: y - 1.75, width: 3.5, height: 3.5)); x += spacing }
                y += spacing
            }
            context.fill(p, with: .color(BBColor.ink.opacity(0.13)))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A `repeating-conic-gradient`: wedges `[from + start + period·k, from + end + period·k]` (CSS degrees, 0 = up,
/// clockwise) painted in `color` around `center` (in the view's own coordinates).
struct BBBodyRays: View {
    let center: (CGSize) -> CGPoint
    let from: Double
    let start: Double
    let end: Double
    let period: Double
    let color: Color
    var body: some View {
        Canvas { context, size in
            let c = center(size)
            let r = hypot(max(c.x, size.width - c.x), max(c.y, size.height - c.y)) + 20
            var p = Path()
            var k = 0.0
            while start + period * k < 360 {
                let a0 = from + start + period * k, a1 = from + min(end + period * k, 360)
                // CSS conic angles run clockwise from 12 o'clock; screen angles from 3 o'clock with y down.
                let s0 = (a0 - 90) * .pi / 180, s1 = (a1 - 90) * .pi / 180
                p.move(to: c)
                p.addLine(to: CGPoint(x: c.x + r * cos(s0), y: c.y + r * sin(s0)))
                p.addLine(to: CGPoint(x: c.x + r * cos(s1), y: c.y + r * sin(s1)))
                p.closeSubpath()
                k += 1
            }
            context.fill(p, with: .color(color))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: - .stage .panel

/// `.stage .panel`: the cream comic panel the figure bursts out of — paper with a 10 pt dot grid and faint red
/// rays (`repeating-conic-gradient(from 4deg at 44% 46%, transparent 0 9deg, rgba(255,36,36,.10) 9deg 13deg)` on
/// a box 30 % larger on every side), 3 pt ink border, radius 16, a 2 pt lime ring and a 0 6 black drop, −0.6°.
public struct BBBodyPanel: View {
    public init() {}
    public var body: some View {
        let outer = RoundedRectangle(cornerRadius: 16, style: .circular)
        ZStack {
            BBColor.paper
            BBBodyDots(spacing: 10, origin: 3)
            BBBodyRays(center: { size in
                // The ray box is the padding box grown by 30 % per side; its 44 % / 46 % point in panel coordinates.
                let w = size.width - 6, h = size.height - 6
                return CGPoint(x: 3 - 0.3 * w + 0.44 * 1.6 * w, y: 3 - 0.3 * h + 0.46 * 1.6 * h)
            }, from: 4, start: 9, end: 13, period: 13, color: Color(.sRGB, red: 1, green: 36 / 255, blue: 36 / 255, opacity: 0.10))
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .circular).inset(by: 3))
        }
        .clipShape(outer)
        .overlay { outer.strokeBorder(BBColor.ink, lineWidth: 3) }
        .background {
            ZStack {
                outer.fill(Color.black).offset(y: 6)
                RoundedRectangle(cornerRadius: 18, style: .circular).fill(BBColor.lime).padding(-2)
            }
        }
        .rotationEffect(.degrees(-0.6))
        .accessibilityHidden(true)
    }
}

// MARK: - .figwrap .sign

/// `.figwrap .sign`: the word lettered on the figure's blank wooden sign — Anton 15 / 1, tracking .06em,
/// `#B3140C`, centred on its anchor, −3°.
public struct BBBodySign: View {
    let text: Text
    let width: CGFloat
    /// `width` is the blank board's width: longer words shrink to fit it.
    public init(_ text: Text, width: CGFloat = 80) { self.text = text; self.width = width }
    public var body: some View {
        text.font(BBFont.face(.anton, 15, relativeTo: .footnote)).tracking(15 * 0.06)
            .textCase(.uppercase).foregroundStyle(BBBodyInk.signRed)
            .lineLimit(1).minimumScaleFactor(0.4).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: width).frame(height: 15)
            .rotationEffect(.degrees(-3))
    }
}

// MARK: - .cold

/// `.cold`: the yellow sticker on the panel — 3 pt ink border, 4 4 ink drop, 3°, padding 6 11 7; the title in Anton
/// 21 / 1 capitals (tracking .04em) over a line of Barlow 700 15 / 1.1 (tracking .02em, 3 pt below).
public struct BBBodySticker: View {
    let title: Text
    let detail: Text
    let angle: Double
    public init(title: Text, detail: Text, angle: Double = 3) { self.title = title; self.detail = detail; self.angle = angle }
    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            title.font(BBFont.face(.anton, 21, relativeTo: .title3)).tracking(21 * 0.04).textCase(.uppercase)
                .lineLimit(1).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true).bbLineBox(21, relativeTo: .title3)
            detail.font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).tracking(15 * 0.02)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 16.5)
        }
        .foregroundStyle(BBColor.ink)
        .padding(.top, 6 + 3).padding(.bottom, 7 + 3).padding(.horizontal, 11 + 3)
        .background { ZStack { Rectangle().fill(BBColor.ink).offset(x: 4, y: 4); Rectangle().fill(BBColor.yellow) } }
        .overlay { Rectangle().strokeBorder(BBColor.ink, lineWidth: 3) }
        .rotationEffect(.degrees(angle))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - .goal

/// `.goal`: the small praise inset taped to the panel's corner — a 96 × 118 yellow picture box (3 pt ink, radius 10,
/// white `repeating-conic-gradient(from 0deg at 50% 60%, transparent 0 14deg, rgba(255,255,255,.45) 14deg 22deg)`,
/// 4 4 ink drop) holding the praise figure at full width 3 pt down, and the ink label (Barlow 800 13 / 1, lime,
/// tracking .1em, padding 4 7, radius 5) overlapping its bottom by 9 pt; the whole inset at 4°.
public struct BBBodyGoal: View {
    let image: Image
    let label: Text
    public init(image: Image, label: Text) { self.image = image; self.label = label }
    public var body: some View {
        let box = RoundedRectangle(cornerRadius: 10, style: .circular)
        VStack(spacing: -9) {
            ZStack(alignment: .top) {
                BBColor.yellow
                BBBodyRays(center: { CGPoint(x: $0.width / 2, y: 3 + ($0.height - 6) * 0.6) }, from: 0, start: 14, end: 22,
                            period: 22, color: Color.white.opacity(0.45))
                image.resizable().scaledToFit().frame(width: 90).padding(.top, 6)
            }
            .frame(width: 96, height: 118, alignment: .top)
            .clipShape(box)
            .overlay { box.strokeBorder(BBColor.ink, lineWidth: 3) }
            .background { box.fill(BBColor.ink).offset(x: 4, y: 4) }
            label.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.1).textCase(.uppercase)
                .foregroundStyle(BBColor.lime).lineLimit(1).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
                .frame(height: 13)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 5).fill(BBColor.ink))
                .fixedSize()
        }
        .frame(width: 96)
        .rotationEffect(.degrees(4))
    }
}

// MARK: - .stage

/// `.stage`: 398 pt tall; the panel starts 40 pt down; the figure (280 × 420, 8 pt past the left edge, on the
/// stage's bottom, 5 4 ink drop) breaks out of its top; the sign is centred at `signAnchor` of the figure; the sound
/// word sits at 214 / 222 (Bangers 34, −8°); the goal inset 4 pt from the right, 58 down; the sticker 2 pt from the
/// right, 26 above the bottom. Any piece can be left out.
public struct BBBodyStage: View {
    let figure: Image
    let figureLabel: Text
    let sign: Text?
    let signAnchor: UnitPoint
    let signWidth: CGFloat
    let sound: Text?
    let goal: BBBodyGoal?
    let sticker: BBBodySticker?
    public init(figure: Image, figureLabel: Text, sign: Text?, signAnchor: UnitPoint = UnitPoint(x: 0.468, y: 0.642),
                signWidth: CGFloat = 80, sound: Text?, goal: BBBodyGoal?, sticker: BBBodySticker?) {
        self.figure = figure; self.figureLabel = figureLabel; self.sign = sign; self.signAnchor = signAnchor; self.signWidth = signWidth
        self.sound = sound; self.goal = goal; self.sticker = sticker
    }
    public var body: some View {
        Color.clear
            .frame(maxWidth: .infinity).frame(height: 398)
            .overlay { BBBodyPanel().padding(.top, 40) }
            .overlay(alignment: .bottomLeading) {
                figure.resizable().scaledToFit().frame(width: 280, height: 420)
                    .shadow(color: BBColor.ink, radius: 0, x: 5, y: 4)
                    .overlay {
                        if let sign {
                            GeometryReader { box in
                                BBBodySign(sign, width: signWidth)
                                    .position(x: box.size.width * signAnchor.x, y: box.size.height * signAnchor.y)
                            }
                        }
                    }
                    .offset(x: -8)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(figureLabel)
            }
            .overlay(alignment: .topLeading) {
                if let sound {
                    BBSoundWord(sound, size: 34, angle: -8).offset(x: 214, y: 222).accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) { goal?.offset(x: -4, y: 58) }
            .overlay(alignment: .bottomTrailing) { sticker?.offset(x: -2, y: -26) }
    }
}

// MARK: - .say

/// `.say`: a round coach face (40 pt, 2.5 pt ink, lime, 2 3 black drop; the idle art at 240 % width, −65 % / 4 %)
/// beside a white balloon 46 pt from the left (Barlow 700 16 / 1.12, tracking .01em, sentence case; padding 7 11 8;
/// the tail at left −9 / bottom 12 turned 135° to point at the face). At least 46 pt tall.
public struct BBBodySay: View {
    let face: Image
    let line: String
    public init(face: Image, line: String) { self.face = face; self.line = line }
    public var body: some View {
        BBBalloonBox(padding: EdgeInsets(top: 7, leading: 11, bottom: 8, trailing: 11),
                     tail: BBTailSpec(x: .left(-9), y: .bottom(12), rotate: 135)) {
            BBParagraph([BBRun(line, .barlow(700), 16, color: BBColor.ink, tracking: 0.01)], lineHeight: 1.12, relativeTo: .body)
        }
        .padding(.leading, 46)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .topLeading)
        .background(alignment: .topLeading) {
            BBBodyFace(face).padding(.top, 2)
        }
    }
}

/// `.say .who`: the 40 pt round coach face.
public struct BBBodyFace: View {
    let image: Image
    public init(_ image: Image) { self.image = image }
    public var body: some View {
        // Content box 35 pt: the art is 240 % of it (84 pt) wide, shifted −65 % left and 4 % down.
        image.resizable().scaledToFit().frame(width: 84, height: 84)
            .offset(x: -22.75, y: 1.4)
            .frame(width: 35, height: 35, alignment: .topLeading)
            .clipShape(Circle())
            .padding(2.5)
            .background(Circle().fill(BBColor.lime))
            .overlay { Circle().strokeBorder(BBColor.ink, lineWidth: 2.5) }
            .background { Circle().fill(Color.black).offset(x: 2, y: 3) }
            .accessibilityHidden(true)
    }
}

// MARK: - .cardio

/// `.bar`: 16 pt track (`#1C1C24`, radius 9, 2 pt ink border, 1.5 pt `#30303B` ring) holding coloured segments
/// as fractions of its inner width.
public struct BBBodyBar: View {
    let segments: [(fraction: Double, color: Color)]
    public init(segments: [(fraction: Double, color: Color)]) { self.segments = segments }
    public var body: some View {
        GeometryReader { box in
            let inner = max(0, box.size.width - 4)
            HStack(spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, s in
                    s.color.frame(width: inner * min(1, max(0, s.fraction.isFinite ? s.fraction : 0)))
                }
                Spacer(minLength: 0)
            }
            .frame(width: inner, height: 12)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .offset(x: 2, y: 2)
        }
        .frame(height: 16)
        .background(RoundedRectangle(cornerRadius: 9).fill(BBBodyInk.well))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(BBColor.ink, lineWidth: 2) }
        .background { RoundedRectangle(cornerRadius: 10.5).fill(BBBodyInk.wellRing).padding(-1.5) }
        .accessibilityHidden(true)
    }
}

/// `.darkcard.cardio`: padding 9 12 10; the head row on one baseline — the label (Barlow 800 13, tracking .1em,
/// dim) and on the right the minutes (Anton 21, tracking .03em) with the goal (Anton 15, dim); the bar 7 pt below.
public struct BBBodyCardio: View {
    let label: Text
    let minutes: Text
    let goal: Text?
    let segments: [(fraction: Double, color: Color)]
    public init(label: Text, minutes: Text, goal: Text?, segments: [(fraction: Double, color: Color)]) {
        self.label = label; self.minutes = minutes; self.goal = goal; self.segments = segments
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                label.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.1)
                    .foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                (minutes.font(BBFont.face(.anton, 21, relativeTo: .title3)).tracking(21 * 0.03)
                 + (goal.map {
                     Text(verbatim: " ").font(BBFont.face(.anton, 21, relativeTo: .title3))
                         + $0.font(BBFont.face(.anton, 15, relativeTo: .subheadline)).tracking(21 * 0.03).foregroundColor(BBColor.dim)
                 } ?? Text(verbatim: "")))
                    .lineLimit(1).fixedSize()
            }
            .frame(minHeight: 32)
            BBBodyBar(segments: segments)
        }
        .padding(.top, 9).padding(.bottom, 10).padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bbDarkCard()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - .tile

/// `.darkcard.tile`: padding 8 12 9; the label (Barlow 800 13, tracking .1em, dim) over the value (Anton 27 / 1.1,
/// tracking .02em; `.gold` in yellow) with its unit (Barlow 700 15, dim) and an optional change (Barlow 700 15,
/// lime, 6 pt after the unit).
public struct BBBodyRecord: View {
    let label: Text
    let value: Text
    let unit: Text?
    let change: Text?
    let gold: Bool
    let trace: [Double]
    let level: BBStrengthLevel?
    /// `trace` (designed): daily values drawn as a faint line along the tile's bottom (`BBWeightLine`, 3 points or more).
    /// `level` (b29): the strength-level row under the number (3 pt below, 16 tall); nil = no row.
    public init(label: Text, value: Text, unit: Text?, change: Text? = nil, gold: Bool = false, trace: [Double] = [],
                level: BBStrengthLevel? = nil) {
        self.label = label; self.value = value; self.unit = unit; self.change = change; self.gold = gold; self.trace = trace
        self.level = level
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            label.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.1)
                .foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.7)
                .frame(minHeight: 16)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                (value.font(BBFont.face(.anton, 27, relativeTo: .title2)).tracking(27 * 0.02)
                    .foregroundColor(gold ? BBColor.yellow : BBColor.text)
                 + (unit.map {
                     Text(verbatim: " ").font(BBFont.face(.anton, 27, relativeTo: .title2))
                         + $0.font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundColor(BBColor.dim)
                 } ?? Text(verbatim: "")))
                    .lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
                if let change {
                    change.font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.lime)
                        .lineLimit(1).fixedSize().padding(.leading, 6)
                }
            }
            .bbLineBox(29.7, relativeTo: .title2)
            if let level {
                HStack(spacing: 8) {
                    if let word = level.word {
                        word.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.06)
                            .textCase(.uppercase).foregroundStyle(BBColor.lime).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                    BBStrengthTicks(lit: level.lit)
                }
                .frame(minHeight: 16).padding(.top, 3)
            }
        }
        .padding(.top, 8).padding(.bottom, 9).padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .bottom) {
            if trace.count >= 3 {
                BBWeightLine(values: trace, ink: BBColor.dim.opacity(0.42), dot: BBColor.lime.opacity(0.8), width: 1.8)
                    .frame(height: 20).padding(.horizontal, 12).padding(.bottom, 5)
            }
        }
        .bbDarkCard()
        .accessibilityElement(children: .combine)
    }
}

/// Designed (no mockup): a plain line through daily values in the app's ink style — round joins, no axes, no fill,
/// the last value marked with a dot. Values are spread evenly left to right, oldest first; the range is padded so a
/// flat run draws a flat line in the middle.
public struct BBWeightLine: View {
    let values: [Double]
    let ink: Color
    let dot: Color
    let width: CGFloat
    let minPad: Double
    /// `minPad`: the least padding of the value range (0.5 for weights; 0.05 for a BMI, whose range is small).
    public init(values: [Double], ink: Color = BBColor.text, dot: Color = BBColor.lime, width: CGFloat = 2.5, minPad: Double = 0.5) {
        self.values = values.filter(\.isFinite); self.ink = ink; self.dot = dot; self.width = width; self.minPad = minPad
    }
    public var body: some View {
        Canvas { context, size in
            guard values.count >= 2 else { return }
            let low = values.min()!, high = values.max()!
            let pad = max((high - low) * 0.15, minPad)
            let range = (high + pad) - (low - pad)
            let inset = width + 2
            func point(_ i: Int) -> CGPoint {
                let x = inset + (size.width - 2 * inset) * CGFloat(i) / CGFloat(values.count - 1)
                let y = inset + (size.height - 2 * inset) * CGFloat(1 - (values[i] - (low - pad)) / range)
                return CGPoint(x: x, y: y)
            }
            var path = Path()
            path.move(to: point(0))
            for i in 1..<values.count { path.addLine(to: point(i)) }
            context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            let last = point(values.count - 1)
            let r = width + 1.2
            context.fill(Path(ellipseIn: CGRect(x: last.x - r, y: last.y - r, width: 2 * r, height: 2 * r)), with: .color(dot))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - b29 · body numbers, strength level, muscle map

/// One strength-level row (b29): the level word (nil: none yet) and how many of the five ticks are lit (nil: none).
public struct BBStrengthLevel {
    let word: Text?
    let lit: Int?
    public init(word: Text?, lit: Int?) { self.word = word; self.lit = lit }
}

/// `.pips` / `.ladder` (b29): five ticks from beginner to elite. Lit: lime with a 1.5 pt ink ring; unlit: the well with
/// its 1.5 pt ring. `lit` = the level index (0 lights one tick); nil lights none.
public struct BBStrengthTicks: View {
    let lit: Int?
    let width: CGFloat?
    let height: CGFloat
    let radius: CGFloat
    /// Default: the tile's pips (8 × 10, radius 2.5, 3 apart). `width`: the detail's ladder (ticks share the width).
    public init(lit: Int?, width: CGFloat? = nil, height: CGFloat = 10, radius: CGFloat = 2.5) {
        self.lit = lit; self.width = width; self.height = height; self.radius = radius
    }
    public var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { i in
                let on = lit.map { i <= $0 } ?? false
                RoundedRectangle(cornerRadius: radius)
                    .fill(on ? BBColor.lime : BBBodyInk.well)
                    .background { RoundedRectangle(cornerRadius: radius + 1.5).fill(on ? BBColor.ink : BBBodyInk.wellRing).padding(-1.5) }
                    .frame(width: width == nil ? 8 : nil, height: height)
                    .frame(maxWidth: width == nil ? nil : .infinity)
            }
        }
        .frame(width: width)
        .accessibilityHidden(true)
    }
}

/// Lays its children side by side in fixed proportions of the width (the body numbers' 153 : 106 : 108 columns).
struct BBProportionalRow: Layout {
    let weights: [CGFloat]
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 370
        let total = weights.reduce(0, +)
        let height = subviews.enumerated().map { i, view in
            view.sizeThatFits(ProposedViewSize(width: width * weights[min(i, weights.count - 1)] / total, height: nil)).height
        }.max() ?? 0
        return CGSize(width: width, height: height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let total = weights.reduce(0, +)
        var x = bounds.minX
        for (i, view) in subviews.enumerated() {
            let w = bounds.width * weights[min(i, weights.count - 1)] / total
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w
        }
    }
}

/// b29 option A: the weight tile grown into one strip of three columns — weight (7-day average), BMI, body fat. Each
/// column: the label (Barlow 800 13, .1em, dim), the number (Anton 27, white) with its unit (Barlow 700 15, dim) and
/// change (Barlow 700 15, lime), and the faint line of its days along the bottom. Columns 153 : 106 : 108, 1.5 pt
/// rules between them. Plain numbers: no category words.
public struct BBBodyStats: View {
    public struct Column {
        let label: Text
        let value: Text
        let unit: Text?
        let change: Text?
        let trace: [Double]
        let minPad: Double
        public init(label: Text, value: Text, unit: Text? = nil, change: Text? = nil, trace: [Double] = [], minPad: Double = 0.5) {
            self.label = label; self.value = value; self.unit = unit; self.change = change; self.trace = trace; self.minPad = minPad
        }
    }
    let columns: [Column]
    public init(_ columns: [Column]) { self.columns = columns }

    public var body: some View {
        BBProportionalRow(weights: [153, 106, 108]) {
            ForEach(Array(columns.enumerated()), id: \.offset) { i, column in
                cell(column, first: i == 0)
            }
        }
        .bbDarkCard()
        .accessibilityElement(children: .combine)
    }

    private func cell(_ column: Column, first: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            column.label.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.1)
                .foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.6)
                .frame(minHeight: 16)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                column.value.font(BBFont.face(.anton, 27, relativeTo: .title2)).tracking(27 * 0.02).foregroundStyle(BBColor.text)
                    .lineLimit(1).fixedSize()
                if let unit = column.unit {
                    unit.font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.dim)
                        .lineLimit(1).fixedSize().padding(.leading, 5.5)
                }
                if let change = column.change {
                    change.font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.lime)
                        .lineLimit(1).fixedSize().padding(.leading, 6)
                }
                Spacer(minLength: 0)
            }
            .bbLineBox(29.7, relativeTo: .title2)
        }
        // 65.7 tall with the border, as the tiles beside it (the mock-up's `.dc` height).
        .padding(.top, 6.5).padding(.bottom, 10.5).padding(.leading, first ? 10.5 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .bottom) {
            if column.trace.count >= 3 {
                BBWeightLine(values: column.trace, ink: BBColor.dim.opacity(0.42), dot: BBColor.lime.opacity(0.8), width: 1.8,
                             minPad: column.minPad)
                    .frame(height: 20).padding(.leading, 12).padding(.trailing, 13.5).padding(.bottom, 5)
            }
        }
        .overlay(alignment: .leading) { if !first { BBColor.line.frame(width: 1.5) } }
        .clipped()
    }
}

/// b29 option A: the muscle map card at the foot of the BODY page — "MUSCLES", the front and back figures (62 × 124,
/// FRONT / BACK under them) and the legend on the right: up to three keys (a 15 pt swatch with an ink border, the key
/// in Barlow 800 14, the muscles under it in Barlow 600 15). Empty: one plain line and its hint.
public struct BBBodyMuscles: View {
    public struct Key {
        let color: Color
        let title: Text
        let names: String
        public init(color: Color, title: Text, names: String) { self.color = color; self.title = title; self.names = names }
    }
    let label: Text
    let fills: [String: Color]
    let front: Text
    let back: Text
    let keys: [Key]
    let empty: (title: Text, hint: String)?
    public init(label: Text, fills: [String: Color], front: Text, back: Text, keys: [Key], empty: (title: Text, hint: String)? = nil) {
        self.label = label; self.fills = fills; self.front = front; self.back = back; self.keys = keys; self.empty = empty
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            label.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.1)
                .textCase(.uppercase).foregroundStyle(BBColor.dim).lineLimit(1).frame(minHeight: 16)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 12) {
                HStack(spacing: 4) {
                    figure(.front, front)
                    figure(.back, back)
                }
                .fixedSize()
                VStack(alignment: .leading, spacing: 11) {
                    if let empty {
                        VStack(alignment: .leading, spacing: 4) {
                            empty.title.font(BBFont.face(.barlow(700), 16, relativeTo: .body)).foregroundStyle(BBColor.text)
                                .bbLineBox(18.4, relativeTo: .body)
                            Text(verbatim: empty.hint).font(BBFont.face(.barlow(600), 15, relativeTo: .subheadline))
                                .foregroundStyle(Color(bbRGB: 0xB9BAC6)).fixedSize(horizontal: false, vertical: true)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 7) {
                                    RoundedRectangle(cornerRadius: 4).fill(key.color)
                                        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(BBColor.ink, lineWidth: 2) }
                                        .background { RoundedRectangle(cornerRadius: 5.5).fill(BBBodyInk.wellRing).padding(-1.5) }
                                        .frame(width: 15, height: 15)
                                    key.title.font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(14 * 0.08)
                                        .textCase(.uppercase).foregroundStyle(BBColor.text).lineLimit(1)
                                }
                                .bbLineBox(14, relativeTo: .subheadline)
                                // The browser's line breaks (SwiftUI sets Barlow ~1 % wider: `OnbScale.advanceFix`).
                                Text(verbatim: key.names).font(BBFont.face(.barlow(600), 15, relativeTo: .subheadline))
                                    .tracking(15 * OnbScale.advanceFix(.barlow(600)))
                                    .foregroundStyle(Color(bbRGB: 0xB9BAC6)).padding(.leading, 22)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .padding(.top, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 7.5).padding(.bottom, 8.5).padding(.horizontal, 10.5)
        // The mock-up's card is 194 tall (191 inside the 1.5 pt border) whatever the legend holds.
        .frame(maxWidth: .infinity, minHeight: 191, alignment: .topLeading)
        .bbDarkCard()
        .accessibilityElement(children: .contain)
    }

    private func figure(_ side: BBMuscleFigure.Side, _ caption: Text) -> some View {
        VStack(spacing: 3) {
            BBMuscleFigure(side, fills: fills).frame(width: 62, height: 124)
            caption.font(BBFont.face(.barlow(800), 11, relativeTo: .caption2)).tracking(11 * 0.1)
                .textCase(.uppercase).foregroundStyle(BBColor.mute).lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 62)
        }
    }
}

/// b29 S2: the exercise detail's strength line under the 1-rep-max card — the five-tick ladder (76 × 12), the level
/// (Anton 18, lime) and how far the next level is (Barlow 700 13, .06em, dim), in one dark card 46 tall.
public struct BBDetailStrength: View {
    let lit: Int?
    let word: Text
    let next: Text?
    public init(lit: Int?, word: Text, next: Text?) { self.lit = lit; self.word = word; self.next = next }
    public var body: some View {
        HStack(spacing: 10) {
            BBStrengthTicks(lit: lit, width: 76, height: 12, radius: 3)
            word.font(BBFont.face(.anton, 18, relativeTo: .headline)).tracking(18 * 0.02).foregroundStyle(BBColor.lime)
                .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if let next {
                next.font(BBFont.face(.barlow(700), 13, relativeTo: .caption)).tracking(13 * 0.06).textCase(.uppercase)
                    .foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, 10.5)
        .frame(maxWidth: .infinity, minHeight: 43)
        .bbDarkCard()
        .accessibilityElement(children: .combine)
    }
}
