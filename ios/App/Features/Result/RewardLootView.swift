// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import CardEngine
import DesignSystem

/// 12C, beat 3 (`b3_result_score.html` right phone, docs/08 §11.1g): Mack thumps the duffel on the bench and the
/// packs fly out. The still is 2 : 3, full width, anchored to the bottom of the space between the heading and the
/// footer; rays, trails and glints are the prototype's own SVG paths (360 × 540 view box).
struct RewardLootView: View {
    let packs: [CardPackPreview]
    let catalog: CardCatalog
    let coach: String?
    let openOne: (CardPackPreview) -> Void
    let openAll: () -> Void
    let finish: () -> Void
    var animate = true
    /// TASK-036: with no packs, the rule that kept the workout pack away (nil: the old line, e.g. packs already opened).
    var noPack: NoPackReason? = nil
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lifted = false
    @State private var strike = 0
    @SoundFX private var effects
    private var feature: UUID? { (packs.first { $0.type == .gold } ?? packs.first { $0.type == .advanced } ?? packs.first)?.id }
    /// `sidePositions` of the prototype: which slots the non-featured packs take for each count.
    private var pictured: [(pack: CardPackPreview, slot: Slot)] {
        let side = packs.filter { $0.id != feature }.prefix(4)
        let slots: [Slot] = [[], [.second], [.first, .third], [.first, .second, .third], [.first, .second, .third, .fourth]][min(4, side.count)]
        var out = zip(side, slots).map { ($0, $1) }
        if let f = packs.first(where: { $0.id == feature }) { out.append((f, .featured)) }
        return out
    }

    var body: some View {
        if type.isAccessibilitySize || pictured.count < packs.count { scrollPanel } else { page }
    }

    private var page: some View {
        VStack(spacing: 0) {
            heading.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 13)
            GeometryReader { room in
                let w = min(room.size.width, room.size.height * 2 / 3)
                ZStack(alignment: .topLeading) {
                    scene.frame(width: w, height: w * 1.5)
                        .frame(width: room.size.width, height: room.size.height, alignment: .bottom)
                    if let coach, packs.isEmpty {
                        // Device report 2026-11-28 (the empty bag): with no packs in the burst the page had a hole in
                        // its middle and the coach's line sat in the far corner. With nothing to show, the line is the
                        // picture: larger, in the burst where the packs would be, its tail at the coach's brow.
                        // Placed on the still (not the room), so it follows the coach on every screen; it grows upward.
                        let top = room.size.height - w * 1.5, left = (room.size.width - w) / 2
                        dialogue(coach, size: 19)
                            .frame(width: w * 0.60, alignment: .leading)
                            .padding(.leading, left + w * 0.355)
                            .frame(width: room.size.width, height: max(0, top + w * 1.5 * 0.385), alignment: .bottomLeading)
                    } else if let coach {
                        dialogue(coach)
                            .frame(width: room.size.width * 0.40, alignment: .leading)
                            .offset(x: room.size.width * 0.035, y: room.size.height * 0.02)
                    }
                }
            }
            footer.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 26)
        }
        .frame(maxWidth: 620).frame(maxWidth: .infinity)
        .ignoresSafeArea(.container, edges: .bottom)
        .task { await land() }
    }

    private func land() async {
        // TASK-025: the packs land with their thud and a medium hit (none when there is nothing to drop).
        if reduceMotion || !animate {
            if animate, !packs.isEmpty { effects.cue(.packDropped) }
            lifted = true; return
        }
        try? await Task.sleep(for: .milliseconds(140))
        guard !Task.isCancelled else { return }
        if !packs.isEmpty { effects.cue(.packDropped) }
        strike += 1
        withAnimation(.spring(response: 0.52, dampingFraction: 0.66)) { lifted = true }
    }

    private var scrollPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                heading
                if let coach { BBSpeechBalloon(text: Text(verbatim: coach)) }
                scene.aspectRatio(2 / 3, contentMode: .fit)
                ForEach(Array(packs.enumerated()), id: \.element.id) { index, pack in
                    if !pictured.contains(where: { $0.pack.id == pack.id }) {
                        Button { openOne(pack) } label: {
                            HStack {
                                RewardWrapper(pack: pack, card: catalog[pack.firstCard.id], showsCount: true).frame(width: 52, height: 52)
                                Text(verbatim: packLabel(pack))
                                Spacer()
                            }.font(BBFont.body).contentShape(Rectangle())
                        // TASK-031: a pack's key opens it: the rip is its sound.
                        }.buttonStyle(BBPressStyle()).bbKeySound(.none).accessibilityValue(packValue(pack))
                            .accessibilityIdentifier("reward.loot.pack.\(index)")
                    }
                }
                footer
            }.padding(16)
        }
        .task { await land() }
    }

    // `.reward-head`: beats (margin 0 2 11), Anton 35 / 1, −.015em, one line, the second sentence lime.
    private var heading: some View {
        VStack(alignment: .leading, spacing: 11) {
            BBBeats(current: 3, caption: Text(verbatim: rewardText("YOU WALK OUT WITH", locale)))
                .padding(.horizontal, 2).padding(.trailing, 46)
            Text(headline).font(BBFont.face(.anton, 35, relativeTo: .largeTitle)).tracking(bbTracking(-0.015, 35))
                .textCase(.uppercase).lineLimit(type.isAccessibilitySize ? 3 : 1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
                .frame(height: type.isAccessibilitySize ? nil : 35, alignment: .leading)
                // The line starts beside the close key's lower half: a long one (Spanish, larger text) shrinks before it
                // reaches under the key, like the beats above it.
                .padding(.trailing, 46)
                .accessibilityAddTraits(.isHeader)
            if let reason {
                // One plain line under the headline: which rule applied.
                Text(verbatim: reason)
                    .font(BBFont.face(.barlow(700), 17, relativeTo: .body)).foregroundStyle(Color(bbRGB: 0xEAE3CA))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, -4).padding(.trailing, 46)
                    .accessibilityIdentifier("reward.loot.noPack")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The reason line (only with no packs on the page).
    private var reason: String? {
        guard packs.isEmpty, let noPack else { return nil }
        let key: String = switch noPack {
        case .notEligible: "A pack takes 6 sets or 10 minutes."
        case .underQuarter: "A quarter of the plan earns the first pack."
        case .dailyLimit: "Two pack workouts a day. Back tomorrow."
        case .rapidSets: "Sets logged seconds apart don't count."
        // DECISION: a fifth rule the task's list leaves out (ending by hand under 60 % voids the pack); its line
        // repeats the exit sheet's "At 60% it's yours."
        case .endedEarly: "Ended under 60%. At 60% the pack is yours."
        }
        return rewardText(key, locale)
    }

    private var headline: AttributedString {
        var text = AttributedString(title)
        if !packs.isEmpty, let separator = text.range(of: ". ") {
            text[separator.upperBound..<text.endIndex].foregroundColor = BBColor.lime
        }
        return text
    }

    private var title: String {
        switch packs.count {
        case 0: return rewardText(noPack == nil ? "No packs waiting." : "No pack this time.", locale)
        case 1: return rewardText("One pack. All yours.", locale)
        default:
            // The prototype spells the count ("Four packs.").
            let words = packs.count <= 10 ? spelled(in: locale, count: packs.count) : rewardNumber(Double(packs.count), locale)
            return rewardText("%@ packs. All yours.", locale, words.capitalized(with: locale))
        }
    }

    private func spelled(in locale: Locale, count: Int) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .spellOut
        return f.string(from: NSNumber(value: count)) ?? String(count)
    }

    // `.reward-dialogue`: `#FFFAF0`, 3 pt ink, uneven radius, padding 8 11 10, 3 4 ink drop, −3°,
    // Barlow italic 800 16.5 / 1.04; the first sentence plain, the `b` capitals.
    private func dialogue(_ line: String, size: CGFloat = 16.5) -> some View {
        // The prototype's `<b>` is the start of the second sentence ("<b>Take your cards</b> and get out…"):
        // the lead sentence stays as written, the next three words go to capitals, the rest as written.
        // A word joiner after each hyphen: "warm-up" is never broken across two lines.
        let parts = BBLettering.split(line.replacingOccurrences(of: "-", with: "-\u{2060}"))
        let words = parts.rest.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        // A short second sentence is shouted whole ("LA BOLSA ESTÁ VACÍA.", not "LA BOLSA ESTÁ vacía.").
        let loud = words.count <= 5 ? words.count : 3
        let shout = words.prefix(loud).joined(separator: " ")
        let tail = words.count > loud ? " " + words.dropFirst(loud).joined(separator: " ") : ""
        let face = BBFace.barlow(800, italic: true)
        let runs: [BBRun] = parts.rest.isEmpty
            ? [BBRun(parts.lead, face, size, color: BBColor.ink)]
            : [BBRun(parts.lead + " ", face, size, color: BBColor.ink), BBRun(shout, face, size, color: BBColor.ink, uppercase: true),
               BBRun(tail, face, size, color: BBColor.ink)]
        let shape = UnevenRoundedRectangle(topLeadingRadius: 40, bottomLeadingRadius: 18, bottomTrailingRadius: 24, topTrailingRadius: 30)
        return BBParagraph(runs, lineHeight: 1.04)
            .padding(.top, 8 + 3).padding(.leading, 11 + 3).padding(.trailing, 11 + 3).padding(.bottom, 10 + 3)
            .background {
                ZStack {
                    shape.fill(BBColor.ink).offset(x: 3, y: 4)
                    shape.fill(Color(bbRGB: 0xFFFAF0))
                    shape.strokeBorder(BBColor.ink, lineWidth: 3)
                }
            }
            .overlay(alignment: .bottomLeading) {
                ZStack(alignment: .topLeading) {
                    Path { p in p.addLines([CGPoint(x: 1.5, y: 0), CGPoint(x: 0, y: 19), CGPoint(x: 19, y: 0)]); p.closeSubpath() }
                        .fill(BBColor.ink).frame(width: 19, height: 19)
                    Path { p in p.addLines([CGPoint(x: 0.8, y: 0), CGPoint(x: 0, y: 13), CGPoint(x: 10, y: 0)]); p.closeSubpath() }
                        .fill(Color(bbRGB: 0xFFFAF0)).frame(width: 10, height: 13).offset(x: 3, y: 0)
                }
                .offset(x: 9, y: 16)
            }
            .rotationEffect(.degrees(-3))
            .allowsHitTesting(false)
            .accessibilityLabel(Text(verbatim: line))
    }

    private var scene: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                LootInk.rays.opacity(lifted || reduceMotion ? 1 : 0)
                LootInk.trails.opacity(lifted || reduceMotion ? 1 : 0)
                ForEach(Array(pictured.enumerated()), id: \.element.pack.id) { _, item in
                    let place = item.slot.place
                    let size = w * place.size
                    let index = packs.firstIndex { $0.id == item.pack.id } ?? 0
                    Button { openOne(item.pack) } label: {
                        RewardWrapper(pack: item.pack, card: catalog[item.pack.firstCard.id], showsCount: true)
                            .frame(width: size, height: size)
                            .background(RewardWrapper(pack: item.pack, card: catalog[item.pack.firstCard.id])
                                .colorMultiply(Color(bbRGB: 0x090B0B)).frame(width: size, height: size).offset(x: 2, y: 3))
                            .rotationEffect(.degrees(place.tilt))
                            .contentShape(.interaction, SleeveHitArea(angle: place.tilt))
                    }
                    .buttonStyle(BBPressStyle()).bbKeySound(.none)
                    .scaleEffect(lifted || reduceMotion ? 1 : 0.24)
                    .opacity(lifted || reduceMotion ? 1 : 0)
                    .position(x: place.x * w + (lifted || reduceMotion ? 0 : place.dx * w),
                              y: place.y * h + (lifted || reduceMotion ? 0 : place.dy * w))
                    .zIndex(item.slot == .featured ? 2 : 1)
                    .accessibilityLabel(packLabel(item.pack))
                    .accessibilityValue(packValue(item.pack))
                    .accessibilityIdentifier("reward.loot.pack.\(index)")
                }
                Image("scene_reward_slam").resizable().scaledToFit()
                    .bbShake(trigger: strike).allowsHitTesting(false).accessibilityHidden(true).zIndex(3)
                LootInk.glints.opacity(lifted || reduceMotion ? 1 : 0).zIndex(4)
                // `.reward-thunk`: Bangers 39 / 1, .025em, `#FFE66F`, 3 pt stroke, 3 4 drop, −10°, left 3 %, bottom 2.5 %.
                BBStrokedLettering(Text("THUNK!"), face: .bangers, size: 39, fill: Color(bbRGB: 0xFFE66F), stroke: 3,
                                   drop: CGSize(width: 3, height: 4), tracking: 0.025)
                    .rotationEffect(.degrees(-10))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.leading, w * 0.03).padding(.bottom, h * 0.025)
                    .allowsHitTesting(false).accessibilityHidden(true).zIndex(5)
            }
            .frame(width: w, height: h)
        }
    }

    // `.reward-footer`: padding 8 16 26; sources Barlow 700 15 `#EAE3CA` (PR gold `#FFD64A`), gap 10, 7 above the
    // 54 pt action.
    private var footer: some View {
        VStack(spacing: 7) {
            if !packs.isEmpty { sources }
            if packs.isEmpty {
                Button(action: finish) { Text(verbatim: rewardText("Go to cards", locale)) }
                    .buttonStyle(BBActionButtonStyle(height: 54, arrow: 22))
                    .accessibilityIdentifier("reward.done")
            } else {
                Button(action: openAll) {
                    Text(verbatim: rewardText(packs.count == 1 ? "Rip open one pack" : "Rip open %@ packs",
                                              locale, rewardNumber(Double(packs.count), locale)))
                }
                .buttonStyle(BBActionButtonStyle(height: 54, arrow: 22)).bbKeySound(.none)
                .accessibilityIdentifier("reward.loot.openAll")
            }
        }
    }

    private var sources: some View {
        let groups: [(String, Int, Bool)] = {
            // Today's workout pack (`.workout`, one per workout since docs/06 §5.3 v1.1), and packs awarded before the
            // change under their old progress reasons (25 / 60 / 100 %), which still sit in the shelf.
            let workout = packs.filter { [.workout, .quarter, .sixtyPercent, .complete, nil].contains($0.reason) }.count
            var out: [(String, Int, Bool)] = []
            if workout > 0 { out.append(("%@ from today's workout", workout, false)) }
            for (reason, key) in [(PackReason.record, "%@ gold for the PR"), (.extra, "%@ from your deck"),
                                  (.tier, "%@ for your rank"), (.attendance, "%@ for showing up")] {
                let n = packs.filter { $0.reason == reason }.count
                if n > 0 { out.append((key, n, reason == .record)) }
            }
            return out
        }()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { sourceTexts(groups) }
            VStack(spacing: 3) { sourceTexts(groups) }
        }
        .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine).accessibilityIdentifier("reward.loot.sources")
    }

    private func sourceTexts(_ groups: [(String, Int, Bool)]) -> some View {
        ForEach(Array(groups.enumerated()), id: \.offset) { i, g in
            Text(verbatim: (i > 0 ? "+ " : "") + rewardText(g.0, locale, rewardNumber(Double(g.1), locale)))
                .foregroundStyle(g.2 ? Color(bbRGB: 0xFFD64A) : Color(bbRGB: 0xEAE3CA))
                .lineLimit(1).fixedSize()
        }
    }

    private func packLabel(_ pack: CardPackPreview) -> String {
        let name = catalog[pack.firstCard.id].map { rewardName($0.name, locale) } ?? pack.firstCard.id
        return rewardText(rewardPackType(pack.type), locale) + ", " + name
    }

    /// VoiceOver value of a pack: how many cards it holds ("2 cards"); UI tests read it to count the flips.
    private func packValue(_ pack: CardPackPreview) -> String {
        rewardCardCount(pack.cardCount, locale)
    }

    /// The CSS custom properties of `.reward-pack.<slot>` (`--x --y --size --tilt --dx --dy`).
    enum Slot: Equatable {
        case first, second, third, fourth, featured
        var place: (x: CGFloat, y: CGFloat, size: CGFloat, tilt: Double, dx: CGFloat, dy: CGFloat) {
            switch self {
            case .first: (0.19, 0.22, 0.32, -22, 0.38, 0.73)
            case .second: (0.42, 0.31, 0.33, -10, 0.15, 0.60)
            case .third: (0.84, 0.35, 0.29, 23, -0.27, 0.54)
            case .fourth: (0.57, 0.42, 0.24, 8, 0, 0.44)
            case .featured: (0.65, 0.18, 0.47, 12, -0.08, 0.80)
            }
        }
    }
}

/// The prototype's ink marks for 12C, in its 360 × 540 view box, scaled to the still.
private enum LootInk {
    static let rayPaths: [(UInt32, [CGFloat])] = [
        (0xB77A29, [170.3, 317.4, 77.7, 121.9, 12, 23, 84.2, 164.7]),
        (0xF2C75D, [159.8, 283.1, 100.3, 141.2, 49, 41, 109.9, 178.1]),
        (0x375454, [185.7, 315.6, 130.9, 83.5, 98, 13, 126.4, 124.8]),
        (0xE4A936, [179.1, 260.6, 154.1, 117.1, 131, 35, 154.4, 153.3]),
        (0x8D7135, [196.7, 297.8, 187.3, 110.3, 169, 16, 179.1, 148]),
        (0xFFE7A4, [197.8, 235.8, 195.2, 118.6, 189, 57, 192.6, 151.3]),
        (0x8C733A, [208, 312.8, 226.5, 120.4, 221, 18, 211.7, 156.2]),
        (0xECC45E, [223.2, 265.5, 255.9, 99.1, 262, 18, 241.7, 134.2]),
        (0x294946, [228.5, 297.3, 282.3, 144.2, 299, 43, 258.9, 174.3]),
        (0xD6A142, [233.6, 309.1, 315.3, 117, 341, 35, 294.3, 148.8]),
        (0xFFE6A0, [259.8, 260, 311.6, 155, 342, 77, 292.8, 183.2]),
        (0x926A2E, [246.4, 310.6, 331.6, 182.8, 353, 127, 306, 202]),
        (0x315652, [234.8, 341.7, 312.1, 247.3, 347, 190, 291.5, 261.8]),
        (0xE2B651, [259.4, 326.9, 325.8, 266, 352, 233, 306.9, 276.7]),
        (0x61764D, [254.6, 352.1, 322.9, 316.8, 351, 294, 304.9, 319.9]),
        (0xDCA442, [149.3, 303, 61.1, 166.8, 6, 100, 74, 199.9]),
        (0xFFDF83, [137.8, 303.6, 59.8, 207.2, 13, 158, 75.5, 232.6]),
        (0x254843, [165.4, 347, 67.7, 250, 7, 207, 80.5, 275.4]),
        (0xB78C43, [147.1, 345.4, 55.2, 281.4, 12, 260, 71, 299.2]),
        (0x4C614D, [121.8, 355.5, 41.6, 326.9, 7, 319, 60.2, 336.9]),
    ]
    /// Quadratic trails: start, (control, end), (control, end).
    static let trailPaths: [[CGFloat]] = [
        [199, 376, 155, 282, 103, 204, 167, 286, 201, 365],
        [205, 370, 177, 287, 162, 237, 187, 285, 210, 360],
        [211, 365, 233, 271, 240, 203, 242, 275, 215, 359],
        [218, 372, 265, 300, 293, 256, 274, 302, 222, 365],
    ]
    static let glintStreaks: [[CGFloat]] = [
        [188, 383, 184, 360, 172, 335, 188, 354, 193, 381],
    ]
    static let glintWedges: [[CGFloat]] = [
        [207, 381, 209, 361, 216, 335, 212, 380],
        [226, 381, 235, 359, 251, 341, 230, 380],
    ]
    static let stars: [[CGFloat]] = [
        [300, 19, 303, 31, 313, 34, 303, 38, 299, 52, 296, 39, 286, 35, 297, 31],
        [185, 51, 187, 58, 194, 61, 187, 63, 184, 71, 182, 63, 175, 61, 183, 58],
        [328, 122, 330, 129, 336, 131, 330, 133, 327, 141, 325, 133, 319, 131, 326, 129],
    ]

    static var rays: some View {
        Canvas { context, size in
            let s = size.width / 360
            for (color, n) in rayPaths {
                var p = Path()
                p.addLines(stride(from: 0, to: n.count, by: 2).map { CGPoint(x: n[$0] * s, y: n[$0 + 1] * s) })
                p.closeSubpath()
                context.fill(p, with: .color(Color(bbRGB: color)))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    static var trails: some View {
        Canvas { context, size in
            let s = size.width / 360
            func pt(_ a: [CGFloat], _ i: Int) -> CGPoint { CGPoint(x: a[i] * s, y: a[i + 1] * s) }
            for t in trailPaths {
                var p = Path()
                p.move(to: pt(t, 0)); p.addQuadCurve(to: pt(t, 4), control: pt(t, 2)); p.addQuadCurve(to: pt(t, 8), control: pt(t, 6))
                p.closeSubpath()
                context.fill(p, with: .color(Color(bbRGB: 0xFFEDAC)))
                context.stroke(p, with: .color(Color(bbRGB: 0x413120)), style: StrokeStyle(lineWidth: 1.3 * s, lineJoin: .round))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    static var glints: some View {
        Canvas { context, size in
            let s = size.width / 360
            func pt(_ a: [CGFloat], _ i: Int) -> CGPoint { CGPoint(x: a[i] * s, y: a[i + 1] * s) }
            let edge = Color(bbRGB: 0x1C201A)
            for g in glintStreaks {
                var p = Path()
                p.move(to: pt(g, 0)); p.addQuadCurve(to: pt(g, 4), control: pt(g, 2)); p.addQuadCurve(to: pt(g, 8), control: pt(g, 6))
                p.closeSubpath()
                context.fill(p, with: .color(Color(bbRGB: 0xFFF0BD)))
                context.stroke(p, with: .color(edge), lineWidth: 1.4 * s)
            }
            for g in glintWedges {
                var p = Path()
                p.move(to: pt(g, 0)); p.addQuadCurve(to: pt(g, 4), control: pt(g, 2)); p.addLine(to: pt(g, 6))
                p.closeSubpath()
                context.fill(p, with: .color(Color(bbRGB: 0xFFF0BD)))
                context.stroke(p, with: .color(edge), lineWidth: 1.4 * s)
            }
            for star in stars {
                var p = Path()
                p.addLines(stride(from: 0, to: star.count, by: 2).map { pt(star, $0) })
                p.closeSubpath()
                context.fill(p, with: .color(Color(bbRGB: 0xFFF9D3)))
                context.stroke(p, with: .color(edge), lineWidth: 1.8 * s)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// `.pack-hit` (inset 3 % 19 %), turned with the wrapper, so neighbouring angled packs can each be tapped.
private struct SleeveHitArea: Shape {
    let angle: Double
    func path(in rect: CGRect) -> Path {
        let inner = rect.insetBy(dx: rect.width * 0.19, dy: rect.height * 0.03)
        return Path(inner).applying(CGAffineTransform(translationX: -rect.midX, y: -rect.midY)
            .concatenating(CGAffineTransform(rotationAngle: angle * .pi / 180))
            .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY)))
    }
}
