// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import CardEngine
import DesignSystem
import SwiftUI

/// DEBUG screen fixtures for the cards, result and pack screens (ShellRoot honours `-ui-fixture` only in DEBUG):
/// the mockups' content drawn by the real surfaces, plus a gallery of the card effects.
///
///   result.workout | result.score | result.loot              12A / 12B / 12C (settled; the loot is one workout pack
///                                                            of three cards plus the gold record pack)
///   result.lootLegacy       12C with the three progress packs of a workout settled before the one-pack rule
///   result.byPlan           12A after a finish that filled sets from the plan ("5 logged · 7 by plan")
///   result.shield | result.shieldClipped   the Rest Shield offer after an unwell exit (3 + 7 days; 7 clipped to 4)
///   cards.pack | cards.starup | cards.tab | cards.detail     pack opening (first card turned), 13B, 13A, a showcase
///   cards.picker            the list a deck slot picks from (each row with its "i" key to the card's detail)
///   cards.reveal.<level>    a pack whose front card is slapped face up 0.8 s after launch (recordings)
///   cards.showcase.<level>  the single-card showcase, landing after 0.8 s
///   level = common | rare | epic | legendary | threeStar | foil
///
/// `-ui-fixture-fx-time <s>` freezes every effect clock at that time (peak stills: about 0.33 s).
/// SEAM: decks, packs, scores and copy counts here are fixture data; only the catalogue (names, art, effects)
/// comes from the app's card store.
struct CardsFixture: View {
    enum Level: String, CaseIterable { case common, rare, epic, legendary, threeStar, foil }
    enum State: Equatable {
        case workout, score, loot, pack, starup, tab, detail, detailSwap, picker
        case lootLegacy, byPlan, shield, shieldClipped
        case reveal(Level), showcase(Level)

        init?(_ name: String) {
            let parts = name.split(separator: ".").map(String.init)
            switch parts.first {
            case "result":
                switch parts.dropFirst().first {
                case "workout": self = .workout
                case "score": self = .score
                case "loot": self = .loot
                case "lootLegacy": self = .lootLegacy
                case "byPlan": self = .byPlan
                case "shield": self = .shield
                case "shieldClipped": self = .shieldClipped
                default: return nil
                }
            case "cards":
                switch parts.dropFirst().first {
                case "pack": self = .pack
                case "starup": self = .starup
                case "tab": self = .tab
                case "detail": self = .detail
                case "detailSwap": self = .detailSwap
                case "picker": self = .picker
                case "reveal": guard let l = parts.dropFirst(2).first.flatMap(Level.init) else { return nil }; self = .reveal(l)
                case "showcase": guard let l = parts.dropFirst(2).first.flatMap(Level.init) else { return nil }; self = .showcase(l)
                default: return nil
                }
            default: return nil
            }
        }
    }

    let state: State
    @Environment(CardStore.self) private var store
    @Environment(\.locale) private var locale
    @SwiftUI.State private var tab = BBTab.cards
    @SwiftUI.State private var trigger = 0

    static var frozen: Double? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-ui-fixture-fx-time"), args.indices.contains(i + 1) else { return nil }
        return Double(args[i + 1])
    }
    private var spanish: Bool { locale.language.languageCode?.identifier == "es" }

    var body: some View {
        ZStack {
            BBColor.background.ignoresSafeArea()
            content
        }
        // The reward flow draws its close key over every page; show it here too so sheets match the real screen.
        .overlay(alignment: .topTrailing) {
            switch state {
            case .workout, .score, .loot, .pack, .starup, .lootLegacy, .byPlan: ResultCloseKey {}
            default: EmptyView()
            }
        }
        .foregroundStyle(BBColor.text)
        .bbEffectsReduceMotion(ProcessInfo.processInfo.arguments.contains("-ui-fixture-reduce-motion"))
        .accessibilityIdentifier("fixture.cards")
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .workout:
            WorkoutBeatSurface(model: workoutModel, next: {}) {
                ResultAskCard(model: .init(exercise: name("3593"), delta: "10 lb", to: "215", from: "205"), accept: {}, keep: {})
            }
        case .byPlan:
            // Filled sets never offer a weight increase, so no ask card here.
            WorkoutBeatSurface(model: byPlanModel, next: {}) { EmptyView() }
        case .shield, .shieldClipped:
            ZStack {
                WorkoutBeatSurface(model: unwellModel, next: {}) { EmptyView() }
                ShieldOfferView(
                    coachID: "mack",
                    three: ShieldGrant(requested: 3, granted: 3, through: nil, refusal: nil),
                    week: ShieldGrant(requested: 7, granted: state == .shield ? 7 : 4, through: nil, refusal: nil),
                    raise: { _ in }, notNow: {})
            }
        case .score:
            // `-ui-fixture-animate` plays the count-up and card pops (recordings); otherwise the settled state.
            PayoutSurface(model: scoreModel, next: {}, animate: ProcessInfo.processInfo.arguments.contains("-ui-fixture-animate"))
        case .loot, .lootLegacy:
            RewardLootView(packs: state == .loot ? lootPacks : legacyPacks, catalog: store.catalog,
                           coach: spanish ? "Cero series saltadas. Toma tus cartas y lárgate de mi gimnasio."
                                          : "Zero sets skipped. Take your cards and get out of my gym.",
                           openOne: { _ in }, openAll: {}, finish: {}, animate: false)
        case .pack:
            PackOpeningView(reveal: packReveal, catalog: store.catalog, index: 1, total: 2, line: nil, another: true,
                            onReveal: { _ in }, next: {}, initialTurned: 1, frozen: Self.frozen ?? BBFXTime.settled, animate: false)
        case .starup:
            StarUpBeat(card: card("002"), item: CardRevealItem(copy: CardCopy(id: "002"), beforeCopies: 5, afterCopies: 6,
                                                               previousStar: .two, star: .three),
                       line: nil, next: {}, frozen: Self.frozen ?? BBFXTime.settled, animate: false)
        case .tab:
            VStack(spacing: 0) {
                CardsTabSurface(model: tabModel, actions: CardsTabActions())
                BBTabBar(selection: $tab)
            }
        case .detail:
            CardDetailView(card: card("002"))
        case .detailSwap:  // opened from today's deck: the swap key pinned to the bottom edge
            CardDetailView(card: card("002"), action: .init(title: "Swap this card", id: "cardDetail.swap") {})
        case .picker:
            CardSlotPicker(rows: [.init(card: card("002"), star: .two, foil: false), .init(card: card("009"), star: .one, foil: false),
                                  .init(card: card("001"), star: .one, foil: true), .init(card: card("042"), star: .one, foil: false),
                                  .init(card: card("041"), star: .one, foil: false)],
                           current: "002", choose: { _ in }, clear: {})
        case .reveal(let level):
            RevealFixture(level: level, catalog: store.catalog)
        case .showcase(let level):
            let (id, star, foil) = Self.sample(level)
            VStack(spacing: 14) {
                CardShowcase(card: card(id), star: star, foil: foil, height: 560, frozen: Self.frozen, trigger: trigger)
                Text(verbatim: rewardName(card(id).name, locale)).font(BBFont.face(.anton, 34)).textCase(.uppercase)
                Text(verbatim: rewardText(rewardRarity(card(id).rarity), locale)).font(BBFont.face(.barlow(800), 14))
                    .tracking(1.7).textCase(.uppercase).foregroundStyle(BBColor.lime)
                Spacer()
            }
            .task {
                guard Self.frozen == nil else { return }
                try? await Task.sleep(for: .milliseconds(800))
                trigger += 1
            }
        }
    }

    /// The card used for each effect level (rarity, stars, foil and trait vary together).
    static func sample(_ level: Level) -> (String, Star, Bool) {
        switch level {
        case .common: ("041", .one, false)
        case .rare: ("028", .one, false)
        case .epic: ("009", .two, false)
        case .legendary: ("002", .two, false)
        case .threeStar: ("010", .three, false)
        case .foil: ("017", .one, true)
        }
    }

    private func card(_ id: String) -> CardEngine.Card { store.catalog[id]! }
    private func name(_ exerciseID: String) -> String {
        store.exercises[exerciseID]?.text(spanish ? .spanish : .english).name.sentenceCased(locale) ?? exerciseID
    }

    // MARK: data (the mockups' numbers)

    private var workoutModel: WorkoutBeatModel {
        WorkoutBeatModel(
            caption: (spanish ? "JUE" : "THU") + " · " + rewardText("THE WORKOUT", locale),
            title: "Leg day:", time: "54:10", sets: "8", records: "1", recordLabel: rewardText("New PR", locale),
            moved: rewardText("%@ moved", locale, "19,070 lb").uppercased(with: locale),
            hippos: rewardText("%@ full-grown hippos", locale, "5"),
            prs: [.init(name: name("3593"), line: "205 × 8", previous: rewardText("Last time: %@", locale, "195 × 8"))],
            cardio: nil)
    }

    /// 12A after a finish that filled sets from the plan: 12 work sets, 5 of them logged.
    private var byPlanModel: WorkoutBeatModel {
        var model = workoutModel
        model.time = "41:20"; model.sets = "12"; model.records = "0"; model.recordLabel = rewardText("New PRs", locale)
        model.moved = rewardText("%@ moved", locale, "17,640 lb").uppercased(with: locale)
        model.hippos = rewardText("%@ full-grown hippos", locale, "5.3")
        model.prs = []
        model.byPlan = rewardText("%@ logged · %@ by plan", locale, "5", "7")
        return model
    }

    /// 12A behind the shield offer: a short workout ended unwell.
    private var unwellModel: WorkoutBeatModel {
        var model = workoutModel
        model.time = "18:05"; model.sets = "4"; model.records = "0"; model.recordLabel = rewardText("New PRs", locale)
        model.moved = rewardText("%@ moved", locale, "3,280 lb").uppercased(with: locale)
        model.hippos = nil
        model.prs = []
        return model
    }

    private var scoreModel: PayoutModel {
        PayoutModel(
            headline: rewardText("All three cards hit.", locale),
            hand: [.init(card: card("002"), punch: "×3.0", fired: true), .init(card: card("003"), punch: "×1.8", fired: true),
                   .init(card: card("001"), punch: "×2.0", fired: true)],
            points: "12,980", boost: "1.0", boostLive: false, cards: "10.8",
            why: [("9,780", true), (" " + rewardText("from the workout", locale), false), (" + ", false), ("3,200", true),
                  (" " + rewardText("from %@", locale, rewardName(card("002").name, locale)), false), (".", false),
                  (" " + rewardText("No boost cards in today’s deck.", locale), false)],
            finalScore: 140_184, tierName: rewardText("Gold Squatter", locale),
            toNext: rewardText("%@ to %@", locale, "78,400", rewardText("Platinum Hound", locale)),
            tierBefore: 0.6, tierAfter: 0.69, steps: [38_940, 70_092, 140_184], base: 12_980)
    }

    /// 12C under the one-pack rule (docs/06 §5.3): today's workout pack with its three cards, and the gold record pack.
    private var lootPacks: [CardPackPreview] {
        let id = { (n: Int) in UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
        return [
            CardPackPreview(id: id(1), workoutID: nil, type: .standard, reason: .workout, firstCard: CardCopy(id: "041"), opened: false,
                            cardCount: 3),
            CardPackPreview(id: id(4), workoutID: nil, type: .gold, reason: .record, firstCard: CardCopy(id: "002"), opened: false),
        ]
    }

    /// 12C for a workout settled before the one-pack rule: three progress packs and the gold record pack.
    private var legacyPacks: [CardPackPreview] {
        let id = { (n: Int) in UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
        return [
            CardPackPreview(id: id(1), workoutID: nil, type: .standard, reason: .quarter, firstCard: CardCopy(id: "041"), opened: false),
            CardPackPreview(id: id(2), workoutID: nil, type: .standard, reason: .sixtyPercent, firstCard: CardCopy(id: "017"), opened: false),
            CardPackPreview(id: id(3), workoutID: nil, type: .standard, reason: .complete, firstCard: CardCopy(id: "003"), opened: false),
            CardPackPreview(id: id(4), workoutID: nil, type: .gold, reason: .record, firstCard: CardCopy(id: "002"), opened: false),
        ]
    }

    private var packReveal: CardPackReveal {
        CardPackReveal(pack: legacyPacks[3], cards: [
            CardRevealItem(copy: CardCopy(id: "002"), beforeCopies: 2, afterCopies: 3, previousStar: .one, star: .two),
            CardRevealItem(copy: CardCopy(id: "009"), beforeCopies: 0, afterCopies: 1, previousStar: nil, star: .one),
            CardRevealItem(copy: CardCopy(id: "010", foil: true), beforeCopies: 0, afterCopies: 1, previousStar: nil, star: .one),
        ])
    }

    private var tabModel: CardsTabModel {
        let deck = try? Deck(snapshot: [("002", .two), ("009", .one), ("001", .one)], catalog: store.catalog)
        let traits = (try? store.representativeWorkout()).flatMap { w in deck.map { ScoreEngine.score(w, deck: $0).activeTraits } } ?? []
        return CardsTabModel(
            slots: [.init(card: card("002"), star: .two, foil: false), .init(card: card("009"), star: .one, foil: false),
                    .init(card: card("001"), star: .one, foil: true)],
            locked: false, traits: traits, selectedPreset: .leg, ownedCount: 5, total: store.catalog.cards.count,
            preview: [.init(card: card("002"), star: .two, copies: 5, foil: false, wish: true),
                      .init(card: card("042"), star: .one, copies: 2, foil: false, wish: false),
                      .init(card: card("010"), star: nil, copies: 0, foil: false, wish: false)],
            waitingPacks: 1)
    }
}

/// A one-card pack: the front card is slapped face up 0.8 s after launch (or frozen at `-ui-fixture-fx-time`).
private struct RevealFixture: View {
    let level: CardsFixture.Level
    let catalog: CardCatalog
    @State private var go = false

    var body: some View {
        let (id, star, foil) = CardsFixture.sample(level)
        let filler = ["045", "053"]
        let reveal = CardPackReveal(
            pack: CardPackPreview(id: UUID(), workoutID: nil, type: level == .legendary || level == .threeStar ? .gold : .standard,
                                  reason: .complete, firstCard: CardCopy(id: id), opened: false),
            cards: [CardRevealItem(copy: CardCopy(id: id, foil: foil), beforeCopies: 0, afterCopies: star == .three ? 6 : star == .two ? 3 : 1,
                                   previousStar: nil, star: star)]
                + filler.map { CardRevealItem(copy: CardCopy(id: $0), beforeCopies: 1, afterCopies: 2, previousStar: .one, star: .one) })
        Group {
            if CardsFixture.frozen != nil || go {
                PackOpeningView(reveal: reveal, catalog: catalog, index: 1, total: 1, line: nil, another: false,
                                onReveal: { _ in }, next: {}, initialTurned: 1, frozen: CardsFixture.frozen, animate: false)
                    .id(go)
            } else {
                PackOpeningView(reveal: reveal, catalog: catalog, index: 1, total: 1, line: nil, another: false,
                                onReveal: { _ in }, next: {}, initialTurned: 0, frozen: nil, animate: false)
            }
        }
        .task {
            guard CardsFixture.frozen == nil else { return }
            try? await Task.sleep(for: .milliseconds(800))
            go = true
        }
        .overlay(alignment: .bottomLeading) {
            if go && ProcessInfo.processInfo.arguments.contains("-ui-fixture-fps") { FrameMeter() }
        }
    }
}

/// `-ui-fixture-fps`: counts the display frames the app delivers during the first three seconds of the reveal
/// (TimelineView `.animation` ticks once per rendered frame) and prints `FXFPS <frames/s> <longest gap ms>`.
private struct FrameMeter: View {
    @State private var start = Date()
    @State private var last = Date()
    @State private var frames = 0
    @State private var worst = 0.0
    @State private var done = false
    var body: some View {
        TimelineView(.animation(paused: done)) { tl in
            Color.clear.frame(width: 1, height: 1)
                .onChange(of: tl.date) { _, now in
                    frames += 1
                    worst = max(worst, now.timeIntervalSince(last))
                    last = now
                    if now.timeIntervalSince(start) >= 3, !done {
                        done = true
                        let line = String(format: "FXFPS %.1f %.1f\n", Double(frames) / now.timeIntervalSince(start), worst * 1000)
                        FileHandle.standardError.write(Data(line.utf8))
                    }
                }
        }
        .onAppear { start = Date(); last = start }
    }
}
#endif
