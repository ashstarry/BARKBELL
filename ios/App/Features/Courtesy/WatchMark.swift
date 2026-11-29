// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// A tiny Apple Watch drawn in code (24-unit box): the case, the two strap stubs and the crown.
struct WatchGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: rect.minX + x * s, y: rect.minY + y * s, width: w * s, height: h * s)
        }
        var p = Path()
        p.addRoundedRect(in: r(5.5, 5.5, 12, 13), cornerSize: CGSize(width: 3.6 * s, height: 3.6 * s))
        p.addRoundedRect(in: r(7.5, 1.5, 8, 4), cornerSize: CGSize(width: 1.2 * s, height: 1.2 * s))
        p.addRoundedRect(in: r(7.5, 18.5, 8, 4), cornerSize: CGSize(width: 1.2 * s, height: 1.2 * s))
        p.addRoundedRect(in: r(17.5, 9.5, 2.2, 4), cornerSize: CGSize(width: 0.8 * s, height: 0.8 * s))
        return p
    }
}

/// The watch symbol at a size: outlined (lime stroke) or solid lime with an ink face line.
struct WatchSymbol: View {
    var solid = false
    var size: CGFloat = 14
    var color: Color = BBColor.lime
    var body: some View {
        ZStack {
            if solid {
                WatchGlyph().fill(color)
                // The face: an ink tick so the solid mark still reads as a watch.
                Path { p in
                    let s = size / 24
                    p.move(to: CGPoint(x: 11.5 * s, y: 8.5 * s)); p.addLine(to: CGPoint(x: 11.5 * s, y: 12 * s))
                    p.addLine(to: CGPoint(x: 14 * s, y: 13.5 * s))
                }
                .stroke(BBColor.ink, style: StrokeStyle(lineWidth: max(1, 1.8 * size / 24), lineCap: .round, lineJoin: .round))
            } else {
                WatchGlyph().stroke(color, style: StrokeStyle(lineWidth: max(1.2, 2 * size / 24), lineJoin: .round))
            }
        }
        .frame(width: size, height: size)
    }
}

/// `docs/02` §5.41: the connected mark in the corner of the Train header and the logger header — outlined while the
/// watch app is reachable, solid lime while it follows the live workout, absent in every other state (never a
/// "not connected" warning). A status, not a control: tapping it does nothing.
struct WatchConnectedMark: View {
    let state: WatchPresence.State
    @Environment(\.locale) private var locale

    var body: some View {
        if state == .connected || state == .following {
            let copy = TrainingCopy(locale: locale)
            WatchSymbol(solid: state == .following, size: 14)
                .padding(3)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: copy.text(state == .following ? "courtesy.watch.mark.following" : "courtesy.watch.mark.connected")))
                .accessibilityIdentifier(state == .following ? "watch.mark.following" : "watch.mark.connected")
        }
    }
}

/// The mark bound to the live presence (`WatchPresence.current`).
struct LiveWatchMark: View {
    var presence: WatchPresence = .current
    var body: some View { WatchConnectedMark(state: presence.state) }
}
