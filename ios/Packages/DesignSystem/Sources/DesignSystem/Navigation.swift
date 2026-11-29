// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// Bottom destinations in their approved left-to-right order.
public enum BBTab: String, CaseIterable, Identifiable {
    case plan, cards, train, log, body
    public var id: Self { self }
    var labelKey: LocalizedStringKey { LocalizedStringKey("tab." + rawValue) }
}

/// One of the five prototype glyphs, drawn with rounded comic strokes.
public struct BBTabIcon: View {
    let tab: BBTab
    /// Chooses a glyph. Set its size with a square frame.
    public init(_ tab: BBTab) { self.tab = tab }
    public var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 24
            context.translateBy(x: (size.width - scale * 24) / 2, y: (size.height - scale * 24) / 2)
            context.scaleBy(x: scale, y: scale)
            var p = Path()
            func line(_ coordinates: [(CGFloat, CGFloat)]) -> Path {
                var line = Path()
                line.addLines(coordinates.map { CGPoint(x: $0.0, y: $0.1) })
                return line
            }
            switch tab {
            case .train:
                p = line([(13.5,2.5),(6,13.5),(11,13.5),(10,21.5),(18,10),(13,10)])
                p.closeSubpath()
            case .plan:
                p.addRoundedRect(in: CGRect(x: 5, y: 4.5, width: 14, height: 16), cornerSize: .init(width: 2.5, height: 2.5))
                p.addRect(CGRect(x: 9, y: 3.5, width: 6, height: 3))
                p.addPath(line([(8.5,11),(15.5,11)])); p.addPath(line([(8.5,15),(13,15)]))
            case .cards:
                for (x,y,rotation) in [(9.0,13.0,-10.0),(15.0,11.5,8.0)] {
                    let card = Path(roundedRect: .init(x: -5, y: -7, width: 10, height: 14), cornerRadius: 2)
                    p.addPath(card, transform: CGAffineTransform(translationX: x, y: y).rotated(by: rotation * .pi / 180))
                }
            case .log:
                p.addRoundedRect(in: .init(x: 4, y: 5.5, width: 16, height: 14.5), cornerSize: .init(width: 2.5, height: 2.5))
                p.addPath(line([(4,10),(20,10)]))
                for x in [8.5,15.5] { p.addPath(line([(x,3.5),(x,7.5)])) }
                for x in [8.0,11.0,14.0] { p.addPath(line([(x,13.5),(x,17)])) }
                p.addPath(line([(7,17.5),(15.5,13)]))
            case .body:
                // TASK-029 (option 6): a figure flexing one arm, the other hand on the hip.
                p.addEllipse(in: CGRect(x: 12.4 - 2.1, y: 4.6 - 2.1, width: 4.2, height: 4.2))
                p.addPath(line([(7.8,9.2),(17,9.2),(14.9,15.8),(9.9,15.8)])); p.closeSubpath()
                p.addPath(line([(7.8,9.2),(4.2,8.6),(5,4.6)]))
                p.addPath(line([(17,9.2),(20.4,12.6),(15.8,13.2)]))
                p.addPath(line([(9.9,15.8),(9,21.4)])); p.addPath(line([(14.9,15.8),(15.8,21.4)]))
            }
            if tab == .train { context.fill(p, with: .foreground) }
            else { context.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)) }
        }.accessibilityHidden(true)
    }
}

/// `.tabbar`: five tabs on a `#101014` bar with a 2 pt `#23232C` top rule — columns 1fr 1fr 92 1fr 1fr, padding
/// 10 10 0, 94 pt tall including the home-indicator area. `.tab`: 25 pt line icon over the label (Barlow 800 12.5,
/// tracking .1em, `#7B7C8A`; lime when selected), 4 pt apart. `.tab.go`: raised 36 pt, the 74 pt lime knob (radius
/// 22, 3.5 pt ink, 0 6 hard shadow, 5 pt bar-coloured ring, 26 pt lime glow at .45, −4°) with the 40 pt filled bolt
/// turned back upright, and TRAIN in lime 13 pt 3 pt below. The knob hangs over the page; the bar keeps 60 pt.
public struct BBTabBar: View {
    @Binding var selection: BBTab
    let label: (BBTab) -> Text
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Bind to the selected screen; the host initializes its selection to TRAIN.
    public init(selection: Binding<BBTab>) {
        _selection = selection
        label = { Text($0.labelKey) }
    }

    /// Uses caller-supplied labels, e.g. for a standalone gallery.
    public init(selection: Binding<BBTab>, label: @escaping (BBTab) -> Text) {
        _selection = selection
        self.label = label
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(BBTab.allCases) { tab in
                let center = tab == .train
                Button {
                    selection = tab
                } label: {
                    VStack(spacing: center ? 7 : 4) {
                        if center { knob } else { BBTabIcon(tab).frame(width: 25, height: 25) }
                        if !typeSize.isAccessibilitySize || selection == tab {
                            label(tab)
                                .font(BBFont.face(.barlow(800), center ? 13 : 12.5, relativeTo: .caption))
                                .tracking(12.5 * 0.1)
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .frame(height: center ? 16 : 15)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                    .foregroundStyle(center || selection == tab ? BBColor.lime : BBColor.mute)
                    .offset(y: center ? -36 : 0)
                    .frame(minHeight: 48, alignment: .top)
                    .contentShape(Rectangle().offset(y: center ? -36 : 0))
                }
                // TASK-031: a tab is a small key; the TRAIN knob (it only opens the tab) is the big one.
                .buttonStyle(BBPressStyle()).bbKeySound(center ? .big : .small)
                .frame(width: center ? 92 : nil)
                .frame(maxWidth: center ? 92 : .infinity)
                .accessibilityLabel(label(tab))
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10).padding(.top, 12)
        .frame(height: 60, alignment: .top)
        .background {
            VStack(spacing: 0) {
                BBColor.barRule.frame(height: 2)
                BBColor.bar
            }.ignoresSafeArea(edges: .bottom)
        }
        .accessibilityElement(children: .contain)
    }

    private var knob: some View {
        BBTabIcon(.train).frame(width: 40, height: 40).foregroundStyle(BBColor.ink)
            .rotationEffect(.degrees(4))
            .frame(width: 74, height: 74)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 22).fill(BBColor.lime.opacity(0.45)).blur(radius: 13)
                    RoundedRectangle(cornerRadius: 27).fill(BBColor.bar).padding(-5)
                    RoundedRectangle(cornerRadius: 22).fill(Color.black).offset(y: 6)
                    RoundedRectangle(cornerRadius: 22).fill(BBColor.lime)
                }
            }
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(BBColor.ink, lineWidth: 3.5) }
            .rotationEffect(.degrees(-4))
    }
}
