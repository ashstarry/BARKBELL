// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// Components for the cardio workbench (screen 09B, `b3_cardio_overtime.html` left phone), one per prototype CSS
// class. Values are the CSS values as written; 1 CSS px = 1 pt. The header, bail line and CTA reuse the logger's
// (`BBIconButtonFace`, `BBWorkoutClock`, `BBBail`) and the result's (`BBActionButtonStyle`) components.

public extension BBColor {
    /// `#8C8D9A` — an unselected mode key's lettering.
    static let cardioModeOff = Color(bbRGB: 0x8C8D9A)
    /// `#151A05` — the lime tile's fill (`.tile.time`).
    static let cardioLimeTile = Color(bbRGB: 0x151A05)
    /// `#171407` — the yellow tile's fill (`.tile.inc`).
    static let cardioYellowTile = Color(bbRGB: 0x171407)
    /// `#1A2203` — the charging card row (`.firing`).
    static let cardioLimeRow = Color(bbRGB: 0x1A2203)
    /// `#CFE98A` — mono captions on lime-dark (`.left`, `.firing i small`).
    static let cardioLimeCaption = Color(bbRGB: 0xCFE98A)
}

// MARK: - .mode

/// `.mode`: one of the two mode keys (40 pt, radius 12, 2 pt `#292934`, card fill, Barlow 800 14 tracking .1em,
/// `#8C8D9A`). `.mode.on`: yellow, ink lettering, 2.5 pt ink border, `0 4 0 #000`, rotate(−1.2°).
/// The label is any view so a key can hold two tappable halves ("INCLINE / RESISTANCE").
public struct BBCardioMode<Label: View>: View {
    let on: Bool
    let label: Label
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    public init(on: Bool, @ViewBuilder label: () -> Label) { self.on = on; self.label = label() }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .circular)
        label
            .font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(1.4).textCase(.uppercase)
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(on ? BBColor.ink : BBColor.cardioModeOff)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 40 * scale)
            .background {
                ZStack {
                    if on { shape.fill(Color.black).offset(y: 4) }
                    shape.fill(on ? BBColor.yellow : BBColor.card)
                    shape.strokeBorder(on ? BBColor.ink : BBColor.line, lineWidth: on ? 2.5 : 2)
                }
            }
            .rotationEffect(.degrees(on ? -1.2 : 0))
    }
}

// MARK: - .hero (cardio)

/// `.hero` of the workbench: 196 pt paper panel, 3 pt ink border, radius 16, a 2 pt `#3D5200` ring and a `0 6 0 #000`
/// drop, rotate(.6°). The art covers it from the top (`object-fit: cover; object-position: 50% 0`). The machine's name
/// is an ink plate (`h2`: Anton 23 / 1, .03em, white, padding 7 14 7 16, rotate(−2°), `4 4 0 lime`) at left −3,
/// bottom 12; the swap key (`.icobtn`, 44 pt ink) sits at 9, 9 — pass it as `key`.
public struct BBCardioHero<Art: View, Key: View>: View {
    let title: Text
    let art: Art
    let key: Key
    let height: CGFloat
    public init(title: Text, height: CGFloat = 196, @ViewBuilder art: () -> Art, @ViewBuilder key: () -> Key) {
        self.title = title; self.height = height; self.art = art(); self.key = key()
    }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .circular)
        ZStack(alignment: .topLeading) {
            BBColor.paper
            GeometryReader { box in
                art.frame(width: box.size.width, height: box.size.height, alignment: .top).clipped()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .circular))
        .padding(3)
        .frame(height: height)
        .background {
            ZStack {
                shape.fill(Color.black).offset(y: 6)
                shape.inset(by: -2).fill(BBColor.limeLine)
                shape.fill(BBColor.paper)
            }
        }
        .overlay { shape.strokeBorder(BBColor.ink, lineWidth: 3) }
        .overlay(alignment: .bottomLeading) {
            title.font(BBFont.face(.anton, 23, relativeTo: .title2)).tracking(0.69).textCase(.uppercase)
                .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true).frame(height: 23)
                .padding(.leading, 16).padding(.trailing, 14).padding(.vertical, 7)
                .background { ZStack { BBColor.lime.offset(x: 4, y: 4); BBColor.ink } }
                .rotationEffect(.degrees(-2))
                .offset(x: 0, y: -15)
                .accessibilityAddTraits(.isHeader)
        }
        .overlay(alignment: .topLeading) { key.offset(x: 12, y: 12) }
        .rotationEffect(.degrees(0.6))
    }
}

/// The hero's `.icobtn`: 44 pt ink square (radius 11, 2 pt ink border), white line icon.
public struct BBCardioHeroKey: View {
    let glyph: BBGlyph
    public init(_ glyph: BBGlyph) { self.glyph = glyph }
    public var body: some View {
        BBIcon(glyph).foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .bbBox(11, fill: BBColor.ink, border: BBColor.ink, width: 2)
    }
}

// MARK: - .preset

/// `.preset`: Barlow 800 14, tracking .08em, padding 6 12, radius 9, 2 pt `#3A3B48`, `#B9BAC6`.
/// `.preset.on`: lime, ink, 2.5 pt ink border, `2 3 0 #000`, rotate(−2°).
public struct BBCardioPreset: View {
    let text: Text
    let on: Bool
    public init(_ text: Text, on: Bool) { self.text = text; self.on = on }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .circular)
        let border: CGFloat = on ? 2.5 : 2
        text.font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(1.12).textCase(.uppercase)
            .lineLimit(1).fixedSize()
            .foregroundStyle(on ? BBColor.ink : Color(bbRGB: 0xB9BAC6))
            .padding(.horizontal, 12 + border).padding(.vertical, 6 + border)
            .background {
                ZStack {
                    if on { shape.fill(Color.black).offset(x: 2, y: 3) }
                    shape.fill(on ? BBColor.lime : Color.clear)
                    shape.strokeBorder(on ? BBColor.ink : Color(bbRGB: 0x3A3B48), lineWidth: border)
                }
            }
            .rotationEffect(.degrees(on ? -2 : 0))
    }
}

// MARK: - .tiles

/// `.tiles`: a row of tiles in a `1.1fr 1fr 1fr` grid with 8 pt gaps (the first column is 1.1, the rest 1);
/// every tile takes the tallest one's height (grid stretch).
public struct BBCardioTileRow: Layout {
    public init() {}
    private func widths(_ total: CGFloat, _ count: Int) -> [CGFloat] {
        guard count > 0 else { return [] }
        let units = 1.1 + CGFloat(count - 1)
        let free = total - 8 * CGFloat(count - 1)
        return (0..<count).map { ($0 == 0 ? 1.1 : 1) * free / units }
    }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 408
        let w = widths(width, subviews.count)
        let tallest = zip(subviews, w).map { $0.sizeThatFits(.init(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: tallest)
    }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, w) in zip(subviews, widths(bounds.width, subviews.count)) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: .init(width: w, height: bounds.height))
            x += w + 8
        }
    }
}

/// `.tile`: one big-number dial (radius 16, card fill, 2 pt `#292934`, padding 9 7 8, centred). The label is
/// Barlow 800 13 tracking .14em `#9A9BA8`; the value Anton 44 / 1.1 tracking .02em with an optional 20 pt unit
/// (`u`, 2 pt left margin). `.time` is lime (2.5 pt lime border, `#151A05`), `.inc` yellow (`#FFD400`, `#171407`).
/// `footer` holds the step keys, or the time bar and its caption.
public enum BBCardioTone: Sendable { case plain, lime, yellow }

public struct BBCardioTile<Footer: View>: View {
    let label: Text
    let value: Text
    let unit: Text?
    let tone: BBCardioTone
    let footer: Footer
    @ScaledMetric(relativeTo: .largeTitle) private var valueScale: CGFloat = 1
    public init(label: Text, value: Text, unit: Text? = nil, tone: BBCardioTone, @ViewBuilder footer: () -> Footer) {
        self.label = label; self.value = value; self.unit = unit; self.tone = tone; self.footer = footer()
    }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .circular)
        let border: CGFloat = tone == .plain ? 2 : 2.5
        let ink: Color = tone == .lime ? BBColor.lime : tone == .yellow ? BBColor.yellow : BBColor.text
        VStack(spacing: 0) {
            label.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.82).textCase(.uppercase)
                .foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true).frame(height: 16 * min(valueScale, 1.6))
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                value.font(BBFont.face(.anton, 44, relativeTo: .largeTitle)).tracking(0.88)
                if let unit { unit.font(BBFont.face(.anton, 20, relativeTo: .title3)).tracking(0.4) }
            }
            .monospacedDigit().foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity).frame(height: 48.4 * valueScale)
            footer
            Spacer(minLength: 0)
        }
        .padding(.top, 9 + border).padding(.bottom, 8 + border).padding(.horizontal, 7 + border)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                shape.fill(tone == .lime ? BBColor.cardioLimeTile : tone == .yellow ? BBColor.cardioYellowTile : BBColor.card)
                shape.strokeBorder(tone == .lime ? BBColor.lime : tone == .yellow ? BBColor.yellow : BBColor.line,
                                   lineWidth: border)
            }
        }
    }
}

/// `.tile .step span`: one big step key (40 pt, radius 10, `#23232C`, JetBrains Mono 800 20 `#E6E6EC`).
/// Two of them sit in a `1fr 1fr` grid with 6 pt gaps, 5 pt under the value.
public struct BBCardioStepKey: View {
    let text: Text
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    public init(_ text: Text) { self.text = text }
    public var body: some View {
        text.font(BBFont.face(.mono(800), 20, relativeTo: .title3)).foregroundStyle(BBColor.bright)
            .lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity).frame(height: 40 * scale)
            .bbBox(10, fill: BBColor.chip)
            .contentShape(Rectangle().inset(by: -2))
    }
}

/// `.tile.time .bar` and `.left`: a 9 pt lime bar (`#23300A` track, radius 5, margin 9 3 0) and the mono caption
/// under it (Mono 800 13 `#CFE98A`, 8 pt down).
public struct BBCardioTimeBar: View {
    let progress: Double
    let caption: Text
    let dimmed: Bool
    public init(progress: Double, caption: Text, dimmed: Bool = false) {
        self.progress = progress.isFinite ? min(1, max(0, progress)) : 0; self.caption = caption; self.dimmed = dimmed
    }
    public var body: some View {
        VStack(spacing: 0) {
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    Color(bbRGB: 0x23300A)
                    BBColor.lime.opacity(dimmed ? 0.45 : 1).frame(width: box.size.width * progress)
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .frame(height: 9).padding(.horizontal, 3).padding(.top, 9)
            caption.font(BBFont.face(.mono(800), 13, relativeTo: .footnote)).foregroundStyle(BBColor.cardioLimeCaption)
                .textCase(.uppercase).lineLimit(1).minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true).frame(height: 17).padding(.top, 8)
        }
    }
}

// MARK: - .firing

/// `.firing`: the one deck card that is charging right now. Grid `40 1fr auto`, gap 11, padding 8 12 8 9,
/// 2.5 pt lime border, radius 14, `#1A2203`. The card (40 × 56, radius 6, 2.5 pt ink, `2 3 0 #000`, rotate(−4°));
/// name line Barlow 700 17 / 1.1 (.02em), condition Barlow 600 13.5 `#C7D99A`; the payoff Anton 24 / 1 lime over its
/// countdown (Mono 800 13 `#CFE98A`, 3 pt down), right-aligned.
public struct BBFiring<Card: View>: View {
    let title: Text
    let detail: Text
    let payoff: Text
    let countdown: Text
    let card: Card
    public init(title: Text, detail: Text, payoff: Text, countdown: Text, @ViewBuilder card: () -> Card) {
        self.title = title; self.detail = detail; self.payoff = payoff; self.countdown = countdown; self.card = card()
    }
    public var body: some View {
        HStack(spacing: 11) {
            card.frame(width: 40 - 5, height: 56 - 5).clipShape(RoundedRectangle(cornerRadius: 3.5))
                .padding(2.5)
                .bbBox(6, fill: BBColor.ink, border: BBColor.ink, width: 2.5, shadow: CGSize(width: 2, height: 3),
                       shadowColor: .black)
                .rotationEffect(.degrees(-4))
            VStack(alignment: .leading, spacing: 0) {
                title.font(BBFont.face(.barlow(700), 17, relativeTo: .headline)).tracking(0.34)
                    .foregroundStyle(BBColor.text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                detail.bbFont(.barlow(600), 13.5, relativeTo: .footnote).foregroundStyle(Color(bbRGB: 0xC7D99A))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                payoff.font(BBFont.face(.anton, 24, relativeTo: .title2)).foregroundStyle(BBColor.lime).frame(height: 24)
                countdown.font(BBFont.face(.mono(800), 13, relativeTo: .footnote)).foregroundStyle(BBColor.cardioLimeCaption)
                    .textCase(.uppercase)
            }
            .lineLimit(1).fixedSize()
        }
        .padding(.leading, 9 + 2.5).padding(.trailing, 12 + 2.5).padding(.vertical, 8 + 2.5)
        .bbBox(14, fill: BBColor.cardioLimeRow, border: BBColor.lime, width: 2.5)
    }
}

// MARK: - .whisper

/// `.whisper`: the coach's quiet warning that floats over the workbench without dimming it (262 pt wide,
/// rotate(−2.5°)). A `.balloon.mutter` (`rgba(12,12,16,.94)`, 2 pt dashed `#6B6C7A`, radius 18, padding 8 12 9 40,
/// Barlow 600 14.5 / 1.15, tracking .01em, `#E6E6EC`) with the coach's face (46 pt circle, 2.5 pt ink, lime behind,
/// `2 3 0 #000`) breaking out of its top-left corner at −12, −10.
public struct BBWhisper: View {
    let face: Image
    let line: String
    let width: CGFloat
    public init(face: Image, line: String, width: CGFloat = 262) { self.face = face; self.line = line; self.width = width }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .circular)
        BBParagraph([BBRun(line, .barlow(600), 14.5, color: BBColor.bright, tracking: 0.01)], lineHeight: 1.15,
                    relativeTo: .subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 40 + 2).padding(.trailing, 12 + 2).padding(.top, 8 + 2).padding(.bottom, 9 + 2)
            .frame(width: width)
            .background {
                ZStack {
                    shape.fill(Color(red: 12 / 255, green: 12 / 255, blue: 16 / 255).opacity(0.94))
                    shape.strokeBorder(Color(bbRGB: 0x6B6C7A), style: StrokeStyle(lineWidth: 2, dash: [3.4, 2.6]))
                }
            }
            .overlay(alignment: .topLeading) {
                face.resizable().scaledToFill().frame(width: 41, height: 41).background(BBColor.lime)
                    .clipShape(Circle()).padding(2.5)
                    .background { ZStack { Circle().fill(Color.black).offset(x: 2, y: 3); Circle().fill(BBColor.ink) } }
                    .offset(x: -12, y: -10)
                    .accessibilityHidden(true)
            }
            .rotationEffect(.degrees(-2.5))
    }
}
