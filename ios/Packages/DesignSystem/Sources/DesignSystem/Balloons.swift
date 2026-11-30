// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// Four voices from the coach director, rendered as distinct ink and paper shapes.
public enum BBBalloonStyle: CaseIterable, Sendable { case speech, shout, mutter, care }

/// Where the balloon's hand-inked pointer aims in a left-to-right composition.
public enum BBBalloonTail: CaseIterable, Sendable {
    case bottomLeading, bottomTrailing, topLeading, topTrailing, leading, trailing, none
}

/// The irregular 14-point impact shape traced from the v2 prototype.
public struct BBBurstShape: Shape {
    static let vertices: [CGPoint] = [
        (50,0),(59,13),(74,4),(76,19),(93,15),(87,31),(100,38),(89,50),
        (99,63),(85,68),(90,85),(74,81),(70,97),(58,87),(47,100),(40,86),
        (25,94),(24,79),(7,82),(14,66),(0,58),(11,47),(1,34),(16,30),
        (11,13),(28,17),(33,3),(43,13)
    ].map { CGPoint(x: CGFloat($0.0) / 100, y: CGFloat($0.1) / 100) }

    /// Creates the reusable burst outline.
    public init() {}

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(Self.vertices.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) })
        path.closeSubpath()
        return path
    }
}

/// `.burst` with its `.burst-shadow` twin, content-sized: the jagged polygon in `fill` (no outline: the CSS clips the
/// box, it draws no border) over the same polygon in ink at `shadowOffset` — the mockups place the shadow copy 5–10 pt
/// right and 6–12 pt down per burst, so it is a parameter (default 6 × 8, the common pair). Label italic 800 23 /
/// 1.02 capitals centred, `padding: 26px 30px` unless the page overrides it.
public struct BBBurst<Content: View>: View {
    let fill: Color
    let shadowOffset: CGSize
    let padding: EdgeInsets
    let content: Content

    /// Hosts arbitrary multiline labels inside the burst.
    public init(fill: Color = BBColor.yellow, shadowOffset: CGSize = CGSize(width: 6, height: 8),
                padding: EdgeInsets = EdgeInsets(top: 26, leading: 30, bottom: 26, trailing: 30),
                @ViewBuilder content: () -> Content) {
        self.fill = fill
        self.shadowOffset = shadowOffset
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content.font(BBFont.font(.balloon, size: 23, relativeTo: .title3))
            .foregroundStyle(BBColor.ink).multilineTextAlignment(.center)
            .padding(padding)
            .frame(minWidth: 72, minHeight: 48)
            .background {
                ZStack {
                    BBBurstShape().fill(BBColor.ink).offset(shadowOffset)
                    BBBurstShape().fill(fill)
                }
            }
    }
}

struct BalloonOutline: Shape {
    let tail: BBBalloonTail
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 3, rect.height / 3)
        let l = rect.minX, t = rect.minY, b = rect.maxY, h = rect.maxX
        let stem = min(11, (rect.width - 2 * r) / 4)
        let side = min(7, (rect.height - 2 * r) / 2)
        let leading = l + r + stem, trailing = h - r - stem
        var p = Path()
        func extend(_ points: [CGPoint]) { for point in points { p.addLine(to: point) } }
        p.move(to: CGPoint(x: l + r, y: t))
        if tail == .topLeading || tail == .topTrailing {
            let x = tail == .topLeading ? leading : trailing
            extend([.init(x: x-stem, y: t), .init(x: x+(tail == .topLeading ? -stem : stem), y: t-12), .init(x: x+stem, y: t)])
        }
        p.addLine(to: .init(x: h-r, y: t))
        p.addQuadCurve(to: .init(x: h, y: t+r), control: .init(x: h, y: t))
        if tail == .trailing {
            extend([.init(x: h, y: rect.midY-side), .init(x: h+12, y: rect.midY+side), .init(x: h, y: rect.midY+side)])
        }
        p.addLine(to: .init(x: h, y: b-r))
        p.addQuadCurve(to: .init(x: h-r, y: b), control: .init(x: h, y: b))
        if tail == .bottomLeading || tail == .bottomTrailing {
            let x = tail == .bottomLeading ? leading : trailing
            extend([.init(x: x+stem, y: b), .init(x: x+(tail == .bottomLeading ? -stem : stem), y: b+12), .init(x: x-stem, y: b)])
        }
        p.addLine(to: .init(x: l+r, y: b))
        p.addQuadCurve(to: .init(x: l, y: b-r), control: .init(x: l, y: b))
        if tail == .leading {
            extend([.init(x: l, y: rect.midY+side), .init(x: l-12, y: rect.midY+side), .init(x: l, y: rect.midY-side)])
        }
        p.addLine(to: .init(x: l, y: t+r))
        p.addQuadCurve(to: .init(x: l+r, y: t), control: .init(x: l, y: t))
        p.closeSubpath()
        return p
    }
}

/// A coach line with speech, shout, care or quiet-mutter treatment.
public struct BBSpeechBalloon: View {
    let text: Text
    let style: BBBalloonStyle
    let tail: BBBalloonTail

    /// Resolves the line in the host app's catalog.
    public init(_ text: LocalizedStringKey, style: BBBalloonStyle = .speech, tail: BBBalloonTail = .bottomLeading) {
        self.init(text: Text(text), style: style, tail: tail)
    }

    /// Accepts prelocalized text or a line interpolated with workout data.
    public init(text: Text, style: BBBalloonStyle = .speech, tail: BBBalloonTail = .bottomLeading) {
        self.text = text; self.style = style; self.tail = tail
    }

    public var body: some View {
        switch style {
        case .shout:
            BBBurst { text.textCase(.uppercase) }
        case .mutter:
            // `.balloon.mutter`: rgba(21,21,27,.92), 2 pt dashed #6B6C7A, radius 18, padding 7 12 8, Barlow 600 15.
            text.font(BBFont.face(.barlow(600), 15, relativeTo: .subheadline))
                .foregroundStyle(BBColor.bright).padding(.horizontal, 12).padding(.top, 7).padding(.bottom, 8)
                .background(RoundedRectangle(cornerRadius: 18).fill(BBColor.card.opacity(0.92)))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color(bbRGB: 0x6B6C7A), style: StrokeStyle(lineWidth: 2, dash: [6, 4])))
        case .speech, .care:
            // `.balloon`: white, 3 pt ink, radius 18, padding 7 12 8, Barlow 800 italic 17 capitals (tracking .01em),
            // 4 5 ink shadow; `.care`: paper, radius 24, upright 700, no capitals. The tail is drawn outside the box
            // and takes no layout space, as the CSS `::after` does.
            BBBalloonBox(fill: style == .care ? BBColor.paper : .white, radius: style == .care ? 24 : 18,
                         padding: EdgeInsets(top: 7, leading: 12, bottom: 8, trailing: 12), tail: BBTailSpec(tail)) {
                text.font(BBFont.face(.barlow(style == .care ? 700 : 800, italic: style != .care), 17, relativeTo: .body))
                    .tracking(0.17).textCase(style == .care ? nil : .uppercase)
                    .foregroundStyle(BBColor.ink).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Balloon box and tails (`.balloon`, `.bigballoon` and their `::after` pointers)

/// A balloon's `::after` pointer: a square (`size`, its right and bottom edges inked `border` wide, or its left and
/// top edges for `upper`), transformed by CSS `skewX(skew) rotate(rotate)` about its centre and placed relative to
/// the balloon's padding box (`left`/`right`, `top`/`bottom` or `top: n%`).
public struct BBTailSpec: Sendable {
    public enum X: Sendable { case left(CGFloat), right(CGFloat) }
    /// `middle`: CSS `top: 50%; margin-top: −(size + border) / 2` — the pointer centred on the balloon's height.
    public enum Y: Sendable { case top(CGFloat), bottom(CGFloat), fraction(CGFloat), middle }
    public var x: X, y: Y, size: CGFloat, border: CGFloat, skew: Double, rotate: Double, upper: Bool
    public init(x: X, y: Y, size: CGFloat = 16, border: CGFloat = 3, skew: Double = 0, rotate: Double = 45, upper: Bool = false) {
        self.x = x; self.y = y; self.size = size; self.border = border; self.skew = skew; self.rotate = rotate; self.upper = upper
    }
    /// `.balloon::after` (left 22, bottom −11, `skewX(18deg) rotate(45deg)`).
    public static let balloon = BBTailSpec(x: .left(22), y: .bottom(-11), skew: 18)
    /// `.balloon.tr::after`.
    public static let balloonRight = BBTailSpec(x: .right(22), y: .bottom(-11), skew: -18)
    /// `.coach .balloon::after` (left −10, bottom 30, `rotate(135deg)`): pointing left at the coach.
    public static let coachLeft = BBTailSpec(x: .left(-10), y: .bottom(30), rotate: 135)
    /// `.bigballoon.tail-bl::after` (26 pt, 4 pt ink, left 34, bottom −17, `skewX(20deg) rotate(45deg)`).
    public static let bigBottomLeft = BBTailSpec(x: .left(34), y: .bottom(-17), size: 26, border: 4, skew: 20)
    /// `.bigballoon.tail-br::after`.
    public static let bigBottomRight = BBTailSpec(x: .right(40), y: .bottom(-17), size: 26, border: 4, skew: -20)
    /// `.bigballoon.tail-l::after` (left −16, top 46 %, `rotate(135deg)`).
    public static let bigLeft = BBTailSpec(x: .left(-16), y: .fraction(0.46), size: 26, border: 4, rotate: 135)
    /// The mirror of `bigLeft` (designed, for a coach entering from the right).
    public static let bigRight = BBTailSpec(x: .right(-16), y: .fraction(0.46), size: 26, border: 4, rotate: -45)

    /// The generic tails of `BBSpeechBalloon` mapped onto the CSS ones (`.up` turns the square over).
    init?(_ tail: BBBalloonTail) {
        switch tail {
        case .bottomLeading: self = .balloon
        case .bottomTrailing: self = .balloonRight
        case .topLeading: self = BBTailSpec(x: .left(22), y: .top(-11), skew: 18, upper: true)
        case .topTrailing: self = BBTailSpec(x: .right(22), y: .top(-11), skew: -18, upper: true)
        case .leading: self = BBTailSpec(x: .left(-10), y: .fraction(0.5), rotate: 135)
        case .trailing: self = BBTailSpec(x: .right(-10), y: .fraction(0.5), rotate: -45)
        case .none: return nil
        }
    }
}

struct BBTailView: View {
    let spec: BBTailSpec
    let fill: Color
    var body: some View {
        // `::after` is not matched by `* { box-sizing: border-box }`: the inked edges add to the CSS size.
        let s = spec.size + spec.border, b = spec.border
        ZStack(alignment: .topLeading) {
            Rectangle().fill(fill)
            if spec.upper {
                Rectangle().fill(BBColor.ink).frame(width: b, height: s)
                Rectangle().fill(BBColor.ink).frame(width: s, height: b)
            } else {
                Rectangle().fill(BBColor.ink).frame(width: b, height: s).offset(x: s - b)
                Rectangle().fill(BBColor.ink).frame(width: s, height: b).offset(y: s - b)
            }
        }
        .frame(width: s, height: s)
        .transformEffect(transform)
    }
    private var transform: CGAffineTransform {
        let c = (spec.size + spec.border) / 2
        let rotate = CGAffineTransform(rotationAngle: spec.rotate * .pi / 180)
        let skew = CGAffineTransform(a: 1, b: 0, c: tan(spec.skew * .pi / 180), d: 1, tx: 0, ty: 0)
        return CGAffineTransform(translationX: -c, y: -c).concatenating(rotate).concatenating(skew)
            .concatenating(CGAffineTransform(translationX: c, y: c))
    }
}

/// A comic balloon box: fill, ink border, hard ink shadow, CSS padding (inside the border) and an optional
/// pointer. `.balloon` is radius 18 / border 3 / shadow 4 5; `.bigballoon` radius 26 / border 4 / shadow 7 8.
public struct BBBalloonBox<Content: View>: View {
    let fill: Color
    let radius: CGFloat
    let border: CGFloat
    let shadow: CGSize
    let padding: EdgeInsets
    let tail: BBTailSpec?
    let content: Content
    public init(fill: Color = .white, radius: CGFloat = 18, border: CGFloat = 3, shadow: CGSize = CGSize(width: 4, height: 5),
                padding: EdgeInsets, tail: BBTailSpec?, @ViewBuilder content: () -> Content) {
        self.fill = fill; self.radius = radius; self.border = border; self.shadow = shadow; self.padding = padding
        self.tail = tail; self.content = content()
    }
    public var body: some View {
        content
            .padding(.top, padding.top + border).padding(.bottom, padding.bottom + border)
            .padding(.leading, padding.leading + border).padding(.trailing, padding.trailing + border)
            .bbBox(radius, fill: fill, border: BBColor.ink, width: border, shadow: shadow)
            .overlay {
                if let tail {
                    GeometryReader { box in
                        let w = box.size.width, h = box.size.height, b = border, s = tail.size + tail.border
                        let x: CGFloat = switch tail.x { case .left(let v): b + v; case .right(let v): w - b - v - s }
                        let y: CGFloat = switch tail.y {
                        case .top(let v): b + v
                        case .bottom(let v): h - b - v - s
                        case .fraction(let f): b + f * (h - 2 * b)
                        case .middle: b + 0.5 * (h - 2 * b) - s / 2
                        }
                        BBTailView(spec: tail, fill: fill).offset(x: x, y: y)
                    }
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}

/// `.bigballoon`: the full-screen moments' balloon (white, 4 pt ink, radius 26, 7 8 hard shadow, padding
/// 14 18 16) lettered in Barlow 800 italic 25 / 1.08; the first sentence (`<b>`) in capitals.
public struct BBBigBalloon: View {
    let line: String
    let size: CGFloat
    let tail: BBTailSpec?
    /// `size` is the font size (23 on the overtime page, 25 otherwise).
    public init(_ line: String, size: CGFloat = 25, tail: BBTailSpec?) { self.line = line; self.size = size; self.tail = tail }
    public var body: some View {
        let parts = BBLettering.split(line)
        BBBalloonBox(fill: .white, radius: 26, border: 4, shadow: CGSize(width: 7, height: 8),
                     padding: EdgeInsets(top: 14, leading: 18, bottom: 16, trailing: 18), tail: tail) {
            BBParagraph([
                BBRun(parts.rest.isEmpty ? parts.lead : parts.lead + " ", .barlow(800, italic: true), size, color: BBColor.ink, uppercase: true),
                BBRun(parts.rest, .barlow(800, italic: true), size, color: BBColor.ink),
            ], lineHeight: 1.08, relativeTo: .title3)
        }
    }
}

/// `.sfx`: onomatopoeia in Bangers (30 pt, tracking .04em) with a 2 pt ink stroke painted under the fill
/// (so 1 pt shows), a 3 3 ink drop and a −9° tilt. The logger uses 27 pt / −11° for CLANG! and 18 pt / −7° in a row.
public struct BBSoundWord: View {
    let word: Text
    let color: Color
    let size: CGFloat
    let angle: Double
    /// Supply the localized sound word; size and angle default to the CSS class.
    public init(_ word: Text, color: Color = BBColor.yellow, size: CGFloat = 30, angle: Double = -9) {
        self.word = word; self.color = color; self.size = size; self.angle = angle
    }
    public var body: some View {
        let font = BBFont.face(.bangers, size, relativeTo: .title)
        let ring = (0..<12).map { Double($0) * .pi / 6 }
        word.font(font).tracking(size * 0.04).foregroundStyle(color)
            .background {
                ZStack {
                    ForEach(Array(ring.enumerated()), id: \.offset) { _, a in
                        word.offset(x: 3 + cos(a), y: 3 + sin(a))
                    }
                    ForEach(Array(ring.enumerated()), id: \.offset) { _, a in
                        word.offset(x: cos(a), y: sin(a))
                    }
                }.font(font).tracking(size * 0.04).foregroundStyle(BBColor.ink).accessibilityHidden(true)
            }
            .fixedSize()
            .rotationEffect(.degrees(angle))
    }
}
