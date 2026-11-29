// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// The feel pass's "slam" (`handoff/_FEEL.md`) for things that change in place: whenever `trigger` changes, the view
/// waits `delay`, jumps to ×`scale` and `angle`°, then springs home with a little overshoot (about 0.2 s). Under Reduce
/// Motion it only dips its opacity for a moment. Nothing waits for it: taps go through at once.
struct ComicSlam<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger
    var delay: Double = 0
    var scale: CGFloat = 1.1
    var angle: Double = 2
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Pose { var scale: CGFloat = 1; var angle: Double = 0; var opacity: Double = 1 }

    func body(content: Content) -> some View {
        let fade = reduceMotion
        return content.keyframeAnimator(initialValue: Pose(), trigger: trigger) { view, pose in
            view.scaleEffect(pose.scale).rotationEffect(.degrees(pose.angle)).opacity(pose.opacity)
        } keyframes: { _ in
            KeyframeTrack(\.scale) {
                LinearKeyframe(1, duration: delay)
                MoveKeyframe(fade ? 1 : scale)
                SpringKeyframe(1, duration: 0.24, spring: .init(response: 0.22, dampingRatio: 0.55))
            }
            KeyframeTrack(\.angle) {
                LinearKeyframe(0, duration: delay)
                MoveKeyframe(fade ? 0 : angle)
                SpringKeyframe(0, duration: 0.24, spring: .init(response: 0.22, dampingRatio: 0.55))
            }
            KeyframeTrack(\.opacity) {
                LinearKeyframe(1, duration: delay)
                MoveKeyframe(fade ? 0.55 : 0.6)
                LinearKeyframe(1, duration: fade ? 0.18 : 0.08)
            }
        }
    }
}

extension View {
    /// Slams the view in place whenever `trigger` changes (see `ComicSlam`).
    func comicSlam<Trigger: Equatable>(_ trigger: Trigger, delay: Double = 0, scale: CGFloat = 1.1, angle: Double = 2) -> some View {
        modifier(ComicSlam(trigger: trigger, delay: delay, scale: scale, angle: angle))
    }
}
