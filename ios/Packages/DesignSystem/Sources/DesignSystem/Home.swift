// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Components for the Train home (screen 05, `b1_training.html` left phone) and the coach's full-screen moments,
// one per prototype CSS class. Values are the CSS values as written; 1 CSS px = 1 pt.

public extension BBColor {
    /// `#101014` — tab bar fill and the GO knob's cut-out ring.
    static let bar = Color(bbRGB: 0x101014)
    /// `#23232C` top rule of the tab bar.
    static let barRule = Color(bbRGB: 0x23232C)
    /// `#3D5200` — dark lime outline (streak pill, deck row dashes).
    static let limeLine = Color(bbRGB: 0x3D5200)
}

// MARK: - Paragraph with a CSS line height

/// One styled run of a `BBParagraph` (an inline element of the CSS: `b`, `i`, `u` or plain text).
public struct BBRun: Sendable {
    public var text: String
    public var face: BBFace
    public var size: CGFloat
    public var color: Color
    public var tracking: CGFloat
    public var uppercase: Bool
    public var underline: Bool
    /// `tracking` is CSS `letter-spacing` in em.
    public init(_ text: String, _ face: BBFace, _ size: CGFloat, color: Color, tracking: CGFloat = 0,
                uppercase: Bool = false, underline: Bool = false) {
        self.text = text; self.face = face; self.size = size; self.color = color; self.tracking = tracking
        self.uppercase = uppercase; self.underline = underline
    }
}

/// Wrapping text with an exact CSS `line-height` (SwiftUI's `lineSpacing` cannot go below the font's own line
/// height, and the comic lettering uses 0.98–1.12). Lines are `lineHeight × size` apart and the glyphs sit in the
/// middle of each line box, as CSS places them. Sizes scale with Dynamic Type relative to `style`.
public struct BBParagraph: View {
    let runs: [BBRun]
    let lineHeight: CGFloat
    let alignment: TextAlignment
    let style: Font.TextStyle
    let fill: Bool
    let lines: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    /// `fill` takes the whole proposed width (a CSS block); otherwise the paragraph is as wide as its longest line.
    /// `lines` > 0 truncates after that many lines.
    public init(_ runs: [BBRun], lineHeight: CGFloat, alignment: TextAlignment = .leading,
                relativeTo style: Font.TextStyle = .body, fill: Bool = true, lines: Int = 0) {
        self.runs = runs; self.lineHeight = lineHeight; self.alignment = alignment; self.style = style; self.fill = fill
        self.lines = lines
    }
    public var body: some View {
        #if canImport(UIKit)
        BBParagraphLabel(text: attributed, fill: fill, lines: lines)
            .accessibilityElement().accessibilityLabel(Text(verbatim: runs.map(\.text).joined()))
        #else
        runs.reduce(Text(verbatim: "")) { $0 + Text(verbatim: $1.uppercase ? $1.text.uppercased() : $1.text) }
            .multilineTextAlignment(alignment)
        #endif
    }

    #if canImport(UIKit)
    private var scale: CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return UIFontMetrics(forTextStyle: style.bbUIStyle).scaledValue(for: 100, compatibleWith: traits) / 100
    }
    private var attributed: NSAttributedString {
        let k = scale
        let base = runs.first.map { UIFont.bb($0.face, $0.size * k) } ?? .systemFont(ofSize: 17)
        let box = (runs.first?.size ?? 17) * k * lineHeight
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = box; paragraph.maximumLineHeight = box
        paragraph.alignment = alignment == .center ? .center : alignment == .trailing ? .right : .left
        paragraph.lineBreakMode = .byWordWrapping
        let out = NSMutableAttributedString()
        for run in runs {
            let font = UIFont.bb(run.face, run.size * k)
            // CSS centres the font's content area in the line box; TextKit sits the descent on the bottom.
            let shift = (box - (base.ascender - base.descender)) / 2 + (base.ascender - base.descender) - box
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: UIColor(run.color), .kern: run.tracking * run.size * k,
                .paragraphStyle: paragraph, .baselineOffset: -shift,
            ]
            if run.underline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            out.append(NSAttributedString(string: run.uppercase ? run.text.uppercased() : run.text, attributes: attrs))
        }
        return out
    }
    #endif
}

#if canImport(UIKit)
private struct BBParagraphLabel: UIViewRepresentable {
    let text: NSAttributedString
    let fill: Bool
    let lines: Int
    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.isAccessibilityElement = false
        return label
    }
    func updateUIView(_ label: UILabel, context: Context) {
        // Word wrapping stays on (a truncating mode would turn TextKit's wrapping off); `clipped` ends the last
        // allowed line with an ellipsis instead.
        label.numberOfLines = lines
        label.attributedText = lines > 0 && label.bounds.width > 0 ? Self.clipped(text, lines: lines, width: label.bounds.width) : text
    }

    /// The longest word-prefix of `text` that fits in `lines` lines at `width`, with "…" when anything was cut.
    static func clipped(_ text: NSAttributedString, lines: Int, width: CGFloat) -> NSAttributedString {
        guard let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle,
              style.maximumLineHeight > 0 else { return text }
        let limit = style.maximumLineHeight * CGFloat(lines) + 0.5
        func height(_ s: NSAttributedString) -> CGFloat {
            s.boundingRect(with: CGSize(width: width, height: 10_000), options: [.usesLineFragmentOrigin], context: nil).height
        }
        if height(text) <= limit { return text }
        let words = text.string.split(separator: " ", omittingEmptySubsequences: false)
        var keep = words.count - 1
        while keep > 0 {
            let candidate = NSMutableAttributedString(attributedString: text)
            let prefix = words.prefix(keep).joined(separator: " ")
            candidate.replaceCharacters(in: NSRange(location: (prefix as NSString).length,
                                                    length: (text.string as NSString).length - (prefix as NSString).length),
                                        with: "…")
            if height(candidate) <= limit { return candidate }
            keep -= 1
        }
        return text
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 10_000
        // Measure with the label itself so the lines it draws are the lines it was given room for.
        uiView.numberOfLines = lines
        uiView.attributedText = lines > 0 ? Self.clipped(text, lines: lines, width: width) : text
        uiView.preferredMaxLayoutWidth = width
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let height = ceil(fit.height)
        let w = fill && proposal.width != nil && width < 10_000 ? width : ceil(min(fit.width, width))
        return CGSize(width: w, height: height)
    }
}

extension UIFont {
    static func bb(_ face: BBFace, _ size: CGFloat) -> UIFont {
        _ = BBFont.availableNames
        let resolved = BBFace.cache(face)
        guard let font = UIFont(name: resolved.name, size: size) else { return .systemFont(ofSize: size, weight: .bold) }
        guard let weight = resolved.weight else { return font }
        let w: UIFont.Weight = weight == .heavy ? .heavy : weight == .bold ? .bold : weight == .semibold ? .semibold : .medium
        let descriptor = font.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: w]])
        return UIFont(descriptor: descriptor, size: size)
    }
}

extension Font.TextStyle {
    var bbUIStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .callout: return .callout
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        default: return .body
        }
    }
}
#endif

/// A coach line set the way the prototypes letter it: the first sentence is the `<b>` (italic 800, capitals),
/// the rest follows in the balloon's own face. A line with one sentence is all lead.
public enum BBLettering {
    /// Splits after the first `.`, `?` or `!` that is followed by more words.
    public static func split(_ line: String) -> (lead: String, rest: String) {
        let chars = Array(line)
        for i in chars.indices where ".?!".contains(chars[i]) {
            let next = i + 1
            guard next < chars.count, chars[next] == " " else { continue }
            let rest = String(chars[(next + 1)...]).trimmingCharacters(in: .whitespaces)
            if rest.isEmpty { break }
            return (String(chars[...i]), rest)
        }
        return (line, "")
    }
}

// MARK: - Stroked lettering (`-webkit-text-stroke` + `paint-order: stroke fill` + hard `text-shadow`)

/// Display lettering with an ink outline painted under the fill (so half the stroke shows) and a hard drop.
/// `.sfx` at other sizes (`BBSoundWord` keeps the 2 pt class default) and the overtime clock use it.
public struct BBStrokedLettering: View {
    let text: Text
    let face: BBFace
    let size: CGFloat
    let fill: Color
    let stroke: CGFloat
    let drop: CGSize
    let dropColor: Color
    let tracking: CGFloat
    /// `stroke` is the CSS stroke width (the visible outline is half of it); `tracking` in em.
    public init(_ text: Text, face: BBFace = .bangers, size: CGFloat, fill: Color, stroke: CGFloat,
                drop: CGSize, dropColor: Color = BBColor.ink, tracking: CGFloat = 0.04) {
        self.text = text; self.face = face; self.size = size; self.fill = fill; self.stroke = stroke
        self.drop = drop; self.dropColor = dropColor; self.tracking = tracking
    }
    public var body: some View {
        let font = BBFont.face(face, size, relativeTo: .largeTitle)
        let r = stroke / 2
        let ring = (0..<16).map { Double($0) * .pi / 8 }
        let styled = text.font(font).tracking(size * tracking)
        styled.foregroundStyle(fill)
            .background {
                ZStack {
                    // The shadow repeats the outlined glyph (Chrome shadows the stroke too).
                    ForEach(Array(ring.enumerated()), id: \.offset) { _, a in
                        styled.offset(x: drop.width + r * cos(a), y: drop.height + r * sin(a)).accessibilityHidden(true)
                    }.foregroundStyle(dropColor)
                    styled.offset(x: drop.width, y: drop.height).foregroundStyle(dropColor).accessibilityHidden(true)
                    ForEach(Array(ring.enumerated()), id: \.offset) { _, a in
                        styled.offset(x: r * cos(a), y: r * sin(a)).accessibilityHidden(true)
                    }.foregroundStyle(BBColor.ink)
                }
            }
            .fixedSize()
            // One element: the outline and shadow are copies of the same word.
            .accessibilityElement(children: .ignore).accessibilityLabel(text)
    }
}

// MARK: - .dots

/// `.dots`: `radial-gradient(rgba(9,9,11,.13) 1.6px, transparent 1.9px)` on a 9 pt grid, dot centres at 4.5 + 9n.
public struct BBDots: View {
    let origin: CGFloat
    let color: Color
    /// `origin` is where the background positioning area starts (the border width of the box: padding-box origin).
    /// `color` is the dot ink (b26: lime dots on the deck strip, white on the dark card, 15 % ink on the olive ground).
    public init(origin: CGFloat = 0, color: Color = BBColor.ink.opacity(0.13)) { self.origin = origin; self.color = color }
    public var body: some View {
        Canvas { context, size in
            var p = Path()
            var y: CGFloat = origin + 4.5 - 9
            while y < size.height + 2 {
                var x: CGFloat = origin + 4.5 - 9
                while x < size.width + 2 { p.addEllipse(in: CGRect(x: x - 1.75, y: y - 1.75, width: 3.5, height: 3.5)); x += 9 }
                y += 9
            }
            context.fill(p, with: .color(color))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: - .top (home header)

/// `.me-wrap`: the coach's face tile (46 pt, radius 14, 2.5 pt ink border, lime fill, 1.5 pt lime ring, 3 4 hard
/// shadow, −3°) with the round gear badge (20 pt, ink, 1.5 pt `#4A4B58`) at −6 / −6 from its corner.
public struct BBCoachFace: View {
    let image: Image
    public init(_ image: Image) { self.image = image }
    public var body: some View {
        image.resizable().scaledToFill().frame(width: 41, height: 41).clipShape(RoundedRectangle(cornerRadius: 11.5))
            .frame(width: 46, height: 46)
            .background(RoundedRectangle(cornerRadius: 14).fill(BBColor.lime))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(BBColor.ink, lineWidth: 2.5) }
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(Color.black).offset(x: 3, y: 4)
                    RoundedRectangle(cornerRadius: 15.5).fill(BBColor.lime).padding(-1.5)
                }
            }
            .rotationEffect(.degrees(-3))
            .overlay(alignment: .bottomTrailing) {
                Canvas { context, size in
                    let s = size.width / 24
                    context.scaleBy(x: s, y: s)
                    var p = Path()
                    p.addEllipse(in: CGRect(x: 9, y: 9, width: 6, height: 6))
                    for (a, b) in [((12.0, 3.0), (12.0, 6.0)), ((12, 18), (12, 21)), ((3, 12), (6, 12)), ((18, 12), (21, 12)),
                                   ((5.6, 5.6), (7.7, 7.7)), ((16.3, 16.3), (18.4, 18.4)), ((5.6, 18.4), (7.7, 16.3)),
                                   ((16.3, 7.7), (18.4, 5.6))] {
                        p.move(to: CGPoint(x: a.0, y: a.1)); p.addLine(to: CGPoint(x: b.0, y: b.1))
                    }
                    context.stroke(p, with: .color(BBColor.steel), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                }
                .frame(width: 12, height: 12)
                .frame(width: 20, height: 20)
                .background(Circle().fill(BBColor.ink))
                .overlay { Circle().strokeBorder(BBColor.ghostLine, lineWidth: 1.5) }
                .offset(x: 6, y: 6)
            }
            .accessibilityHidden(true)
    }
}

/// `.who`: coach name (Anton 19, line-height 1, tracking .04em) over the mode (Barlow 700 13, tracking .12em, dim).
public struct BBWho: View {
    let name: Text
    let mode: Text
    public init(name: Text, mode: Text) { self.name = name; self.mode = mode }
    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            name.font(BBFont.face(.anton, 19, relativeTo: .headline)).tracking(19 * 0.04)
                .frame(height: 19).fixedSize()
            mode.font(BBFont.face(.barlow(700), 13, relativeTo: .caption)).tracking(13 * 0.12)
                .foregroundStyle(BBColor.dim).frame(height: 16).fixedSize()
        }
        .lineLimit(1)
    }
}

/// The `#i-flame` and `#i-shield` glyphs of the home header.
public enum BBHomeGlyph { case flame, shield, gear }

/// Draws `#i-flame` (filled drop + base line) or `#i-shield` (outline with a plus) at `size`.
public struct BBHomeIcon: View {
    let glyph: BBHomeGlyph
    let size: CGFloat
    public init(_ glyph: BBHomeGlyph, size: CGFloat) { self.glyph = glyph; self.size = size }
    public var body: some View {
        Canvas { context, canvas in
            let s = canvas.width / 24
            context.scaleBy(x: s, y: s)
            let style = StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
            switch glyph {
            case .flame:
                var f = Path()
                f.move(to: CGPoint(x: 12, y: 3))
                f.addCurve(to: CGPoint(x: 16.5, y: 12.8), control1: CGPoint(x: 12.6, y: 6.4), control2: CGPoint(x: 16.5, y: 8.2))
                f.addCurve(to: CGPoint(x: 12, y: 17.5), control1: CGPoint(x: 16.5, y: 15.4), control2: CGPoint(x: 14.5, y: 17.5))
                f.addCurve(to: CGPoint(x: 7.5, y: 12.8), control1: CGPoint(x: 9.5, y: 17.5), control2: CGPoint(x: 7.5, y: 15.4))
                f.addCurve(to: CGPoint(x: 9.3, y: 9), control1: CGPoint(x: 7.5, y: 11), control2: CGPoint(x: 8.4, y: 9.8))
                f.addCurve(to: CGPoint(x: 11, y: 11.3), control1: CGPoint(x: 9.6, y: 10.3), control2: CGPoint(x: 10.2, y: 11))
                f.addCurve(to: CGPoint(x: 12, y: 3), control1: CGPoint(x: 10.5, y: 8.5), control2: CGPoint(x: 11, y: 5.5))
                f.closeSubpath()
                context.fill(f, with: .foreground)
                var l = Path(); l.move(to: CGPoint(x: 8, y: 20.5)); l.addLine(to: CGPoint(x: 16, y: 20.5))
                context.stroke(l, with: .foreground, style: style)
            case .shield:
                var p = Path()
                p.move(to: CGPoint(x: 12, y: 3.5)); p.addLine(to: CGPoint(x: 5, y: 6)); p.addLine(to: CGPoint(x: 5, y: 11.5))
                p.addCurve(to: CGPoint(x: 12, y: 20.5), control1: CGPoint(x: 5, y: 15.8), control2: CGPoint(x: 7.9, y: 18.9))
                p.addCurve(to: CGPoint(x: 19, y: 11.5), control1: CGPoint(x: 16.1, y: 18.9), control2: CGPoint(x: 19, y: 15.8))
                p.addLine(to: CGPoint(x: 19, y: 6)); p.closeSubpath()
                p.move(to: CGPoint(x: 9, y: 12)); p.addLine(to: CGPoint(x: 15, y: 12))
                p.move(to: CGPoint(x: 12, y: 9)); p.addLine(to: CGPoint(x: 12, y: 15))
                context.stroke(p, with: .foreground, style: style)
            case .gear:
                break
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// `.streak`: lime flame, the day count (Anton 22, line-height 1) and a two-line label (Barlow 800 9.5,
/// line-height 1, tracking .1em) in a dark lime pill (radius 12, 2 pt `#3D5200`, fill `#1A1F08`, padding 4 10 4 7).
public struct BBStreak: View {
    let days: Text
    let label: String
    let frozen: Bool
    /// `label` may contain a line break ("DAY\nSTREAK"). `frozen` (designed): while the Rest Shield is up the pill
    /// takes the shield's calm blue (the LOG tab's `#0F1D27` / `#27506B` / `#7CC7F0`) and a snowflake replaces the
    /// flame — the count holds, it does not burn.
    public init(days: Text, label: String, frozen: Bool = false) { self.days = days; self.label = label; self.frozen = frozen }
    public var body: some View {
        let tint = frozen ? BBShieldInk.glyph : BBColor.lime
        HStack(spacing: 5) {
            if frozen { BBSnowflake().frame(width: 18, height: 20) } else { BBHomeIcon(.flame, size: 20) }
            days.font(BBFont.face(.anton, 22, relativeTo: .title3)).frame(height: 22).fixedSize()
            BBParagraph([BBRun(label, .barlow(800), 9.5, color: tint, tracking: 0.1)], lineHeight: 1,
                        relativeTo: .caption2, fill: false)
                .fixedSize()
        }
        .foregroundStyle(tint)
        .padding(.leading, 9).padding(.trailing, 12).padding(.vertical, 6)
        .bbBox(12, fill: frozen ? BBShieldInk.fill : Color(bbRGB: 0x1A1F08), border: frozen ? BBShieldInk.edge : BBColor.limeLine,
               width: 2)
    }
}

/// The Rest Shield's calm blue, as the LOG tab's shield day draws it (`BBCalendarDay.Kind.shield`).
public enum BBShieldInk {
    public static let fill = Color(bbRGB: 0x0F1D27)
    public static let edge = Color(bbRGB: 0x27506B)
    public static let glyph = Color(bbRGB: 0x7CC7F0)
}

/// A six-armed line snowflake (designed for the frozen streak), stroked in the foreground colour.
struct BBSnowflake: View {
    var body: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = min(size.width, size.height) / 2 - 1.5
            var p = Path()
            for i in 0..<6 {
                let a = Double(i) * .pi / 3 - .pi / 2
                let tip = CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
                p.move(to: c); p.addLine(to: tip)
                let mid = CGPoint(x: c.x + r * 0.6 * cos(a), y: c.y + r * 0.6 * sin(a))
                for side in [-1.0, 1.0] {
                    let b = a + side * .pi / 4
                    p.move(to: mid); p.addLine(to: CGPoint(x: mid.x + r * 0.32 * cos(b), y: mid.y + r * 0.32 * sin(b)))
                }
            }
            context.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}

/// `.shield`: the Rest Shield key (44 × 40, radius 12, 2 pt `#292934`, card fill, `#CFD0D8` 22 pt icon).
/// `active` (designed) lights it in the shield's calm blue while a shield is up (the LOG tab's shield day).
public struct BBShieldKey: View {
    let active: Bool
    public init(active: Bool) { self.active = active }
    public var body: some View {
        BBHomeIcon(.shield, size: 22)
            .foregroundStyle(active ? BBShieldInk.glyph : BBColor.steel)
            .frame(width: 44, height: 40)
            .bbBox(12, fill: active ? BBShieldInk.fill : BBColor.card, border: active ? BBShieldInk.edge : BBColor.line, width: 2)
    }
}

// MARK: - .coach (home coach panel)

/// `.coach`: a 138 pt band; the `.paper.dots` panel starts 14 pt down (radius 14, 3 pt ink, 0 6 hard shadow);
/// the coach's bust (132 pt, 10 pt past the left edge, 4 0 ink drop) breaks out of its top; the balloon sits
/// 122 pt from the left, 8 from the right, 30 from the top. The band grows when a long line needs it.
public struct BBCoachPanel<Balloon: View, Sticker: View>: View {
    let bust: Image
    let balloon: Balloon
    let sticker: Sticker
    public init(bust: Image, @ViewBuilder balloon: () -> Balloon, @ViewBuilder sticker: () -> Sticker) {
        self.bust = bust; self.balloon = balloon(); self.sticker = sticker()
    }
    public var body: some View {
        balloon
            .padding(.leading, 122).padding(.trailing, 8).padding(.top, 30).padding(.bottom, 16)
            .frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
            .background(alignment: .bottomLeading) {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 14).fill(Color.black).offset(y: 6).padding(.top, 14)
                    BBDots(origin: 3).background(BBColor.paper).clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(BBColor.ink, lineWidth: 3) }
                        .padding(.top, 14)
                    bust.resizable().scaledToFit().frame(width: 132, height: 132)
                        .shadow(color: BBColor.ink, radius: 0, x: 4, y: 0)
                        .offset(x: -10)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) { sticker.offset(x: -2, y: -9) }
    }
}

public extension BBCoachPanel where Sticker == EmptyView {
    init(bust: Image, @ViewBuilder balloon: () -> Balloon) { self.init(bust: bust, balloon: balloon, sticker: { EmptyView() }) }
}

/// `.todo`: the "finish setup" sticker taped to the coach panel (yellow, 3 pt ink, 4 5 hard shadow, padding
/// 4 10 5 12, rotated 3°, Barlow 800 15 capitals tracking .08em, 17 pt arrow stroke 3.2) with a strip of paper tape
/// (`::before`: 46 × 15 content + 2 pt dashed ends, `rgba(243,235,211,.82)`, dashed ends, −4°) across its top edge.
public struct BBTodoSticker: View {
    let text: Text
    public init(_ text: Text) { self.text = text }
    public var body: some View {
        HStack(spacing: 7) {
            text.font(BBFont.face(.barlow(800), 15, relativeTo: .subheadline)).tracking(15 * 0.08).textCase(.uppercase)
                .lineLimit(1).minimumScaleFactor(0.7)
            BBIcon(.arrow, size: 17, stroke: 3.2)
        }
        .foregroundStyle(BBColor.ink)
        .padding(.leading, 15).padding(.trailing, 13).padding(.top, 7).padding(.bottom, 8)
        .background { ZStack { Rectangle().fill(BBColor.ink).offset(x: 4, y: 5); Rectangle().fill(BBColor.yellow) } }
        .overlay { Rectangle().strokeBorder(BBColor.ink, lineWidth: 3) }
        .overlay(alignment: .top) {
            Rectangle().fill(BBColor.paper.opacity(0.82))
                .overlay(alignment: .leading) { BBDashedEdge().frame(width: 2) }
                .overlay(alignment: .trailing) { BBDashedEdge().frame(width: 2) }
                .frame(width: 50, height: 15).rotationEffect(.degrees(-4)).offset(y: -11 + 3)
                .allowsHitTesting(false)
        }
        .rotationEffect(.degrees(3))
    }
}

/// A vertical `2px dashed rgba(0,0,0,.25)` edge (Chrome dashes: 3 × width on, same off, centred).
struct BBDashedEdge: View {
    var body: some View {
        GeometryReader { box in
            Path { p in p.move(to: CGPoint(x: box.size.width / 2, y: 0)); p.addLine(to: CGPoint(x: box.size.width / 2, y: box.size.height)) }
                .stroke(Color.black.opacity(0.25), style: StrokeStyle(lineWidth: box.size.width, dash: [box.size.width * 3, box.size.width * 2]))
        }
    }
}

// MARK: - .today (the day card)

/// `.today .hd`: day and length (Barlow 800 13, tracking .14em, dim) with a lime link (Barlow 700 14, .06em) on
/// the right, baselines aligned.
public struct BBTodayHead<Link: View>: View {
    let meta: Text
    let link: Link
    public init(meta: Text, @ViewBuilder link: () -> Link) { self.meta = meta; self.link = link() }
    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            meta.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.14)
                .foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            link
        }
    }
}

/// The lime text link of the home page (`.today .hd a`, `.deckrow a`): Barlow 700 14, tracking .06em.
public struct BBLink: View {
    let text: Text
    public init(_ text: Text) { self.text = text }
    public var body: some View {
        text.font(BBFont.face(.barlow(700), 14, relativeTo: .subheadline)).tracking(14 * 0.06)
            .foregroundStyle(BBColor.lime).lineLimit(1).fixedSize()
    }
}

/// `.today h2`: the session name (Anton 40, line-height 1, capitals; margin 2 0 10).
public struct BBDayTitle: View {
    let text: Text
    public init(_ text: Text) { self.text = text }
    public var body: some View {
        text.font(BBFont.face(.anton, 40, relativeTo: .largeTitle)).textCase(.uppercase)
            .lineLimit(1).minimumScaleFactor(0.6)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bbLineBox(40)
    }
}

public extension View {
    /// CSS `line-height` of `lineBox` points for a single line: the glyphs are centred in a box of that height
    /// (Dynamic Type scales the box with the text).
    func bbLineBox(_ lineBox: CGFloat, relativeTo style: Font.TextStyle = .body) -> some View {
        modifier(LineBox(height: lineBox, style: style))
    }
}

private struct LineBox: ViewModifier {
    let height: CGFloat
    let style: Font.TextStyle
    @ScaledMetric private var unit: CGFloat = 1
    func body(content: Content) -> some View { content.frame(height: height * unit) }
}

/// `.moves div`: one exercise tile — square picture (radius 12, 2.5 pt ink, 3 4 hard shadow, paper behind), the
/// name 7 pt under it (Barlow 700 16, line-height 1.1, centred, two lines at most) and the dose (Mono 800 13, lime).
public struct BBMoveTile: View {
    let image: Image
    let name: String
    let dose: Text
    public init(image: Image, name: String, dose: Text) { self.image = image; self.name = name; self.dose = dose }
    public var body: some View {
        VStack(spacing: 0) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    // `object-fit: cover` inside the 2.5 pt border (the content box), paper behind.
                    GeometryReader { box in
                        image.resizable().scaledToFill().frame(width: box.size.width - 5, height: box.size.height - 5)
                            .clipShape(RoundedRectangle(cornerRadius: 9.5))
                            .position(x: box.size.width / 2, y: box.size.height / 2)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12).fill(BBColor.paper))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(BBColor.ink, lineWidth: 2.5) }
                .background { RoundedRectangle(cornerRadius: 12).fill(Color.black).offset(x: 3, y: 4) }
            BBParagraph([BBRun(name, .barlow(700), 16, color: BBColor.text)], lineHeight: 1.1, alignment: .center,
                        relativeTo: .callout, lines: 2)
                .padding(.top, 7)
            // The dose is inline in a 20 pt line box (the div's 16 px line), its glyph box 3 pt down.
            dose.font(BBFont.face(.mono(800), 13, relativeTo: .caption)).foregroundStyle(BBColor.lime)
                .lineLimit(1).minimumScaleFactor(0.7).frame(height: 17).padding(.top, 3)
        }
    }
}

/// `.deckrow`: the deck strip above the start button (dashed 2 pt `#3D5200`, fill `#12160A`, radius 12,
/// padding 12 10 8, three columns auto · 1fr · auto with 12 pt gaps).
public struct BBDeckRow<Fan: View, Label: View, Link: View>: View {
    let fan: Fan
    let label: Label
    let link: Link
    public init(@ViewBuilder fan: () -> Fan, @ViewBuilder label: () -> Label, @ViewBuilder link: () -> Link) {
        self.fan = fan(); self.label = label(); self.link = link()
    }
    public var body: some View {
        HStack(spacing: 12) {
            fan
            label.frame(maxWidth: .infinity, alignment: .leading)
            link
        }
        .padding(.leading, 12).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(bbRGB: 0x12160A)))
        .overlay {
            RoundedRectangle(cornerRadius: 12).inset(by: 1)
                .stroke(BBColor.limeLine, style: StrokeStyle(lineWidth: 2, dash: [6, 6]))
        }
    }
}

/// `.fan`: three card faces (38 × 54, radius 6, 2.5 pt ink, 2 3 hard shadow) at 0 / 31 / 62 pt: −9°, lifted 4 pt
/// (on top), +9°, each with a 1.5 pt outline in `#FFB800`, `#3ECBFF` and lime.
public struct BBCardFan: View {
    let images: [Image]
    public init(_ images: [Image]) { self.images = images }
    static let outlines = [Color(bbRGB: 0xFFB800), Color(bbRGB: 0x3ECBFF), BBColor.lime]
    public var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(images.prefix(3).enumerated()), id: \.offset) { i, image in
                image.resizable().scaledToFill().frame(width: 33, height: 49)
                    .clipShape(RoundedRectangle(cornerRadius: 3.5))
                    .frame(width: 38, height: 54)
                    .background(RoundedRectangle(cornerRadius: 6).fill(BBColor.ink))
                    .overlay { RoundedRectangle(cornerRadius: 7.5).strokeBorder(Self.outlines[i], lineWidth: 1.5).padding(-1.5) }
                    .background { RoundedRectangle(cornerRadius: 6).fill(Color.black).offset(x: 2, y: 3) }
                    .rotationEffect(.degrees(i == 0 ? -9 : i == 2 ? 9 : 0))
                    .offset(x: CGFloat(i) * 31, y: i == 1 ? -4 : 0)
                    .zIndex(i == 1 ? 2 : 0)
            }
        }
        .frame(width: 104, height: 54, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// `.alt`: the centred quiet links under the day card (Barlow 700 15, tracking .03em, dim; links lime and
/// underlined 3 pt below; a 5 pt `#4A4B58` dot with 12 pt margins between).
public struct BBAltLinks<First: View, Second: View>: View {
    let lead: Text
    let first: First
    let second: Second
    public init(lead: Text, @ViewBuilder first: () -> First, @ViewBuilder second: () -> Second) {
        self.lead = lead; self.first = first(); self.second = second()
    }
    public var body: some View {
        HStack(spacing: 0) {
            lead.foregroundStyle(BBColor.dim).padding(.trailing, 3.5)
            first
            Circle().fill(BBColor.ghostLine).frame(width: 5, height: 5).padding(.horizontal, 12).padding(.top, 2)
            second
        }
        .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).tracking(15 * 0.03)
        .lineLimit(1).minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity)
    }

    /// One underlined lime link label for `first` / `second`.
    public static func link(_ text: Text) -> some View {
        text.foregroundStyle(BBColor.lime)
            .overlay(alignment: .bottom) { BBColor.lime.frame(height: 1).offset(y: 1) }
    }
}
