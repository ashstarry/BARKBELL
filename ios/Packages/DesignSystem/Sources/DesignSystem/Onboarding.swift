// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Components for the first-run screens, one per prototype CSS class (`v2.css` and the onboarding pages
// `b1_onboarding`, `b2_coach_body`, `b2_setup`, `b8_gear_menu`, `b7_skip_cardio`, `b6_week_chill`).
// Values are the CSS values as written; 1 CSS px = 1 pt. Everything lives under `BBOnboard` so these names
// never collide with components other screens add.

/// Namespace for the onboarding components.
public enum BBOnboard {}

// MARK: - Colours used only by these pages

public extension BBOnboard {
    /// Hex colours the onboarding CSS names directly.
    enum Ink {
        /// `#B9BAC6` sub-headlines, TURN label.
        public static let sub = Color(bbRGB: 0xB9BAC6)
        /// `#8F90A0` the skip link.
        public static let skip = Color(bbRGB: 0x8F90A0)
        /// `#CFD0D8` pill text, unit labels.
        public static let steel = Color(bbRGB: 0xCFD0D8)
        /// `#D4D5DD` splash paragraph.
        public static let body = Color(bbRGB: 0xD4D5DD)
        /// `#D6D7DF` "change it later" line.
        public static let later = Color(bbRGB: 0xD6D7DF)
        /// `#3B3200` small text on a selected yellow pick.
        public static let onYellow = Color(bbRGB: 0x3B3200)
        /// `#3A3B48` dashed day outline, unit toggle outline.
        public static let dash = Color(bbRGB: 0x3A3B48)
        /// `#6B6C7A` off day letters, ruler ticks.
        public static let muted = Color(bbRGB: 0x6B6C7A)
        /// `#7B7C8A` ruler numbers.
        public static let ruler = Color(bbRGB: 0x7B7C8A)
        /// `#FF8A80` cardio tags and the minutes in the rest line.
        public static let salmon = Color(bbRGB: 0xFF8A80)
        /// `#4A4434` lifts count on a session card.
        public static let sepia = Color(bbRGB: 0x4A4434)
        /// `#F1E9D2` the gear menu paper.
        public static let slip = Color(bbRGB: 0xF1E9D2)
        /// `#FBF6E6` an unlit gear tile.
        public static let tile = Color(bbRGB: 0xFBF6E6)
        /// `#1C1C24` sex card label strip, back-view thumbnail.
        public static let strip = Color(bbRGB: 0x1C1C24)
    }
}

// MARK: - Type

public extension View {
    /// A CSS text run: exact face and size, `letter-spacing` in em, `line-height` as a ratio of the size,
    /// optional `text-transform: uppercase`. Tracking and line height follow Dynamic Type like the font does.
    func onbType(_ face: BBFace, _ size: CGFloat, tracking em: CGFloat = 0, lineHeight: CGFloat? = nil,
                 upper: Bool = false) -> some View {
        modifier(OnbType(face: face, size: size, em: em, ratio: lineHeight, upper: upper))
    }
}

private struct OnbType: ViewModifier {
    let face: BBFace, size: CGFloat, em: CGFloat, ratio: CGFloat?, upper: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    func body(content: Content) -> some View {
        let scale = OnbScale.factor(typeSize)
        content.bbFont(face, size).tracking((em + OnbScale.advanceFix(face)) * size * scale)
            .textCase(upper ? .uppercase : nil)
            .modifier(OnbLineHeight(points: ratio.map { $0 * size * scale }, natural: OnbScale.lineHeight(face, size * scale),
                                    metrics: OnbScale.metrics(face, size * scale)))
    }
}

/// CSS `line-height` as an exact line box: each line is `points` tall and its glyphs sit centred in it
/// (half-leading above and below), for values smaller or larger than the font's own line height.
/// The text is laid out naturally; `OnbLineBox` reports n × points and the renderer moves each line to its box
/// (iOS 18+; earlier systems keep the font's own spacing). The renderer also paints `BBOnboard.Marker` runs.
struct OnbLineHeight: ViewModifier {
    let points: CGFloat?
    let natural: CGFloat
    var metrics: (ascent: CGFloat, descent: CGFloat) = (0, 0)
    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            if let points, abs(points - natural) > 0.01 {
                OnbLineBox(line: points, natural: natural, metrics: metrics) {
                    content.textRenderer(OnbTextRenderer(line: points))
                }
            } else {
                content.textRenderer(OnbTextRenderer(line: nil))
            }
        } else { content }
    }
}

/// Reports n × `line` for a text whose natural layout has n lines of `natural` height.
struct OnbLineBox: Layout {
    let line: CGFloat, natural: CGFloat
    var metrics: (ascent: CGFloat, descent: CGFloat) = (0, 0)
    /// First / last baselines where CSS puts them, so baseline-aligned stacks line up.
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? {
        let first = (line - (metrics.ascent + metrics.descent)) / 2 + metrics.ascent
        if guide == .firstTextBaseline { return bounds.minY + first }
        if guide == .lastTextBaseline { return bounds.maxY - line + first }
        return nil
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let lines = max(1, (size.height / natural).rounded())
        // A hair of slack: re-proposing exactly the measured width can re-wrap the longest line.
        let width = proposal.width.flatMap { $0.isFinite ? min($0, size.width + 1) : nil } ?? size.width + 1
        return CGSize(width: width, height: lines * line)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        let size = child.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        child.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: size.height))
    }
}

public extension BBOnboard {
    /// Marks a run for the red marker stroke under its lower 42 % (the pact's `u`).
    @available(iOS 18.0, macOS 15.0, *)
    struct Marker: TextAttribute { public init() {} }
}

/// Puts line i's baseline where CSS would: i × line + (line − (ascent + descent)) / 2 + ascent, and paints marker runs.
@available(iOS 18.0, macOS 15.0, *)
struct OnbTextRenderer: TextRenderer {
    let line: CGFloat?
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        // OnbLineBox reports n × line; the text is laid out at its natural height from the box top, so line 0's
        // baseline starts at its ascent. Measured on device: moving it by (line − (ascent + descent)) / 2 puts it
        // where CSS does; line i then follows i × line below line 0.
        let rows = Array(layout)
        let first = rows.first?.origin.y ?? 0
        let content = rows.first.map { $0.typographicBounds.ascent + $0.typographicBounds.descent } ?? 0
        for (i, row) in rows.enumerated() {
            var ctx = context
            if let line {
                let shift = (line - content) / 2 + CGFloat(i) * line - (row.origin.y - first)
                ctx.translateBy(x: 0, y: shift)
            }
            for run in row {
                if run[BBOnboard.Marker.self] != nil {
                    let box = run.typographicBounds.rect
                    let top = box.minY + box.height * 0.58
                    ctx.fill(Path(CGRect(x: box.minX, y: top, width: box.width, height: box.maxY - top)),
                             with: .color(BBColor.red.opacity(0.38)))
                }
                ctx.draw(run)
            }
        }
    }
}

enum OnbScale {
    /// The body-style Dynamic Type multiplier `.bbFont` applies.
    static func factor(_ size: DynamicTypeSize) -> CGFloat {
        #if canImport(UIKit)
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        return UIFontMetrics(forTextStyle: .body).scaledValue(for: 100, compatibleWith: traits) / 100
        #else
        return 1
        #endif
    }

    /// SwiftUI sets Barlow Condensed wider than CoreText and Chrome do (measured on the simulator: +1.7 % for a
    /// 47-character line at 13.5 pt, +0.9 % for a 65-character line at 16.5 pt), which moves line breaks. This
    /// takes the middle of that back out of the letter spacing (residual within ±1.2 pt on those lines).
    static func advanceFix(_ face: BBFace) -> CGFloat {
        if case .barlow = face { return -0.0045 }
        return 0
    }

    /// Ascent and descent of this face at this size.
    static func metrics(_ face: BBFace, _ size: CGFloat) -> (ascent: CGFloat, descent: CGFloat) {
        #if canImport(UIKit)
        _ = BBFont.availableNames
        if let font = UIFont(name: BBFace.cache(face).name, size: size) { return (font.ascender, -font.descender) }
        #endif
        return (size * 0.9, size * 0.25)
    }

    /// The line height Text uses for this face at this size (ascent + descent + leading).
    static func lineHeight(_ face: BBFace, _ size: CGFloat) -> CGFloat {
        #if canImport(UIKit)
        _ = BBFont.availableNames
        if let font = UIFont(name: BBFace.cache(face).name, size: size) { return font.lineHeight }
        #endif
        return size * 1.2
    }
}

// MARK: - .ico (the onboarding pages' symbols)

public extension BBOnboard {
    /// Line icons from the pages' `<symbol>` sets (24-unit view box).
    enum Glyph: Sendable {
        case arrow, play, print, check, plus, left, right, turn, xmark, down, chevronDown

        var d: String {
            switch self {
            case .arrow: "M4 12h15M13 6l6 6-6 6"
            case .play: "M7 4.5v15l12.5-7.5z"
            case .print: "M12 3.5c-3.6 0-6.5 2.9-6.5 6.5v3M12 7c-1.7 0-3 1.3-3 3v5.5M12 10.5V19M15 10c0 5 .3 6.7 1 8.5M18.5 10c0-1.8-.7-3.4-1.9-4.6M5.5 16.5c.2 1.3.6 2.4 1.1 3.3M9 19c.3.8.7 1.5 1.2 2"
            case .check: "M5 12.5 10 17.5 19.5 7"
            case .plus: "M12 5v14M5 12h14"
            case .left: "M14.5 5.5 8 12l6.5 6.5"
            case .right: "M9.5 5.5 16 12l-6.5 6.5"
            case .xmark: "M6.5 6.5l11 11M17.5 6.5l-11 11"
            case .down: "M6 9.5l6 6 6-6"
            case .chevronDown: "m5 9 7 7 7-7"
            case .turn: "M17.5 3v4h-4M6.5 21v-4h4"
            }
        }
        var filled: Bool { self == .play }

        func path() -> Path {
            var p = SVGPath.parse(d)
            if self == .turn {
                // "M4.5 12a7.5 7.5 0 0 1 13-5.1M19.5 12a7.5 7.5 0 0 1-13 5.1": two arcs on r 7.5 around (12, 12).
                for (start, end) in [(180.0, 317.17), (0.0, 137.17)] {
                    let steps = 24
                    for i in 0...steps {
                        let a = (start + (end - start) * Double(i) / Double(steps)) * .pi / 180
                        let pt = CGPoint(x: 12 + 7.5 * cos(a), y: 12 + 7.5 * sin(a))
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                }
            }
            return p
        }
    }

    /// `.ico`: a stroked (or `.fill`) symbol in the foreground colour; `stroke` in view-box units.
    struct Icon: View {
        let glyph: Glyph, size: CGFloat, stroke: CGFloat
        public init(_ glyph: Glyph, size: CGFloat = 22, stroke: CGFloat = 2.4) {
            self.glyph = glyph; self.size = size; self.stroke = stroke
        }
        public var body: some View {
            Canvas { context, canvas in
                context.scaleBy(x: canvas.width / 24, y: canvas.height / 24)
                if glyph.filled {
                    context.fill(glyph.path(), with: .foreground)
                } else {
                    context.stroke(glyph.path(), with: .foreground,
                                   style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

/// The subset of SVG path syntax the prototypes' icons use: M L H V C S Z, absolute and relative.
enum SVGPath {
    static func parse(_ d: String) -> Path {
        var tokens: [String] = []
        var number = ""
        func flush() { if !number.isEmpty { tokens.append(number); number = "" } }
        for ch in d {
            if ch.isLetter && ch != "e" && ch != "E" { flush(); tokens.append(String(ch)) }
            else if ch == "," || ch == " " { flush() }
            else if ch == "-" || ch == "+" {
                if let last = number.last, last == "e" || last == "E" { number.append(ch) } else { flush(); number.append(ch) }
            } else if ch == "." {
                if number.contains(".") { flush() }
                number.append(ch)
            } else { number.append(ch) }
        }
        flush()
        var p = Path()
        var i = 0, cmd: Character = "M"
        var cur = CGPoint.zero, start = CGPoint.zero, lastControl: CGPoint?
        func num() -> CGFloat { defer { i += 1 }; return CGFloat(Double(tokens[i]) ?? 0) }
        while i < tokens.count {
            if let c = tokens[i].first, c.isLetter { cmd = c; i += 1; if c == "z" || c == "Z" { p.closeSubpath(); cur = start; continue } }
            let rel = cmd.isLowercase
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y) }
            switch cmd.uppercased() {
            case "M":
                cur = pt(num(), num()); start = cur; p.move(to: cur); cmd = rel ? "l" : "L"; lastControl = nil
            case "L": cur = pt(num(), num()); p.addLine(to: cur); lastControl = nil
            case "H": let x = num(); cur = CGPoint(x: rel ? cur.x + x : x, y: cur.y); p.addLine(to: cur); lastControl = nil
            case "V": let y = num(); cur = CGPoint(x: cur.x, y: rel ? cur.y + y : y); p.addLine(to: cur); lastControl = nil
            case "C":
                let c1 = pt(num(), num()), c2 = pt(num(), num()), e = pt(num(), num())
                p.addCurve(to: e, control1: c1, control2: c2); cur = e; lastControl = c2
            case "S":
                let c1 = lastControl.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                let c2 = pt(num(), num()), e = pt(num(), num())
                p.addCurve(to: e, control1: c1, control2: c2); cur = e; lastControl = c2
            default: i += 1
            }
        }
        return p
    }
}

// MARK: - .step / .steprow / h1 / .sub / .lab

public extension BBOnboard {
    /// `.steprow`: `.step` (Barlow 800, tracking .16em) on the left, the small underlined skip link on the right.
    struct StepRow<Skip: View>: View {
        let step: Text, size: CGFloat, color: Color, skip: Skip
        public init(_ step: Text, size: CGFloat = 13, color: Color = BBColor.dim, @ViewBuilder skip: () -> Skip) {
            self.step = step; self.size = size; self.color = color; self.skip = skip()
        }
        public var body: some View {
            HStack(alignment: .firstTextBaseline) {
                step.onbType(.barlow(800), size, tracking: 0.16).foregroundStyle(color)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                skip
            }
        }
    }

    /// `.skip`: Barlow 700 13, tracking .04em, `#8F90A0`, underlined 3 pt below the baseline.
    struct SkipLink: View {
        let text: Text
        public init(_ text: Text) { self.text = text }
        public var body: some View {
            text.underline(true, color: Ink.skip).onbType(.barlow(700), 13, tracking: 0.04)
                .foregroundStyle(Ink.skip)
        }
    }

    /// `.pad h1`: Anton 30 / 1.05, uppercase.
    struct Headline: View {
        let text: Text, size: CGFloat, ratio: CGFloat
        public init(_ text: Text, size: CGFloat = 30, lineHeight: CGFloat = 1.05) {
            self.text = text; self.size = size; self.ratio = lineHeight
        }
        public var body: some View {
            text.onbType(.anton, size, lineHeight: ratio, upper: true).foregroundStyle(BBColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// `.lab`: Barlow 800 13, tracking .16em, dim; an optional lime value on the right.
    struct SectionLabel<Trailing: View>: View {
        let text: Text, trailing: Trailing
        public init(_ text: Text, @ViewBuilder trailing: () -> Trailing) { self.text = text; self.trailing = trailing() }
        public var body: some View {
            HStack(alignment: .firstTextBaseline) {
                text.onbType(.barlow(800), 13, tracking: 0.16).foregroundStyle(BBColor.dim)
                Spacer(minLength: 6)
                trailing.onbType(.barlow(800), 13, tracking: 0.16).foregroundStyle(BBColor.lime)
            }
        }
    }
}

public extension BBOnboard.SectionLabel where Trailing == EmptyView {
    init(_ text: Text) { self.init(text) { EmptyView() } }
}

// MARK: - .btn

public extension BBOnboard {
    /// `.btn` on the onboarding pages: a thin wrapper over the one `.btn`, `BBActionButtonStyle` (Controls.swift),
    /// with the 26 pt arrow on or off.
    struct ActionStyle: ButtonStyle {
        let height: CGFloat, fontSize: CGFloat, arrow: Bool
        public init(height: CGFloat = 60, fontSize: CGFloat = 24, arrow: Bool = true) {
            self.height = height; self.fontSize = fontSize; self.arrow = arrow
        }
        /// TASK-031: the one `.btn`'s level (it clicks through `BBActionButtonStyle`).
        public var keySound: BBKeySound { BBActionButtonStyle().keySound }
        public func makeBody(configuration: Configuration) -> some View {
            BBActionButtonStyle(height: height, fontSize: fontSize, arrow: arrow ? 26 : nil).makeBody(configuration: configuration)
        }
    }
}

// MARK: - .pick / .tier / .goal / .venue / .dc / .exp

public extension View {
    /// A single-choice face. Off: card fill, 2 pt `#292934` border. On (`.on`): yellow, 3 pt ink border,
    /// `0 lift 0 #000` hard shadow, `rotate(tilt) translateY(-raise)`. Border is inside the frame (border-box).
    func onbPick(_ on: Bool, radius: CGFloat, tilt: Double = -2, raise: CGFloat = 2, shadow: CGFloat = 5) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .circular)
        return background {
            ZStack {
                if on { shape.fill(Color.black).offset(y: shadow) }
                shape.fill(on ? BBColor.yellow : BBColor.card)
                shape.strokeBorder(on ? BBColor.ink : BBColor.line, lineWidth: on ? 3 : 2)
            }
        }
        .foregroundStyle(on ? BBColor.ink : BBColor.text)
        .offset(y: on ? -raise : 0)
        .rotationEffect(.degrees(on ? tilt : 0))
    }
}

// MARK: - .balloon

public extension BBOnboard {
    /// `.balloon::after`: the 16 pt square (plus a 3 pt border on two sides) placed against the padding box and
    /// transformed `skewX(skew) rotate(rotate)` about its centre.
    struct Tail: Sendable {
        public var left: CGFloat?, right: CGFloat?, top: CGFloat?, bottom: CGFloat?
        public var skew: Double, rotate: Double, leadingTop: Bool
        public init(left: CGFloat? = nil, right: CGFloat? = nil, top: CGFloat? = nil, bottom: CGFloat? = nil,
                    skew: Double = 0, rotate: Double = 45, leadingTop: Bool = false) {
            self.left = left; self.right = right; self.top = top; self.bottom = bottom
            self.skew = skew; self.rotate = rotate; self.leadingTop = leadingTop
        }
        /// The default `.balloon::after`: bottom −11, left 22, skewX(18deg) rotate(45deg).
        public static let bottomLeft = Tail(left: 22, bottom: -11, skew: 18, rotate: 45)
        /// `.balloon.tr::after`.
        public static let bottomRight = Tail(right: 22, bottom: -11, skew: -18, rotate: 45)
        /// `.balloon.up::after`: top −11, border on the top and left.
        public static let up = Tail(left: 22, top: -11, skew: 18, rotate: 45, leadingTop: true)
        /// `.balloon.tl::after`: pointing left near the top.
        public static let topLeft = Tail(left: -11, top: 10, rotate: 135)
        /// A left-pointing tail `bottom` pt above the bottom (`left: -9px; transform: rotate(135deg)`).
        public static func left(bottom: CGFloat, x: CGFloat = -9) -> Tail { Tail(left: x, bottom: bottom, rotate: 135) }
    }

    /// `.balloon`: white, 3 pt ink border, radius 18, `4 5 0` ink shadow, an inked tail. Fonts come from the caller.
    struct Balloon<Content: View>: View {
        let content: Content, tail: Tail?, radius: CGFloat, fill: Color, padding: EdgeInsets, shadow: CGSize
        public init(tail: Tail? = .bottomLeft, radius: CGFloat = 18, fill: Color = .white,
                    padding: EdgeInsets = EdgeInsets(top: 7, leading: 12, bottom: 8, trailing: 12),
                    shadow: CGSize = CGSize(width: 4, height: 5), @ViewBuilder content: () -> Content) {
            self.content = content(); self.tail = tail; self.radius = radius; self.fill = fill
            self.padding = padding; self.shadow = shadow
        }
        public var body: some View {
            let border: CGFloat = 3
            content.foregroundStyle(BBColor.ink)
                .padding(EdgeInsets(top: padding.top + border, leading: padding.leading + border,
                                    bottom: padding.bottom + border, trailing: padding.trailing + border))
                .bbBox(radius, fill: fill, border: BBColor.ink, width: border, shadow: shadow)
                .overlay { if let tail { TailShape(tail: tail, fill: fill) } }
        }
    }

    internal struct TailShape: View {
        let tail: Tail, fill: Color
        var body: some View {
            GeometryReader { box in
                let size: CGFloat = 16, border: CGFloat = 3, whole = size + border
                // Padding box = the frame inset by the balloon's 3 pt border.
                let inner = CGRect(origin: .zero, size: box.size).insetBy(dx: 3, dy: 3)
                let x: CGFloat = tail.left.map { inner.minX + $0 } ?? (inner.maxX - (tail.right ?? 0) - whole)
                let y: CGFloat = tail.top.map { inner.minY + $0 } ?? (inner.maxY + -(tail.bottom ?? 0) - whole)
                let frame = CGRect(x: x, y: y, width: whole, height: whole)
                let whiteRect = tail.leadingTop
                    ? CGRect(x: frame.minX + border, y: frame.minY + border, width: size, height: size)
                    : CGRect(x: frame.minX, y: frame.minY, width: size, height: size)
                let t = transform(around: CGPoint(x: frame.midX, y: frame.midY))
                ZStack {
                    Path(whiteRect).applying(t).fill(fill)
                    // Only the two bordered sides are ink, so no ink edge shows inside the white.
                    Path { p in p.addRect(frame); p.addRect(whiteRect) }.applying(t)
                        .fill(BBColor.ink, style: FillStyle(eoFill: true))
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        private func transform(around c: CGPoint) -> CGAffineTransform {
            // CSS `transform: skewX(a) rotate(b)` maps p -> skew(rotate(p)) about the box centre.
            let r = tail.rotate * .pi / 180, s = tan(tail.skew * .pi / 180)
            let rotate = CGAffineTransform(rotationAngle: r)
            let skew = CGAffineTransform(a: 1, b: 0, c: s, d: 1, tx: 0, ty: 0)
            return CGAffineTransform(translationX: -c.x, y: -c.y).concatenating(rotate).concatenating(skew)
                .concatenating(CGAffineTransform(translationX: c.x, y: c.y))
        }
    }
}

// MARK: - .burst / .burst-shadow

public extension BBOnboard {
    /// `.burst` with its `.burst-shadow` twin: the same jagged polygon in ink drawn at `shadowOffset` (both rotated
    /// by `angle` about their own centres), then the coloured one with the centred label.
    struct Burst<Content: View>: View {
        let fill: Color, angle: Double, shadowOffset: CGSize, content: Content
        public init(fill: Color = BBColor.yellow, angle: Double, shadowOffset: CGSize,
                    @ViewBuilder content: () -> Content) {
            self.fill = fill; self.angle = angle; self.shadowOffset = shadowOffset; self.content = content()
        }
        public var body: some View {
            ZStack {
                BBBurstShape().fill(BBColor.ink).rotationEffect(.degrees(angle))
                    .offset(shadowOffset)
                BBBurstShape().fill(fill).rotationEffect(.degrees(angle))
                content.foregroundStyle(BBColor.ink).multilineTextAlignment(.center)
                    .rotationEffect(.degrees(angle))
            }
        }
    }
}

// MARK: - .sticker / .tape / .paper.dots

public extension BBOnboard {
    /// `.sticker` on the onboarding and pack pages — the one `BBSticker` (Controls.swift).
    struct Sticker: View {
        let text: Text, size: CGFloat, angle: Double, fill: Color
        public init(_ text: Text, size: CGFloat = 12, angle: Double = -2, fill: Color = BBColor.lime) {
            self.text = text; self.size = size; self.angle = angle; self.fill = fill
        }
        public var body: some View { BBSticker(text, tint: fill, size: size, angle: angle) }
    }

    /// `.tape`: 62 × 20 translucent yellow strip with dashed ends.
    struct Tape: View {
        public init() {}
        public var body: some View {
            Rectangle().fill(Color(bbRGB: 0xFFD400).opacity(0.78))
                .overlay(alignment: .leading) { DashEdge() }
                .overlay(alignment: .trailing) { DashEdge() }
                .frame(width: 62, height: 20)
                .accessibilityHidden(true)
        }
        struct DashEdge: View {
            var body: some View {
                Path { p in p.move(to: CGPoint(x: 1, y: 0)); p.addLine(to: CGPoint(x: 1, y: 20)) }
                    .stroke(Color.black.opacity(0.25), style: StrokeStyle(lineWidth: 2, dash: [6, 2]))
                    .frame(width: 2)
            }
        }
    }

    /// `.dots`: a 9 pt grid of 1.6 pt ink dots at 13 %, starting inside the 3 pt border.
    struct Dots: View {
        let color: Color, radius: CGFloat, pitch: CGFloat, inset: CGFloat
        public init(color: Color = BBColor.ink.opacity(0.13), radius: CGFloat = 1.75, pitch: CGFloat = 9,
                    inset: CGFloat = 3) {
            self.color = color; self.radius = radius; self.pitch = pitch; self.inset = inset
        }
        public var body: some View {
            Canvas { context, size in
                var path = Path()
                var y = inset + pitch / 2
                while y < size.height {
                    var x = inset + pitch / 2
                    while x < size.width {
                        path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                        x += pitch
                    }
                    y += pitch
                }
                context.fill(path, with: .color(color))
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

public extension View {
    /// `.paper` (+ `.dots`): paper fill, 3 pt ink border, `0 6 0 #000`, the given radius.
    func onbPaper(radius: CGFloat = 14, fill: Color = BBColor.paper, dots: Bool = false, shadow: CGFloat = 6) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .circular)
            ZStack {
                shape.fill(Color.black).offset(y: shadow)
                shape.fill(fill)
                if dots { BBOnboard.Dots().clipShape(shape) }
                shape.strokeBorder(BBColor.ink, lineWidth: 3)
            }
        }
    }
}

// MARK: - rays and dots behind portraits

public extension BBOnboard {
    /// `repeating-conic-gradient(from -8deg at 50% 100%, a 0 12deg, b 12deg 24deg)`: comic rays from bottom centre.
    struct Rays: View {
        let a: Color, b: Color
        public init(_ a: Color, _ b: Color) { self.a = a; self.b = b }
        public var body: some View {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(a))
                let c = CGPoint(x: size.width / 2, y: size.height)
                let r = hypot(size.width, size.height) * 1.2
                var p = Path()
                // CSS conic angles: 0 = up, clockwise. Wedges of colour b span [-8+12+24k, -8+24+24k).
                for k in -8...8 {
                    let from = -8.0 + 12 + 24 * Double(k), to = from + 12
                    func point(_ deg: Double) -> CGPoint {
                        let rad = (deg - 90) * .pi / 180
                        return CGPoint(x: c.x + r * cos(rad), y: c.y + r * sin(rad))
                    }
                    p.move(to: c); p.addLine(to: point(from)); p.addLine(to: point(to)); p.closeSubpath()
                }
                context.fill(p, with: .color(b))
            }
            .accessibilityHidden(true)
        }
    }
}

// MARK: - .pill (body labels) and .have (scene labels)

public extension BBOnboard {
    /// `.pill`: body-area label. Off: rgba(21,21,27,.92), 2 pt dashed `#5A5B6A`, `#CFD0D8` text, plus icon.
    /// On: lime, 2.5 pt ink border, `3 4 0 #000`, check icon. `dotted` = `.pill.back`. `twoLine` = `.pill.two`.
    struct Pill: View {
        let text: Text, on: Bool, glyph: Glyph, twoLine: Bool, dotted: Bool
        @Environment(\.dynamicTypeSize) private var typeSize
        public init(_ text: Text, on: Bool, glyph: Glyph? = nil, twoLine: Bool = false, dotted: Bool = false) {
            self.text = text; self.on = on; self.glyph = glyph ?? (on ? .check : .plus)
            self.twoLine = twoLine; self.dotted = dotted
        }
        public var body: some View {
            let border: CGFloat = on ? 2.5 : 2
            HStack(spacing: 5) {
                Icon(glyph, size: 14, stroke: 3.2)
                text.onbType(.barlow(800), 13.5, tracking: 0.07, lineHeight: twoLine ? 1.05 : nil, upper: true)
                    .lineLimit(twoLine ? 2 : 1).fixedSize(horizontal: !twoLine, vertical: true)
            }
            .foregroundStyle(on ? BBColor.ink : (dotted && !on ? BBColor.dim : Ink.steel))
            .padding(.horizontal, (twoLine ? 11 : 12) + border)
            .padding(.top, twoLine ? 6 + border : 0).padding(.bottom, twoLine ? 7 + border : 0)
            .frame(minHeight: 34)
            // `.two`: max-width 112 (Chrome draws the 2.5 border at 2, so the text gets 113); long labels fill it.
            .frame(width: twoLine ? 113 * max(1, OnbScale.factor(typeSize)) : nil, alignment: .leading)
            .background {
                let shape = Capsule()
                ZStack {
                    if on { shape.fill(Color.black).offset(x: 3, y: 4) }
                    shape.fill(on ? BBColor.lime : BBColor.card.opacity(0.92))
                    if on { shape.strokeBorder(BBColor.ink, lineWidth: 2.5) }
                    else {
                        shape.strokeBorder(Color(bbRGB: 0x5A5B6A),
                                           style: StrokeStyle(lineWidth: 2, lineCap: dotted ? .round : .butt,
                                                              dash: dotted ? [0.1, 4] : [6, 4]))
                    }
                }
            }
        }
    }

    /// `.have`: a lime scene label, 34 pt, 2.5 pt ink border, `3 4 0 #000`, check icon 15 / stroke 3.4.
    /// Off it takes the `.pill` off look (dashed dark with a plus) so it can be switched back on.
    struct Have: View {
        let text: Text, on: Bool
        public init(_ text: Text, on: Bool) { self.text = text; self.on = on }
        public var body: some View {
            HStack(spacing: 5) {
                Icon(on ? .check : .plus, size: 15, stroke: 3.4)
                text.onbType(.barlow(800), 13.5, tracking: 0.06, upper: true).lineLimit(1).fixedSize()
            }
            .foregroundStyle(on ? BBColor.ink : Ink.steel)
            .padding(.leading, 9 + 2.5).padding(.trailing, 12 + 2.5)
            .frame(height: 34)
            .background {
                ZStack {
                    if on { Capsule().fill(Color.black).offset(x: 3, y: 4) }
                    Capsule().fill(on ? BBColor.lime : BBColor.card.opacity(0.92))
                    if on { Capsule().strokeBorder(BBColor.ink, lineWidth: 2.5) }
                    else { Capsule().strokeBorder(Color(bbRGB: 0x5A5B6A), style: StrokeStyle(lineWidth: 2, dash: [6, 4])) }
                }
            }
        }
    }
}

// MARK: - .day

public extension BBOnboard {
    /// `.day`: 64 pt weekday key. Off: 2 pt dashed `#3A3B48`, `#6B6C7A`, ✕. On: lime, 2.5 pt ink, `0 4 0 #000`, ✓.
    struct Day: View {
        let letter: Text, on: Bool
        public init(_ letter: Text, on: Bool) { self.letter = letter; self.on = on }
        public var body: some View {
            let shape = RoundedRectangle(cornerRadius: 12, style: .circular)
            VStack(spacing: 3) {
                letter.onbType(.anton, 18, tracking: 0.04).lineLimit(1).minimumScaleFactor(0.6)
                Icon(on ? .check : .xmark, size: 16, stroke: 3.2)
            }
            .foregroundStyle(on ? BBColor.ink : Ink.muted)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background {
                ZStack {
                    if on { shape.fill(Color.black).offset(y: 4) }
                    shape.fill(on ? BBColor.lime : Color.clear)
                    if on { shape.strokeBorder(BBColor.ink, lineWidth: 2.5) }
                    else { shape.strokeBorder(Ink.dash, style: StrokeStyle(lineWidth: 2, dash: [6, 4])) }
                }
            }
        }
    }
}

// MARK: - gear grid

public extension BBOnboard {
    /// `.gear-tile`: picture over a 27 pt label. Off: `#FBF6E6`, 2 pt ink (45 %), greyscale art at 92 %.
    /// On: lime, 2.5 pt black, `3 3 0 #000`, tilted (−1.5° or 1.2°), full-colour art, black check badge.
    struct GearTile<Art: View>: View {
        let label: Text, on: Bool, tilt: Double, labelSize: CGFloat, art: Art
        public init(_ label: Text, on: Bool, tilt: Double, labelSize: CGFloat = 13, @ViewBuilder art: () -> Art) {
            self.label = label; self.on = on; self.tilt = tilt; self.labelSize = labelSize; self.art = art()
        }
        public var body: some View {
            let shape = RoundedRectangle(cornerRadius: 4, style: .circular)
            let border: CGFloat = on ? 2.5 : 2
            VStack(spacing: 0) {
                // `mix-blend-mode: multiply` over a flat tile = the art's colours times the tile colour.
                // (`contrast(1.15)` is left out: SwiftUI does not clamp it, so white would stay white.)
                art.saturation(on ? 1 : 0)
                    .colorMultiply(on ? BBColor.lime : Ink.tile).opacity(on ? 1 : 0.92)
                    .padding(1).frame(maxWidth: .infinity, maxHeight: .infinity)
                label.onbType(.barlow(800), labelSize, lineHeight: 1, upper: true)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                    .foregroundStyle(on ? Color.black : BBColor.ink.opacity(0.82))
                    .frame(maxWidth: .infinity).frame(height: 27)
            }
            .padding(border)
            .background {
                ZStack {
                    if on { shape.fill(Color.black).offset(x: 3, y: 3) }
                    shape.fill(on ? BBColor.lime : Ink.tile)
                    shape.strokeBorder(on ? Color.black : BBColor.ink.opacity(0.45), lineWidth: border)
                }
            }
            .overlay(alignment: .topTrailing) {
                if on {
                    ZStack {
                        Circle().fill(Color.black).frame(width: 15, height: 15)
                        Path { p in
                            p.move(to: CGPoint(x: 4.2, y: 7.6)); p.addLine(to: CGPoint(x: 6.5, y: 9.8))
                            p.addLine(to: CGPoint(x: 11, y: 5.4))
                        }.stroke(BBColor.lime, style: StrokeStyle(lineWidth: 2, lineCap: .square))
                    }
                    .frame(width: 15, height: 15).offset(x: 4, y: -5).accessibilityHidden(true)
                }
            }
            .rotationEffect(.degrees(on ? tilt : 0))
        }
    }

    /// `.gear-mini`: 46 pt lime square, 2 pt black border, tilted; the art multiplies over the lime.
    struct GearMini<Art: View>: View {
        let tilt: Double, art: Art
        public init(tilt: Double, @ViewBuilder art: () -> Art) { self.tilt = tilt; self.art = art() }
        public var body: some View {
            art.colorMultiply(BBColor.lime).padding(1 + 2).frame(width: 46, height: 46)
                .background(BBColor.lime)
                .overlay(Rectangle().strokeBorder(Color.black, lineWidth: 2))
                .rotationEffect(.degrees(tilt))
        }
    }

    /// `.venue-stamp`: 3 pt double ink rule, Barlow 800 13 / 1, tracking .06em, rotate(4deg).
    struct DoubleStamp: View {
        let text: Text, color: Color, size: CGFloat, face: BBFace, tracking: CGFloat, angle: Double, padding: EdgeInsets
        let lineHeight: CGFloat?
        /// `lineHeight` nil = the font's own (`line-height: normal`).
        public init(_ text: Text, color: Color = BBColor.ink, size: CGFloat = 13, face: BBFace = .barlow(800),
                    tracking: CGFloat = 0.06, angle: Double = 4, lineHeight: CGFloat? = 1,
                    padding: EdgeInsets = EdgeInsets(top: 3, leading: 7, bottom: 3, trailing: 7)) {
            self.text = text; self.color = color; self.size = size; self.face = face; self.tracking = tracking
            self.angle = angle; self.padding = padding; self.lineHeight = lineHeight
        }
        public var body: some View {
            text.onbType(face, size, tracking: tracking, lineHeight: lineHeight, upper: true).foregroundStyle(color)
                .lineLimit(1).fixedSize()
                .padding(EdgeInsets(top: padding.top + 3, leading: padding.leading + 3,
                                    bottom: padding.bottom + 3, trailing: padding.trailing + 3))
                .overlay {
                    // CSS `3px double`: two 1 pt rules with a 1 pt gap.
                    ZStack {
                        Rectangle().strokeBorder(color, lineWidth: 1)
                        Rectangle().strokeBorder(color, lineWidth: 1).padding(2)
                    }
                }
                .rotationEffect(.degrees(angle))
        }
    }
}

// MARK: - .thumb (the pact's red thumbprint)

public extension BBOnboard {
    /// `.thumb`: 104 pt red button (radial `#FF5A4D → #D6100B 62 % → #8F0500`), 4 pt ink border, `0 7 0 #000` and a
    /// 6 pt red (22 %) ring, rotate(4deg); fingerprint 40 / stroke 1.9 and an Anton 13 label. `progress` fills
    /// it with ink from the bottom while the finger is down.
    struct Thumb: View {
        let label: Text, progress: Double, sealed: Bool
        public init(label: Text, progress: Double, sealed: Bool) {
            self.label = label; self.progress = progress; self.sealed = sealed
        }
        public var body: some View {
            ZStack {
                Circle().fill(Color.black).offset(y: 7)
                Circle().fill(BBColor.red.opacity(0.22)).padding(-6).zIndex(-1)
                Circle().fill(RadialGradient(
                    stops: [.init(color: Color(bbRGB: 0xFF5A4D), location: 0),
                            .init(color: Color(bbRGB: 0xD6100B), location: 0.62),
                            .init(color: Color(bbRGB: 0x8F0500), location: 1)],
                    center: UnitPoint(x: 0.35, y: 0.30), startRadius: 0, endRadius: 104 * 0.806))
                GeometryReader { box in
                    Rectangle().fill(BBColor.ink.opacity(0.55))
                        .frame(height: box.size.height * progress)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .clipShape(Circle())
                Circle().strokeBorder(BBColor.ink, lineWidth: 4)
                VStack(spacing: -2) {
                    Icon(.print, size: 40, stroke: 1.9).opacity(0.92)
                    label.onbType(.anton, 13, tracking: 0.08, upper: true).lineLimit(1).minimumScaleFactor(0.6)
                        .frame(width: 84)
                }
                .foregroundStyle(.white)
            }
            .frame(width: 104, height: 104)
            .scaleEffect(sealed ? 0.96 : 1)
            .rotationEffect(.degrees(4))
        }
    }
}
