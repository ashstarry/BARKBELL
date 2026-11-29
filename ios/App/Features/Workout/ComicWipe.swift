// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// The comic panel wipe (`handoff/_FEEL.md`, "Wipe"): a black panel with a hard diagonal edge and a lime stripe
/// along it, crossing the screen from left to right. `lead` (0…1) is how far its front edge has come (0: off the
/// left, 1: everything covered); `trail` (0…1) is how far its back edge has followed (1: gone off the right).
struct ComicWipeShape: Shape {
    var lead: CGFloat
    var trail: CGFloat
    /// The edge's horizontal run from top to bottom, as a share of the height.
    var slant: CGFloat = 0.22

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(lead, trail) }
        set { lead = newValue.first; trail = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let run = rect.height * slant
        // An edge at `v` runs from (v·(W+run), top) down to (v·(W+run) − run, bottom).
        func top(_ v: CGFloat) -> CGFloat { rect.minX + v * (rect.width + run) }
        var p = Path()
        guard lead > trail else { return p }
        p.move(to: CGPoint(x: top(trail), y: rect.minY))
        p.addLine(to: CGPoint(x: top(lead), y: rect.minY))
        p.addLine(to: CGPoint(x: top(lead) - run, y: rect.maxY))
        p.addLine(to: CGPoint(x: top(trail) - run, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// The black panel with its lime edge, full screen. The stripe rides the edge that is moving.
struct ComicWipePanel<Content: View>: View {
    let lead: CGFloat
    let trail: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width + 1
            // The stripe is about 9 pt wide on the screen, whatever the screen.
            let band = 9 / max(1, w + geo.size.height * 0.22)
            let movingFront = trail <= 0
            ZStack {
                ComicWipeShape(lead: lead, trail: trail).fill(BBColor.ink)
                content
                    .frame(width: geo.size.width, height: geo.size.height)
                    .mask(ComicWipeShape(lead: lead, trail: trail))
                if movingFront {
                    // Once the panel covers everything, its front edge (and the stripe) has left the screen.
                    if lead < 1 { ComicWipeShape(lead: lead, trail: max(0, lead - band)).fill(BBColor.lime) }
                } else {
                    ComicWipeShape(lead: min(1, trail + band), trail: trail).fill(BBColor.lime)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A full-screen wipe that starts with the screen covered and opens to the right (the result arriving after
/// FINISH, TASK-025), or a whole wipe across (between the result's steps). Reduce Motion: a short black fade.
struct ComicWipeReveal: View {
    /// Starts covered (true) or wipes in first (false; then `covered` runs at full cover).
    let startsCovered: Bool
    var covered: () -> Void = {}
    var done: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lead: CGFloat = 0
    @State private var trail: CGFloat = 0
    @State private var fade: Double = 0

    static let close = 0.13
    static let open = 0.17

    var body: some View {
        Group {
            if reduceMotion {
                BBColor.ink.opacity(fade).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            } else {
                ComicWipePanel(lead: lead, trail: trail) { EmptyView() }
            }
        }
        .task {
            if reduceMotion {
                if startsCovered { fade = 1 } else {
                    withAnimation(.easeOut(duration: 0.12)) { fade = 1 }
                    try? await Task.sleep(for: .milliseconds(120))
                    covered()
                }
                withAnimation(.easeOut(duration: 0.18)) { fade = 0 }
                try? await Task.sleep(for: .milliseconds(180))
                done()
                return
            }
            if startsCovered { lead = 1 } else {
                withAnimation(.easeIn(duration: Self.close)) { lead = 1 }
                try? await Task.sleep(for: .milliseconds(Int(Self.close * 1000)))
                covered()
            }
            withAnimation(.easeOut(duration: Self.open)) { trail = 1 }
            try? await Task.sleep(for: .milliseconds(Int(Self.open * 1000) + 20))
            done()
        }
    }
}
