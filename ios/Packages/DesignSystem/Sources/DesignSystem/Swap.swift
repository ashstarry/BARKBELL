// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// Components for the in-workout swap sheet ("I don't have this machine", `b8_gear_menu.html` right phone) and the
// sheets designed in the same language (the workout's exercise list, the cardio machine list).
// Values are the CSS values as written; 1 CSS px = 1 pt.

public extension BBColor {
    /// `#FFF9EA` — a choice row on the paper sheet.
    static let swapSlip = Color(bbRGB: 0xFFF9EA)
    /// `#8D846C` — the paper sheet's grip.
    static let swapGrip = Color(bbRGB: 0x8D846C)
}

// MARK: - .swap-sheet

/// `.swap-sheet`: a paper sheet rising from the bottom edge — 3 pt ink border on top and sides, radius 24 on top,
/// a `0 −3 0` ink line above it, padding 10 18 33, and the 36 × 4 `#8D846C` grip (12 pt above the content).
/// `bottomInset` replaces the CSS 33 pt bottom padding when the sheet does not reach the screen's bottom edge.
public struct BBSwapSheet<Content: View>: View {
    let bottomInset: CGFloat
    let content: Content
    public init(bottomInset: CGFloat = 33, @ViewBuilder content: () -> Content) {
        self.bottomInset = bottomInset; self.content = content()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule().fill(BBColor.swapGrip).frame(width: 36, height: 4).frame(maxWidth: .infinity)
                .padding(.bottom, 12).accessibilityHidden(true)
            content
        }
        .padding(.top, 10 + 3).padding(.horizontal, 18 + 3).padding(.bottom, bottomInset)
        .foregroundStyle(BBColor.ink)
        .background { BBSwapSheetFace() }
    }
}

/// The sheet's face alone (paper, top-and-sides ink border, the ink line above), for hosts that size the sheet
/// themselves.
public struct BBSwapSheetFace: View {
    public init() {}
    public var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .circular)
        ZStack {
            shape.fill(BBColor.ink).offset(y: -3)
            shape.fill(BBColor.paper)
            // Border on the top and both sides only: the bottom edge runs off the screen.
            shape.strokeBorder(BBColor.ink, lineWidth: 3).padding(.bottom, -8).mask(Rectangle())
        }
        .ignoresSafeArea(edges: .bottom)
    }
}

// MARK: - .lift-label

/// `.lift-label`: which lift is being swapped — an ink strip (Barlow 800 14, capitals, .08em, paper lettering,
/// padding 2 8, rotate(−2°)) led by the 17 pt swap icon, 5 pt gap.
public struct BBLiftLabel: View {
    let text: Text
    let glyph: BBGlyph
    public init(_ text: Text, glyph: BBGlyph = .swap) { self.text = text; self.glyph = glyph }
    public var body: some View {
        HStack(spacing: 5) {
            BBIcon(glyph, size: 17)
            text.font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(1.12).textCase(.uppercase)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(BBColor.paper)
        .padding(.horizontal, 8).padding(.vertical, 2)
        .background(BBColor.ink)
        .rotationEffect(.degrees(-2))
    }
}

/// `.swap-sheet h1`: Anton 39 / 1.08, capitals (6 pt above, 13 below).
public struct BBSwapTitle: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        BBParagraph([BBRun(text, .anton, 39, color: BBColor.ink, uppercase: true)], lineHeight: 1.08, relativeTo: .largeTitle)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - .subs > div

/// `.subs > div`: one stand-in to pick — at least 49 pt, padding 6 12, 2 pt ink border, radius 6, `#FFF9EA`,
/// `2 3 0` ink drop; the name in Barlow 700 20 and a 22 pt arrow at the end. `leading` takes an optional picture.
public struct BBSwapRow<Leading: View, Trailing: View>: View {
    let title: Text
    let lit: Bool
    let leading: Leading
    let trailing: Trailing
    public init(_ title: Text, lit: Bool = false, @ViewBuilder leading: () -> Leading,
                @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.lit = lit; self.leading = leading(); self.trailing = trailing()
    }
    public var body: some View {
        HStack(spacing: 10) {
            leading
            title.font(BBFont.face(.barlow(700), 20, relativeTo: .title3)).foregroundStyle(BBColor.ink)
                .multilineTextAlignment(.leading).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 12 + 2).padding(.vertical, 6 + 2)
        .frame(maxWidth: .infinity, minHeight: 49)
        .bbBox(6, fill: lit ? BBColor.lime : BBColor.swapSlip, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 3))
        .contentShape(Rectangle())
    }
}

public extension BBSwapRow where Leading == EmptyView, Trailing == BBIcon {
    /// The prototype's row: a name and the arrow.
    init(_ title: Text) {
        self.init(title, leading: { EmptyView() }, trailing: { BBIcon(.arrow) })
    }
}

// MARK: - .missing

/// `.missing`: the way out when the machine is not there at all — ink panel (radius 8, padding 12, 18 pt above),
/// lime 22 pt icon, the line in Barlow 800 19 / 1.1 over the promise (Barlow 500 15, 3 pt down), paper lettering.
public struct BBMissingKey: View {
    let title: String
    let detail: Text?
    let glyph: BBGlyph
    public init(title: String, detail: Text?, glyph: BBGlyph = .swap) { self.title = title; self.detail = detail; self.glyph = glyph }
    public var body: some View {
        HStack(spacing: 12) {
            BBIcon(glyph).foregroundStyle(BBColor.lime)
            VStack(alignment: .leading, spacing: 3) {
                BBParagraph([BBRun(title, .barlow(800), 19, color: BBColor.paper)], lineHeight: 1.1, relativeTo: .headline)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    detail.font(BBFont.face(.barlow(500), 15, relativeTo: .subheadline)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(BBColor.paper)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bbBox(8, fill: BBColor.ink)
        .contentShape(Rectangle())
    }
}

// MARK: - designed: the workout's exercise list

/// A small square of exercise art for a `BBSwapRow` (40 pt, radius 4, 2 pt ink, paper behind).
public struct BBSwapThumb: View {
    let image: Image
    public init(_ image: Image) { self.image = image }
    public var body: some View {
        image.resizable().scaledToFill().frame(width: 36, height: 36).clipped()
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .padding(2)
            .bbBox(4, fill: BBColor.paper, border: BBColor.ink, width: 2)
    }
}

/// The trailing count of an exercise row: "2/4" in JetBrains Mono 800 15; a finished lift shows the logger's lime tick.
public struct BBSwapCount: View {
    let text: Text
    let done: Bool
    public init(_ text: Text, done: Bool) { self.text = text; self.done = done }
    public var body: some View {
        if done {
            BBIcon(.check, size: 20, stroke: 3.4).foregroundStyle(BBColor.ink)
                .frame(width: 32, height: 28)
                .bbBox(8, fill: BBColor.lime, border: BBColor.ink, width: 2)
        } else {
            text.font(BBFont.face(.mono(800), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.ink).fixedSize()
        }
    }
}
