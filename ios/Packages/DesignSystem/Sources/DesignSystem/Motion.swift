// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

private struct GalleryReduceMotion: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var galleryReduceMotion: Bool {
        get { self[GalleryReduceMotion.self] }
        set { self[GalleryReduceMotion.self] = newValue }
    }
}

@propertyWrapper struct BBReduceMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    @Environment(\.galleryReduceMotion) private var preview
    var wrappedValue: Bool { system || preview }
}

/// Native spring and fade treatments shared by comic inserts.
public enum BBMotion {
    /// Animation to pair with a view insertion or removal.
    public static func entrance(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.34, dampingFraction: 0.62)
    }

    /// Uses a simple opacity transition with the accessibility setting enabled.
    public static func transition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .scale(scale: 0.72).combined(with: .opacity), removal: .opacity)
    }
}

public extension View {
    /// Punches a newly mounted comic element into place; Reduce Motion uses a fade.
    func bbPunchIn() -> some View { modifier(PunchIn()) }

    /// Shakes horizontally on a new event token; Reduce Motion uses a short opacity pulse.
    func bbShake<Trigger: Equatable>(trigger: Trigger) -> some View { modifier(Shake(trigger: trigger)) }

    /// A pack waiting on the shelf (mock-up b22c, variant A; founder, 2026-11-29: the old wobble stood still, twitched
    /// and stood still again): it pops in the moment the shelf appears (`index` staggers the packs by 70 ms) and never
    /// stands still after that, floating a little. The `lead` pack (the next one to open) also thumps twice every
    /// 2.2 s like something inside wants out; on each thump its outline flashes white and a small glint pops on its
    /// edge. Reduce Motion: nothing moves; the lead pack keeps a thin white rim.
    func bbEagerPack(lead: Bool, index: Int) -> some View { modifier(EagerPack(lead: lead, index: index)) }
}

/// Where a waiting pack is at a moment in time: a pure function of the clock, so nothing can be left half-way when the
/// app leaves the screen and comes back.
struct EagerPose: Equatable {
    var scaleX = 1.0, scaleY = 1.0, angle = 0.0, lift = 0.0
    /// 0 ... 1: the white flash on the outline, and the two glints.
    var flash = 0.0, glintA = 0.0, glintB = 0.0

    static let beat = 2.2
    /// (fraction of the beat, value) pairs, eased between.
    private static func track(_ f: Double, _ keys: [(Double, Double)]) -> Double {
        guard let first = keys.first, let last = keys.last else { return 0 }
        if f <= first.0 { return first.1 }
        if f >= last.0 { return last.1 }
        for i in 1..<keys.count where f <= keys[i].0 {
            let (a, b) = (keys[i - 1], keys[i])
            let u = (f - a.0) / (b.0 - a.0), e = u * u * (3 - 2 * u)
            return a.1 + (b.1 - a.1) * e
        }
        return last.1
    }

    init(at time: TimeInterval, lead: Bool, index: Int) {
        // The float: 5.2 s there and back, each pack a little out of step with its neighbour.
        let wave = sin(time * 2 * .pi / 5.2 + Double(index) * 2.2)
        lift = -2 - 4 * wave
        angle = 1.2 * wave
        guard lead else { return }
        let f = time.truncatingRemainder(dividingBy: Self.beat) / Self.beat
        scaleX = Self.track(f, [(0.46, 1), (0.54, 1.1), (0.61, 0.97), (0.69, 1.12), (0.77, 0.98), (0.86, 1.02), (1, 1)])
        scaleY = Self.track(f, [(0.46, 1), (0.54, 0.94), (0.61, 1.05), (0.69, 0.93), (0.77, 1.04), (0.86, 0.99), (1, 1)])
        angle += Self.track(f, [(0.46, 0), (0.54, -3), (0.61, 2.5), (0.69, -2), (0.77, 1.5), (0.86, -0.5), (1, 0)])
        flash = Self.track(f, [(0.48, 0), (0.54, 1), (0.61, 0.5), (0.69, 1), (0.77, 0.5), (0.88, 0)])
        glintA = Self.track(f, [(0.50, 0), (0.55, 1), (0.61, 0.6), (0.66, 0)])
        glintB = Self.track(f, [(0.65, 0), (0.70, 1), (0.76, 0.6), (0.82, 0)])
    }
}

private struct EagerPack: ViewModifier {
    let lead: Bool
    let index: Int
    @BBReduceMotion var reduceMotion
    @State private var landed = false

    @ViewBuilder func body(content: Content) -> some View {
        if reduceMotion {
            content.shadow(color: .white.opacity(lead ? 0.7 : 0), radius: 1.5)
        } else {
            TimelineView(.animation) { timeline in
                let pose = EagerPose(at: timeline.date.timeIntervalSinceReferenceDate, lead: lead, index: index)
                content
                    .scaleEffect(x: pose.scaleX, y: pose.scaleY, anchor: .bottom)
                    .rotationEffect(.degrees(pose.angle), anchor: .bottom)
                    .offset(y: pose.lift)
                    .shadow(color: .white.opacity(pose.flash), radius: 1.5)
                    .shadow(color: .white.opacity(pose.flash * 0.6), radius: 6)
                    .overlay(alignment: .topTrailing) { glint(pose.glintA, size: 22, turn: 20).offset(x: 9, y: -9) }
                    .overlay(alignment: .bottomLeading) { glint(pose.glintB, size: 15, turn: -20).offset(x: -7, y: -10) }
            }
            // Popped in at once, each pack 70 ms after the one before.
            .scaleEffect(landed ? 1 : 0.3)
            .rotationEffect(.degrees(landed ? 0 : -14))
            .opacity(landed ? 1 : 0)
            .onAppear { withAnimation(.spring(duration: 0.34, bounce: 0.45).delay(Double(index) * 0.07)) { landed = true } }
        }
    }

    /// A four-point white glint, popping from nothing to full and half-way back as `amount` goes 0 → 1 → 0.6 → 0.
    private func glint(_ amount: Double, size: CGFloat, turn: Double) -> some View {
        EagerGlint().fill(.white)
            .frame(width: size, height: size)
            .scaleEffect(0.2 + 0.95 * amount)
            .rotationEffect(.degrees(turn * amount))
            .opacity(min(1, amount * 1.4))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A four-point star with drawn-in sides.
private struct EagerGlint: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY), k = 0.1
        let tips = [CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
        p.move(to: tips[0])
        for i in 1...4 {
            let from = tips[i - 1], to = tips[i % 4]
            // The control point sits close to the centre, on the diagonal between the two tips.
            let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
            p.addQuadCurve(to: to, control: CGPoint(x: c.x + (mid.x - c.x) * k, y: c.y + (mid.y - c.y) * k))
        }
        p.closeSubpath()
        return p
    }
}

private struct PunchIn: ViewModifier {
    @BBReduceMotion var reduceMotion
    @State private var shown = false
    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0)
            .scaleEffect(shown || reduceMotion ? 1 : 0.72)
            .onAppear { withAnimation(BBMotion.entrance(reduceMotion: reduceMotion)) { shown = true } }
            .onDisappear { shown = false }
    }
}

private struct Shake<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger
    @BBReduceMotion var reduceMotion
    func body(content: Content) -> some View {
        let fade = reduceMotion
        return content.keyframeAnimator(initialValue: CGFloat.zero, trigger: trigger) { view, value in
            view.offset(x: fade ? 0 : value)
                .opacity(fade ? 1 - 0.04 * abs(value) : 1)
        } keyframes: { _ in
            LinearKeyframe(-5, duration: 0.045)
            LinearKeyframe(4, duration: 0.075)
            LinearKeyframe(-2, duration: 0.065)
            LinearKeyframe(0, duration: 0.055)
        }
    }
}

struct InterpolatedNumber: Animatable, View {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View {
        Text(value, format: .number.precision(.fractionLength(0))).monospacedDigit()
    }
}

/// Animates from each previous score to its replacement. VoiceOver reads the exact target.
public struct BBCountUp: View {
    let value: Int
    @BBReduceMotion private var reduceMotion

    /// Provide the latest whole score. Changes to this value trigger the animation.
    public init(_ value: Int) { self.value = value }

    public var body: some View {
        Group {
            if reduceMotion {
                ZStack { Text(value, format: .number).id(value).transition(.opacity) }
                    .animation(.easeOut(duration: 0.18), value: value)
            } else {
                InterpolatedNumber(value: Double(value))
                    .animation(.easeOut(duration: 0.45), value: value)
            }
        }
        .font(BBFont.digits).accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(value, format: .number))
    }
}
