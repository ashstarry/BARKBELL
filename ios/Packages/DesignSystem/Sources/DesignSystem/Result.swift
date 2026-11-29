// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// Components for the workout result (12A–12C), pack opening and star-up, one per prototype CSS class
// (`b3_detail_result.html`, `b3_result_score.html`, `b4_cards.html`, `b4_starup_poster.html`, `v2.css`).
// 1 CSS px = 1 pt; values are the CSS values as written.

public extension BBColor {
    /// `#5D8000` — a finished beat pip.
    static let beatDone = Color(bbRGB: 0x5D8000)
    /// `#2C2C37` — a beat pip still to come.
    static let beatTodo = Color(bbRGB: 0x2C2C37)
    /// `#12160A` — the lime-dark fill behind those borders.
    static let limeWell = Color(bbRGB: 0x12160A)
    /// `#D4D5DD` — secondary body text on black.
    static let soft = Color(bbRGB: 0xD4D5DD)
    /// `#4A4536` — small print on newsprint.
    static let paperInk = Color(bbRGB: 0x4A4536)
    /// `#5A5445` — captions on newsprint (`.plate small`, `.slip small`).
    static let paperCaption = Color(bbRGB: 0x5A5445)
}

// MARK: - .beats

/// `.beats`: the three result beats (finished `#5D8000` 26 pt, current lime 40 pt, to come `#2C2C37` 26 pt; 6 pt
/// tall, radius 3, gap 6) and a right-aligned caption (Barlow 800 13, tracking .16em, dim).
public struct BBBeats: View {
    let current: Int
    let caption: Text
    public init(current: Int, caption: Text) { self.current = current; self.caption = caption }
    public var body: some View {
        HStack(spacing: 6) {
            ForEach(1...3, id: \.self) { n in
                RoundedRectangle(cornerRadius: 3)
                    .fill(n < current ? BBColor.beatDone : n == current ? BBColor.lime : BBColor.beatTodo)
                    .frame(width: n == current ? 40 : 26, height: 6)
            }
            Spacer(minLength: 8)
            caption.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(bbTracking(0.16, 13))
                .textCase(.uppercase).foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
        }
        .frame(height: 16)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(verbatim: "\(current) / 3"))
    }
}

// MARK: - .eq .t

/// `.eq .t`: one operand tile of the score sum. `.points` paper, `.cards` yellow (2.5 ink border, 0 4 drop),
/// `.idle` the grey 1.0 boost (`#23232C`, text `#8C8D9A`, border `#3A3B48`, no drop). Label Barlow 800 13 .12em,
/// value Anton 29 / 1.1.
public struct BBEqTile: View {
    public enum Tone: Sendable { case points, idle, cards, live }
    let label: Text
    let value: Text
    let tone: Tone
    public init(label: Text, value: Text, tone: Tone) { self.label = label; self.value = value; self.tone = tone }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        let (fill, ink, edge, drop): (Color, Color, Color, Bool) = {
            switch tone {
            case .points: return (BBColor.paper, BBColor.ink, BBColor.ink, true)
            case .cards: return (BBColor.yellow, BBColor.ink, BBColor.ink, true)
            case .live: return (BBColor.lime, BBColor.ink, BBColor.ink, true)
            case .idle: return (BBColor.chip, Color(bbRGB: 0x8C8D9A), Color(bbRGB: 0x3A3B48), false)
            }
        }()
        VStack(spacing: 0) {
            label.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(bbTracking(0.12, 13))
                .textCase(.uppercase).lineLimit(1).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true).frame(height: 16)
            value.font(BBFont.face(.anton, 29, relativeTo: .title2)).lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true).frame(height: 31.9)
        }
        .foregroundStyle(ink)
        .padding(.top, 8 + 2.5).padding(.bottom, 7 + 2.5).padding(.horizontal, 4 + 2.5)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                if drop { shape.fill(Color.black).offset(y: 4) }
                shape.fill(fill)
                shape.strokeBorder(edge, lineWidth: 2.5)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - .tier .bar

/// `.tier .bar`: 14 pt track (`#1C1C24`, 1.5 `#30303B` border, radius 8) with a −45° yellow / `#D6AE00` 8 pt stripe fill.
public struct BBTierBar: View {
    let progress: Double
    public init(progress: Double) { self.progress = min(1, max(0, progress.isFinite ? progress : 0)) }
    public var body: some View {
        GeometryReader { geo in
            let inner = geo.size.width - 3
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8).fill(Color(bbRGB: 0x1C1C24))
                BBDiagonalStripes(a: BBColor.yellow, b: Color(bbRGB: 0xD6AE00), band: 8)
                    .frame(width: inner * progress, height: geo.size.height - 3)
                    .clipShape(RoundedRectangle(cornerRadius: 6.5))
                    .padding(1.5)
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color(bbRGB: 0x30303B), lineWidth: 1.5)
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

/// `repeating-linear-gradient(-45deg, a 0 band, b band 2·band)` (bands measured along the gradient line).
public struct BBDiagonalStripes: View {
    let a: Color, b: Color, band: CGFloat
    public init(a: Color, b: Color, band: CGFloat) { self.a = a; self.b = b; self.band = band }
    public var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height, k = sqrt(0.5)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(a))
            let length = (w + h) * k, centre = (w + h) / 2
            func s(_ p: CGFloat) -> CGFloat { centre + (length / 2 - p) / k }
            var n = 0
            while 2 * band * CGFloat(n) < length + 2 * band {
                let s1 = s(2 * band * CGFloat(n) + band), s2 = s(2 * band * CGFloat(n) + 2 * band)
                var path = Path()
                path.addLines([CGPoint(x: s2, y: 0), CGPoint(x: s1, y: 0), CGPoint(x: s1 - h, y: h), CGPoint(x: s2 - h, y: h)])
                path.closeSubpath()
                context.fill(path, with: .color(b))
                n += 1
            }
        }
    }
}
