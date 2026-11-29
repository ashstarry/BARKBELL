// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Card reveal and showcase effects (docs/02 §5.26, docs/08 §6). Everything is drawn in code from the v2 palette and
// the comic vocabulary of `v2.css`: hard ink shadows, ink outlines, halftone, tilt. No artwork files.
//
// Pieces, each usable alone:
//   BBFXBackdrop      radiating speed lines over a halftone explosion, tinted by rarity, turning slowly
//   BBFXPanel         the comic panel a revealed card sits in (and breaks out of at ★★★ / foil)
//   BBSpraySplat      a spray-paint splat with drips that blooms behind the card on landing
//   BBStencilStamp    a tilted stencil stamp (rarity or star level)
//   BBMarkerDoodles   marker arrows, crowns, stars and loops drawn on live, one set per trait
//   BBPosterWall      a wall of old torn posters for the single-card showcase
//   BBHoloSweep       the CSS `.holo` foil sweep, following device tilt (auto-sweeps without motion)
//   .bbSlam(...)      the sticker slap: rotated fly-in, squash and settle, hard shadow
//   BBImpactFlash     one white impact frame; .bbImpactShake(...) the small screen shake
//   BBRevealClock     the shared clock: one time value drives every piece, a tap skips to the settled state,
//                     Reduce Motion shows the settled state with a fade, fixtures can freeze any frame.
//   BBCardStage       all of it composed around one card (single-card showcase and the fixture gallery).

// MARK: - Spec

/// Card rarity as the effects see it (mirrors CardEngine's four pools; DesignSystem does not depend on CardEngine).
public enum BBFXRarity: Int, CaseIterable, Sendable { case common, rare, epic, legendary }

/// The six card traits (factions); each has its own marker doodles.
public enum BBFXTrait: String, CaseIterable, Sendable { case leg, upper, cardio, blitz, pr, streak }

/// What one revealed or showcased card gets. Presentation only: rarity, stars, foil and trait come from the card store.
public struct BBCardFX: Equatable, Sendable {
    public var rarity: BBFXRarity
    public var stars: Int
    public var foil: Bool
    public var trait: BBFXTrait
    /// Scales sizes, counts and motion (1 = full; the score pop-off uses about 0.45 so numbers stay readable).
    public var intensity: Double

    public init(rarity: BBFXRarity, stars: Int = 1, foil: Bool = false, trait: BBFXTrait = .leg, intensity: Double = 1) {
        self.rarity = rarity; self.stars = stars; self.foil = foil; self.trait = trait
        self.intensity = max(0, min(1.5, intensity))
    }

    /// Escalation: common = a small pop; rare and up = speed lines, splat, stamp, sound word;
    /// ★★★ and foil = the card breaks out of its panel and the holo sweep follows the phone.
    public enum Level: Int, Comparable, Sendable {
        case pop, loud, breakout
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    public var level: Level {
        if stars >= 3 || foil { return .breakout }
        return rarity == .common ? .pop : .loud
    }

    /// Holo prints (★★★ or foil) cycle the four holo inks instead of one rarity ink.
    public var holo: Bool { level == .breakout }

    /// The rarity ink: steel paper for common, cyan rare, pink epic, yellow legendary.
    public var tint: Color {
        if holo { return BBColor.lime }
        switch rarity {
        case .common: return BBColor.paper
        case .rare: return BBFX.cyan
        case .epic: return BBFX.pink
        case .legendary: return BBColor.yellow
        }
    }

    /// The second ink in the speed lines and splat.
    public var accent: Color {
        if holo { return BBFX.pink }
        switch rarity {
        case .common: return BBColor.steel
        case .rare: return BBColor.paper
        case .epic: return BBFX.cyan
        case .legendary: return BBFX.orange
        }
    }

    /// Inks for the radiating lines, in order.
    var lineInks: [Color] { holo ? BBFX.holoInks : [tint, accent] }

    /// Marker colour for the doodles of this trait.
    public var marker: Color { BBFX.traitInk(trait) }
}

/// Inks used only by the effects (all from the v2 prototypes: `.fx.pts`, the holo gradient, the star-up panel).
public enum BBFX {
    /// `#3ECBFF` (`.fx.pts`, rare).
    public static let cyan = Color(bbRGB: 0x3ECBFF)
    /// `#FF9DE2` (holo stop 2, epic).
    public static let pink = Color(bbRGB: 0xFF9DE2)
    /// `#7AF0FF` (holo stop 3).
    public static let ice = Color(bbRGB: 0x7AF0FF)
    /// `#FF9D00` (13B panel).
    public static let orange = Color(bbRGB: 0xFF9D00)
    /// `#FFB800` (12B leg outline).
    public static let amber = Color(bbRGB: 0xFFB800)
    /// The four holo inks of `.tcg.gold`.
    public static let holoInks: [Color] = [pink, ice, BBColor.lime, BBColor.yellow]

    /// One marker per trait (also the outline colour of a played card on the score beat).
    public static func traitInk(_ trait: BBFXTrait) -> Color {
        switch trait {
        case .leg: return amber
        case .upper: return BBColor.coral
        case .cardio: return cyan
        case .blitz: return BBColor.lime
        case .pr: return pink
        case .streak: return BBColor.paper
        }
    }
}

// MARK: - Timing

/// Every effect is a pure function of `t`, the seconds since the card was triggered. One table, so the stills of
/// the peak frame and the recordings show exactly what the user sees.
public enum BBFXTime {
    /// Contact: the sticker hits the page.
    public static func impact(_ level: BBCardFX.Level) -> Double { level == .pop ? 0.16 : 0.26 }
    /// After this everything except the slow backdrop rotation is still.
    public static let settled: Double = 2.4
    /// A good frame for stills of the loudest moment (just after contact and the impact frame: squash, burst out).
    public static func peak(_ level: BBCardFX.Level) -> Double { impact(level) + 0.08 }

    /// Piecewise curve through `(time, value)` keys with an ease-out between keys.
    public static func track(_ t: Double, _ keys: [(Double, Double)]) -> Double {
        guard let first = keys.first else { return 0 }
        if t <= first.0 { return first.1 }
        for i in 1..<keys.count {
            let (t1, v1) = keys[i]
            if t <= t1 {
                let (t0, v0) = keys[i - 1]
                let u = (t - t0) / max(0.0001, t1 - t0)
                let e = 1 - pow(1 - u, 2.2)
                return v0 + (v1 - v0) * e
            }
        }
        return keys[keys.count - 1].1
    }

    /// Linear 0…1 ramp.
    public static func ramp(_ t: Double, from a: Double, to b: Double) -> Double { min(1, max(0, (t - a) / max(0.0001, b - a))) }
}

// MARK: - Clock

public extension View {
    /// Forces the effects' Reduce Motion path in this hierarchy (previews and DEBUG fixtures); the system setting
    /// still applies everywhere else.
    func bbEffectsReduceMotion(_ on: Bool = true) -> some View { environment(\.galleryReduceMotion, on) }
}

/// Drives a reveal: `t` runs from 0 when `trigger` changes and stops at `BBFXTime.settled`.
/// A tap anywhere jumps to the settled state (buttons under it still work). Reduce Motion starts settled and fades
/// in. `frozen` pins a frame (fixtures). Plays the impact haptic once per trigger.
public struct BBRevealClock<Trigger: Hashable, Content: View>: View {
    let trigger: Trigger
    let fx: BBCardFX
    let frozen: Double?
    let content: (Double) -> Content
    @BBReduceMotion private var reduceMotion
    @State private var start = Date()
    @State private var skipped = false
    @State private var hits = 0
    @State private var shown = false

    /// `content` receives the reveal time in seconds.
    public init(trigger: Trigger, fx: BBCardFX, frozen: Double? = nil, @ViewBuilder content: @escaping (Double) -> Content) {
        self.trigger = trigger; self.fx = fx; self.frozen = frozen; self.content = content
    }

    public var body: some View {
        let still = reduceMotion || skipped || frozen != nil
        TimelineView(.animation(minimumInterval: 1 / 60, paused: still)) { timeline in
            let t = frozen ?? (still ? BBFXTime.settled : timeline.date.timeIntervalSince(start))
            content(min(t, BBFXTime.settled))
        }
        .opacity(reduceMotion && !shown ? 0 : 1)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { if !skipped { skipped = true } })
        .sensoryFeedback(feedback, trigger: hits)
        .onChange(of: trigger, initial: true) { _, _ in
            start = Date(); skipped = false
        }
        .task(id: trigger) {
            if reduceMotion {
                withAnimation(.easeOut(duration: 0.25)) { shown = true }
                return
            }
            guard frozen == nil else { return }
            try? await Task.sleep(for: .milliseconds(Int(BBFXTime.impact(fx.level) * 1000)))
            guard !Task.isCancelled else { return }
            hits += 1
        }
    }

    private var feedback: SensoryFeedback {
        switch fx.level {
        case .pop: return .impact(weight: .light, intensity: 0.7)
        case .loud: return .impact(weight: fx.rarity == .legendary ? .heavy : .medium, intensity: 1)
        case .breakout: return .impact(weight: .heavy, intensity: 1)
        }
    }
}

// MARK: - Raster cache

/// Static effect layers (halftone, speed lines, splat, poster wall) are drawn once into a bitmap and afterwards only
/// moved, scaled, rotated, masked or faded. The reveal clock re-evaluates its content every frame; a Canvas inside it
/// would otherwise redraw (and re-rasterise a screen-sized `drawingGroup`) 60 times a second.
@MainActor public enum BBFXRaster {
    private static var store: [String: Image] = [:]
    private static var order: [String] = []
    private static let limit = 18

    /// The cached bitmap for `key` at `size` (points), drawn at 2× on first use.
    public static func image<V: View>(_ key: String, size: CGSize, @ViewBuilder _ content: () -> V) -> Image {
        let w = max(1, size.width.rounded()), h = max(1, size.height.rounded())
        let full = key + "|\(Int(w))x\(Int(h))"
        if let hit = store[full] { return hit }
        let renderer = ImageRenderer(content: content().frame(width: w, height: h))
        renderer.scale = 2
        let image: Image
        if let cg = renderer.cgImage {
            image = Image(decorative: cg, scale: 2)
        } else {
            image = Image(size: CGSize(width: w, height: h)) { _ in }
        }
        store[full] = image
        order.append(full)
        if order.count > limit { store[order.removeFirst()] = nil }
        return image
    }
}

extension BBCardFX {
    /// Identity of everything a raster depends on.
    var key: String { "\(rarity.rawValue)-\(stars)-\(foil)-\(trait.rawValue)-\(intensity)" }
}

// MARK: - Backdrop

/// Radiating speed lines over a halftone explosion, tinted by rarity, turning slowly (static under Reduce Motion).
/// Fills its frame; `center` is where the card sits. Pop level: halftone and a small burst only, no lines.
public struct BBFXBackdrop: View {
    let fx: BBCardFX
    let center: UnitPoint
    let reveal: Double
    let inks: [Color]?
    let dotInk: Color?
    let puff: Bool
    @BBReduceMotion private var reduceMotion

    /// `reveal` is the clock time (the burst bursts out at impact); pass `BBFXTime.settled` for a static backdrop.
    /// `inks` / `dotInk` override the rarity inks (the star-up's orange panel uses white and ink, like a printed
    /// comic); `puff: false` drops the jagged burst behind the card.
    public init(_ fx: BBCardFX, center: UnitPoint = .center, reveal: Double = BBFXTime.settled,
                inks: [Color]? = nil, dotInk: Color? = nil, puff: Bool = true) {
        self.fx = fx; self.center = center; self.reveal = reveal; self.inks = inks; self.dotInk = dotInk; self.puff = puff
    }

    public var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let layout = Self.layout(size, center: center)
            let c = layout.center, side = layout.side
            let hit = BBFXTime.impact(fx.level)
            let grow = BBFXTime.track(reveal, [(hit - 0.04, 0.55), (hit + 0.12, 1.06), (hit + 0.32, 1)])
            let on = BBFXTime.ramp(reveal, from: hit - 0.06, to: hit + 0.05)
            ZStack {
                Self.dots(fx, side: side, ink: dotInk)
                    .frame(width: side, height: side)
                    .scaleEffect(grow)
                    .position(c)
                if fx.level != .pop {
                    let lines = Self.lines(fx, side: side, inks: inks)
                    TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { tl in
                        let turn = reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 360 / 2.6) * 2.6
                        lines
                            .frame(width: side, height: side)
                            .rotationEffect(.degrees(turn))
                            .scaleEffect(grow)
                            .position(c)
                    }
                }
                if puff {
                    BurstPuff(fx: fx)
                        .frame(width: puffSize(size), height: puffSize(size) * 0.92)
                        .scaleEffect(grow)
                        .rotationEffect(.degrees(-8))
                        .position(c)
                }
            }
            .opacity(on)
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func layout(_ size: CGSize, center: UnitPoint) -> (center: CGPoint, side: CGFloat) {
        let c = CGPoint(x: size.width * center.x, y: size.height * center.y)
        let reach = hypot(max(c.x, size.width - c.x), max(c.y, size.height - c.y)) * 1.04
        return (c, (reach * 2).rounded())
    }

    @MainActor private static func dots(_ fx: BBCardFX, side: CGFloat, ink: Color?) -> some View {
        BBFXRaster.image("dots|\(fx.key)|\(String(describing: ink))", size: CGSize(width: side, height: side)) {
            HalftoneBlast(fx: fx, ink: ink)
        }.resizable()
    }

    @MainActor private static func lines(_ fx: BBCardFX, side: CGFloat, inks: [Color]?) -> some View {
        BBFXRaster.image("lines|\(fx.key)|\(String(describing: inks))", size: CGSize(width: side, height: side)) {
            SpeedLines(fx: fx, inks: inks)
        }.resizable()
    }

    /// Draws the halftone and speed-line bitmaps for a backdrop of this size ahead of time (call while a pack
    /// tears), so a flip never waits on the first rasterisation.
    @MainActor public static func warm(_ fx: BBCardFX, size: CGSize, center: UnitPoint = .center, inks: [Color]? = nil,
                                       dotInk: Color? = nil) {
        let side = layout(size, center: center).side
        _ = dots(fx, side: side, ink: dotInk)
        if fx.level != .pop { _ = lines(fx, side: side, inks: inks) }
    }

    private func puffSize(_ size: CGSize) -> CGFloat {
        let base = min(size.width, size.height)
        switch fx.level {
        case .pop: return base * 0.62 * fx.intensity
        case .loud: return base * (0.78 + 0.06 * Double(fx.rarity.rawValue)) * fx.intensity
        case .breakout: return base * 0.98 * fx.intensity
        }
    }
}

/// Seeded pseudo-random numbers so every drawing is the same on every launch.
struct BBFXRandom {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 11) / Double(1 << 53)
    }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
}

/// Halftone explosion: big dots near the centre shrinking outwards, on a 10 pt grid (`.dots` vocabulary, larger).
private struct HalftoneBlast: View {
    let fx: BBCardFX
    var ink: Color? = nil
    var body: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let reach = min(size.width, size.height) / 2
            let step: CGFloat = fx.level == .pop ? 9 : 10
            let maxR: CGFloat = (fx.level == .pop ? 3.3 : 3.8) * CGFloat(max(0.5, fx.intensity))
            var path = Path()
            var y = c.y.truncatingRemainder(dividingBy: step) - step
            var row = 0
            while y < size.height + step {
                var x = c.x.truncatingRemainder(dividingBy: step) - step + (row % 2 == 0 ? 0 : step / 2)
                while x < size.width + step {
                    let d = hypot(x - c.x, y - c.y) / reach
                    let falloff = fx.level == .pop ? 0.85 : 0.95
                    if d < falloff {
                        let r = maxR * CGFloat(pow(1 - d / falloff, 0.7))
                        if r > 0.45 { path.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
                    }
                    x += step
                }
                y += step * 0.866
                row += 1
            }
            let alpha = fx.level == .pop ? 0.5 : 0.42
            context.fill(path, with: .color(ink ?? fx.tint.opacity(alpha)))
        }
    }
}

/// Tapered ink wedges radiating from the centre, with gaps; the inner ends stop short so the card area stays calm.
private struct SpeedLines: View {
    let fx: BBCardFX
    var inks: [Color]? = nil
    var body: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let reach = min(size.width, size.height) / 2
            var rng = BBFXRandom(UInt64(7 + fx.rarity.rawValue * 13 + (fx.holo ? 101 : 0)))
            let inks = self.inks ?? fx.lineInks
            let count = Int(Double(fx.holo ? 52 : 44) * max(0.6, fx.intensity))
            for i in 0..<count {
                let a = (Double(i) + rng.range(-0.3, 0.3)) / Double(count) * 2 * .pi
                guard rng.next() > 0.16 else { continue }
                let inner = reach * rng.range(0.24, 0.42)
                let outer = reach * rng.range(0.82, 1.0)
                let half = rng.range(0.006, 0.026)
                var p = Path()
                p.move(to: CGPoint(x: c.x + cos(a) * inner, y: c.y + sin(a) * inner))
                p.addLine(to: CGPoint(x: c.x + cos(a - half) * outer, y: c.y + sin(a - half) * outer))
                p.addLine(to: CGPoint(x: c.x + cos(a + half) * outer, y: c.y + sin(a + half) * outer))
                p.closeSubpath()
                let ink = inks[i % inks.count]
                context.fill(p, with: .color(ink.opacity(i % 2 == 0 ? 0.78 : 0.46)))
            }
        }
    }
}

/// The flat jagged explosion right behind the card: tint fill, 3 pt ink outline, hard ink shadow.
private struct BurstPuff: View {
    let fx: BBCardFX
    var body: some View {
        let shape = BBJaggedBurst(points: fx.level == .pop ? 14 : 22, seed: UInt64(3 + fx.rarity.rawValue), depth: fx.level == .pop ? 0.16 : 0.24)
        ZStack {
            shape.fill(BBColor.ink).offset(x: 6, y: 8)
            shape.fill(fx.holo ? AnyShapeStyle(LinearGradient(colors: BBFX.holoInks.map { $0.opacity(0.85) }, startPoint: .topLeading, endPoint: .bottomTrailing))
                       : AnyShapeStyle(fx.tint.opacity(fx.level == .pop ? 0.16 : 0.26)))
            shape.stroke(BBColor.ink, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
        }
        .opacity(fx.holo ? 0.55 : 1)
    }
}

/// An irregular star burst with `points` spikes (the `.burst` / `.boom` clip-path family, generated).
public struct BBJaggedBurst: Shape {
    let points: Int
    let seed: UInt64
    let depth: Double
    /// `depth` is how far the inner corners fall towards the centre (0…1).
    public init(points: Int = 22, seed: UInt64 = 3, depth: Double = 0.24) {
        self.points = max(5, points); self.seed = seed; self.depth = depth
    }
    public func path(in rect: CGRect) -> Path {
        var rng = BBFXRandom(seed)
        var path = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        for i in 0..<(points * 2) {
            let a = Double(i) / Double(points * 2) * 2 * .pi - .pi / 2 + rng.range(-0.05, 0.05)
            let r = i % 2 == 0 ? rng.range(0.9, 1.0) : rng.range(1 - depth - 0.06, 1 - depth + 0.06)
            let p = CGPoint(x: c.x + cos(a) * rect.width / 2 * r, y: c.y + sin(a) * rect.height / 2 * r)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - Panel

/// The comic panel a revealed card sits in: 4 pt ink border, 3 pt white outline outside it, 0 8 hard shadow, tilted
/// (the star-up `.panel`). Its content (usually the backdrop) is clipped to it; the card is drawn by the caller on top,
/// so a breakout card simply crosses the border.
public struct BBFXPanel<Content: View>: View {
    let angle: Double
    let fill: Color
    let content: Content
    public init(angle: Double = 1.2, fill: Color = BBColor.background, @ViewBuilder content: () -> Content) {
        self.angle = angle; self.fill = fill; self.content = content()
    }
    public var body: some View {
        ZStack {
            fill
            content
        }
        .clipShape(Rectangle())
        .overlay(Rectangle().strokeBorder(BBColor.ink, lineWidth: 4))
        .padding(3).background(Color.white)
        .background(BBColor.ink.offset(y: 8))
        .rotationEffect(.degrees(angle))
        .accessibilityHidden(true)
    }
}

// MARK: - Spray splat

/// A spray-paint splat that blooms on impact (with drips running down and an overspray speckle). Fills its frame;
/// the blob sits at 50 % / 46 %. `paint` overrides the rarity ink (the star-up sprays white); `blob: false` keeps only
/// the droplets, speckle and drips. Both layers are rasters: the blob scales in, the drips are uncovered by a mask.
public struct BBSpraySplat: View {
    let fx: BBCardFX
    let reveal: Double
    let seed: UInt64
    let paint: Color?
    let blob: Bool
    public init(_ fx: BBCardFX, reveal: Double = BBFXTime.settled, seed: UInt64 = 11, paint: Color? = nil, blob: Bool = true) {
        self.fx = fx; self.reveal = reveal; self.seed = seed; self.paint = paint; self.blob = blob
    }
    public var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let hit = BBFXTime.impact(fx.level)
            let bloom = BBFXTime.track(reveal, [(hit - 0.01, 0), (hit + 0.10, 1.1), (hit + 0.22, 1)])
            let drip = BBFXTime.ramp(reveal, from: hit + 0.12, to: hit + 1.25)
            ZStack(alignment: .top) {
                Self.body(fx, size: size, seed: seed, paint: paint, blob: blob)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(max(0.001, bloom), anchor: UnitPoint(x: 0.5, y: 0.46))
                if fx.level != .pop {
                    Self.runs(fx, size: size, seed: seed, paint: paint)
                        .frame(width: size.width, height: size.height)
                        .mask(alignment: .top) {
                            Rectangle().frame(height: size.height * (0.62 + 0.38 * drip))
                        }
                        .opacity(bloom > 0.5 ? 1 : 0)
                }
            }
            .opacity(bloom > 0.01 ? 1 : 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func ink(_ fx: BBCardFX, _ paint: Color?) -> Color { paint ?? (fx.holo ? fx.accent : fx.tint) }

    @MainActor private static func body(_ fx: BBCardFX, size: CGSize, seed: UInt64, paint: Color?, blob: Bool) -> some View {
        BBFXRaster.image("splat|\(fx.key)|\(seed)|\(String(describing: paint))|\(blob)", size: size) {
            Canvas { context, size in
                var rng = BBFXRandom(seed)
                let c = CGPoint(x: size.width / 2, y: size.height * 0.46)
                let base = min(size.width, size.height) * 0.42
                let n = 30
                var shape = Path()
                for i in 0...n {
                    let a = Double(i % n) / Double(n) * 2 * .pi
                    let lobe = 1 + 0.16 * sin(a * 3 + Double(seed)) + 0.1 * sin(a * 7 + 1.3)
                    let r = base * CGFloat(lobe * rng.range(0.9, 1.1))
                    let p = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r * 0.92)
                    if i == 0 { shape.move(to: p) } else { shape.addLine(to: p) }
                }
                shape.closeSubpath()
                var drops = Path()
                for _ in 0..<14 {
                    let a = rng.range(0, 2 * .pi)
                    let d = base * CGFloat(rng.range(1.08, 1.6))
                    let r = CGFloat(rng.range(2, 7.5))
                    drops.addEllipse(in: CGRect(x: c.x + cos(a) * d - r, y: c.y + sin(a) * d - r, width: r * 2, height: r * 2))
                }
                var speck = Path()
                for _ in 0..<70 {
                    let a = rng.range(0, 2 * .pi)
                    let d = base * CGFloat(rng.range(0.95, 1.9))
                    let r = CGFloat(rng.range(0.6, 1.6))
                    speck.addEllipse(in: CGRect(x: c.x + cos(a) * d - r, y: c.y + sin(a) * d - r, width: r * 2, height: r * 2))
                }
                let ink = Self.ink(fx, paint)
                context.fill(speck, with: .color(ink.opacity(0.55)))
                if blob { context.fill(shape, with: .color(ink)) }
                context.fill(drops, with: .color(ink))
                if fx.holo && paint == nil && blob {
                    // A second, smaller lime pass sprayed over the pink one.
                    var second = Path()
                    let b2 = base * 0.62
                    for i in 0...n {
                        let a = Double(i % n) / Double(n) * 2 * .pi
                        let r = b2 * CGFloat(1 + 0.2 * sin(a * 4 + 2))
                        let p = CGPoint(x: c.x + base * 0.38 + cos(a) * r, y: c.y - base * 0.3 + sin(a) * r)
                        if i == 0 { second.move(to: p) } else { second.addLine(to: p) }
                    }
                    context.fill(second, with: .color(BBColor.lime))
                }
            }
        }.resizable()
    }

    @MainActor private static func runs(_ fx: BBCardFX, size: CGSize, seed: UInt64, paint: Color?) -> some View {
        BBFXRaster.image("runs|\(fx.key)|\(seed)|\(String(describing: paint))", size: size) {
            Canvas { context, size in
                var rng = BBFXRandom(seed &+ 7)
                let c = CGPoint(x: size.width / 2, y: size.height * 0.46)
                let base = min(size.width, size.height) * 0.42
                var runs = Path()
                let count = Int(4 + Double(fx.rarity.rawValue))
                for i in 0..<count {
                    let x = c.x + base * CGFloat(-0.7 + 1.4 * (Double(i) + rng.range(0.1, 0.9)) / Double(count))
                    let edge = c.y + base * CGFloat(0.62 + rng.range(0, 0.2))
                    let w = CGFloat(rng.range(4, 9))
                    let len = CGFloat(rng.range(28, 78)) * CGFloat(fx.intensity)
                    runs.addRoundedRect(in: CGRect(x: x - w / 2, y: edge - 6, width: w, height: len + 6), cornerSize: CGSize(width: w / 2, height: w / 2))
                    runs.addEllipse(in: CGRect(x: x - w * 0.75, y: edge + len - w * 0.6, width: w * 1.5, height: w * 1.5))
                }
                context.fill(runs, with: .color(Self.ink(fx, paint)))
            }
        }.resizable()
    }

    /// Draws both bitmaps ahead of time.
    @MainActor public static func warm(_ fx: BBCardFX, size: CGSize, seed: UInt64 = 11, paint: Color? = nil, blob: Bool = true) {
        _ = body(fx, size: size, seed: seed, paint: paint, blob: blob)
        if fx.level != .pop { _ = runs(fx, size: size, seed: seed, paint: paint) }
    }
}

// MARK: - Stencil stamp

/// A spray-stencil stamp: Anton capitals in a double frame with stencil bridges cut through the letters and worn
/// speckles, slapped on at an angle. The caller supplies the localized label (rarity or stars).
public struct BBStencilStamp: View {
    let label: Text
    let color: Color
    let angle: Double
    let size: CGFloat
    let backing: Color?
    /// `backing` is the solid plate behind the stencil (dark by default so a paper stamp reads on any splat);
    /// nil for an ink stamp straight on a light panel.
    public init(_ label: Text, color: Color, angle: Double = -12, size: CGFloat = 24,
                backing: Color? = BBColor.ink.opacity(0.88)) {
        self.label = label; self.color = color; self.angle = angle; self.size = size; self.backing = backing
    }
    public var body: some View {
        label
            .font(BBFont.face(.anton, size, relativeTo: .title3))
            .textCase(.uppercase).tracking(size * 0.08)
            .lineLimit(1).fixedSize()
            .foregroundStyle(color)
            .padding(.horizontal, size * 0.42).padding(.vertical, size * 0.1)
            .overlay(Rectangle().strokeBorder(color, lineWidth: 3))
            .padding(3)
            .overlay(Rectangle().strokeBorder(color, lineWidth: 1.2))
            .mask(StencilCuts())
            .background((backing ?? .clear).padding(-3))
            .rotationEffect(.degrees(angle))
            .accessibilityHidden(true)
    }
}

/// The mask: opaque except one horizontal bridge through the letters, four corner bridges in the frame and wear.
private struct StencilCuts: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            context.blendMode = .clear
            let y = size.height * 0.53
            context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1.8)), with: .color(.black))
            for x in [size.width * 0.18, size.width * 0.82] {
                context.fill(Path(CGRect(x: x, y: 0, width: 2.2, height: 7)), with: .color(.black))
                context.fill(Path(CGRect(x: x, y: size.height - 7, width: 2.2, height: 7)), with: .color(.black))
            }
            var rng = BBFXRandom(29)
            var wear = Path()
            for _ in 0..<Int(size.width * size.height / 70) {
                let r = CGFloat(rng.range(0.4, 1.3))
                wear.addEllipse(in: CGRect(x: rng.range(0, size.width), y: rng.range(0, size.height), width: r * 2, height: r * 2))
            }
            context.fill(wear, with: .color(.black))
        }
    }
}

// MARK: - Marker doodles

/// Which edge of the card a doodle hangs off.
public enum BBDoodleSide: Sendable { case top, right, bottom, left }

/// Marker doodles drawn on live around a card: one set per trait (arrows, crowns, stars, loops, bolts, flames,
/// tally marks). Lay it over the card's frame. Every doodle sits wholly outside the card edge (`gap` away), on its
/// own side, so none touches the card, its star badge or another doodle: at most three (top, right, left; rare 2,
/// common 1). `exclude` drops sides another element needs.
public struct BBMarkerDoodles: View {
    let fx: BBCardFX
    let reveal: Double
    let gap: CGFloat
    let exclude: Set<BBDoodleSide>
    private let margin: CGFloat = 96
    public init(_ fx: BBCardFX, reveal: Double = BBFXTime.settled, gap: CGFloat = 14, exclude: Set<BBDoodleSide> = []) {
        self.fx = fx; self.reveal = reveal; self.gap = gap; self.exclude = exclude
    }

    public var body: some View {
        GeometryReader { geo in
            let card = CGRect(x: margin, y: margin, width: geo.size.width - 2 * margin, height: geo.size.height - 2 * margin)
            let items = Self.set(for: fx).filter { !exclude.contains($0.side) }
            let start = BBFXTime.impact(fx.level) + 0.22
            ZStack(alignment: .topLeading) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    let p = BBFXTime.ramp(reveal, from: start + Double(i) * 0.13, to: start + Double(i) * 0.13 + 0.3)
                    let w = item.size.width, h = item.size.height
                    let centre: CGPoint = switch item.side {
                    case .top: CGPoint(x: card.minX + item.along * card.width, y: card.minY - gap - h / 2)
                    case .bottom: CGPoint(x: card.minX + item.along * card.width, y: card.maxY + gap + h / 2)
                    case .left: CGPoint(x: card.minX - gap - w / 2, y: card.minY + item.along * card.height)
                    case .right: CGPoint(x: card.maxX + gap + w / 2, y: card.minY + item.along * card.height)
                    }
                    let ink = item.alt ? BBColor.paper : fx.marker
                    ZStack {
                        item.glyph.trim(from: 0, to: p)
                            .stroke(BBColor.ink, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                            .offset(x: 2.5, y: 3)
                        item.glyph.trim(from: 0, to: p)
                            .stroke(ink, style: StrokeStyle(lineWidth: 4.6, lineCap: .round, lineJoin: .round))
                    }
                    .frame(width: w, height: h)
                    .scaleEffect(x: item.flip ? -1 : 1, y: 1)
                    .rotationEffect(.degrees(item.angle))
                    .position(centre)
                }
            }
        }
        .padding(-margin)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    struct Item {
        let glyph: BBDoodle
        let side: BBDoodleSide
        let along: CGFloat   // position along that edge, 0…1
        let size: CGSize
        var angle: Double = 0
        var alt = false
        var flip = false
    }

    /// The trait's set in drawing order (top, right, left), trimmed by level: common 1, rare 2, the rest 3.
    static func set(for fx: BBCardFX) -> [Item] {
        let all: [Item]
        switch fx.trait {
        case .leg:
            all = [Item(glyph: .star, side: .top, along: 0.74, size: CGSize(width: 46, height: 46), angle: 12),
                   Item(glyph: .ticks, side: .right, along: 0.62, size: CGSize(width: 50, height: 44), angle: 90, alt: true),
                   Item(glyph: .arrow, side: .left, along: 0.66, size: CGSize(width: 62, height: 50))]
        case .upper:
            all = [Item(glyph: .crown, side: .top, along: 0.72, size: CGSize(width: 66, height: 48), angle: 10),
                   Item(glyph: .arrow, side: .right, along: 0.62, size: CGSize(width: 62, height: 50), alt: true, flip: true),
                   Item(glyph: .star, side: .left, along: 0.66, size: CGSize(width: 46, height: 46), angle: -10)]
        case .cardio:
            all = [Item(glyph: .heartbeat, side: .top, along: 0.62, size: CGSize(width: 100, height: 38), angle: -4),
                   Item(glyph: .swoosh, side: .right, along: 0.62, size: CGSize(width: 46, height: 70), alt: true),
                   Item(glyph: .loop, side: .left, along: 0.68, size: CGSize(width: 58, height: 48), angle: 10)]
        case .blitz:
            all = [Item(glyph: .bolt, side: .top, along: 0.76, size: CGSize(width: 36, height: 54), angle: -14),
                   Item(glyph: .bolt, side: .right, along: 0.6, size: CGSize(width: 44, height: 66), angle: 12, alt: true),
                   Item(glyph: .bangs, side: .left, along: 0.64, size: CGSize(width: 40, height: 60), angle: -8)]
        case .pr:
            all = [Item(glyph: .crown, side: .top, along: 0.68, size: CGSize(width: 66, height: 48), angle: 8),
                   Item(glyph: .upArrow, side: .right, along: 0.58, size: CGSize(width: 38, height: 76), angle: 6, alt: true),
                   Item(glyph: .star, side: .left, along: 0.68, size: CGSize(width: 46, height: 46), angle: -14)]
        case .streak:
            all = [Item(glyph: .loop, side: .top, along: 0.7, size: CGSize(width: 58, height: 44), angle: -10),
                   Item(glyph: .flame, side: .right, along: 0.58, size: CGSize(width: 48, height: 64), angle: 8, alt: true),
                   Item(glyph: .tally, side: .left, along: 0.7, size: CGSize(width: 62, height: 42), angle: -8)]
        }
        switch fx.level {
        case .pop: return Array(all.prefix(fx.intensity >= 1 ? 1 : 0))
        case .loud: return Array(all.prefix(fx.rarity == .rare ? 2 : 3))
        case .breakout: return all
        }
    }
}

/// Hand-drawn marker glyphs in a unit box (slightly wobbly on purpose).
public enum BBDoodle: Shape, Equatable {
    case arrow, upArrow, crown, star, sparkle, underline, ticks, heartbeat, swoosh, loop, bolt, bangs, flame, tally, ring

    public func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        switch self {
        case .arrow:
            path.move(to: p(0.02, 0.1))
            path.addQuadCurve(to: p(0.9, 0.78), control: p(0.62, 0.02))
            path.move(to: p(0.62, 0.8)); path.addLine(to: p(0.92, 0.8)); path.addLine(to: p(0.86, 0.5))
        case .upArrow:
            path.move(to: p(0.45, 0.98)); path.addQuadCurve(to: p(0.52, 0.06), control: p(0.6, 0.5))
            path.move(to: p(0.12, 0.34)); path.addLine(to: p(0.52, 0.04)); path.addLine(to: p(0.9, 0.36))
        case .crown:
            path.move(to: p(0.08, 0.9)); path.addLine(to: p(0.02, 0.22)); path.addLine(to: p(0.3, 0.58))
            path.addLine(to: p(0.5, 0.04)); path.addLine(to: p(0.7, 0.56)); path.addLine(to: p(0.98, 0.2))
            path.addLine(to: p(0.92, 0.9)); path.closeSubpath()
            path.move(to: p(0.16, 0.76)); path.addLine(to: p(0.86, 0.75))
        case .star:
            let pts = (0..<10).map { i -> CGPoint in
                let a = Double(i) / 10 * 2 * .pi - .pi / 2
                let k: CGFloat = i % 2 == 0 ? 0.5 : 0.21
                return p(0.5 + CGFloat(cos(a)) * k, 0.52 + CGFloat(sin(a)) * k)
            }
            path.addLines(pts); path.closeSubpath()
        case .sparkle:
            path.move(to: p(0.5, 0)); path.addQuadCurve(to: p(1, 0.5), control: p(0.56, 0.44))
            path.addQuadCurve(to: p(0.5, 1), control: p(0.56, 0.56)); path.addQuadCurve(to: p(0, 0.5), control: p(0.44, 0.56))
            path.addQuadCurve(to: p(0.5, 0), control: p(0.44, 0.44))
        case .underline:
            path.move(to: p(0.02, 0.3)); path.addQuadCurve(to: p(0.98, 0.26), control: p(0.5, 0.5))
            path.move(to: p(0.1, 0.86)); path.addQuadCurve(to: p(0.9, 0.78), control: p(0.5, 1.0))
        case .ticks:
            path.move(to: p(0.1, 0.9)); path.addLine(to: p(0.3, 0.5))
            path.move(to: p(0.5, 0.92)); path.addLine(to: p(0.5, 0.06))
            path.move(to: p(0.9, 0.9)); path.addLine(to: p(0.7, 0.5))
        case .heartbeat:
            path.move(to: p(0, 0.6)); path.addLine(to: p(0.28, 0.6)); path.addLine(to: p(0.38, 0.12))
            path.addLine(to: p(0.5, 0.98)); path.addLine(to: p(0.6, 0.38)); path.addLine(to: p(0.68, 0.6)); path.addLine(to: p(1, 0.58))
        case .swoosh:
            for (i, x) in [0.15, 0.5, 0.85].enumerated() {
                path.move(to: p(CGFloat(x), 0.05 + CGFloat(i) * 0.06))
                path.addQuadCurve(to: p(CGFloat(x) - 0.04, 0.95 - CGFloat(i) * 0.06), control: p(CGFloat(x) + 0.22, 0.5))
            }
        case .loop:
            path.move(to: p(0.02, 0.7))
            path.addCurve(to: p(0.55, 0.12), control1: p(0.3, 0.98), control2: p(0.9, 0.62))
            path.addCurve(to: p(0.62, 0.9), control1: p(0.2, -0.3), control2: p(0.1, 0.7))
            path.addLine(to: p(0.98, 0.66))
        case .bolt:
            path.move(to: p(0.62, 0.02)); path.addLine(to: p(0.12, 0.56)); path.addLine(to: p(0.48, 0.56))
            path.addLine(to: p(0.3, 0.98)); path.addLine(to: p(0.9, 0.4)); path.addLine(to: p(0.52, 0.4)); path.closeSubpath()
        case .bangs:
            for x in [0.25, 0.72] as [CGFloat] {
                path.move(to: p(x, 0.04)); path.addLine(to: p(x + 0.04, 0.66))
                path.addEllipse(in: CGRect(x: r.minX + (x - 0.04) * r.width, y: r.minY + 0.84 * r.height, width: 0.12 * r.width, height: 0.1 * r.height))
            }
        case .flame:
            path.move(to: p(0.5, 0.98))
            path.addCurve(to: p(0.42, 0.02), control1: p(-0.1, 0.9), control2: p(0.1, 0.4))
            path.addCurve(to: p(0.7, 0.44), control1: p(0.6, 0.28), control2: p(0.72, 0.3))
            path.addCurve(to: p(0.78, 0.22), control1: p(0.74, 0.36), control2: p(0.78, 0.3))
            path.addCurve(to: p(0.5, 0.98), control1: p(1.12, 0.6), control2: p(0.96, 0.96))
        case .tally:
            for i in 0..<4 {
                let x = 0.1 + CGFloat(i) * 0.22
                path.move(to: p(x, 0.04)); path.addLine(to: p(x + 0.03, 0.96))
            }
            path.move(to: p(0.0, 0.8)); path.addLine(to: p(0.98, 0.18))
        case .ring:
            path.addEllipse(in: r.insetBy(dx: -r.width * 0.02, dy: -r.height * 0.02))
        }
        return path
    }
}

// MARK: - Poster wall

/// A wall of old posters: overlapping sheets with torn edges, each printed with halftone, stripes, a burst or bars,
/// taped at the corners, and three or four big stencil glyphs (bolt, star, crown, plate) sprayed over them at low
/// contrast. No lettering. Kept dark (the card stays the brightest thing) and faded into the page colour over the
/// bottom 48 pt. Drawn once (`BBFXRaster`).
public struct BBPosterWall: View {
    let seed: UInt64
    let accent: Color
    public init(seed: UInt64 = 5, accent: Color = BBColor.lime) { self.seed = seed; self.accent = accent }

    public var body: some View {
        GeometryReader { geo in
            Self.raster(size: geo.size, seed: seed, accent: accent)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Draws the wall ahead of time.
    @MainActor public static func warm(size: CGSize, seed: UInt64 = 5, accent: Color = BBColor.lime) {
        _ = raster(size: size, seed: seed, accent: accent)
    }

    @MainActor private static func raster(size: CGSize, seed: UInt64, accent: Color) -> some View {
        BBFXRaster.image("wall|\(seed)|\(String(describing: accent))", size: size) {
            Canvas { context, size in Self.draw(&context, size: size, seed: seed, accent: accent) }
        }.resizable()
    }

    private static func draw(_ context: inout GraphicsContext, size: CGSize, seed: UInt64, accent: Color) {
        var rng = BBFXRandom(seed)
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(bbRGB: 0x121216)))
        let papers: [Color] = [0x2C2A22, 0x24272C, 0x2A2420, 0x22281C, 0x302C22, 0x26232A].map(Color.init(bbRGB:))
        // Three staggered courses of posters, each overlapping its neighbours and the course above.
        var y: CGFloat = -40
        var course = 0
        while y < size.height {
            var x: CGFloat = course % 2 == 0 ? -50 : -10
            while x < size.width {
                let w = CGFloat(rng.range(128, 178)), h = CGFloat(rng.range(170, 236))
                let rect = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
                var layer = context
                layer.translateBy(x: x + w / 2, y: y + h / 2 + CGFloat(rng.range(-18, 18)))
                layer.rotate(by: .degrees(rng.range(-6, 6)))
                let sheet = torn(rect, rng: &rng)
                layer.fill(sheet.offsetBy(dx: 4, dy: 5), with: .color(.black.opacity(0.6)))
                layer.fill(sheet, with: .color(papers[Int(rng.next() * Double(papers.count)) % papers.count]))
                var print = layer
                print.clip(to: sheet)
                motif(Int(rng.next() * 4), in: rect, rng: &rng, context: &print, accent: accent)
                // Tape across one or two corners.
                for corner in [CGPoint(x: rect.minX + 10, y: rect.minY + 6), CGPoint(x: rect.maxX - 10, y: rect.minY + 6)]
                    where rng.next() > 0.35 {
                    var tape = layer
                    tape.translateBy(x: corner.x, y: corner.y)
                    tape.rotate(by: .degrees(corner.x < 0 ? -38 : 38))
                    let r = CGRect(x: -24, y: -8, width: 48, height: 16)
                    tape.fill(Path(r), with: .color(BBColor.yellow.opacity(0.3)))
                    for edge in [r.minX + 1, r.maxX - 1] {
                        tape.stroke(Path { $0.move(to: CGPoint(x: edge, y: r.minY)); $0.addLine(to: CGPoint(x: edge, y: r.maxY)) },
                                    with: .color(.black.opacity(0.3)), style: StrokeStyle(lineWidth: 2, dash: [3, 2]))
                    }
                }
                x += w * CGFloat(rng.range(0.72, 0.9))
            }
            y += CGFloat(rng.range(150, 180))
            course += 1
        }
        // Big stencil glyphs sprayed over the posters (no lettering).
        let glyphs: [BBDoodle] = [.bolt, .star, .crown]
        let spots: [(CGFloat, CGFloat, CGFloat, Double)] = [(0.18, 0.2, 150, -12), (0.82, 0.34, 170, 10), (0.24, 0.78, 160, 8), (0.8, 0.86, 140, -6)]
        for (k, spot) in spots.enumerated() {
            context.drawLayer { g in
                g.translateBy(x: size.width * spot.0, y: size.height * spot.1)
                g.rotate(by: .degrees(spot.3))
                let r = CGRect(x: -spot.2 / 2, y: -spot.2 / 2, width: spot.2, height: spot.2)
                let shape: Path = k == 3 ? plate(in: r) : glyphs[k].path(in: r)
                g.fill(shape, with: .color(BBColor.paper.opacity(0.1)))
                // Stencil bridges, cut out of the glyph only.
                g.blendMode = .destinationOut
                for bridge in [-0.18, 0.2] {
                    g.fill(Path(CGRect(x: r.minX, y: r.midY + CGFloat(bridge) * r.height, width: r.width, height: 4)), with: .color(.black))
                }
            }
        }
        // Staples.
        for _ in 0..<10 {
            let p = CGPoint(x: rng.range(0, size.width), y: rng.range(0, size.height))
            context.stroke(Path { $0.move(to: p); $0.addLine(to: CGPoint(x: p.x + 7, y: p.y + 1)) },
                           with: .color(Color(bbRGB: 0x9A9BA8).opacity(0.5)), lineWidth: 1.5)
        }
        // Keep the wall in the shadows and fade its bottom 48 pt into the page.
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(BBColor.background.opacity(0.34)))
        let fade = CGRect(x: 0, y: size.height - 48, width: size.width, height: 48)
        context.fill(Path(fade), with: .linearGradient(Gradient(colors: [BBColor.background.opacity(0), BBColor.background]),
                                                      startPoint: CGPoint(x: 0, y: fade.minY), endPoint: CGPoint(x: 0, y: fade.maxY)))
    }

    /// A weight plate: outer ring, hub and a slot.
    private static func plate(in r: CGRect) -> Path {
        var p = Path(ellipseIn: r)
        p.addEllipse(in: r.insetBy(dx: r.width * 0.34, dy: r.height * 0.34))
        p.addRect(CGRect(x: r.midX - r.width * 0.05, y: r.minY + r.height * 0.08, width: r.width * 0.1, height: r.height * 0.2))
        return p.normalized(eoFill: true)
    }

    /// A sheet torn on all four edges.
    static func torn(_ r: CGRect, rng: inout BBFXRandom) -> Path {
        var p = Path()
        func jag(_ from: CGPoint, _ to: CGPoint, _ depth: CGFloat, inward: CGVector) {
            let steps = max(2, Int(hypot(to.x - from.x, to.y - from.y) / 11))
            for i in 1...steps {
                let f = CGFloat(i) / CGFloat(steps)
                let d = CGFloat(rng.range(0, Double(depth)))
                p.addLine(to: CGPoint(x: from.x + (to.x - from.x) * f + inward.dx * d, y: from.y + (to.y - from.y) * f + inward.dy * d))
            }
        }
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        jag(CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), 8, inward: CGVector(dx: 0, dy: 1))
        jag(CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), 5, inward: CGVector(dx: -1, dy: 0))
        jag(CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), 10, inward: CGVector(dx: 0, dy: -1))
        jag(CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY), 5, inward: CGVector(dx: 1, dy: 0))
        p.closeSubpath()
        return p
    }

    /// One printed motif per poster: halftone, stripes, a burst or bars.
    static func motif(_ kind: Int, in r: CGRect, rng: inout BBFXRandom, context: inout GraphicsContext, accent: Color) {
        let ink = [accent, BBColor.yellow, BBFX.cyan, BBFX.pink, BBColor.paper][Int(rng.next() * 5) % 5].opacity(0.2)
        switch kind {
        case 0:
            var dots = Path()
            let c = CGPoint(x: r.midX + CGFloat(rng.range(-30, 30)), y: r.midY + CGFloat(rng.range(-30, 30)))
            var y = r.minY
            while y < r.maxY {
                var x = r.minX
                while x < r.maxX {
                    let d = hypot(x - c.x, y - c.y) / max(r.width, r.height)
                    let rad = max(0, 3.4 * (1 - d * 1.5))
                    if rad > 0.4 { dots.addEllipse(in: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2)) }
                    x += 9
                }
                y += 9
            }
            context.fill(dots, with: .color(ink))
        case 1:
            var stripes = Path()
            var x = r.minX - r.height
            while x < r.maxX {
                stripes.move(to: CGPoint(x: x, y: r.maxY)); stripes.addLine(to: CGPoint(x: x + r.height, y: r.minY))
                x += 22
            }
            context.stroke(stripes, with: .color(ink), lineWidth: 9)
        case 2:
            let b = BBJaggedBurst(points: 16, seed: UInt64(rng.range(1, 99)), depth: 0.3)
                .path(in: r.insetBy(dx: r.width * 0.12, dy: r.height * 0.14))
            context.fill(b, with: .color(ink))
            context.stroke(b, with: .color(.black.opacity(0.35)), lineWidth: 3)
        default:
            for i in 0..<3 {
                let bar = CGRect(x: r.minX + 14, y: r.minY + 26 + CGFloat(i) * 34, width: r.width * CGFloat(rng.range(0.4, 0.8)), height: 18)
                context.fill(Path(bar), with: .color(ink))
            }
            var dots = Path()
            var y = r.maxY - 60
            while y < r.maxY {
                var x = r.minX
                while x < r.maxX { dots.addEllipse(in: CGRect(x: x, y: y, width: 3, height: 3)); x += 8 }
                y += 8
            }
            context.fill(dots, with: .color(ink))
        }
    }
}

// MARK: - Holo

private struct HoloAutoSweep: EnvironmentKey { static let defaultValue = false }

public extension EnvironmentValues {
    /// When true, holo and foil surfaces sweep on their own if device motion is unavailable (simulator, iPad without
    /// sensors). The effect stages set it; the binder leaves it off so a grid of foils stays still.
    var bbHoloAutoSweep: Bool {
        get { self[HoloAutoSweep.self] }
        set { self[HoloAutoSweep.self] = newValue }
    }
}

/// The CSS `.holo` band (115°, magenta → cyan → lime → yellow, screen blend) sliding across a card face.
/// `phase` −1…1 positions the band; the frame drives it from device tilt (or a gentle auto-sweep).
public struct BBHoloBand: View {
    let phase: Double
    public init(phase: Double) { self.phase = phase }
    public var body: some View {
        GeometryReader { geo in
            let shift = CGFloat(phase) * 0.45
            LinearGradient(stops: [
                .init(color: .clear, location: 0.14),
                .init(color: Color(.sRGB, red: 1, green: 0, blue: 200 / 255, opacity: 0.42), location: 0.30),
                .init(color: Color(.sRGB, red: 0, green: 240 / 255, blue: 1, opacity: 0.42), location: 0.43),
                .init(color: Color(.sRGB, red: 184 / 255, green: 1, blue: 0, opacity: 0.46), location: 0.56),
                .init(color: Color(.sRGB, red: 1, green: 212 / 255, blue: 0, opacity: 0.35), location: 0.67),
                .init(color: .clear, location: 0.82),
            ], startPoint: UnitPoint(x: 0.08 + shift, y: 0.2), endPoint: UnitPoint(x: 0.92 + shift, y: 0.8))
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .blendMode(.screen)
        .allowsHitTesting(false)
    }
}

// MARK: - Slam (the sticker landing)

public extension View {
    /// The sticker slap, as a pure function of the reveal time: flies in rotated and large from above, squashes on
    /// contact, settles at `angle` with a hard ink shadow that shrinks as it lands. Pop level: a small scale pop.
    func bbSlam(_ fx: BBCardFX, reveal t: Double, angle: Double = 0, cornerRadius: CGFloat = 10) -> some View {
        modifier(Slam(fx: fx, t: t, angle: angle, radius: cornerRadius))
    }

    /// The small screen shake on impact (loud and breakout only).
    func bbImpactShake(_ fx: BBCardFX, reveal t: Double) -> some View {
        let hit = BBFXTime.impact(fx.level)
        let k = fx.level == .pop ? 0 : (fx.level == .breakout ? 1.25 : 0.85) * fx.intensity
        let x = BBFXTime.track(t, [(hit, 0), (hit + 0.04, -7), (hit + 0.09, 6), (hit + 0.14, -4), (hit + 0.2, 2), (hit + 0.28, 0)])
        let y = BBFXTime.track(t, [(hit, 0), (hit + 0.04, 5), (hit + 0.09, -3), (hit + 0.15, 2), (hit + 0.24, 0)])
        return offset(x: CGFloat(x * k), y: CGFloat(y * k))
    }
}

private struct Slam: ViewModifier {
    let fx: BBCardFX
    let t: Double
    let angle: Double
    let radius: CGFloat

    func body(content: Content) -> some View {
        let hit = BBFXTime.impact(fx.level)
        let pop = fx.level == .pop
        let k = fx.intensity
        // Flight: from above right, rotated, large; contact at `hit`.
        let fly = 1 - BBFXTime.ramp(t, from: 0, to: hit)
        let flyEase = pow(fly, 1.6)
        let dx = (pop ? 0 : 80) * flyEase * k
        let dy = (pop ? -40 : -300) * flyEase * k
        let spin = (pop ? -6 : -26) * flyEase * k
        let grow = 1 + (pop ? 0.18 : 0.5) * flyEase * k
        // Squash and settle after contact.
        let sx = BBFXTime.track(t, [(hit, 1), (hit + 0.05, pop ? 1.06 : 1.14), (hit + 0.13, pop ? 0.98 : 0.95), (hit + 0.26, 1.02), (hit + 0.4, 1)])
        let sy = BBFXTime.track(t, [(hit, 1), (hit + 0.05, pop ? 0.94 : 0.84), (hit + 0.13, pop ? 1.03 : 1.06), (hit + 0.26, 0.99), (hit + 0.4, 1)])
        let wobble = BBFXTime.track(t, [(hit, 0), (hit + 0.08, pop ? 1.5 : 4), (hit + 0.22, pop ? -0.8 : -2), (hit + 0.4, 0)])
        let lift = CGFloat(18 * flyEase * k)
        let visible = t <= 0 ? 0.0 : 1.0
        return content
            .background(
                RoundedRectangle(cornerRadius: radius).fill(BBColor.ink)
                    .offset(x: 4 + lift, y: 5 + lift * 1.2)
                    .opacity(flyEase > 0.01 ? 1 : 0)
            )
            .scaleEffect(x: sx * grow, y: sy * grow, anchor: .bottom)
            .rotationEffect(.degrees(angle + spin + wobble))
            .offset(x: dx, y: dy)
            .opacity(visible)
    }
}

/// One white impact frame (about 60 ms) at contact; loud and breakout only.
public struct BBImpactFlash: View {
    let fx: BBCardFX
    let reveal: Double
    public init(_ fx: BBCardFX, reveal: Double) { self.fx = fx; self.reveal = reveal }
    public var body: some View {
        let hit = BBFXTime.impact(fx.level)
        let on = fx.level != .pop && reveal >= hit && reveal < hit + 0.06
        Color.white.opacity(on ? (fx.level == .breakout ? 0.92 : 0.8) * min(1, fx.intensity) : 0)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A sound word punched in at impact: starts tiny and over-large, snaps to size with a tilt.
public struct BBFXSoundWord: View {
    let word: Text
    let fx: BBCardFX
    let reveal: Double
    let size: CGFloat
    let angle: Double
    let color: Color
    public init(_ word: Text, fx: BBCardFX, reveal: Double, size: CGFloat = 44, angle: Double = -9, color: Color = BBColor.yellow) {
        self.word = word; self.fx = fx; self.reveal = reveal; self.size = size; self.angle = angle; self.color = color
    }
    public var body: some View {
        let hit = BBFXTime.impact(fx.level) + 0.02
        let s = BBFXTime.track(reveal, [(hit, 0.2), (hit + 0.08, 1.4), (hit + 0.2, 0.94), (hit + 0.32, 1)])
        let spin = BBFXTime.track(reveal, [(hit, -24), (hit + 0.12, 6), (hit + 0.3, 0)])
        BBSoundWord(word, color: color, size: size, angle: angle)
            .scaleEffect(s)
            .rotationEffect(.degrees(spin))
            .opacity(reveal >= hit ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The stamp's entrance: slapped down from twice its size a beat after the card.
public extension View {
    func bbStampIn(_ fx: BBCardFX, reveal t: Double) -> some View {
        let at = BBFXTime.impact(fx.level) + 0.18
        let s = BBFXTime.track(t, [(at, 2.1), (at + 0.07, 0.9), (at + 0.16, 1.04), (at + 0.26, 1)])
        return scaleEffect(s).opacity(t >= at ? 1 : 0)
    }
}

// MARK: - Composite stage

/// Every effect composed around one card, for the single-card showcase and the fixture gallery. The card view is the
/// caller's (normally the app's card print); `cardSize` is its laid-out size. `wall` puts the poster wall behind
/// the panel. `stamp` and `word` are the localized labels (nil hides them; pop level never shows them).
public struct BBCardStage<Card: View>: View {
    let fx: BBCardFX
    let trigger: Int
    let frozen: Double?
    let cardSize: CGSize
    let wall: Bool
    let stamp: Text?
    let word: Text?
    let card: Card

    public init(fx: BBCardFX, trigger: Int = 0, frozen: Double? = nil, cardSize: CGSize, wall: Bool = true,
                stamp: Text? = nil, word: Text? = nil, @ViewBuilder card: () -> Card) {
        self.fx = fx; self.trigger = trigger; self.frozen = frozen; self.cardSize = cardSize; self.wall = wall
        self.stamp = stamp; self.word = word; self.card = card()
    }

    public var body: some View {
        BBRevealClock(trigger: trigger, fx: fx, frozen: frozen) { t in
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let center = CGPoint(x: w / 2, y: h * 0.47)
                let breakout = fx.level == .breakout
                let panel = CGSize(width: w - 40, height: min(h * 0.74, cardSize.height * (breakout ? 0.86 : 1.18)))
                ZStack {
                    if wall { BBPosterWall(seed: 5, accent: fx.tint) }
                    BBFXPanel(angle: 1.2) {
                        BBFXBackdrop(fx, center: .center, reveal: t)
                    }
                    .frame(width: panel.width, height: panel.height)
                    .position(center)
                    if fx.level != .pop {
                        BBSpraySplat(fx, reveal: t, seed: UInt64(17 + fx.rarity.rawValue))
                            .frame(width: cardSize.width * 2.0, height: cardSize.height * 1.45)
                            .position(x: center.x - cardSize.width * 0.22, y: center.y + cardSize.height * 0.16)
                    }
                    BBMarkerDoodles(fx, reveal: t)
                        .frame(width: cardSize.width, height: cardSize.height)
                        .position(center)
                    card
                        .frame(width: cardSize.width, height: cardSize.height)
                        .environment(\.bbHoloAutoSweep, true)
                        .scaleEffect(breakout ? 1.08 : 1)
                        .bbSlam(fx, reveal: t, angle: breakout ? -5 : -3)
                        .position(center)
                    // Below the card: the stamp on the left, the sound word on the right; neither touches the card.
                    let bottom = center.y + cardSize.height * (breakout ? 0.54 : 0.5)
                    if let stamp, fx.level != .pop {
                        BBStencilStamp(stamp, color: fx.holo ? BBColor.lime : BBColor.paper, angle: -6, size: 26)
                            .bbStampIn(fx, reveal: t)
                            .fixedSize()
                            .frame(width: center.x - 24, alignment: .leading)
                            .position(x: 16 + (center.x - 24) / 2, y: bottom + 40)
                    }
                    if let word, fx.level != .pop {
                        BBFXSoundWord(word, fx: fx, reveal: t, size: breakout ? 48 : 42, angle: -8)
                            .position(x: center.x + cardSize.width * 0.36, y: bottom + 16)
                    }
                    BBImpactFlash(fx, reveal: t)
                }
                .bbImpactShake(fx, reveal: t)
                .frame(width: w, height: h)
            }
        }
    }
}
