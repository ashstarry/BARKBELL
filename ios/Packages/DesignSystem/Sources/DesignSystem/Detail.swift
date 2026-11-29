// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// Components for the exercise detail (screen 10, `b3_detail_result.html` left phone), one per prototype CSS class.
// Values are the CSS values as written; 1 CSS px = 1 pt.

// MARK: - .dhead

/// `.dhead`: the exercise name (Anton 30 / 1.02, tracking .01em, capitals) over its muscles (Barlow 800 15,
/// tracking .1em, `#FF6B5E`, capitals, 4 pt down); the close key is the trailing view.
public struct BBDetailHead<Key: View>: View {
    let name: String
    let muscles: Text
    let key: Key
    public init(name: String, muscles: Text, @ViewBuilder key: () -> Key) {
        self.name = name; self.muscles = muscles; self.key = key()
    }
    public var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                // line-height 1.02; long names wrap to a second line instead of shrinking.
                BBParagraph([BBRun(name, .anton, 30, color: BBColor.text, tracking: 0.01, uppercase: true)],
                            lineHeight: 1.02, relativeTo: .largeTitle)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                muscles.font(BBFont.face(.barlow(800), 15, relativeTo: .subheadline)).tracking(1.5).textCase(.uppercase)
                    .foregroundStyle(BBColor.coral).lineLimit(2).padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            key
        }
    }
}

/// The detail page's `.icobtn`: 44 pt, radius 13, 2 pt `#292934`, card fill, `#CFD0D8` 22 pt icon.
public struct BBDetailCloseKey: View {
    let glyph: BBGlyph
    public init(_ glyph: BBGlyph = .xmark) { self.glyph = glyph }
    public var body: some View {
        BBIcon(glyph).foregroundStyle(BBColor.steel)
            .frame(width: 44, height: 44)
            .bbBox(13, fill: BBColor.card, border: BBColor.line, width: 2)
    }
}

// MARK: - .art.one

/// `.art.one`: the one comic panel (ghost start pose + solid finish pose). Paper, 3.5 pt ink border, radius 18,
/// a 2 pt lime ring and a `0 8 0 #000` drop, rotate(−.8°); full width at `1536 / 1010` (`.sq`: a square panel), the
/// art covering it.
public struct BBDetailArt: View {
    let image: Image
    let aspect: CGFloat
    public init(_ image: Image, aspect: CGFloat = 1536.0 / 1010.0) { self.image = image; self.aspect = aspect }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .circular)
        GeometryReader { box in
            image.resizable().aspectRatio(contentMode: .fill)
                .frame(width: box.size.width, height: box.size.height).clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: 14.5, style: .circular))
        .padding(3.5)
        .aspectRatio(aspect, contentMode: .fit)
        .background {
            ZStack {
                shape.fill(Color.black).offset(y: 8)
                shape.inset(by: -2).fill(BBColor.lime)
                shape.fill(BBColor.paper)
            }
        }
        .overlay { shape.strokeBorder(BBColor.ink, lineWidth: 3.5) }
        .rotationEffect(.degrees(-0.8))
    }
}

// MARK: - .legend

/// `.legend`: what the three ways of drawing mean (Barlow 800 13, tracking .1em, capitals, dim; 16 pt between,
/// 6 pt from each 13 pt swatch). Start = 2 pt dashed `#B9B29A` over paper at 25 %; finish `#F08A4B`; working red;
/// the solid swatches carry a 2 pt paper edge.
public struct BBArtLegend: View {
    let start: Text, finish: Text, working: Text
    public init(start: Text, finish: Text, working: Text) { self.start = start; self.finish = finish; self.working = working }
    public var body: some View {
        HStack(spacing: 16) {
            item(start) {
                RoundedRectangle(cornerRadius: 3).fill(BBColor.paper.opacity(0.25))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(bbRGB: 0xB9B29A),
                                                                            style: StrokeStyle(lineWidth: 2, dash: [3, 2])))
            }
            item(finish) { swatch(Color(bbRGB: 0xF08A4B)) }
            item(working) { swatch(BBColor.red) }
        }
        .font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.3).textCase(.uppercase)
        .foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
    private func swatch(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(color)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(BBColor.paper, lineWidth: 2))
    }
    private func item<S: View>(_ text: Text, @ViewBuilder swatch: () -> S) -> some View {
        HStack(spacing: 6) { swatch().frame(width: 13, height: 13); text }
    }
}

// MARK: - .cues li

/// `.cues li`: a numbered cue. The number is a 34 pt lime key (radius 10, 2.5 pt ink, `2 3 0 #000`, Anton 19,
/// rotate(−4°)); 10 pt right of it the cue's head (Barlow 800 18 / 1.1, .03em, capitals, white) over its line
/// (Barlow 600 16.5 / 1.2, `#D4D5DD`), centred on the key.
public struct BBDetailCue: View {
    let number: Text
    let head: String?
    let line: String
    public init(number: Text, head: String?, line: String) { self.number = number; self.head = head; self.line = line }
    public var body: some View {
        HStack(alignment: .center, spacing: 10) {
            number.font(BBFont.face(.anton, 19, relativeTo: .title3)).foregroundStyle(BBColor.ink)
                .frame(width: 34, height: 34)
                .bbBox(10, fill: BBColor.lime, border: BBColor.ink, width: 2.5, shadow: CGSize(width: 2, height: 3),
                       shadowColor: .black)
                .rotationEffect(.degrees(-4))
            VStack(alignment: .leading, spacing: 0) {
                if let head {
                    BBParagraph([BBRun(head, .barlow(800), 18, color: .white, tracking: 0.03, uppercase: true)],
                                lineHeight: 1.1, relativeTo: .headline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !line.isEmpty {
                    BBParagraph([BBRun(line, .barlow(600), 16.5, color: BBColor.soft)], lineHeight: 1.2, relativeTo: .body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - .trend

/// `.darkcard.trend`: the estimated one-rep max. Padding 11 14 10, `auto 1fr` with a 14 pt gap: the caption
/// (Barlow 800 13, .14em, dim) over the number (Anton 38 / 1.05 lime, unit 18 pt 3 pt right), then the line (the
/// SVG's 180 × 62 box stretched to the column: lime 4 pt polyline, a 6.5 pt dot with a 3 pt ink ring on the last
/// point, a 2 pt `#30303B` dashed rule `4 5` at 60). The coach's `.scrawl` hangs off its top-right corner.
public struct BBDetailTrend<Scrawl: View>: View {
    let caption: Text
    let value: Text?
    let unit: Text?
    let empty: Text?
    let points: [Double]
    let scrawl: Scrawl
    public init(caption: Text, value: Text?, unit: Text?, empty: Text?, points: [Double], @ViewBuilder scrawl: () -> Scrawl) {
        self.caption = caption; self.value = value; self.unit = unit; self.empty = empty; self.points = points
        self.scrawl = scrawl()
    }
    public var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                caption.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.82)
                    .foregroundStyle(BBColor.dim).lineLimit(1).fixedSize()
                if let value {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        value.font(BBFont.face(.anton, 38, relativeTo: .largeTitle))
                        if let unit { unit.font(BBFont.face(.anton, 18, relativeTo: .title3)) }
                    }
                    .foregroundStyle(BBColor.lime).lineLimit(1).fixedSize().frame(height: 39.9)
                }
            }
            .fixedSize()
            if points.isEmpty, let empty {
                empty.bbFont(.barlow(600), 14.5, relativeTo: .footnote).foregroundStyle(BBColor.dim)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            } else {
                BBDetailTrendLine(points: points).frame(height: 62)
            }
        }
        .padding(.top, 11 + 1.5).padding(.bottom, 10 + 1.5).padding(.horizontal, 14 + 1.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bbBox(16, fill: BBColor.card, border: BBColor.line, width: 1.5)
        .overlay(alignment: .topTrailing) { scrawl.offset(x: -10, y: -17) }
    }
}

/// The trend's line, drawn as the prototype's SVG (`viewBox 0 0 180 62`, `preserveAspectRatio="none"`): the
/// horizontal stretch also widens the strokes and the dot, exactly as the browser does.
public struct BBDetailTrendLine: View {
    let points: [Double]
    public init(points: [Double]) { self.points = points }
    public var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 180, y: size.height / 62)
            var rule = Path(); rule.move(to: .init(x: 0, y: 60)); rule.addLine(to: .init(x: 180, y: 60))
            context.stroke(rule, with: .color(Color(bbRGB: 0x30303B)), style: StrokeStyle(lineWidth: 2, dash: [4, 5]))
            let pts = Self.layout(points)
            guard let last = pts.last else { return }
            var line = Path(); line.addLines(pts)
            if pts.count > 1 {
                context.stroke(line, with: .color(BBColor.lime), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            let dot = Path(ellipseIn: CGRect(x: last.x - 6.5, y: last.y - 6.5, width: 13, height: 13))
            context.fill(dot, with: .color(BBColor.lime))
            context.stroke(dot, with: .color(BBColor.ink), lineWidth: 3)
        }
        .accessibilityHidden(true)
    }
    /// Points spread evenly from x 2 to 176; the lowest value sits at y 50, the highest at 10 (a lone point at 30).
    static func layout(_ values: [Double]) -> [CGPoint] {
        guard !values.isEmpty else { return [] }
        let lo = values.min() ?? 0, hi = values.max() ?? 0
        return values.enumerated().map { i, v in
            let x = values.count == 1 ? 176 : 2 + 174 * CGFloat(i) / CGFloat(values.count - 1)
            let y = hi > lo ? 50 - 40 * CGFloat((v - lo) / (hi - lo)) : 30
            return CGPoint(x: x, y: y)
        }
    }
}

/// `.scrawl`: the coach's yellow note on the chart (Permanent Marker 14 / 1.15, ink, padding 5 11 6,
/// rotate(2.5°), `3 4 0 #000`).
public struct BBDetailScrawl: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        BBParagraph([BBRun(text, .marker, 14, color: BBColor.ink)], lineHeight: 1.15, relativeTo: .footnote, fill: false)
            .fixedSize()
            .padding(.horizontal, 11).padding(.top, 5).padding(.bottom, 6)
            .bbBox(0, fill: BBColor.yellow, shadow: CGSize(width: 3, height: 4), shadowColor: .black)
            .rotationEffect(.degrees(2.5))
    }
}

// MARK: - .ythint + .btn.ghost.ytbtn

/// `.btn.ghost.ytbtn`: the full-width outlined demo key — 54 pt, Anton 18 capitals tracking .05em, 2.5 pt `#5A5B69`
/// border, radius 15, padding 0 12, a 20 pt external-link icon 10 pt before the words.
public struct BBDemoButtonStyle: ButtonStyle {
    public init() {}
    /// TASK-031: the demo link is a small key.
    public var keySound: BBKeySound { .small }
    public func makeBody(configuration: Configuration) -> some View {
        BBDemoFace(pressed: configuration.isPressed, label: configuration.label)
            .bbKeyClick(pressed: configuration.isPressed, keySound)
    }
}

private struct BBDemoFace<Label: View>: View {
    let pressed: Bool
    let label: Label
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    var body: some View {
        HStack(spacing: 10) {
            BBExternalIcon().frame(width: 20, height: 20)
            label.font(BBFont.face(.anton, 18, relativeTo: .body)).tracking(0.9).textCase(.uppercase)
                .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
        }
        .foregroundStyle(BBColor.text)
        .padding(.horizontal, 12 + 2.5)
        .frame(maxWidth: .infinity, minHeight: 54 * scale)
        .bbBox(15, fill: .clear, border: Color(bbRGB: 0x5A5B69), width: 2.5)
        .opacity(pressed ? 0.7 : 1)
        .contentShape(Rectangle())
    }
}

/// `#i-ext` (stroke 2.4, round caps): an arrow leaving a box.
public struct BBExternalIcon: View {
    public init() {}
    public var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 24, y: size.height / 24)
            var p = Path()
            p.move(to: .init(x: 13, y: 5)); p.addLine(to: .init(x: 19, y: 5)); p.addLine(to: .init(x: 19, y: 11))
            p.move(to: .init(x: 19, y: 5)); p.addLine(to: .init(x: 10, y: 14))
            p.move(to: .init(x: 17, y: 14)); p.addLine(to: .init(x: 17, y: 18.5))
            p.addQuadCurve(to: .init(x: 15.5, y: 20), control: .init(x: 17, y: 20))
            p.addLine(to: .init(x: 5.5, y: 20))
            p.addQuadCurve(to: .init(x: 4, y: 18.5), control: .init(x: 4, y: 20))
            p.addLine(to: .init(x: 4, y: 8.5))
            p.addQuadCurve(to: .init(x: 5.5, y: 7), control: .init(x: 4, y: 7))
            p.addLine(to: .init(x: 10, y: 7))
            context.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
