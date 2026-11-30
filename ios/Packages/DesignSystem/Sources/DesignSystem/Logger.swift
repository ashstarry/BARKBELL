// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// Components for the training screens, one per prototype CSS class (`v2.css` and the logger page of
// `b1_training.html`). Each carries the CSS values as written; 1 CSS px = 1 pt.

public extension BBColor {
    /// `#7B7C8A` — table heads, LAST column, the bail line.
    static let mute = Color(bbRGB: 0x7B7C8A)
    /// `#CFD0D8` — icon strokes and quiet links.
    static let steel = Color(bbRGB: 0xCFD0D8)
    /// `#23232C` — set chips and rest adjusters.
    static let chip = Color(bbRGB: 0x23232C)
    /// `#4A4B58` — ghost button outline.
    static let ghostLine = Color(bbRGB: 0x4A4B58)
    /// `#FF6B5E` — muscle names.
    static let coral = Color(bbRGB: 0xFF6B5E)
    /// `#1D3FE0` — the coach's marker pen.
    static let marker = Color(bbRGB: 0x1D3FE0)
    /// `#E6E6EC` — emphasized text in dim lines.
    static let bright = Color(bbRGB: 0xE6E6EC)
}

public extension View {
    /// A CSS box: background, an inside border (`border` is drawn within the frame like `box-sizing: border-box`),
    /// and an optional zero-blur `box-shadow` offset under the box. For a content-sized box, add the border width
    /// to the CSS padding, as CSS does (padding + border + content).
    func bbBox(_ radius: CGFloat, fill: Color, border: Color? = nil, width: CGFloat = 0, dash: [CGFloat]? = nil,
               shadow: CGSize = .zero, shadowColor: Color = BBColor.ink) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .circular)
            ZStack {
                if shadow != .zero { shape.fill(shadowColor).offset(x: shadow.width, y: shadow.height) }
                shape.fill(fill)
                if let border, width > 0 {
                    shape.strokeBorder(border, style: StrokeStyle(lineWidth: width, dash: dash ?? []))
                }
            }
        }
    }

    /// `.darkcard`: card fill, 1.5 pt `#292934` border, 16 pt radius, clipped.
    func bbDarkCard() -> some View {
        clipShape(RoundedRectangle(cornerRadius: 14.5))
            .padding(1.5)
            .bbBox(16, fill: BBColor.card)
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(BBColor.line, lineWidth: 1.5) }
    }

    /// Enlarges the tappable area to at least 44 × 44 pt without changing layout.
    func bbHitArea(width: CGFloat, height: CGFloat) -> some View {
        contentShape(Rectangle().inset(by: -max(0, (44 - min(width, height)) / 2)))
    }
}

// MARK: - .ico

/// The prototype's line icons (`.ico`: 24-unit view box, round caps and joins).
public enum BBGlyph: CaseIterable, Sendable {
    case down, swap, check, arrow, plus, minus, xmark, pause, play, pencil, bell

    func path() -> Path {
        var p = Path()
        func line(_ points: [(CGFloat, CGFloat)]) {
            p.move(to: CGPoint(x: points[0].0, y: points[0].1))
            for point in points.dropFirst() { p.addLine(to: CGPoint(x: point.0, y: point.1)) }
        }
        switch self {
        case .down: line([(6, 9.5), (12, 15.5), (18, 9.5)])
        case .swap:
            line([(4, 8.5), (18, 8.5)]); line([(14.5, 5), (18, 8.5), (14.5, 12)])
            line([(20, 15.5), (6, 15.5)]); line([(9.5, 12), (6, 15.5), (9.5, 19)])
        case .check: line([(5, 12.5), (10, 17.5), (19.5, 7)])
        case .arrow: line([(4, 12), (19, 12)]); line([(13, 6), (19, 12), (13, 18)])
        case .plus: line([(12, 5), (12, 19)]); line([(5, 12), (19, 12)])
        case .minus: line([(6, 12), (18, 12)])
        case .xmark: line([(6.5, 6.5), (17.5, 17.5)]); line([(17.5, 6.5), (6.5, 17.5)])
        case .pause: line([(9, 6), (9, 18)]); line([(15, 6), (15, 18)])
        case .play: line([(8, 5.5), (18.5, 12), (8, 18.5), (8, 5.5)])
        // b26 (starter guide): the reminder time's edit mark and the "When do I call?" label, same 24-unit language.
        case .pencil:
            line([(4, 20), (8.2, 20), (19, 9.2), (14.8, 5), (4, 15.8)]); p.closeSubpath()
            line([(12.6, 7.2), (16.8, 11.4)])
        case .bell:
            // M6 16.5V11a6 6 0 0 1 12 0v5.5l1.5 1.8h-15z M10 20.5a2 2 0 0 0 4 0
            p.move(to: CGPoint(x: 6, y: 16.5)); p.addLine(to: CGPoint(x: 6, y: 11))
            p.addArc(center: CGPoint(x: 12, y: 11), radius: 6, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            line([(18, 11), (18, 16.5), (19.5, 18.3), (4.5, 18.3)]); p.closeSubpath()
            p.move(to: CGPoint(x: 10, y: 20.5))
            p.addArc(center: CGPoint(x: 12, y: 20.5), radius: 2, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        }
        return p
    }
}

/// `.ico`: a stroked line icon, 22 pt and 2.4 stroke by default, in the foreground color.
public struct BBIcon: View {
    let glyph: BBGlyph
    let size: CGFloat
    let stroke: CGFloat
    /// `stroke` is in the 24-unit view-box space, as in the SVG.
    public init(_ glyph: BBGlyph, size: CGFloat = 22, stroke: CGFloat = 2.4) {
        self.glyph = glyph; self.size = size; self.stroke = stroke
    }
    public var body: some View {
        Canvas { context, canvas in
            let scale = canvas.width / 24
            context.scaleBy(x: scale, y: scale)
            context.stroke(glyph.path(), with: .foreground,
                           style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

// MARK: - .icobtn

/// `.icobtn`: dark square key with a line icon (radius 11, 2 pt `#292934` border, `#CFD0D8` icon).
/// Use as a Button label; the hit area is at least 44 pt.
public struct BBIconButtonFace: View {
    let glyph: BBGlyph
    let width: CGFloat
    let height: CGFloat
    /// The prototype uses 38 × 38 in the header and 36 × 34 beside the exercise name.
    public init(_ glyph: BBGlyph, width: CGFloat = 38, height: CGFloat = 38) {
        self.glyph = glyph; self.width = width; self.height = height
    }
    public var body: some View {
        BBIcon(glyph).foregroundStyle(BBColor.steel)
            .frame(width: width, height: height)
            .bbBox(11, fill: BBColor.card, border: BBColor.line, width: 2)
            .bbHitArea(width: width, height: height)
    }
}

// MARK: - .track + ticks

/// `.track`: the striped pack-progress rail with milestone ticks (`em`, lime when reached).
/// With `.cards` marks each milestone is one card of today's pack: an empty dashed slot until that card is in the
/// pack, then a small lit card that lands with the `BBMotion` spring (a fade under Reduce Motion).
public struct BBTrack: View {
    public enum Marks: Sendable { case ticks, cards }
    let progress: Double
    let ticks: [(position: Double, hit: Bool)]
    let marks: Marks
    /// `progress` 0…1. Tick positions are the CSS `left` fractions (the last one is drawn at 0.99).
    public init(progress: Double, ticks: [(position: Double, hit: Bool)], marks: Marks = .ticks) {
        self.progress = progress; self.ticks = ticks; self.marks = marks
    }
    public var body: some View {
        GeometryReader { box in
            let inner = box.size.width - 3
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(Color(bbRGB: 0x1C1C24))
                RoundedRectangle(cornerRadius: 7).strokeBorder(Color(bbRGB: 0x30303B), lineWidth: 1.5)
                BBStripes().frame(width: max(0, min(1, progress)) * inner, height: 9)
                    .clipShape(RoundedRectangle(cornerRadius: 6)).offset(x: 1.5, y: 1.5)
                ForEach(Array(ticks.enumerated()), id: \.offset) { _, tick in
                    switch marks {
                    case .ticks:
                        RoundedRectangle(cornerRadius: 2).fill(tick.hit ? BBColor.lime : Color(bbRGB: 0x6B6C7A))
                            .frame(width: 3, height: 20).offset(x: 1.5 + inner * tick.position, y: -3.5)
                    case .cards:
                        // Centred on the milestone, kept inside the rail at its ends.
                        let size = BBPackSlotMark.size
                        let x = min(max(1.5 + inner * tick.position - size.width / 2, 0), box.size.width - size.width)
                        BBPackSlotMark(lit: tick.hit).offset(x: x, y: (12 - size.height) / 2)
                    }
                }
            }
        }
        .frame(height: 12)
    }
}

/// One card of today's pack on the rail: an empty dashed slot, or a small lit card (lime, 2 pt ink, an ink spark,
/// tilted −8°) once that card is in the pack. Becoming lit plays a short "lands in the pack" punch.
struct BBPackSlotMark: View {
    static let size = CGSize(width: 12, height: 16)
    let lit: Bool
    @BBReduceMotion private var reduceMotion
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 2.5)
        ZStack {
            if lit {
                shape.fill(BBColor.ink).offset(x: 1.5, y: 1.5)
                shape.fill(BBColor.lime)
                shape.strokeBorder(BBColor.ink, lineWidth: 2)
                BBSpark().fill(BBColor.ink).frame(width: 6, height: 6)
            } else {
                shape.fill(Color(bbRGB: 0x1C1C24))
                shape.strokeBorder(Color(bbRGB: 0x6B6C7A), style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 2]))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .rotationEffect(.degrees(lit ? -8 : 0))
        .keyframeAnimator(initialValue: CGFloat(1), trigger: lit) { view, scale in
            view.scaleEffect(scale)
        } keyframes: { _ in
            if lit && !reduceMotion {
                // Drops in big, overshoots small, settles: the deck's landing punch, scaled to a 16 pt mark.
                CubicKeyframe(1.9, duration: 0.01)
                SpringKeyframe(0.85, duration: 0.2, spring: .init(response: 0.2, dampingRatio: 0.7))
                SpringKeyframe(1, duration: 0.24, spring: .init(response: 0.34, dampingRatio: 0.62))
            } else {
                LinearKeyframe(1, duration: 0.01)
            }
        }
        .animation(BBMotion.entrance(reduceMotion: reduceMotion), value: lit)
        .accessibilityHidden(true)
    }
}

/// The pack at the left of the progress strip: the wrapper art with a small sticker counting the cards inside (none
/// at zero). From the lock (`secured`) the sticker turns lime with a check: the pack is yours. The sticker punches in
/// and the wrapper jolts whenever a card lands (Reduce Motion: a fade and an opacity pulse).
public struct BBPackMeter: View {
    let image: Image
    let count: Int
    let secured: Bool
    let size: CGFloat
    @BBReduceMotion private var reduceMotion
    /// `image` is the pack art; `count` the cards in today's pack (0–3).
    public init(image: Image, count: Int, secured: Bool, size: CGFloat = 34) {
        self.image = image; self.count = count; self.secured = secured; self.size = size
    }
    public var body: some View {
        image.resizable().scaledToFit().frame(width: size, height: size)
            .bbShake(trigger: count)
            .overlay(alignment: .bottomTrailing) {
                if count > 0 {
                    badge.fixedSize().offset(x: 7, y: 4)
                        .transition(BBMotion.transition(reduceMotion: reduceMotion))
                        .id("\(count)-\(secured)")
                }
            }
            .animation(BBMotion.entrance(reduceMotion: reduceMotion), value: count)
            .animation(BBMotion.entrance(reduceMotion: reduceMotion), value: secured)
            .accessibilityHidden(true)
    }

    // A `.sticker` in miniature: 2 pt ink border, 1.5 1.5 ink drop, −5°; paper while the pack can still be lost,
    // lime with a check once it is locked in.
    private var badge: some View {
        HStack(spacing: 1.5) {
            if secured { BBIcon(.check, size: 9, stroke: 4.2) }
            Text(verbatim: String(count)).font(BBFont.face(.barlow(800), 11.5)).monospacedDigit()
        }
        .foregroundStyle(BBColor.ink)
        .padding(.horizontal, secured ? 4 : 4.5).frame(minWidth: 17, minHeight: 16)
        .bbBox(4, fill: secured ? BBColor.lime : BBColor.paper, border: BBColor.ink, width: 2,
               shadow: CGSize(width: 1.5, height: 1.5))
        .rotationEffect(.degrees(-5))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// `repeating-linear-gradient(-45deg, lime 0 7px, #94CF00 7px 14px)`, phase-exact to CSS: positions run from the
/// bottom-right corner towards the top-left along the gradient line through the box centre.
struct BBStripes: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height, k = sqrt(0.5)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(BBColor.lime))
            let length = (w + h) * k, centre = (w + h) / 2
            // p(x, y) = length/2 - k * ((x + y) - centre); a band boundary at p is the line x + y = s(p).
            func s(_ p: CGFloat) -> CGFloat { centre + (length / 2 - p) / k }
            var band = 0
            while 14 * CGFloat(band) < length + 14 {
                let s1 = s(14 * CGFloat(band) + 7), s2 = s(14 * CGFloat(band) + 14)
                var path = Path()
                path.addLines([CGPoint(x: s2, y: 0), CGPoint(x: s1, y: 0), CGPoint(x: s1 - h, y: h), CGPoint(x: s2 - h, y: h)])
                path.closeSubpath()
                context.fill(path, with: .color(Color(bbRGB: 0x94CF00)))
                band += 1
            }
        }
    }
}

// MARK: - .hero

/// `.hero`: the full-width exercise picture on paper. The art is drawn at 103 % width and height, 1.5 % left of
/// the edge and top-aligned (`object-fit: cover; object-position: 50% 0`), clipped, over a 3 pt ink bottom rule.
/// Overlays (sound word, cue, tally, stamp) go in `overlay`, positioned in the hero's coordinate space.
public struct BBHero<Overlay: View>: View {
    let image: Image
    let aspect: CGFloat
    let drifts: Bool
    let overlay: Overlay
    @State private var drift = false
    /// `aspect` is width / height of the panel including its bottom rule (1536 / 1024 in the prototype).
    /// `drifts` runs the prototype's slow 9 s pan-and-zoom (`@keyframes drift`); pass false for Reduce Motion.
    public init(_ image: Image, aspect: CGFloat = 1.5, drifts: Bool = false, @ViewBuilder overlay: () -> Overlay) {
        self.image = image; self.aspect = aspect; self.drifts = drifts; self.overlay = overlay()
    }
    public var body: some View {
        GeometryReader { box in
            let w = box.size.width, h = box.size.height - 3
            let iw = w * 1.03, ih = max(h * 1.03, w * 1.03 / aspect)
            ZStack(alignment: .topLeading) {
                BBColor.paper
                image.resizable().aspectRatio(contentMode: .fill)
                    .frame(width: iw, height: ih, alignment: .top)
                    .scaleEffect(drifts && drift ? 1.025 : 1, anchor: .top)
                    .offset(x: drifts ? iw * (drift ? 0.01 : -0.01) : 0, y: drifts ? ih * (drift ? -0.005 : 0.005) : 0)
                    .offset(x: -w * 0.015)
                    .frame(width: w, height: h, alignment: .topLeading).clipped()
                overlay.frame(width: w, height: h, alignment: .topLeading)
            }
            .frame(width: w, height: h).clipped()
            .overlay(alignment: .bottom) { BBColor.ink.frame(height: 3).offset(y: 3) }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .onAppear {
            guard drifts else { return }
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { drift = true }
        }
    }
}

// MARK: - .cue

/// `.cue`: the coach's blue marker scribble with a hand-drawn arrow (Permanent Marker 21, line-height .95,
/// 2 pt paper halo, rotated 5°). Lines are drawn one per row like the prototype's `<br>`.
public struct BBCue: View {
    let lines: [String]
    /// Pass already localized, uppercased lines.
    public init(lines: [String]) { self.lines = lines }
    public var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                halo(Text(verbatim: line)).frame(height: 19.95)
            }
        }
        .font(BBFont.face(.marker, 21)).foregroundStyle(BBColor.marker)
        .multilineTextAlignment(.center).fixedSize()
        .overlay(alignment: .topTrailing) {
            Canvas { context, _ in
                var a = Path(); a.move(to: .init(x: 58, y: 4))
                a.addCurve(to: .init(x: 10, y: 34), control1: .init(x: 44, y: 6), control2: .init(x: 26, y: 14))
                var b = Path(); b.move(to: .init(x: 8, y: 20)); b.addLine(to: .init(x: 9, y: 36)); b.addLine(to: .init(x: 24, y: 31))
                let style = StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round)
                context.stroke(a, with: .color(BBColor.marker), style: style)
                context.stroke(b, with: .color(BBColor.marker), style: style)
            }
            .frame(width: 62, height: 44).offset(x: -44, y: 40).allowsHitTesting(false)
        }
        .rotationEffect(.degrees(5))
        .accessibilityHidden(true)
    }
    private func halo(_ text: Text) -> some View {
        text.background {
            ZStack {
                ForEach(0..<6) { i in
                    let o = [(2.0, 0.0), (-2.0, 0.0), (0.0, 2.0), (0.0, -2.0), (2.0, 2.0), (-2.0, -2.0)][i]
                    text.foregroundStyle(BBColor.paper).offset(x: o.0, y: o.1)
                }
            }
        }
    }
}

// MARK: - .tally

/// `.tally`: a paper tag on the picture with one marker stroke per finished set, then the count.
public struct BBTally: View {
    let done: Int
    let total: Int
    let label: Text
    /// `label` is the localized "2 OF 4" or "DONE" text.
    public init(done: Int, total: Int, label: Text) { self.done = done; self.total = total; self.label = label }
    public var body: some View {
        HStack(spacing: 7) {
            Canvas { context, _ in
                for i in 0..<max(total, 1) {
                    let x = 5 + CGFloat(i) * 9.5
                    var p = Path(); p.move(to: .init(x: x, y: 3)); p.addLine(to: .init(x: x + 1.2, y: 21.2))
                    if i < done {
                        context.stroke(p, with: .color(BBColor.ink), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
                    } else {
                        context.stroke(p, with: .color(BBColor.ink.opacity(0.22)),
                                       style: StrokeStyle(lineWidth: 3.6, lineCap: .round, dash: [1, 6]))
                    }
                }
            }
            .frame(width: max(46, 9.5 * CGFloat(total) + 8), height: 24)
            label.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(1.3)
                .textCase(.uppercase).foregroundStyle(BBColor.ink).lineLimit(1).fixedSize()
        }
        .padding(.leading, 8 + 2.5).padding(.trailing, 9 + 2.5).padding(.vertical, 3 + 2.5)
        .bbBox(0, fill: BBColor.paper, border: BBColor.ink, width: 2.5, shadow: CGSize(width: 3, height: 3))
        .rotationEffect(.degrees(-2))
    }
}

// MARK: - table.sets

/// `table.sets` column grid: SET, LAST, weight, REPS, tick. Widths are the prototype's auto-layout result
/// (51.7 / 69.7 / 95.7 / 69.8 / 57 of 344 pt) as fractions; each cell is centered in its column.
public struct BBSetsColumns: Layout {
    public static let fractions: [CGFloat] = [51.7, 69.7, 95.7, 69.8, 57].map { $0 / 344 }
    let height: CGFloat?
    /// `height` fixes the row height (40 for set rows); nil sizes to the tallest cell (the heading row).
    public init(height: CGFloat? = nil) { self.height = height }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 344
        let tallest = zip(subviews, Self.fractions).map { $0.sizeThatFits(.init(width: width * $1, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height ?? tallest)
    }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, fraction) in zip(subviews, Self.fractions) {
            let w = bounds.width * fraction
            view.place(at: CGPoint(x: x + w / 2, y: bounds.midY), anchor: .center,
                       proposal: .init(width: w, height: nil))
            x += w
        }
    }
}

/// `.badge`: set number chip (34 × 30, `#23232C`, Mono 800 14); `.badge.w` is the yellow WARM chip (40 wide,
/// Barlow 800 11, tracking .06em).
public struct BBBadge: View {
    let text: Text
    let warm: Bool
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    public init(_ text: Text, warm: Bool = false) { self.text = text; self.warm = warm }
    public var body: some View {
        text.font(warm ? BBFont.face(.barlow(800), 11, relativeTo: .caption) : BBFont.face(.mono(800), 14))
            .tracking(warm ? 0.66 : 0).textCase(.uppercase).lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(warm ? BBColor.ink : BBColor.text)
            .frame(width: (warm ? 40 : 34) * scale, height: 30 * scale)
            .bbBox(8, fill: warm ? BBColor.yellow : BBColor.chip)
    }
}

/// `.cell`: a boxed number field (74 × 36, or 54 × 36 for `.sm`), Mono 800 17.
public struct BBCell: View {
    /// `.cell` default, `.lime` (a logged PR), `.act` (the field to type next), `.dim` (a later set).
    public enum Tone { case normal, lime, active, dim }
    let text: Text
    let tone: Tone
    let small: Bool
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    public init(_ text: Text, tone: Tone = .normal, small: Bool = false) {
        self.text = text; self.tone = tone; self.small = small
    }
    public var body: some View {
        text.font(BBFont.face(.mono(800), 17)).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(tone == .active ? BBColor.ink : tone == .lime ? BBColor.lime : tone == .dim ? BBColor.dim : BBColor.text)
            .padding(.horizontal, 3)
            .frame(width: (small ? 54 : 74) * scale, height: 36 * scale)
            .bbBox(10, fill: tone == .active ? .white : Color(bbRGB: 0x0D0D11),
                   border: tone == .active ? .white : Color(bbRGB: 0x2C2C37), width: 1.5)
    }
}

/// `.done`: the tick key. Logged = lime with a 2.5 pt ink border and a 3 pt hard shadow; `.todo` = outline only;
/// `.missed` (designed) = outline with a coral dash.
public struct BBDone: View {
    public enum State { case logged, todo, missed }
    let state: State
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    public init(_ state: State) { self.state = state }
    public var body: some View {
        let logged = state == .logged
        BBIcon(state == .missed ? .minus : .check, stroke: logged ? 3.4 : 3)
            .foregroundStyle(logged ? BBColor.ink : state == .missed ? BBColor.coral : Color(bbRGB: 0x55566A))
            .frame(width: 42 * scale, height: 36 * scale)
            .bbBox(10, fill: logged ? BBColor.lime : .clear, border: logged ? BBColor.ink : Color(bbRGB: 0x3A3B48),
                   width: logged ? 2.5 : 2, shadow: logged ? CGSize(width: 0, height: 3) : .zero, shadowColor: .black)
    }
}

public extension View {
    /// `tr.cur`: the active set row (fill `#1A2203`, 2 pt lime border, radius 12).
    func bbCurrentRow(_ active: Bool) -> some View {
        background {
            if active {
                RoundedRectangle(cornerRadius: 12).fill(Color(bbRGB: 0x1A2203))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(BBColor.lime, lineWidth: 2) }
            }
        }
    }
}

// MARK: - .note

/// `.note`: a yellow marker slip (Permanent Marker 13, padding 3 9 4, rotated −1.5°, 2 3 hard shadow).
/// `empty` (designed) is the dashed outline shown before a note is pinned.
public struct BBNote: View {
    let text: Text
    let empty: Bool
    public init(_ text: Text, empty: Bool = false) { self.text = text; self.empty = empty }
    public var body: some View {
        text.font(BBFont.face(.marker, 13, relativeTo: .footnote)).lineLimit(1)
            .foregroundStyle(empty ? BBColor.yellow : BBColor.ink)
            .padding(.horizontal, 9).padding(.top, 3).padding(.bottom, 4)
            .bbBox(0, fill: empty ? .clear : BBColor.yellow, border: empty ? BBColor.yellow.opacity(0.7) : nil,
                   width: empty ? 1.5 : 0, dash: empty ? [4, 3] : nil,
                   shadow: empty ? .zero : CGSize(width: 2, height: 3), shadowColor: .black)
            .rotationEffect(.degrees(-1.5))
    }
}

// MARK: - .plates / .pl

/// `.plates`: the plate-loading strip (border 2 `#5C4D00`, fill `#171407`, radius 14) with a yellow caption
/// and the plates for one side.
public struct BBPlates<Plates: View>: View {
    let caption: Text
    let plates: Plates
    public init(caption: Text, @ViewBuilder plates: () -> Plates) { self.caption = caption; self.plates = plates() }
    public var body: some View {
        HStack(spacing: 7) {
            caption.font(BBFont.face(.barlow(800), 13, relativeTo: .footnote)).tracking(1.04).textCase(.uppercase)
                .foregroundStyle(BBColor.yellow).lineLimit(2)
            Spacer(minLength: 0)
            plates
        }
        .padding(.horizontal, 12 + 2).padding(.vertical, 6 + 2).frame(minHeight: 44)
        .bbBox(14, fill: Color(bbRGB: 0x171407), border: Color(bbRGB: 0x5C4D00), width: 2)
    }
}

/// `.pl`: one plate chip (Mono 800 12, padding 4 8, radius 7, 2 pt ink border).
public struct BBPlate: View {
    let text: Text
    let color: Color
    let ink: Color
    public init(_ text: Text, color: Color, ink: Color = .white) { self.text = text; self.color = color; self.ink = ink }
    public var body: some View {
        text.font(BBFont.face(.mono(800), 12, relativeTo: .caption)).foregroundStyle(ink)
            .padding(.horizontal, 8 + 2).padding(.vertical, 4 + 2).frame(minHeight: 28)
            .bbBox(7, fill: color, border: BBColor.ink, width: 2)
    }
}

// MARK: - .restbar (TASK-027: the workout clock)

/// The workout clock's looks (`b11_clock_states.html`, column B). One idea per look: REST is the fuse, SET is calm,
/// LATE is the lean.
public enum BBClockLook: Equatable, Sendable {
    /// Lime, counting the rest down; the fuse burns along the lower edge.
    case rest
    /// The bell at the rest's end: the bar flashes solid lime once, ink digits, no word.
    case flash
    /// Paper white, counting down the time this set should take; a plain strip, nothing moves.
    case set
    /// Yellow "RUNNING LATE", "+m:ss" from the set's end (also the CHILL tier from then on).
    case runningLate
    /// Red "LATE", "+m:ss", the digits lean about 9°.
    case late
    /// Dashed grey "PAUSED · TAP TO RESUME".
    case paused

    var border: Color {
        switch self {
        case .rest, .flash: BBColor.lime
        case .set: BBColor.ghostLine
        case .runningLate: BBColor.yellow
        case .late: BBColor.red
        case .paused: Color(bbRGB: 0x55566A)
        }
    }
    var fill: Color {
        switch self {
        case .rest: Color(bbRGB: 0x151A05)
        case .flash: BBColor.lime
        case .set: Color(bbRGB: 0x131318)
        case .runningLate: Color(bbRGB: 0x1A1605)
        case .late: Color(bbRGB: 0x220707)
        case .paused: Color(bbRGB: 0x101014)
        }
    }
    var digits: Color {
        switch self {
        case .rest: BBColor.lime
        case .flash: BBColor.ink
        case .set: BBColor.paper
        case .runningLate: BBColor.yellow
        case .late: BBColor.red
        case .paused: BBColor.dim
        }
    }
}

/// The fuse / strip along the bar's lower inside edge: how much is left (1 … 0).
public struct BBClockStrip: Equatable, Sendable {
    public var left: Double
    /// The burning spark at the end (REST only).
    public var spark: Bool
    public init(left: Double, spark: Bool) { self.left = left; self.spark = spark }
}

/// `.restbar`: the pinned workout clock under the logger, 72 pt high, 2.5 pt border, radius 18. The −15 / +15 keys
/// keep their places in every look (hidden outside REST) so the digits never move sideways.
public struct BBRestBar<Less: View, Clock: View, More: View>: View {
    let look: BBClockLook
    let strip: BBClockStrip?
    let showsKeys: Bool
    let less: Less
    let clock: Clock
    let more: More
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Supply the keys as Buttons labelled with `BBRestKey.adjust(_:)` and the clock with `BBRestKey.clock(…)`.
    public init(look: BBClockLook, strip: BBClockStrip? = nil, showsKeys: Bool, @ViewBuilder less: () -> Less,
                @ViewBuilder clock: () -> Clock, @ViewBuilder more: () -> More) {
        self.look = look; self.strip = strip; self.showsKeys = showsKeys
        self.less = less(); self.clock = clock(); self.more = more()
    }
    public var body: some View {
        HStack(spacing: 8) {
            less.frame(width: 58 * scale).opacity(showsKeys ? 1 : 0).allowsHitTesting(showsKeys)
                .accessibilityHidden(!showsKeys)
            clock.frame(maxWidth: .infinity)
            more.frame(width: 58 * scale).opacity(showsKeys ? 1 : 0).allowsHitTesting(showsKeys)
                .accessibilityHidden(!showsKeys)
        }
        .padding(.horizontal, 10 + 2.5)
        .frame(maxWidth: .infinity, minHeight: 72 * scale)
        .overlay(alignment: .bottom) {
            if let strip { ClockStrip(look: look, strip: strip, live: !reduceMotion).padding(.horizontal, 12 + 2.5).padding(.bottom, 6 + 2.5) }
        }
        .bbBox(18, fill: look.fill, border: look.border, width: 2.5, dash: look == .paused ? [7, 5] : nil)
    }
}

/// The 5 pt strip: lime with a hand-drawn white-and-yellow spark at its burning end (REST), plain paper (SET).
private struct ClockStrip: View {
    let look: BBClockLook
    let strip: BBClockStrip
    let live: Bool
    var body: some View {
        GeometryReader { box in
            let w = box.size.width * min(1, max(0, strip.left))
            ZStack(alignment: .leading) {
                Capsule().fill(look == .set ? Color(bbRGB: 0x2C2C36) : Color(bbRGB: 0x2B3016))
                Capsule().fill(look == .set ? BBColor.paper : BBColor.lime).frame(width: w)
                    .animation(live ? .linear(duration: 1) : nil, value: strip.left)
                if strip.spark {
                    ClockSpark(live: live).frame(width: 20, height: 20).position(x: w, y: 2.5)
                        .animation(live ? .linear(duration: 1) : nil, value: strip.left)
                }
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

/// The fuse's spark: three hand-drawn frames flickering (Reduce Motion: the first frame, still).
private struct ClockSpark: View {
    let live: Bool
    var body: some View {
        if live {
            TimelineView(.periodic(from: .now, by: 0.11)) { context in
                frame(Int(context.date.timeIntervalSinceReferenceDate / 0.11) % 3)
            }
        } else {
            frame(0)
        }
    }
    private func frame(_ k: Int) -> some View {
        let star = SparkShape(frame: k)
        return ZStack {
            star.fill(Color.white)
            star.fill(BBColor.yellow).padding(5)
        }
        .rotationEffect(.degrees([0, 14, -9][k]))
        .scaleEffect([1, 0.86, 1.08][k])
    }
}

/// A 12-point comic spark; each frame pulls its points a little differently.
private struct SparkShape: Shape {
    let frame: Int
    func path(in rect: CGRect) -> Path {
        // The mock-up's polygon (`.spark` clip-path), with per-frame jitter on the long points.
        let base: [(CGFloat, CGFloat)] = [(0.5, 0), (0.6, 0.34), (0.96, 0.22), (0.7, 0.5), (1, 0.7), (0.63, 0.66),
                                          (0.58, 1), (0.44, 0.68), (0.08, 0.86), (0.3, 0.54), (0, 0.36), (0.38, 0.36)]
        let jitter: [[CGFloat]] = [[0, 0, 0, 0, 0, 0], [0.06, -0.04, 0.05, 0.03, -0.05, 0.04], [-0.04, 0.05, -0.03, 0.06, 0.04, -0.05]]
        var p = Path()
        for (i, point) in base.enumerated() {
            var (x, y) = point
            if i % 2 == 0 {
                let j = jitter[frame % 3][i / 2]
                x = 0.5 + (x - 0.5) * (1 + j * 2); y = 0.5 + (y - 0.5) * (1 + j * 2)
            }
            let pt = CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

public enum BBRestKey {
    /// `.adj`: a 40 pt key (`#23232C`, radius 10, Mono 800 13).
    public static func adjust(_ text: Text) -> some View {
        AdjustKey(text: text)
    }
    /// The clock's face: a small tag over the 46 pt Anton digits with a 3 pt solid black offset shadow. `tick`
    /// changes once a second (the digits roll); `pop` > 0 pops them on each tick (1: the last 10 s, 2: the last 3 s).
    public static func clock(look: BBClockLook, tag: Text, time: Text, tick: Int = 0, pop: Int = 0, shake: Int = 0)
        -> some View {
        ClockFace(look: look, tag: tag, time: time, tick: tick, pop: pop, shake: shake)
    }
}

private struct AdjustKey: View {
    let text: Text
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    var body: some View {
        text.font(BBFont.face(.mono(800), 13, relativeTo: .footnote)).foregroundStyle(BBColor.text).lineLimit(1)
            .frame(maxWidth: .infinity).frame(height: 40 * scale).bbBox(10, fill: BBColor.chip)
            .contentShape(Rectangle().inset(by: -4))
    }
}

private struct ClockFace: View {
    let look: BBClockLook
    let tag: Text
    let time: Text
    let tick: Int
    let pop: Int
    let shake: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var digitTrimTop: CGFloat = 13
    @ScaledMetric(relativeTo: .title) private var digitTrimBottom: CGFloat = 13

    var body: some View {
        VStack(spacing: look == .rest ? -3 : look == .paused ? 0 : 1) {
            tagView
            if look == .paused {
                time.font(BBFont.face(.barlow(800), 22, relativeTo: .title3)).tracking(22 * 0.14).textCase(.uppercase)
                    .foregroundStyle(look.digits).frame(height: 33)
            } else {
                digits
            }
        }
        .lineLimit(1).frame(maxWidth: .infinity).contentShape(Rectangle())
    }

    @ViewBuilder private var tagView: some View {
        let label = tag.font(BBFont.face(.barlow(800), 11, relativeTo: .caption)).tracking(11 * 0.14).textCase(.uppercase)
        switch look {
        case .rest:
            label.foregroundStyle(BBColor.lime).frame(height: 15)
        default:
            label.foregroundStyle(look == .flash ? BBColor.lime : look == .paused ? BBColor.paper : BBColor.ink)
                .padding(.horizontal, 7).padding(.top, 1).padding(.bottom, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(tagFill))
                .frame(height: 15)
        }
    }
    private var tagFill: Color {
        switch look {
        case .flash: BBColor.ink
        case .set: BBColor.paper
        case .runningLate: BBColor.yellow
        case .late: BBColor.red
        case .paused: Color(bbRGB: 0x3A3B48)
        case .rest: .clear
        }
    }

    private var digits: some View {
        time.font(BBFont.face(.anton, 46, relativeTo: .title)).tracking(46 * 0.03).monospacedDigit()
            .foregroundStyle(look.digits)
            .background(alignment: .center) {
                // The solid 3 pt offset shadow (never on the flash, whose digits are ink on lime).
                if look != .flash {
                    time.font(BBFont.face(.anton, 46, relativeTo: .title)).tracking(46 * 0.03).monospacedDigit()
                        .foregroundStyle(Color.black).offset(x: 3, y: 3)
                }
            }
            // Each digit changes with a quick vertical roll (Reduce Motion: none).
            .contentTransition(reduceMotion ? .identity : .numericText(countsDown: look == .rest || look == .set))
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: tick)
            // LATE leans the digits about 9° (a slant, in every motion setting: it is the look, not a motion).
            .transformEffect(look == .late ? CGAffineTransform(a: 1, b: 0, c: -0.158, d: 1, tx: 5, ty: 0) : .identity)
            .fixedSize()
            // Anton's line box is far taller than its digits: keep the ink, drop the empty ascent and descent so the
            // bar keeps its 72 pt.
            .padding(.top, -digitTrimTop).padding(.bottom, -digitTrimBottom)
            .keyframeAnimator(initialValue: 1.0, trigger: reduceMotion || pop == 0 ? 0 : tick) { view, k in
                view.scaleEffect(k)
            } keyframes: { _ in
                SpringKeyframe(pop >= 2 ? 1.16 : 1.08, duration: 0.08, spring: .snappy)
                SpringKeyframe(1, duration: 0.22)
            }
            .bbShake(trigger: reduceMotion ? 0 : shake)
    }
}

// MARK: - .next and .bail

/// `.next`: "NEXT UP · Hip thrust" preview line (Barlow 700 13.5, tracking .04em, dim; the name `#E6E6EC`).
public struct BBNextUp: View {
    let label: Text
    let name: Text
    public init(label: Text, name: Text) { self.label = label; self.name = name }
    public var body: some View {
        HStack(spacing: 8) {
            label.textCase(.uppercase).foregroundStyle(BBColor.dim)
            name.foregroundStyle(BBColor.bright)
            BBIcon(.arrow, size: 16, stroke: 2.6).foregroundStyle(BBColor.lime)
        }
        .bbFont(.barlow(700), 13.5, relativeTo: .footnote).tracking(0.54).lineLimit(1)
        .padding(.horizontal, 4)
    }
}

/// `.bail`: the quiet "Not feeling right? End early…" line under the rest bar (Barlow 600; 13.5 in the logger,
/// 13 on the cardio page).
public struct BBBail: View {
    let lead: Text
    let link: Text
    let size: CGFloat
    public init(lead: Text, link: Text, size: CGFloat = 13.5) { self.lead = lead; self.link = link; self.size = size }
    public var body: some View {
        (lead.foregroundColor(BBColor.mute) + Text(verbatim: " ") + link.foregroundColor(BBColor.steel).underline())
            .bbFont(.barlow(600), size, relativeTo: .footnote).multilineTextAlignment(.center)
    }
}

// MARK: - .lhead clock

/// `.lhead .t`: workout clock (Mono 800 20) over its summary (Barlow 600, tracking .03em, dim; 13.5 in the logger,
/// 13 on the cardio page).
public struct BBWorkoutClock: View {
    let time: Text
    let summary: Text
    let summarySize: CGFloat
    public init(time: Text, summary: Text, summarySize: CGFloat = 13.5) {
        self.time = time; self.summary = summary; self.summarySize = summarySize
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // line-height: 1 — the glyphs overflow a 20 pt line box evenly, as in CSS
            time.font(BBFont.face(.mono(800), 20, relativeTo: .title3)).monospacedDigit().foregroundStyle(BBColor.text)
                .frame(height: 20)
            summary.bbFont(.barlow(600), summarySize, relativeTo: .footnote).tracking(summarySize * 0.03)
                // 0.72: the top bar gained the speaker key (2026-11-28); a long Spanish summary shrinks before it is cut.
                .foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.72).padding(.top, 2)
        }
    }
}
