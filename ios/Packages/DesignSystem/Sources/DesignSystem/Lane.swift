// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// What a lane sits on; it sets the look of its "more" key.
public enum BBLaneSurface: Sendable {
    /// A dark card: the key is the card's fill with a hairline edge and a lime chevron.
    case dark
    /// The paper drawer: the key is ink with a paper chevron.
    case paper
}

/// TASK-028 A1: the one sideways lane of the app (the move lane on the home card, the library's chip rows).
///
/// - Lay it out in the surface's inner content area (between the surface's inner margins). At rest the content starts
///   at the left margin and is clipped at the right one; while scrolled it is clipped at both margins alike. Both
///   clip lines sit `bleed` outside the margins (room for a number badge or a hard drop that pokes out of an item).
/// - While there is more to the right, a small chevron key sits on the right margin line, `keyCenter` from the lane's
///   top (nil: the middle). A tap scrolls forward one page: the first item not wholly in view becomes the first one.
///   It goes when the lane reaches its end and comes back when it leaves it. 44 pt touch area, reaching out over the
///   margin rather than over the items.
/// - Mark every item of the content with `bbLaneItem(_:)` (the paging targets). The content draws its own row (an
///   `HStack`; add `scrollTargetLayout()` to it when `snap` is on).
/// - `peek`: once, a short slide to the left and a spring back when the lane has more than fits (not under Reduce
///   Motion); `didPeek` runs when it happens.
// DECISION: while scrolled, content is clipped at both margins alike (not passed under them), 5 pt outside each margin
// so the home tiles' number badges and every item's hard drop are not cut at rest. On paper the key is ink with a paper
// chevron (the magnifier key's family, but no drop: quiet). The key is hidden from VoiceOver (it reaches every item by
// swiping), so it adds no string.
public struct BBLane<Content: View>: View {
    let surface: BBLaneSurface
    let bleed: CGFloat
    let keyCenter: CGFloat?
    let snap: Bool
    let peek: Bool
    let didPeek: () -> Void
    let start: AnyHashable?
    let content: Content
    @State private var width: CGFloat = 0
    @State private var more = false
    @State private var nudge: CGFloat = 0
    @State private var pages = 0
    @State private var track = Track()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The content's position and its items' frames, read when the key is tapped (not drawn, so no state).
    private final class Track {
        var minX: CGFloat = 0
        var items: [BBLaneItemFrame] = []
    }

    /// `start`: the item (its `bbLaneItem` id) the lane opens on, at its left margin (nil: the first).
    public init(surface: BBLaneSurface, bleed: CGFloat = 5, keyCenter: CGFloat? = nil, snap: Bool = false, peek: Bool = false,
                didPeek: @escaping () -> Void = {}, start: AnyHashable? = nil, @ViewBuilder content: () -> Content) {
        self.surface = surface; self.bleed = bleed; self.keyCenter = keyCenter; self.snap = snap; self.peek = peek
        self.didPeek = didPeek; self.start = start; self.content = content()
    }

    /// The chevron key's side.
    public static var keySize: CGFloat { 24 }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                content
                    .coordinateSpace(name: BBLaneSpace.content)
                    .onPreferenceChange(BBLaneItemKey.self) { track.items = $0 }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(BBLaneSpace.lane)) } action: { frame in
                        track.minX = frame.minX
                        let now = width > 0 && frame.maxX > width - bleed + 1
                        if now != more { withAnimation(.easeOut(duration: 0.16)) { more = now } }
                    }
                    .offset(x: nudge)
            }
            .modifier(BBLaneSnap(on: snap))
            .contentMargins(.horizontal, bleed, for: .scrollContent)
            .coordinateSpace(name: BBLaneSpace.lane)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .padding(.horizontal, -bleed)
            .overlay(alignment: keyCenter == nil ? .trailing : .topTrailing) {
                if more { key(proxy).transition(.opacity.combined(with: .scale(scale: 0.7))) }
            }
            .sensoryFeedback(.selection, trigger: pages)
            .onAppear { if let start { proxy.scrollTo(start, anchor: .leading) } }
            .task {
                guard peek, !reduceMotion else { return }
                try? await Task.sleep(for: .milliseconds(450))
                guard more, !Task.isCancelled else { return }
                didPeek()
                withAnimation(.easeOut(duration: 0.2)) { nudge = -28 }
                try? await Task.sleep(for: .milliseconds(200))
                withAnimation(.spring(response: 0.45, dampingFraction: 0.5)) { nudge = 0 }
            }
        }
    }

    private func key(_ proxy: ScrollViewProxy) -> some View {
        let side = Self.keySize
        return Button { page(proxy) } label: {
            BBOnboard.Icon(.right, size: 14, stroke: 3.4)
                .foregroundStyle(surface == .dark ? BBColor.lime : BBColor.paper)
                .frame(width: side, height: side)
                .bbBox(7, fill: surface == .dark ? BBColor.card : BBColor.ink,
                       border: surface == .dark ? BBColor.line : nil, width: surface == .dark ? 1 : 0)
                // The 44 pt target reaches out over the margin: over the items it covers only the key's own half.
                .padding(.leading, 12 - side / 2).frame(width: 44, height: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle())
        // Centred on the right margin line: the target's left edge 12 pt inside it.
        .offset(x: 44 - 12, y: keyCenter.map { $0 - 22 } ?? 0)
        // VoiceOver reaches every item of a lane by swiping; the key only saves a thumb the drag.
        .accessibilityHidden(true)
        .accessibilityIdentifier("lane.more")
    }

    /// Scroll so the first item not wholly in view becomes the first one.
    private func page(_ proxy: ScrollViewProxy) {
        let edge = width - bleed + 0.5
        guard let next = track.items.sorted(by: { $0.minX < $1.minX }).first(where: { track.minX + $0.maxX > edge }) else { return }
        pages += 1
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.9)) {
            proxy.scrollTo(next.id, anchor: .leading)
        }
    }
}

/// Snaps a lane to its items when `on`.
private struct BBLaneSnap: ViewModifier {
    let on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if on { content.scrollTargetBehavior(.viewAligned) } else { content }
    }
}

enum BBLaneSpace {
    static let lane = "bb.lane"
    static let content = "bb.lane.content"
}

/// One item of a `BBLane` and where it sits in the lane's content (not moved by scrolling).
public struct BBLaneItemFrame: Equatable {
    let id: AnyHashable
    let minX: CGFloat
    let maxX: CGFloat
}

struct BBLaneItemKey: PreferenceKey {
    static let defaultValue: [BBLaneItemFrame] = []
    static func reduce(value: inout [BBLaneItemFrame], nextValue: () -> [BBLaneItemFrame]) { value += nextValue() }
}

public extension View {
    /// Marks an item of a `BBLane` (its paging target); `id` also becomes the view's `id` for `ScrollViewReader`.
    func bbLaneItem<ID: Hashable>(_ id: ID) -> some View {
        self.id(id).background {
            GeometryReader { box in
                let frame = box.frame(in: .named(BBLaneSpace.content))
                Color.clear.preference(key: BBLaneItemKey.self,
                                       value: [BBLaneItemFrame(id: AnyHashable(id), minX: frame.minX, maxX: frame.maxX)])
            }
        }
    }
}
