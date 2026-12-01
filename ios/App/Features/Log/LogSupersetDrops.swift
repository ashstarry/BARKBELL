// SPDX-License-Identifier: AGPL-3.0-only
// Adapts openGym history.js (supersetUnits) at e4a68a94 to the LOG workout page (b34, `docs/02` §5.57).
import DesignSystem
import OpenGymCore
import SwiftUI

// b34 on a finished workout's page (mock-up H1c, H2b in `b34_superset_dropset_v4.html`): a superset reads as a paper
// chain key on the joint between its cards, paper A1 / A2 tags beside the names and "SUPERSET · 3 ROUNDS" beside
// the chain; a set with logged drops keeps its row and gets a grey strip hanging under it. Paper and grey only: no
// green link, no salmon drop.

/// Where a workout's supersets sit: the A1 / A2 tag of each move and, on each later member's card, the joint above
/// it. Moves next to each other sharing a group id form one superset (`SupersetGroups.units`); letters by order.
struct LogSupersetLayout: Equatable {
    struct Joint: Equatable {
        /// Rounds of the superset (the most working sets among its members); set on the first joint only.
        var rounds: Int?
        /// The two names the joint links, for VoiceOver.
        var upper: Int, lower: Int
    }
    var tags: [String?]
    var joints: [Joint?]

    init(_ moves: [WorkoutDraft.Move]) {
        tags = Array(repeating: nil, count: moves.count)
        joints = Array(repeating: nil, count: moves.count)
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var letter = 0
        for unit in SupersetGroups.units(moves.map(\.supersetGroup)) where unit.count > 1 {
            let l = String(letters[min(letter, letters.count - 1)])
            letter += 1
            let rounds = unit.map { moves[$0].rows.filter { !$0.isWarmup }.count }.max() ?? 0
            for (k, index) in unit.enumerated() {
                tags[index] = l + String(k + 1)
                if k > 0 { joints[index] = Joint(rounds: k == 1 ? rounds : nil, upper: unit[k - 1], lower: index) }
            }
        }
    }
}

/// `.mini.pp`: the paper tag (Barlow 800 13 / 1.2, tracking .06em, 2 pt ink border, 2 2 hard shadow, radius 4).
struct LogMiniTag: View {
    let text: String
    var body: some View {
        Text(verbatim: text).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.06)
            .foregroundStyle(BBColor.ink).lineLimit(1).fixedSize()
            .frame(height: 15.6)
            .padding(.horizontal, 5 + 2).padding(.vertical, 2)
            .bbBox(4, fill: BBColor.paper, border: BBColor.ink, width: 2, shadow: CGSize(width: 2, height: 2),
                   shadowColor: .black)
    }
}

/// The prototype's two b34 line icons (24-unit box, round caps): the link and the down-right drop arrow.
struct LogLineGlyph: Shape {
    enum Kind { case link, drop }
    let kind: Kind
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func line(_ points: [(CGFloat, CGFloat)]) {
            p.move(to: CGPoint(x: points[0].0, y: points[0].1))
            for point in points.dropFirst() { p.addLine(to: CGPoint(x: point.0, y: point.1)) }
        }
        /// A half circle of radius 3.4 around `center`, from `start` degrees going against the clock (SVG sweep 0).
        func half(_ center: (CGFloat, CGFloat), from start: Double) -> [(CGFloat, CGFloat)] {
            (0...16).map { i in
                let a = (start - Double(i) * 180 / 16) * .pi / 180
                return (center.0 + 3.4 * CGFloat(cos(a)), center.1 + 3.4 * CGFloat(sin(a)))
            }
        }
        switch kind {
        case .drop:
            line([(6, 7), (17, 18)]); line([(17, 9.5), (17, 18), (8.5, 18)])
        case .link:
            line([(10, 14), (14, 10)])
            line([(8.5, 11.5)] + half((9, 15.8), from: 225) + [(13.3, 16.3)])
            line([(15.5, 12.5)] + half((15, 8.2), from: 45) + [(10.7, 7.7)])
        }
        return p.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
    }
}

/// `.link.chain`: the paper chain key on the joint (32 pt circle, 2.5 ink border, 0 3 hard shadow, link 17 / 2.8).
struct LogChainKey: View {
    var body: some View {
        LogLineGlyph(kind: .link).stroke(BBColor.ink, style: StrokeStyle(lineWidth: 2.8 * 17 / 24, lineCap: .round, lineJoin: .round))
            .frame(width: 17, height: 17)
            .frame(width: 32, height: 32)
            .background {
                ZStack {
                    Circle().fill(Color.black).offset(y: 3)
                    Circle().fill(BBColor.paper)
                    Circle().strokeBorder(BBColor.ink, lineWidth: 2.5)
                }
            }
    }
}

/// `.dstrip` under a set with logged drops (H2b): a connector from the set's badge, one grey `↘115 × 8` chip per
/// drop (no ticks) and "NO REST" on the right. Editing turns each chip into a key and the label into a remove key.
struct LogDropStrip: View {
    struct Chip: Identifiable {
        /// The drop's place in the set's whole array.
        let id: Int
        let text: String
        let spoken: String
    }
    let chips: [Chip]
    let label: String
    let editing: Bool
    /// `log.workout.removeDrop`.
    let removeLabel: String
    let identifier: String
    var edit: (Int) -> Void = { _ in }
    var remove: () -> Void = {}

    var body: some View {
        LogStripPlacement {
            HStack(spacing: 6) {
                ForEach(chips) { chip in
                    if editing {
                        Button { edit(chip.id) } label: { face(chip, boxed: true) }
                            .buttonStyle(BBPressStyle())
                            .accessibilityLabel(Text(verbatim: chip.spoken))
                            .accessibilityIdentifier(identifier + ".drop.\(chip.id)")
                    } else {
                        face(chip, boxed: false)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(verbatim: chip.spoken))
                    }
                }
                Spacer(minLength: 0)
                if editing {
                    Button(action: remove) {
                        BBIcon(.minus, size: 16, stroke: 3).foregroundStyle(BBColor.coral)
                            .frame(width: 42, height: 22)
                            .bbBox(7, fill: .clear, border: Color(bbRGB: 0x3A3B48), width: 2)
                            .bbHitArea(width: 42, height: 22)
                    }
                    .buttonStyle(BBPressStyle())
                    .accessibilityLabel(Text(verbatim: removeLabel))
                    .accessibilityIdentifier(identifier + ".removeDrop")
                } else {
                    Text(verbatim: label).font(BBFont.face(.barlow(800), 11, relativeTo: .caption)).tracking(1.3)
                        .textCase(.uppercase).foregroundStyle(Color(bbRGB: 0x8E7F80)).lineLimit(1).fixedSize()
                        .padding(.trailing, 6)
                }
            }
            .padding(.leading, 7 + 1.5).padding(.trailing, 4 + 1.5)
            .frame(height: 28)
            .bbBox(9, fill: Color(bbRGB: 0x1C1C24), border: Color(bbRGB: 0x30303B), width: 1.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func face(_ chip: Chip, boxed: Bool) -> some View {
        HStack(spacing: 3) {
            LogLineGlyph(kind: .drop).stroke(BBColor.mute, style: StrokeStyle(lineWidth: 3.2 * 12 / 24, lineCap: .round, lineJoin: .round))
                .frame(width: 12, height: 12)
            Text(verbatim: chip.text).font(BBFont.face(.mono(700), 13, relativeTo: .footnote))
                .foregroundStyle(BBColor.bright).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 5).frame(height: 22)
        .bbBox(6, fill: .clear, border: boxed ? Color(bbRGB: 0x4A4B58) : nil, width: boxed ? 1.5 : 0)
    }
}

/// Places the strip from just right of the SET column (`BBSetsColumns`, 81 − 28 = 53 pt on the mock-up's 346 pt
/// card) to 1 pt short of the card's inner edge, and draws the connector from the badge's foot into its left end.
private struct LogStripPlacement<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        StripLayout { content }
            .background(alignment: .topLeading) {
                GeometryReader { geo in
                    let column = geo.size.width * BBSetsColumns.fractions[0]
                    // The mock-up's line runs at x 53.6, 1.2 pt left of the badge's centre; it starts under the
                    // badge (row top + 33 = 8 above the strip) and meets the strip at its middle (14).
                    let x = column / 2 - 0.4, y = 14.0, end = column + 1 + 2
                    Path { p in
                        p.move(to: CGPoint(x: x, y: -8))
                        p.addLine(to: CGPoint(x: x, y: y - 7))
                        p.addQuadCurve(to: CGPoint(x: x + 7, y: y), control: CGPoint(x: x, y: y))
                        p.addLine(to: CGPoint(x: end, y: y))
                    }
                    .stroke(Color(bbRGB: 0x4A4B58), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                .accessibilityHidden(true)
            }
    }

    private struct StripLayout: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let width = proposal.width ?? 346
            let lead = width * BBSetsColumns.fractions[0] + 1
            let height = subviews.first?.sizeThatFits(.init(width: max(0, width - lead - 1), height: nil)).height ?? 0
            return CGSize(width: width, height: height)
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let lead = bounds.width * BBSetsColumns.fractions[0] + 1
            subviews.first?.place(at: CGPoint(x: bounds.minX + lead, y: bounds.minY), anchor: .topLeading,
                                  proposal: .init(width: max(0, bounds.width - lead - 1), height: bounds.height))
        }
    }
}
