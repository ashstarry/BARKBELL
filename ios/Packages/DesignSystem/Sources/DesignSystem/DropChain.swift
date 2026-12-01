// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// b34 (`b34_superset_dropset_v4.html`): the logger's superset and drop-set marks, one per CSS class. Everything about
// drops is the quietest grey (red is for warnings); lime only on a logged tick. Linked pairs are ink / paper; only a
// risky pair carries the yellow "!".

/// The drop glyph `↘` (24-unit box: `M6 7 L17 18 M17 9.5 V18 H8.5`, round caps and joins), "lighter, no rest".
public struct BBDropArrow: View {
    let size: CGFloat
    let stroke: CGFloat
    public init(size: CGFloat, stroke: CGFloat) { self.size = size; self.stroke = stroke }
    /// A 1.5 pt dashed CSS border as Chrome draws it (8 on, 4 off device pixels at 3x).
    static let dash: [CGFloat] = [8.0 / 3, 4.0 / 3]
    public var body: some View {
        Canvas { context, canvas in
            let k = canvas.width / 24
            context.scaleBy(x: k, y: k)
            var p = Path()
            p.move(to: CGPoint(x: 6, y: 7)); p.addLine(to: CGPoint(x: 17, y: 18))
            p.move(to: CGPoint(x: 17, y: 9.5)); p.addLine(to: CGPoint(x: 17, y: 18)); p.addLine(to: CGPoint(x: 8.5, y: 18))
            context.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// `.dstrip`: the thin strip hung under a finished set row with its drops (28 pt, radius 9, `#1C1C24`, 1.5 pt
/// `#30303B`); `.dstrip.plan` (planned drops before the set is reached) is the same box dashed `#4A4B58`, no fill.
/// Items centred, 6 pt apart, padding 0 4 0 7. Put the chips first and the tail (`BBDropChainTick` or
/// `BBDropChainLabel`) last; the tail sits at the right end.
public struct BBDropChain<Chips: View, Tail: View>: View {
    let planned: Bool
    let chips: Chips
    let tail: Tail
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    public init(planned: Bool, @ViewBuilder chips: () -> Chips, @ViewBuilder tail: () -> Tail) {
        self.planned = planned; self.chips = chips(); self.tail = tail()
    }
    public var body: some View {
        HStack(spacing: 6) {
            chips
            Spacer(minLength: 0)
            tail
        }
        // CSS padding + the 1.5 pt border (`bbBox` draws it inside).
        .padding(.leading, 7 + 1.5).padding(.trailing, 4 + 1.5)
        .frame(maxWidth: .infinity).frame(height: 28 * scale)
        .bbBox(9, fill: planned ? .clear : Color(bbRGB: 0x1C1C24), border: planned ? BBColor.ghostLine : Color(bbRGB: 0x30303B),
               width: 1.5, dash: planned ? BBDropArrow.dash : nil)
    }
}

/// `.dchip`: one drop in the strip (JetBrains Mono 700 13, 22 pt high, padding 0 5, radius 6). `.done`: `↘ 80 × 6 ✓`
/// (the arrow `#7B7C8A`, the numbers `#E6E6EC`, a lime check); `.active`: the drop to do now, ink on white, no arrow;
/// `.waiting`: `↘ 65` in `#6B6C7A`.
public struct BBDropChainChip: View {
    public enum State: Sendable { case done, active, waiting }
    let text: Text
    let state: State
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    public init(_ text: Text, state: State) { self.text = text; self.state = state }
    public var body: some View {
        HStack(spacing: 3) {
            if state != .active { BBDropArrow(size: 12, stroke: 3.2).foregroundStyle(BBColor.mute) }
            text.foregroundStyle(state == .active ? BBColor.ink : state == .waiting ? Color(bbRGB: 0x6B6C7A) : BBColor.bright)
            if state == .done { BBIcon(.check, size: 14, stroke: 3.2).foregroundStyle(BBColor.lime) }
        }
        .font(BBFont.face(.mono(700), 13, relativeTo: .footnote)).lineLimit(1).fixedSize()
        .padding(.horizontal, 5).frame(height: 22 * scale)
        .background { if state == .active { RoundedRectangle(cornerRadius: 6).fill(Color.white) } }
    }
}

/// `.dtick`: the strip's tick key (42 × 22, radius 7). Open: 2 pt `#3A3B48` outline, `#55566A` check; logged: lime,
/// 2 pt ink border, ink check, a 0 2 black drop.
public struct BBDropChainTick: View {
    let logged: Bool
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    public init(logged: Bool) { self.logged = logged }
    public var body: some View {
        BBIcon(.check, size: 16, stroke: logged ? 3.2 : 2.6)
            .foregroundStyle(logged ? BBColor.ink : Color(bbRGB: 0x55566A))
            .frame(width: 42 * scale, height: 22 * scale)
            .bbBox(7, fill: logged ? BBColor.lime : .clear, border: logged ? BBColor.ink : Color(bbRGB: 0x3A3B48), width: 2,
                   shadow: logged ? CGSize(width: 0, height: 2) : .zero, shadowColor: .black)
    }
}

/// `.dlabel`: the planned strip's end label ("2 DROPS · NO REST"): Barlow 800 11, 1.3 pt tracking, `#8E7F80`,
/// capitals, 6 pt from the end.
public struct BBDropChainLabel: View {
    let text: Text
    public init(_ text: Text) { self.text = text }
    public var body: some View {
        text.font(BBFont.face(.barlow(800), 11, relativeTo: .caption2)).tracking(1.3).textCase(.uppercase)
            .foregroundStyle(Color(bbRGB: 0x8E7F80)).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.trailing, 6)
    }
}

/// The joint from a set's badge down to its drop strip (`#4A4B58`, 2 pt, round caps): straight down from `from`, a
/// 7 pt quarter turn, then along to `to` (the strip's left edge at mid-height).
public struct BBDropChainJoint: Shape {
    let from: CGPoint
    let to: CGPoint
    public init(from: CGPoint, to: CGPoint) { self.from = from; self.to = to }
    public func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: from)
        p.addLine(to: CGPoint(x: from.x, y: to.y - 7))
        p.addQuadCurve(to: CGPoint(x: from.x + 7, y: to.y), control: CGPoint(x: from.x, y: to.y))
        p.addLine(to: to)
        return p
    }
}

/// `.dchipq`: the quiet "↘ ADD A DROP? · 80" chip under an exercise's last set while its rest runs (26 pt, 1.5 pt
/// dashed `#3A3B48`, radius 13, padding 0 11 0 8, Barlow 700 14, .06em, capitals, `#7B7C8A`). No motion, no sound.
public struct BBDropOfferChip: View {
    let text: Text
    let compact: Bool
    @ScaledMetric(relativeTo: .subheadline) private var scale: CGFloat = 1
    /// `compact` (2026-11-30): the chip in the "Missed a set" slot, no wider than that link so the line keeps its note.
    public init(_ text: Text, compact: Bool = false) { self.text = text; self.compact = compact }
    public var body: some View {
        HStack(spacing: compact ? 3 : 4) {
            BBDropArrow(size: compact ? 12 : 14, stroke: 3)
            text.textCase(.uppercase).lineLimit(1).fixedSize()
        }
        .font(BBFont.face(.barlow(700), 14, relativeTo: .subheadline)).tracking(0.84).foregroundStyle(BBColor.mute)
        .padding(.leading, compact ? 6 : 8 + 1.5).padding(.trailing, compact ? 8 : 11 + 1.5)
        .frame(height: (compact ? 24 : 26) * scale)
        .bbBox(13, fill: .clear, border: Color(bbRGB: 0x3A3B48), width: 1.5, dash: BBDropArrow.dash)
    }
}

/// `.mini.ink`: a superset member's "A1" tag on the exercise picture (Barlow 800 15 / 1.2, .06em, paper on ink, 2 pt
/// ink border, radius 4, padding 1 7, a 2 2 shadow at 35 % black, −4°).
public struct BBPairTag: View {
    let text: Text
    public init(_ text: Text) { self.text = text }
    public var body: some View {
        text.font(BBFont.face(.barlow(800), 15, relativeTo: .subheadline)).tracking(0.9).foregroundStyle(BBColor.paper)
            .lineLimit(1).fixedSize()
            .frame(height: 18).padding(.vertical, 1 + 2).padding(.horizontal, 7 + 2)
            .bbBox(4, fill: BBColor.ink, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 2),
                   shadowColor: Color.black.opacity(0.35))
            .rotationEffect(.degrees(-4))
    }
}

/// `.risk`: the small yellow "!" sticker of a risky pair (18 × 18, radius 4, 2 pt ink border, 1.5 1.5 black drop,
/// Anton 13, 4°).
public struct BBPairRiskMark: View {
    public init() {}
    public var body: some View {
        Text(verbatim: "!").font(BBFont.face(.anton, 13, relativeTo: .caption)).foregroundStyle(BBColor.ink)
            .frame(width: 18, height: 18)
            .bbBox(4, fill: BBColor.yellow, border: BBColor.ink, width: 2, shadow: CGSize(width: 1.5, height: 1.5),
                   shadowColor: .black)
            .rotationEffect(.degrees(4))
            .accessibilityHidden(true)
    }
}
