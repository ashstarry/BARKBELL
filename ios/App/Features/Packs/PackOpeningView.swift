// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import CardEngine
import DesignSystem

/// Absolute placement in a CSS stage: `left/top` (or `right`) in points from the safe-area top, rotation about the
/// element's own centre, as `transform: rotate()` does.
private extension View {
    func stage(left: CGFloat, top: CGFloat, angle: Double = 0) -> some View {
        rotationEffect(.degrees(angle)).offset(x: left, y: top)
    }
}

/// Pack opening (`b4_cards.html` right phone; docs/08 §6): one full-screen comic panel. The wrapper tears, three
/// cards fan out face down, each tap slaps one face up with effects scaled by rarity (CardFX): the card tapped, or the
/// next in the order middle, left, right for a tap anywhere else (`PackFan`, TASK-025).
/// Mockup y values are measured from the mockup's 48 pt status row; here they sit under the device's safe area.
struct PackOpeningView: View {
    let reveal: CardPackReveal
    let catalog: CardCatalog
    let index: Int
    let total: Int
    let line: String?
    let another: Bool
    let onReveal: (Int) -> Void
    let next: () -> Void
    /// TASK-031: the next key's sound: the big key's click, or `.none` when it opens a star-up or another pack (their
    /// own sound follows at once).
    var nextKey: BBKeySound = .big
    /// Fixtures: start with this many cards already turned, freeze the effect clock, skip the tear.
    var initialTurned = 0
    var frozen: Double? = nil
    var animate = true
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fanState: PackFan?
    /// The card a legendary wind-up is about to turn.
    @State private var pending: Int?
    @State private var torn = false
    @State private var windup = false
    @State private var fansReady = false
    @State private var settledFlip = 0
    @State private var started = false
    @SoundFX private var effects

    /// The fan (the pack's cards, none turned, until the first turn).
    private var hand: PackFan { fanState ?? PackFan(count: reveal.cards.count) }
    private var turned: Int { hand.turned }
    private var current: CardRevealItem? { hand.current.map { reveal.cards[$0] } }
    private var currentCard: CardEngine.Card? { current.flatMap { catalog[$0.copy.id] } }
    private var cover: CardEngine.Card? { catalog[reveal.pack.firstCard.id] }
    private var allTurned: Bool { turned == reveal.cards.count }
    private var nextTitle: String {
        if reveal.cards.contains(where: \.starUp) { return "See your star-up" }
        return another ? "Open the next pack" : "Finish this pack"
    }
    private var fx: BBCardFX? {
        guard let item = current, let card = currentCard else { return nil }
        return card.fx(star: item.star, foil: item.copy.foil)
    }

    var body: some View {
        BBRevealClock(trigger: turned, fx: fx ?? BBCardFX(rarity: .common), frozen: frozen ?? (fx == nil ? BBFXTime.settled : nil)) { t in
            DesignStage { size in
                let w = size.width
                ZStack(alignment: .topLeading) {
                    artWarmUp
                    if let fx, fx.level != .pop {
                        // Behind the panel, mass to the lower right: it shows around the panel's corner and drips
                        // beside the wrapper, never under the rarity burst.
                        BBSpraySplat(fx, reveal: t, seed: UInt64(23 + turned))
                            .frame(width: Self.splat.width, height: Self.splat.height).stage(left: 116 + frontShift, top: 196)
                    }
                    panel(t: t, width: w)
                    decor
                    fan(t: t, width: w)
                    if let fx, fx.level != .pop {
                        BBMarkerDoodles(fx, reveal: t)
                            .frame(width: 176, height: 250).stage(left: 100 + frontShift, top: 104, angle: -3).zIndex(8)
                    }
                    rarityBadge(t: t).zIndex(9)
                    if let fx, let key = fx.soundWordKey() {
                        BBFXSoundWord(Text(LocalizedStringKey(key)), fx: fx, reveal: t, size: 44, angle: 7)
                            .fixedSize().stage(left: 158 + frontShift, top: 338).zIndex(10)
                    }
                    wrapper.zIndex(9)
                    plate.frame(width: w - 32).stage(left: 16, top: 590, angle: -1).zIndex(11)
                    toplab.frame(width: w - 36 - 46).stage(left: 18, top: 10).zIndex(12)
                    if let fx { BBImpactFlash(fx, reveal: t).zIndex(20) }
                }
                .frame(width: w, height: size.height, alignment: .topLeading)
                // A tap on the stage away from a face-down card turns the next one (middle, left, right); a card's
                // own tap wins over this one.
                .contentShape(Rectangle())
                .onTapGesture { flip(tapped: nil) }
                .bbImpactShake(fx ?? BBCardFX(rarity: .common), reveal: t)
            }
        }
        .overlay(alignment: .bottom) { footer }
        .ignoresSafeArea(.container, edges: .bottom)
        .task(id: turned) {
            guard turned > 0 else { return }
            if !reduceMotion && animate { try? await Task.sleep(for: .milliseconds(470)) }
            guard !Task.isCancelled else { return }
            settledFlip = turned
        }
        .task(id: windup) {
            guard windup else { return }
            try? await Task.sleep(for: .milliseconds(190))
            guard !Task.isCancelled else { return }
            windup = false
            if let card = pending { pending = nil; turnNext(card) }
        }
        .task {
            guard !started else { return }
            started = true
            warmEffects()
            effects.prepare([.packRip, .cardFlip] + reveal.cards.compactMap { catalog[$0.copy.id].map { SoundMoment.reveal($0.rarity).sound } })
            if initialTurned > 0 {
                var fan = hand
                for _ in 0..<min(initialTurned, reveal.cards.count) { if let card = fan.target(tapped: nil) { fan.turn(card) } }
                fanState = fan
                settledFlip = turned
            }
            // TASK-021: the foil rips as the wrapper tears (Reduce Motion: at once, the tear is skipped).
            if reduceMotion || !animate { effects.cue(.packTorn); torn = true; fansReady = true; return }
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            effects.cue(.packTorn)
            withAnimation(BBMotion.entrance(reduceMotion: false)) { torn = true }
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled else { return }
            fansReady = true
        }
    }

    static let splat = CGSize(width: 388, height: 400)
    static func panelSize(_ fx: BBCardFX?, width: CGFloat) -> CGSize {
        CGSize(width: width - 30, height: fx?.level == .breakout ? 222 : 282)
    }

    /// Draws every card's backdrop and splat bitmaps once, before any flip (they are only moved and scaled later).
    private func warmEffects() {
        for (i, item) in reveal.cards.enumerated() {
            guard let card = catalog[item.copy.id] else { continue }
            let fx = card.fx(star: item.star, foil: item.copy.foil)
            BBFXBackdrop.warm(fx, size: Self.panelSize(fx, width: 402), center: UnitPoint(x: 0.47, y: 0.44))
            if fx.level != .pop { BBSpraySplat.warm(fx, size: Self.splat, seed: UInt64(24 + i)) }
        }
        BBFXBackdrop.warm(BBCardFX(rarity: .common, intensity: 0.6), size: Self.panelSize(nil, width: 402), center: UnitPoint(x: 0.47, y: 0.44))
    }

    // The comic panel behind the fan: speed lines and halftone in the revealed card's rarity ink. A breakout print
    // (★★★ or foil) gets a tighter panel so the card visibly crosses its border.
    /// Decodes the face-down cards' art while the wrapper tears, so a flip never waits on a 1.5 MB PNG
    /// (the first measurements showed a 100–200 ms hitch at the slap without it).
    private var artWarmUp: some View {
        ZStack {
            ForEach(Array(reveal.cards.enumerated()), id: \.offset) { _, item in
                if let name = Int(item.copy.id).flatMap(CardArtwork.name(for:)) {
                    Image(name).resizable().frame(width: 176, height: 250)
                }
            }
        }
        .opacity(0.001).allowsHitTesting(false).accessibilityHidden(true)
    }

    private func panel(t: Double, width w: CGFloat) -> some View {
        let breakout = fx?.level == .breakout
        let top: CGFloat = breakout ? 126 : 96
        let height = Self.panelSize(fx, width: w).height
        return BBFXPanel(angle: 1.2) {
            if let fx {
                BBFXBackdrop(fx, center: UnitPoint(x: 0.47, y: 0.44), reveal: t)
            } else {
                BBFXBackdrop(BBCardFX(rarity: .common, intensity: 0.6), center: UnitPoint(x: 0.47, y: 0.44))
            }
        }
        .frame(width: w - 30, height: height)
        .stage(left: 15, top: top)
        .opacity(torn ? 1 : 0)
    }

    // Streaks, wrapper scraps and RRRIP! (`.streak`, `.scrap`, `.sfx` 44 white −12°).
    private var decor: some View {
        ZStack(alignment: .topLeading) {
            streak(width: 92).stage(left: 178, top: 104, angle: -24)
            streak(width: 70).stage(left: 200, top: 128, angle: -20)
            scrap(ScrapShape(points: [(0, 0.18), (1, 0), (0.92, 0.58), (0.70, 0.46), (0.52, 1), (0.34, 0.52), (0.12, 0.82)]))
                .frame(width: 74, height: 30).stage(left: 262, top: 56, angle: 24)
            scrap(ScrapShape(points: [(0, 0), (1, 0.3), (0.4, 1)]))
                .frame(width: 30, height: 22).stage(left: 318, top: 102, angle: -14)
            BBSoundWord(Text("RRRIP!"), color: .white, size: 44, angle: -12)
                .stage(left: 20, top: 56)
                .accessibilityElement(children: .ignore).accessibilityLabel(Text("Opened pack"))
                .accessibilityIdentifier(fansReady ? "reward.pack.torn" : "reward.pack.tearing")
        }
        .opacity(torn ? 1 : 0)
        .zIndex(4)
    }

    private func streak(width: CGFloat) -> some View {
        Capsule().fill(LinearGradient(colors: [.clear, .white.opacity(0.75)], startPoint: .leading, endPoint: .trailing))
            .frame(width: width, height: 4).accessibilityHidden(true)
    }

    private func scrap(_ shape: ScrapShape) -> some View {
        let fill = LinearGradient(stops: [.init(color: Color(bbRGB: 0xFFF0A0), location: 0), .init(color: Color(bbRGB: 0xFFF0A0), location: 0.34),
                                          .init(color: Color(bbRGB: 0xFFC400), location: 0.34), .init(color: Color(bbRGB: 0xFFC400), location: 1)],
                                  startPoint: UnitPoint(x: 0.1, y: 0.25), endPoint: UnitPoint(x: 0.9, y: 0.75))
        return ZStack {
            shape.fill(Color.black).offset(x: 3, y: 4)
            shape.fill(fill)
        }.accessibilityHidden(true)
    }

    typealias FanPlace = (x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, a: Double, z: Double)
    /// Where each fan slot sits for a pack of `count` cards (slot 0 is the front, the card being turned).
    /// - 3 (`.fan3`): left 124 × 176 (−16°) · front 176 × 250 (−3°, 7 8 drop, 16 pt stars) · right 124 × 176 (15°).
    /// - 2 (designed): the front 12 pt left of the trio's, the other card tucked behind its right edge (140 × 198, 11°),
    ///   so the pair reads centred on the trio's axis.
    /// - 1 (designed): the front card alone, where the trio's front stands.
    static func fanPlace(slot: Int, count: Int) -> FanPlace {
        switch count {
        case ...1: return (100, 104, 176, 250, -3, 7)
        case 2: return slot == 0 ? (88, 104, 176, 250, -4, 7) : (210, 150, 140, 198, 11, 5)
        default:
            return slot == 0 ? (100, 104, 176, 250, -3, 7) : slot == 1 ? (12, 214, 124, 176, -16, 5) : (238, 214, 124, 176, 15, 6)
        }
    }
    /// How far the front card stands from the trio's (effects drawn around it follow).
    private var frontShift: CGFloat { Self.fanPlace(slot: 0, count: reveal.cards.count).x - 100 }

    private func fan(t: Double, width w: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(reveal.cards.enumerated()), id: \.offset) { i, item in
                if let card = catalog[item.copy.id] {
                    let slot = hand.slot(of: i)
                    let front = slot == 0
                    let place = Self.fanPlace(slot: slot, count: reveal.cards.count)
                    let visible = hand.isTurned(i)
                    let isCurrent = i == hand.current
                    cardFace(card: card, item: item, visible: visible, front: front, t: t, current: isCurrent)
                        .frame(width: place.w, height: place.h)
                        .contentShape(Rectangle())
                        .onTapGesture { flip(tapped: i) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(visible ? rewardName(card.name, locale)
                                            : rewardText(item.copy.foil ? "Face-down foil card" : "Face-down card", locale))
                        // VoiceOver: each face-down card is its own button and turns that card.
                        .accessibilityAddTraits(visible ? [] : .isButton)
                        .accessibilityAction { if !visible { flip(tapped: i) } }
                        .accessibilityIdentifier("reward.pack.card.\(i)")
                        .rotationEffect(.degrees(place.a))
                        .offset(x: torn ? place.x : w / 2 - place.w / 2, y: torn ? place.y : 420)
                        .opacity(torn ? 1 : 0)
                        .zIndex(place.z)
                }
            }
        }
    }

    @ViewBuilder
    private func cardFace(card: CardEngine.Card, item: CardRevealItem, visible: Bool, front: Bool, t: Double, current: Bool) -> some View {
        if visible {
            let print = CardPrintView(card: card, star: item.star, foil: item.copy.foil, printRatio: nil,
                                      starSize: front ? 16 : 13, shadow: front ? CGSize(width: 7, height: 8) : CGSize(width: 4, height: 5))
                .environment(\.bbHoloAutoSweep, front)
            if current, let fx {
                print.scaleEffect(fx.level == .breakout ? 1.08 : 1).bbSlam(fx, reveal: t)
            } else {
                print
            }
        } else {
            BBCardBack()
                .overlay {
                    if item.copy.foil {
                        GeometryReader { g in
                            let k = g.size.width / 124
                            ZStack(alignment: .topLeading) {
                                BBHoloBand(phase: 0).blendMode(.normal).opacity(0.9)
                                    .clipShape(RoundedRectangle(cornerRadius: 5)).padding(5.5)
                                BBSpark().fill(.white).frame(width: 14 * k, height: 14 * k).offset(x: 21.5 * k, y: 27.5 * k)
                                BBSpark().fill(.white).frame(width: 10 * k, height: 10 * k).offset(x: g.size.width - 29.5 * k, y: 75.5 * k)
                                BBSpark().fill(.white).frame(width: 18 * k, height: 18 * k).offset(x: 43.5 * k, y: g.size.height - 57.5 * k)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                }
        }
    }

    // `.burst` (158 × 100, −11°, 5 6 ink copy behind, Barlow italic 800 22 / 1.02 capitals, padding 0 20) in the
    // rarity ink; a common card gets the small paper sticker instead. Before any flip: FOIL INSIDE! if one is waiting.
    @ViewBuilder private func rarityBadge(t: Double) -> some View {
        ZStack(alignment: .topLeading) {
            if let card = currentCard, let fx {
                let title = Text(verbatim: rewardText(rewardRarity(card.rarity), locale) + "!")
                let pop = BBFXTime.track(t, [(BBFXTime.impact(fx.level), 0.3), (BBFXTime.impact(fx.level) + 0.1, 1.15), (BBFXTime.impact(fx.level) + 0.22, 1)])
                Group {
                    if card.rarity == .common {
                        BBOnboard.Sticker(title, size: 14, angle: -8, fill: BBColor.paper).stage(left: 18, top: 128)
                    } else {
                        ZStack {
                            BBBurstShape().fill(BBColor.ink).offset(x: 5, y: 6)
                            BBBurstShape().fill(fx.holo ? BBColor.yellow : fx.tint)
                            BBBurstShape().stroke(BBColor.ink, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                            title.font(BBFont.face(.barlow(800, italic: true), 22, relativeTo: .title3)).textCase(.uppercase)
                                .foregroundStyle(BBColor.ink).multilineTextAlignment(.center)
                                .lineLimit(2).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20)
                        }
                        .frame(width: 158, height: 100)
                        .stage(left: 1, top: 106, angle: -11)
                    }
                }
                .scaleEffect(pop, anchor: .center)
                .opacity(t >= BBFXTime.impact(fx.level) ? 1 : 0)
                .accessibilityHidden(true)
            }
            if reveal.cards.indices.contains(where: { !hand.isTurned($0) && reveal.cards[$0].copy.foil }) {
                BBOnboard.Sticker(Text("Foil inside!"), size: 14, angle: 12, fill: .white)
                    .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 10).offset(y: 192)
                    .opacity(torn ? 1 : 0)
            }
        }
    }

    // `.torn`: the opened wrapper, left 74, 218 wide, 2°, 5 6 black drop — before the tear, big and centred (−7°).
    private var wrapper: some View {
        RewardWrapper(pack: reveal.pack, card: cover, torn: torn)
            .background(RewardWrapper(pack: reveal.pack, card: cover, torn: torn).colorMultiply(.black).offset(x: 5, y: 6))
            .frame(width: torn ? 218 : 356, height: torn ? 218 : 356)
            .stage(left: torn ? 74 : 7, top: torn ? 374 : 149, angle: torn ? 2 : -7)
            .allowsHitTesting(false)
    }

    // `.paper.dots.plate`: padding 9 13 10, −1°; Anton 27 / 1 (.03em), Barlow 800 13 (.1em, `#5A5445`), lime sticker 14.
    // When the name and caption cannot keep their full length beside the star-up sticker (Spanish, larger text), the
    // sticker is taped over the plate's top edge instead, so the card's name is never cut.
    private var plate: some View {
        let star = current?.starUp == true
        return Group {
            if star {
                ViewThatFits(in: .horizontal) {
                    plateFace(inlineSticker: true)
                    plateFace(inlineSticker: false)
                        .overlay(alignment: .topTrailing) {
                            // Bottom edge on the plate's top padding: over the wrapper art, never on the name.
                            BBOnboard.Sticker(Text("Star-up ready"), size: 14)
                                .alignmentGuide(.top) { $0[.bottom] - 9 }.padding(.trailing, 12)
                        }
                }
            } else {
                plateFace(inlineSticker: false)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(current == nil ? "reward.pack.waiting" : settledFlip == turned ? "reward.pack.revealed" : "reward.pack.turning")
    }

    private func plateFace(inlineSticker: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                // Beside the sticker the name must fit whole (no shrinking) or the taped layout is used.
                Text(verbatim: plateTitle).font(BBFont.face(.anton, 27, relativeTo: .title2)).tracking(bbTracking(0.03, 27))
                    .textCase(.uppercase).lineLimit(1).minimumScaleFactor(inlineSticker ? 1 : 0.6)
                    .fixedSize(horizontal: inlineSticker, vertical: true).frame(height: 27)
                Text(verbatim: plateCaption).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(bbTracking(0.1, 13))
                    .textCase(.uppercase).foregroundStyle(BBColor.paperCaption).lineLimit(inlineSticker ? 1 : 2)
                    .fixedSize(horizontal: inlineSticker, vertical: false)
            }
            Spacer(minLength: 0)
            if inlineSticker { BBOnboard.Sticker(Text("Star-up ready"), size: 14) }
        }
        .foregroundStyle(BBColor.ink)
        .padding(.top, 9 + 3).padding(.horizontal, 13 + 3).padding(.bottom, 10 + 3)
        .onbPaper(radius: 14, dots: true)
    }

    private var plateTitle: String {
        if let card = currentCard { return rewardName(card.name, locale) }
        return rewardText(rewardPackType(reveal.pack.type), locale)
    }
    private var plateCaption: String {
        if let card = currentCard, let item = current {
            return rewardText(rewardRarity(card.rarity), locale) + " · " + copyCount(item)
        }
        return reveal.cards.count == 1 ? rewardText("1 card face down", locale)
            : rewardText("%@ cards face down", locale, String(reveal.cards.count))
    }

    // `.toplab`: the pack sticker (yellow, 14) and the count (Mono 800 13 `#CFD0D8`).
    private var toplab: some View {
        HStack {
            BBOnboard.Sticker(Text(verbatim: rewardText(rewardPackType(reveal.pack.type), locale)), size: 14,
                              fill: reveal.pack.type == .gold ? BBColor.yellow : BBColor.paper)
            Spacer()
            Text(verbatim: rewardText("%@ of %@", locale, String(index), String(total)))
                .font(BBFont.face(.mono(800), 13, relativeTo: .caption)).textCase(.uppercase).foregroundStyle(BBColor.steel)
        }
        .frame(height: 27)
    }

    // `.btn` 58 pt, 20 from the sides, 34 from the bottom; the coach's mutter sits just above it.
    private var footer: some View {
        VStack(spacing: 10) {
            if let line {
                BBSpeechBalloon(text: Text(verbatim: line), style: .mutter)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("reward.pack.coach")
            }
            if allTurned {
                Button(action: next) { Text(verbatim: rewardText(nextTitle, locale)) }
                    .buttonStyle(BBActionButtonStyle(height: 58, arrow: 24)).bbKeySound(nextKey)
                    .accessibilityIdentifier("reward.pack.next")
            } else {
                Button { flip(tapped: nil) } label: { Text(verbatim: rewardText(turned == 0 ? "Flip the first card" : "Flip the next card", locale)) }
                    // TASK-031: the flip turns a card: its snap and sting are its sound.
                    .buttonStyle(BBActionButtonStyle(height: 58, arrow: 24)).bbKeySound(.none)
                    .disabled(windup)
                    .accessibilityIdentifier("reward.pack.flip")
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 34)
    }

    private func copyCount(_ item: CardRevealItem) -> String {
        if item.afterCopies > 6 { return rewardText("%@ copies owned", locale, String(item.afterCopies)) }
        let threshold = item.afterCopies <= 3 ? 3 : 6
        return rewardText("Copy %@ of %@", locale, String(item.afterCopies), String(threshold))
    }

    /// `tapped`: the card under the thumb (nil: the flip key or the empty stage).
    private func flip(tapped: Int?) {
        guard !windup, let card = hand.target(tapped: tapped) else { return }
        if !reduceMotion && animate && catalog[reveal.cards[card].copy.id]?.rarity == .legendary {
            pending = card
            windup = true
        } else { turnNext(card) }
    }

    private func turnNext(_ index: Int) {
        guard !hand.isTurned(index) else { return }
        // TASK-021: the snap of the turn now, the rarity's sting at the slap (`BBFXTime.impact`, when the reveal clock
        // plays its haptic). Both before `onReveal`: a coach line for this card waits for them.
        effects.cue(.cardTurned)
        if let card = catalog[reveal.cards[index].copy.id] {
            let fx = card.fx(star: reveal.cards[index].star, foil: reveal.cards[index].copy.foil)
            effects.cue(.reveal(card.rarity), after: reduceMotion || !animate ? 0 : BBFXTime.impact(fx.level))
        }
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : nil) {
            torn = true
            var fan = hand
            fan.turn(index)
            fanState = fan
        }
        onReveal(index)
    }
}

/// Lays a stage out in the mockup's 402 pt-wide coordinates (the reference width) and scales it to the device
/// width, so the absolute CSS positions keep their proportions on smaller and larger phones.
struct DesignStage<Content: View>: View {
    @ViewBuilder let content: (CGSize) -> Content
    var body: some View {
        GeometryReader { geo in
            let k = max(0.8, min(geo.size.width / 402, 1.12))
            content(CGSize(width: 402, height: geo.size.height / k))
                .frame(width: 402, height: geo.size.height / k, alignment: .topLeading)
                .scaleEffect(k, anchor: .topLeading)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }
}

private struct ScrapShape: Shape {
    let points: [(CGFloat, CGFloat)]
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.addLines(points.map { CGPoint(x: r.minX + $0.0 * r.width, y: r.minY + $0.1 * r.height) })
        p.closeSubpath()
        return p
    }
}

// MARK: - Star-up (13B)

/// Star-up (`b4_starup_poster.html` left phone): three copies fly in and collide in an orange comic panel, a white
/// explosion goes off and the new print breaks out of the panel border with the full reveal effects.
struct StarUpBeat: View {
    let card: CardEngine.Card
    let item: CardRevealItem
    let line: String?
    let next: () -> Void
    /// TASK-031: Continue's sound: the big key's click, or `.none` when it opens another star-up or pack.
    var continueKey: BBKeySound = .big
    var frozen: Double? = nil
    var animate = true
    @Environment(CardStore.self) private var store
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var collide = false
    @State private var upgraded = false
    @State private var heroReady = false
    @State private var slots = false
    @State private var equipped = false
    @State private var equipFailed = false

    private var foil: Bool { item.copy.foil || store.collection.progress(card.id).foilUnlocked }
    private var fx: BBCardFX { card.fx(star: item.star, foil: foil) }
    private var formatter: CardEffectFormatter { CardEffectFormatter(locale: locale) }

    var body: some View {
        BBRevealClock(trigger: upgraded, fx: fx, frozen: frozen ?? (upgraded ? nil : 0)) { t in
            DesignStage { size in
                let w = size.width
                ZStack(alignment: .topLeading) {
                    title.frame(width: w).stage(left: 0, top: 10).zIndex(12)
                    // `.panel`: 20 from the sides, top 216 (168 here), 290 tall, orange, 4 ink + 3 white, 1.2°, 0 8 drop.
                    BBFXPanel(angle: 1.2, fill: BBFX.orange) {
                        BBFXBackdrop(starPanelFX, center: UnitPoint(x: 0.5, y: 0.5), reveal: upgraded ? t : 0,
                                     inks: [.white, BBColor.ink], dotInk: BBColor.ink.opacity(0.2), puff: false)
                    }
                    .frame(width: w - 40, height: 290).stage(left: 20, top: 168).zIndex(2)
                    BBBoomShape().fill(.white)
                        .frame(width: 306, height: 306)
                        .scaleEffect(upgraded ? BBFXTime.track(t, [(0.2, 0.3), (0.34, 1.08), (0.5, 1)]) : 0.2)
                        .opacity(upgraded ? 1 : 0)
                        .stage(left: 32, top: 158).zIndex(3)
                    if upgraded {
                        // White paint only on the orange panel: the drips run out of the white explosion.
                        BBSpraySplat(fx, reveal: t, seed: 41, paint: .white)
                            .frame(width: 300, height: 300).stage(left: 35, top: 180).zIndex(4)
                    }
                    copies.zIndex(6)
                    if upgraded {
                        BBMarkerDoodles(fx, reveal: t, exclude: [.top, .right]).frame(width: 188, height: 266)
                            .stage(left: 92, top: 124, angle: -6).zIndex(7)
                        hero(t: t).zIndex(8)
                        sparks.opacity(t > BBFXTime.impact(fx.level) ? 1 : 0).zIndex(9)
                        BBStencilStamp(Text(verbatim: String(repeating: "★", count: item.star.rawValue)),
                                       color: BBColor.ink, angle: -10, size: 19, backing: nil)
                            .bbStampIn(fx, reveal: t).fixedSize().stage(left: 296, top: 304).zIndex(10)
                        BBFXSoundWord(Text("KRAKOOM!"), fx: fx, reveal: t, size: 42, angle: -8)
                            .fixedSize().stage(left: 166, top: 392).zIndex(10)
                    }
                    steps.frame(width: w - 40).stage(left: 20, top: 484).zIndex(12)
                    gains.frame(width: w - 40).stage(left: 20, top: 542).zIndex(12)
                    BBImpactFlash(fx, reveal: upgraded ? t : 0).zIndex(20)
                }
                .frame(width: w, height: size.height, alignment: .topLeading)
                .bbImpactShake(fx, reveal: upgraded ? t : 0)
            }
        }
        .overlay(alignment: .bottom) { footer }
        .ignoresSafeArea(.container, edges: .bottom)
        .accessibilityElement(children: .contain)
        .task {
            if reduceMotion || !animate { collide = true; upgraded = true; heroReady = true; return }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) { collide = true }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            upgraded = true
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            heroReady = true
        }
        .sheet(isPresented: $slots) { slotSheet }
        .alert("Couldn't change the deck.", isPresented: $equipFailed) { Button("Close") {} }
    }

    /// Classic comic lines on the orange panel: white and ink, not the rarity inks.
    private var starPanelFX: BBCardFX { BBCardFX(rarity: .rare, stars: 1, foil: false, trait: card.trait.fx, intensity: 1) }

    // `.title`: STAR UP! Anton 62, lime, 3 pt ink stroke, 5 6 black drop, −4°; the line below Barlow 800 15 .16em.
    private var title: some View {
        VStack(spacing: 8) {
            // Anton runs about 0.44 em per capital: shrink long translations ("¡SUBE DE ESTRELLA!") to the 300 pt
            // between the close key and its mirror on the left, at every text size (a display word, pinned to Large).
            let title = rewardText("Star up!", locale)
            BBStrokedLettering(Text(verbatim: title), face: .anton, size: min(62, 300 / (0.45 * CGFloat(max(1, title.count)))),
                               fill: BBColor.lime, stroke: 3,
                               drop: CGSize(width: 5, height: 6), dropColor: .black, tracking: 0.03)
                .textCase(.uppercase)
                .dynamicTypeSize(.large)
                .frame(height: 62)
                .rotationEffect(.degrees(-4))
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: rewardName(card.name, locale) + " · " + rewardText("%@ of %@", locale, String(item.afterCopies), String(item.afterCopies <= 3 ? 3 : 6)))
                .font(BBFont.face(.barlow(800), 15, relativeTo: .subheadline)).tracking(bbTracking(0.16, 15))
                .textCase(.uppercase).foregroundStyle(BBColor.bright).lineLimit(1).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
        }
    }

    // Three copies of the old print (60 × 84) in from three corners, with speed zips; they meet in the middle.
    private var copies: some View {
        let spots: [(x: CGFloat, y: CGFloat, a: Double)] = [(22, 148, -26), (322, 152, 24), (26, 380, 18)]
        return ZStack(alignment: .topLeading) {
            ForEach(0..<3, id: \.self) { i in
                let s = spots[i]
                CardPrintView(card: card, star: item.previousStar ?? .one, foil: false, printRatio: nil, showsStars: false)
                    .frame(width: 60, height: 84)
                    .stage(left: collide && !upgraded ? 166 : s.x, top: collide && !upgraded ? 220 : s.y, angle: s.a)
                    .opacity(0.96)
            }
            zip(width: 86, angle: 24).stage(left: 34, top: 214)
            zip(width: 86, angle: 156).stage(left: 252, top: 214)
            zip(width: 80, angle: -22).stage(left: 40, top: 404)
        }
        .accessibilityHidden(true)
    }

    private func zip(width: CGFloat, angle: Double) -> some View {
        Capsule().fill(LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing))
            .frame(width: width, height: 5).rotationEffect(.degrees(angle))
    }

    // `.hero`: 188 × 266 at left 92, top 172 (124 here), −6°, 9 10 drop, 19 pt stars; gold prints get 5 pt padding.
    private func hero(t: Double) -> some View {
        CardPrintView(card: card, star: item.star, foil: foil, printRatio: nil, starSize: 19,
                      padding: item.star == .three ? 5 : 3, shadow: CGSize(width: 9, height: 10))
            .environment(\.bbHoloAutoSweep, true)
            .frame(width: 188, height: 266)
            .bbSlam(fx, reveal: t, angle: -6)
            .stage(left: 92, top: 124)
            .accessibilityIdentifier(heroReady ? "reward.star.hero" : "reward.star.promoting")
            .accessibilityLabel(rewardText("%@ stars", locale, String(item.star.rawValue)))
    }

    private var sparks: some View {
        ZStack(alignment: .topLeading) {
            BBSpark().fill(.white).frame(width: 26, height: 26).stage(left: 82, top: 128)
            BBSpark().fill(.white).frame(width: 18, height: 18).stage(left: 278, top: 252)
            BBSpark().fill(.white).frame(width: 22, height: 22).stage(left: 258, top: 376)
        }
        .accessibilityHidden(true)
    }

    // `.steps`: 1fr auto 1fr auto 1.25fr, gap 6; 34 pt keys (radius 9, 2.5 ink, Barlow 800 13 .06em, 70 %); the
    // current rank 40 pt, 14 pt type, 0 4 drop and a 2 pt lime ring.
    private var steps: some View {
        BBFrColumnsWeighted(weights: [1, 0, 1, 0, 1.25], spacing: 6) {
            step(.one, "BRONZE", [0xE0A064, 0x8A5424])
            BBIcon(.arrow, size: 16, stroke: 3).foregroundStyle(BBColor.steel).frame(height: 40)
            step(.two, "SILVER", [0xF4F6FA, 0x8B93A1])
            BBIcon(.arrow, size: 16, stroke: 3).foregroundStyle(BBColor.steel).frame(height: 40)
            step(.three, "HOLO GOLD", [0xFFE27A, 0xFF9DE2, 0x7AF0FF, 0xB8FF00])
        }
        .frame(height: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rewardText("%@ stars", locale, String(item.star.rawValue)))
    }

    private func step(_ star: Star, _ label: String, _ colors: [UInt32]) -> some View {
        let on = star == item.star
        let shape = RoundedRectangle(cornerRadius: 9)
        return Text(verbatim: String(repeating: "★", count: star.rawValue) + " " + rewardText(label, locale))
            .font(BBFont.face(.barlow(800), on ? 14 : 13, relativeTo: .caption)).tracking(bbTracking(0.06, on ? 14 : 13))
            .foregroundStyle(BBColor.ink).lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            .frame(maxWidth: .infinity).frame(height: on ? 40 : 34)
            .background {
                ZStack {
                    if on {
                        shape.inset(by: -2).fill(BBColor.lime)
                        shape.fill(Color.black).offset(y: 4)
                    }
                    shape.fill(LinearGradient(colors: colors.map(Color.init(bbRGB:)), startPoint: .topLeading, endPoint: .bottomTrailing))
                    shape.strokeBorder(BBColor.ink, lineWidth: 2.5)
                }
            }
            .opacity(on ? 1 : 0.7)
            .frame(height: 40)
    }

    // `.gain`: two dark cards (gap 10, padding 8 10 9): label Barlow 800 13 .1em dim; old Mono 800 15 struck
    // `#7B7C8A`; new Anton 30 lime.
    private var gains: some View {
        let pairs: [(Effect, Effect)] = item.previousStar.map { Array(Swift.zip(card.effects(at: $0), card.effects(at: item.star)).prefix(2)) } ?? []
        return HStack(spacing: 10) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                VStack(spacing: 0) {
                    Text(verbatim: gainLabel(pair.1)).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(bbTracking(0.1, 13))
                        .textCase(.uppercase).foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true).frame(height: 16)
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text(verbatim: formatter.chip(for: pair.0)).font(BBFont.face(.mono(800), 15, relativeTo: .body))
                            .strikethrough().foregroundStyle(BBColor.mute)
                        Text(verbatim: formatter.chip(for: pair.1)).font(BBFont.face(.anton, 30, relativeTo: .title2))
                            .tracking(bbTracking(0.02, 30)).foregroundStyle(BBColor.lime)
                    }
                    .lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true).frame(height: 33)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8 + 1.5).padding(.horizontal, 10 + 1.5).padding(.bottom, 9 + 1.5)
                .bbBox(16, fill: BBColor.card, border: BBColor.line, width: 1.5)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func gainLabel(_ effect: Effect) -> String {
        switch effect.kind {
        case .flat, .baseFraction, .cardioFraction: rewardText("Points", locale)
        case .add: rewardText("Boost", locale)
        case .times: rewardText("Cards", locale)
        case .extraPack, .upgradePack: rewardText("Pack bonus", locale)
        }
    }

    // `.btn` 58 pt, 58 from the bottom; `.later` "or continue" (Barlow 700 14 .08em, the link lime underlined) 26 from it.
    private var footer: some View {
        VStack(spacing: 0) {
            if let line {
                BBSpeechBalloon(text: Text(verbatim: line), style: .mutter).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 10)
            }
            if !equipped && !store.deckLocked {
                Button { slots = true } label: { Text(verbatim: rewardText("Put it in the deck", locale)) }
                    .buttonStyle(BBActionButtonStyle(height: 58, arrow: 24))
                    .accessibilityIdentifier("reward.star.equip")
                Button(action: next) {
                    (Text(verbatim: rewardText("or", locale) + " ").foregroundColor(BBColor.steel)
                     + Text(verbatim: rewardText("Continue", locale)).foregroundColor(BBColor.lime).underline())
                        .font(BBFont.face(.barlow(700), 14, relativeTo: .subheadline)).tracking(bbTracking(0.08, 14))
                        .textCase(.uppercase)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(BBPressStyle()).bbKeySound(continueKey == .none ? .none : .small)
                .padding(.top, 1.5)
                .accessibilityIdentifier("reward.star.continue")
            } else {
                Button(action: next) {
                    Text(verbatim: rewardText(equipped ? "In the deck · Continue" : "Continue", locale))
                }
                .buttonStyle(BBActionButtonStyle(height: 58, arrow: 24)).bbKeySound(continueKey)
                .accessibilityIdentifier("reward.star.continue")
                .padding(.bottom, 45.5)
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 12.5)
    }

    private var slotSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Choose a deck slot").font(BBFont.face(.anton, 27, relativeTo: .title2)).textCase(.uppercase)
                ForEach(0..<3, id: \.self) { index in
                    let existing = store.slotIDs[index].flatMap { store.catalog[$0] }.map { rewardName($0.name, locale) } ?? rewardText("Empty slot", locale)
                    BBOutlinedButton(text: Text(verbatim: rewardText("Slot %@ · %@", locale, String(index + 1), existing))) {
                        do { try store.equip(card.id, in: index); equipped = true; slots = false }
                        catch { slots = false; equipFailed = true }
                    }.bbKeySound(.choice).accessibilityIdentifier("reward.star.slot.\(index)")
                }
            }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(BBColor.text).background(BBColor.background).presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
