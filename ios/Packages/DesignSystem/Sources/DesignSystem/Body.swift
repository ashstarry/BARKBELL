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
    /// `trace` (designed): daily values drawn as a faint line along the tile's bottom (`BBWeightLine`, 3 points or more).
    public init(label: Text, value: Text, unit: Text?, change: Text? = nil, gold: Bool = false, trace: [Double] = []) {
        self.label = label; self.value = value; self.unit = unit; self.change = change; self.gold = gold; self.trace = trace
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
    public init(values: [Double], ink: Color = BBColor.text, dot: Color = BBColor.lime, width: CGFloat = 2.5) {
        self.values = values.filter(\.isFinite); self.ink = ink; self.dot = dot; self.width = width
    }
    public var body: some View {
        Canvas { context, size in
            guard values.count >= 2 else { return }
            let low = values.min()!, high = values.max()!
            let pad = max((high - low) * 0.15, 0.5)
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
