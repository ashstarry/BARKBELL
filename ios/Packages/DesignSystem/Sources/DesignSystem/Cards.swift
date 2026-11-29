// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
#if os(iOS)
import CoreMotion
#endif

/// The frame material associated with each card star rank.
public enum BBCardTier: Int, CaseIterable {
    case bronze = 1, silver, holoGold
    var colors: [Color] {
        switch self {
        case .bronze: return [0xE0A064, 0x8A5424, 0xD08A4A].map(Color.init(bbRGB:))
        case .silver: return [0xF4F6FA, 0x8B93A1, 0xE6EAF0].map(Color.init(bbRGB:))
        case .holoGold: return [0xFFE27A, 0xFF9DE2, 0x7AF0FF, 0xB8FF00, 0xFFD400].map(Color.init(bbRGB:))
        }
    }
    /// The CSS gradient stops (`.tcg.bronze`, `.silver`, `.gold`).
    var stops: [Gradient.Stop] {
        switch self {
        case .bronze: return [.init(color: Color(bbRGB: 0xE0A064), location: 0), .init(color: Color(bbRGB: 0x8A5424), location: 0.55),
                              .init(color: Color(bbRGB: 0xD08A4A), location: 1)]
        case .silver: return [.init(color: Color(bbRGB: 0xF4F6FA), location: 0), .init(color: Color(bbRGB: 0x8B93A1), location: 0.5),
                              .init(color: Color(bbRGB: 0xE6EAF0), location: 1)]
        case .holoGold: return [.init(color: Color(bbRGB: 0xFFE27A), location: 0), .init(color: Color(bbRGB: 0xFF9DE2), location: 0.3),
                                .init(color: Color(bbRGB: 0x7AF0FF), location: 0.55), .init(color: Color(bbRGB: 0xB8FF00), location: 0.78),
                                .init(color: Color(bbRGB: 0xFFD400), location: 1)]
        }
    }
}

struct FoilTilt: Equatable {
    let x: Double
    let y: Double
    init(x: Double = 0, y: Double = 0) {
        self.x = x.isFinite ? min(1, max(-1, x)) : 0
        self.y = y.isFinite ? min(1, max(-1, y)) : 0
    }
    var start: UnitPoint { .init(x: 0.15 + 0.4 * x, y: 0.1 + 0.4 * y) }
    var end: UnitPoint { .init(x: 0.85 + 0.4 * x, y: 0.9 + 0.4 * y) }
}

#if os(iOS)
/// Visible foil cards share a single motion stream. The last reader stops the sensor.
@MainActor private final class FoilMotion: ObservableObject {
    private let manager = CMMotionManager()
    private var readers = 0
    @Published private(set) var tilt = FoilTilt()
    /// False in the simulator and on hardware without motion sensors.
    var available: Bool { manager.isDeviceMotionAvailable }

    func enter() {
        readers += 1
        guard readers == 1, manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 1 / 24
        manager.startDeviceMotionUpdates(to: .main) { [weak self] sample, _ in
            guard let vector = sample?.gravity else { return }
            self?.tilt = FoilTilt(x: vector.x, y: vector.y)
        }
    }
    func leave() {
        readers = max(0, readers - 1)
        if readers == 0 {
            manager.stopDeviceMotionUpdates()
            tilt = FoilTilt()
        }
    }
}

private struct FoilScopeKey: EnvironmentKey {
    static var defaultValue: FoilMotion? { nil }
}

private extension EnvironmentValues {
    var foilMotion: FoilMotion? {
        get { self[FoilScopeKey.self] }
        set { self[FoilScopeKey.self] = newValue }
    }
}

private struct FoilScope: ViewModifier {
    @StateObject private var motion = FoilMotion()
    func body(content: Content) -> some View {
        content.environment(\.foilMotion, motion)
    }
}

private struct MovingFoil<Content: View>: View {
    @ObservedObject var motion: FoilMotion
    var autoSweep = false
    let content: (FoilTilt) -> Content
    var body: some View {
        Group {
            if autoSweep && !motion.available {
                // No sensor (simulator): a gentle sweep so the holo still reads as holo.
                TimelineView(.animation(minimumInterval: 1 / 30)) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    content(FoilTilt(x: sin(t * 2 * .pi / 3.4) * 0.9, y: cos(t * 2 * .pi / 5.1) * 0.4))
                }
            } else {
                content(motion.tilt)
            }
        }
        .onAppear { motion.enter() }.onDisappear { motion.leave() }
    }
}
#endif

public extension View {
    /// Installs one motion coordinator for a screen, binder, or app window.
    /// The sensor runs only while this hierarchy has at least one visible foil frame.
    @ViewBuilder func bbFoilMotionScope() -> some View {
        #if os(iOS)
        modifier(FoilScope())
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct StandaloneFoil<Content: View>: View {
    @StateObject private var motion = FoilMotion()
    let autoSweep: Bool
    let content: (FoilTilt) -> Content
    var body: some View { MovingFoil(motion: motion, autoSweep: autoSweep, content: content) }
}

private struct FoilFrameSurface<Content: View>: View {
    @Environment(\.foilMotion) private var motion
    let autoSweep: Bool
    let content: (FoilTilt) -> Content

    var body: some View {
        if let motion {
            MovingFoil(motion: motion, autoSweep: autoSweep, content: content)
        } else {
            // A single card outside a binder owns its coordinator for its lifetime.
            StandaloneFoil(autoSweep: autoSweep, content: content)
        }
    }
}
#endif

/// `.tcg`: tiered card frame for caller-supplied art. 2.5 pt ink border, `padding` (CSS 3, the star-up hero 5) of
/// bronze / silver / holo-gold gradient (135°), art clipped to radius 5 with its own 2 pt ink border, outer radius 10,
/// hard `shadow` (CSS 4 5; binder tiles 3 4, the pack's front card 7 8, the star-up hero 9 10). Holo gold and foil
/// prints carry the `.holo` band, which follows device tilt (and auto-sweeps inside effect stages without motion).
public struct BBCardFrame<Content: View>: View {
    let tier: BBCardTier
    let isFoil: Bool
    let padding: CGFloat
    let shadow: CGSize
    let art: Content
    @BBReduceMotion private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.bbHoloAutoSweep) private var autoSweep

    /// Apply aspect ratio or a frame to this component to determine the card's dimensions.
    public init(_ tier: BBCardTier, isFoil: Bool = false, padding: CGFloat = 3, shadow: CGSize = CGSize(width: 4, height: 5),
                @ViewBuilder content: () -> Content) {
        self.tier = tier; self.isFoil = isFoil; self.padding = padding; self.shadow = shadow; self.art = content()
    }
    private var holo: Bool { tier == .holoGold || isFoil }
    public var body: some View {
        #if os(iOS)
        if holo && !reduceMotion && scenePhase == .active {
            FoilFrameSurface(autoSweep: autoSweep) { draw(tilt: $0) }
        } else {
            draw(tilt: FoilTilt())
        }
        #else
        draw(tilt: FoilTilt())
        #endif
    }

    private func draw(tilt: FoilTilt) -> some View {
        let inner = RoundedRectangle(cornerRadius: 5)
        let frame = RoundedRectangle(cornerRadius: 10)
        let border: CGFloat = 2.5
        return art
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(inner)
            .overlay(inner.strokeBorder(BBColor.ink, lineWidth: 2))
            .overlay { if holo { BBHoloBand(phase: tilt.x).clipShape(inner) } }
            .padding(padding + border)
            .background(frame.fill(LinearGradient(stops: tier.stops, startPoint: tilt.start, endPoint: tilt.end)))
            .overlay(frame.strokeBorder(BBColor.ink, lineWidth: border))
            .background(frame.fill(BBColor.ink).offset(x: shadow.width, y: shadow.height))
    }
}

/// `.stars`: the rank badge in a card's top-left corner (system font 700, 1 pt tracking, ink chip, yellow stars,
/// radius 6). CSS sizes: 13 pt (padding 3 5 4 6), the pack's front card 16 pt (4 7 5), the star-up hero 19 pt (5 8 6).
public struct BBCardStars: View {
    let count: Int
    let size: CGFloat
    public init(_ count: Int, size: CGFloat = 13) { self.count = max(0, min(3, count)); self.size = size }
    public var body: some View {
        let pad: (CGFloat, CGFloat, CGFloat, CGFloat) = size >= 19 ? (5, 8, 6, 8) : size >= 16 ? (4, 7, 5, 7) : (3, 6, 4, 5)
        Text(verbatim: String(repeating: "\u{2605}", count: count))
            .font(.system(size: size, weight: .bold)).tracking(1)
            .foregroundStyle(BBColor.yellow)
            .frame(height: size)
            .padding(.top, pad.0).padding(.leading, pad.1).padding(.bottom, pad.2).padding(.trailing, pad.3)
            .background(BBColor.ink, in: RoundedRectangle(cornerRadius: 6))
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// `.pip`: miniature deck card in the workout pack strip (25 × 34, radius 5, 2 pt ink border). Live: full colour
/// with a 2 pt lime ring and a soft lime glow; waiting: 45 % opacity, greyscale, 1.5 pt `#3A3B48` ring.
public struct BBCardPip<Content: View>: View {
    let isActive: Bool
    let label: Text
    let content: Content

    /// Supply a localized description of the card and its current state.
    public init(isActive: Bool, label: Text, @ViewBuilder content: () -> Content) {
        self.isActive = isActive; self.label = label; self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: BBMetric.Radius.pip)
        content.frame(width: 21, height: 30).clipped()
            .grayscale(isActive ? 0 : 1)
            .padding(2).background(BBColor.ink).clipShape(shape)
            .overlay(shape.strokeBorder(BBColor.ink, lineWidth: 2))
            .background {
                // box-shadow rings sit outside the border box
                shape.inset(by: isActive ? -2 : -1.5).fill(isActive ? BBColor.lime : Color(bbRGB: 0x3A3B48))
                    .shadow(color: isActive ? BBColor.lime.opacity(0.5) : .clear, radius: 5)
            }
            .opacity(isActive ? 1 : 0.45)
            .frame(width: 25, height: 34)
            .accessibilityElement(children: .ignore).accessibilityLabel(label)
    }
}

/// `.tcg > .back`: a face-down card. Frame fill `#2A2A33` (no rank yet), 2.5 pt ink border, 3 pt padding, art box
/// with 45° stripes (`#16161D` / `#1D1D27`, 7 pt) and the stroked TRAIN bolt in `#3A3B48` at 42 %. `locked` is the
/// binder's uncollected tile (`.tile.locked`: `#1C1C24` frame, `#2C2C37` borders, lock glyph, no shadow).
public struct BBCardBack: View {
    let locked: Bool
    let shadow: CGSize
    public init(locked: Bool = false, shadow: CGSize = CGSize(width: 4, height: 5)) { self.locked = locked; self.shadow = shadow }
    public var body: some View {
        let edge = locked ? Color(bbRGB: 0x2C2C37) : BBColor.ink
        let inner = RoundedRectangle(cornerRadius: 5)
        let frame = RoundedRectangle(cornerRadius: 10)
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height) * 0.42
            ZStack {
                let d = max(geo.size.width, geo.size.height) * 1.5
                BBDiagonalStripes(a: Color(bbRGB: 0x16161D), b: Color(bbRGB: 0x1D1D27), band: 7)
                    .frame(width: d, height: d).rotationEffect(.degrees(90))
                Canvas { context, size in
                    let s = size.width / 24
                    context.scaleBy(x: s, y: s)
                    var p = Path()
                    if locked {
                        p.addRoundedRect(in: CGRect(x: 5.5, y: 10.5, width: 13, height: 10), cornerSize: CGSize(width: 2.5, height: 2.5))
                        p.move(to: CGPoint(x: 8.5, y: 10.5)); p.addLine(to: CGPoint(x: 8.5, y: 8))
                        p.addArc(center: CGPoint(x: 12, y: 8), radius: 3.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                        p.addLine(to: CGPoint(x: 15.5, y: 10.5))
                    } else {
                        p.addLines([CGPoint(x: 13.5, y: 2.5), CGPoint(x: 6, y: 13.5), CGPoint(x: 11, y: 13.5), CGPoint(x: 10, y: 21.5),
                                    CGPoint(x: 18, y: 10), CGPoint(x: 13, y: 10)])
                        p.closeSubpath()
                    }
                    context.stroke(p, with: .color(Color(bbRGB: 0x3A3B48)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                }
                .frame(width: side, height: side)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .clipShape(inner)
        .overlay(inner.strokeBorder(edge, lineWidth: 2))
        .padding(3 + 2.5)
        .background(frame.fill(locked ? Color(bbRGB: 0x1C1C24) : Color(bbRGB: 0x2A2A33)))
        .overlay(frame.strokeBorder(edge, lineWidth: 2.5))
        .background(frame.fill(BBColor.ink).offset(x: locked ? 0 : shadow.width, y: locked ? 0 : shadow.height))
        .accessibilityHidden(true)
    }
}

/// `.spark`: the white four-point glint (clip-path polygon 50 0, 60 40, 100 50, 60 60, 50 100, 40 60, 0 50, 40 40).
public struct BBSpark: Shape {
    public init() {}
    public func path(in r: CGRect) -> Path {
        let pts: [(CGFloat, CGFloat)] = [(0.5, 0), (0.6, 0.4), (1, 0.5), (0.6, 0.6), (0.5, 1), (0.4, 0.6), (0, 0.5), (0.4, 0.4)]
        var p = Path()
        p.addLines(pts.map { CGPoint(x: r.minX + $0.0 * r.width, y: r.minY + $0.1 * r.height) })
        p.closeSubpath()
        return p
    }
}

/// `.boom`: the star-up's white explosion (its 28-point clip-path polygon).
public struct BBBoomShape: Shape {
    public init() {}
    static let vertices: [(CGFloat, CGFloat)] = [(50,0),(58,16),(72,5),(73,22),(91,14),(84,31),(100,37),(87,50),(99,64),(83,67),
        (89,86),(72,79),(68,97),(56,85),(46,100),(39,84),(24,94),(24,77),(6,81),(14,65),(0,57),(12,47),(2,33),(17,30),
        (11,12),(28,18),(33,3),(43,15)]
    public func path(in r: CGRect) -> Path {
        var p = Path()
        p.addLines(Self.vertices.map { CGPoint(x: r.minX + $0.0 / 100 * r.width, y: r.minY + $0.1 / 100 * r.height) })
        p.closeSubpath()
        return p
    }
}

/// `.fx`: an effect chip — JetBrains Mono 800 13 / 1, ink, 2 pt ink border, radius 6, padding 4 6.
/// Blue `#3ECBFF` adds points, lime adds to the multiplier, yellow multiplies (`.fx.pts / .add / .x`).
public struct BBEffectChip: View {
    public enum Kind: Sendable { case points, boost, times, pack }
    let text: Text
    let kind: Kind
    public init(_ text: Text, kind: Kind) { self.text = text; self.kind = kind }
    public var body: some View {
        let fill: Color = switch kind {
        case .points: BBFX.cyan
        case .boost: BBColor.lime
        case .times: BBColor.yellow
        case .pack: BBColor.paper
        }
        text.font(BBFont.face(.mono(800), 13, relativeTo: .caption)).foregroundStyle(BBColor.ink)
            .lineLimit(1).fixedSize()
            .frame(height: 13)
            .padding(.vertical, 4 + 2).padding(.horizontal, 6 + 2)
            .bbBox(6, fill: fill, border: BBColor.ink, width: 2)
    }
}

/// `.pin`: the wish-card pin — 26 pt yellow disc, 2.5 pt ink border, 2 2 hard shadow, the `#i-pin` star (14 pt,
/// stroke 2.8, ink).
public struct BBWishPin: View {
    public init() {}
    public var body: some View {
        Canvas { context, size in
            let s = size.width / 24
            context.scaleBy(x: s, y: s)
            var p = Path()
            p.addLines([(12, 3.5), (14.6, 9), (20.5, 9.7), (16.1, 13.7), (17.3, 19.5), (12, 16.6), (6.7, 19.5), (7.9, 13.7),
                        (3.5, 9.7), (9.4, 9)].map { CGPoint(x: $0.0, y: $0.1) })
            p.closeSubpath()
            context.stroke(p, with: .color(BBColor.ink), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 14, height: 14)
        .frame(width: 26, height: 26)
        .background(Circle().fill(BBColor.yellow))
        .overlay(Circle().strokeBorder(BBColor.ink, lineWidth: 2.5))
        .background(Circle().fill(Color.black).offset(x: 2, y: 2))
        .accessibilityHidden(true)
    }
}

/// `.mini`: a small tilted label on a card (Barlow 800 13, .06em, ink, 2 pt ink border, 2 2 hard shadow,
/// padding 1 6), e.g. the yellow "1 MORE!".
public struct BBMiniTag: View {
    let text: Text
    let fill: Color
    let angle: Double
    public init(_ text: Text, fill: Color = BBColor.yellow, angle: Double = -5) { self.text = text; self.fill = fill; self.angle = angle }
    public var body: some View {
        text.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(bbTracking(0.06, 13))
            .foregroundStyle(BBColor.ink).lineLimit(1).fixedSize()
            .padding(.vertical, 1 + 2).padding(.horizontal, 6 + 2)
            .bbBox(0, fill: fill, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 2), shadowColor: .black)
            .rotationEffect(.degrees(angle))
    }
}

/// `.trait`: the active trait-bonus banner — lime, 2.5 pt ink border, 3 3 black drop, padding 6 10, −1°,
/// Barlow 800 15 / 1.15, .05em, capitals, centred.
public struct BBTraitBanner: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        BBParagraph([BBRun(text, .barlow(800), 15, color: BBColor.ink, tracking: 0.05, uppercase: true)], lineHeight: 1.15,
                    alignment: .center, relativeTo: .subheadline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6 + 2.5).padding(.horizontal, 10 + 2.5)
            .bbBox(0, fill: BBColor.lime, border: BBColor.ink, width: 2.5, shadow: CGSize(width: 3, height: 3), shadowColor: .black)
            .rotationEffect(.degrees(-1))
    }
}

/// `.acts span`: a deck action key (40 pt, radius 10). `.auto` = paper, 2.5 ink border, 0 3 drop, Anton 15 .05em;
/// a preset = Barlow 800 13 .08em, 2 pt `#3A3B48` border, `#B9BAC6` text; `.on` = lime border and text on `#1A1F08`.
public struct BBDeckKey: View {
    public enum Style: Sendable { case auto, preset, presetOn }
    let text: Text
    let style: Style
    public init(_ text: Text, style: Style) { self.text = text; self.style = style }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        Group {
            switch style {
            case .auto:
                text.font(BBFont.face(.anton, 15, relativeTo: .body)).tracking(bbTracking(0.05, 15)).foregroundStyle(BBColor.ink)
            case .preset, .presetOn:
                text.font(BBFont.face(.barlow(800), 13, relativeTo: .body)).tracking(bbTracking(0.08, 13))
                    .foregroundStyle(style == .presetOn ? BBColor.lime : Color(bbRGB: 0xB9BAC6))
            }
        }
        .textCase(.uppercase).lineLimit(1).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity, minHeight: 40)
        .background {
            ZStack {
                if style == .auto { shape.fill(Color.black).offset(y: 3) }
                shape.fill(style == .auto ? BBColor.paper : style == .presetOn ? Color(bbRGB: 0x1A1F08) : .clear)
                shape.strokeBorder(style == .auto ? BBColor.ink : style == .presetOn ? BBColor.lime : Color(bbRGB: 0x3A3B48),
                                   lineWidth: style == .auto ? 2.5 : 2)
            }
        }
    }
}

/// `.tile .bar`: 6 pt progress line (radius 3, `#23232C` track, lime fill).
public struct BBCopyBar: View {
    let progress: Double
    public init(progress: Double) { self.progress = min(1, max(0, progress.isFinite ? progress : 0)) }
    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(BBColor.chip)
                RoundedRectangle(cornerRadius: 3).fill(BBColor.lime).frame(width: geo.size.width * progress)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// CSS `grid-template-columns: repeat(n, 1fr)` with min-content columns: a column never gets narrower than its
/// widest unbreakable child (measured with a zero-width proposal); the rest share the remaining width equally.
public struct BBFrColumns: Layout {
    let spacing: CGFloat
    public init(spacing: CGFloat) { self.spacing = spacing }
    func widths(_ total: CGFloat, _ subviews: Subviews) -> [CGFloat] {
        let n = subviews.count
        guard n > 0 else { return [] }
        let mins = subviews.map { $0.sizeThatFits(ProposedViewSize(width: 0, height: nil)).width }
        let free = max(0, total - spacing * CGFloat(n - 1))
        var frozen = Set<Int>()
        var share = free / CGFloat(n)
        for _ in 0..<n {
            let grown = (0..<n).filter { !frozen.contains($0) && mins[$0] > share }
            if grown.isEmpty { break }
            frozen.formUnion(grown)
            let used = frozen.reduce(CGFloat(0)) { $0 + mins[$1] }
            share = max(0, (free - used) / CGFloat(max(1, n - frozen.count)))
        }
        var out = (0..<n).map { frozen.contains($0) ? mins[$0] : share }
        let sum = out.reduce(0, +)
        if sum > free, sum > 0 { out = out.map { $0 * free / sum } }
        return out
    }
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 360
        let w = widths(total, subviews)
        let h = zip(subviews, w).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: total, height: h)
    }
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, w) in zip(subviews, widths(bounds.width, subviews)) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: nil))
            x += w + spacing
        }
    }
}
