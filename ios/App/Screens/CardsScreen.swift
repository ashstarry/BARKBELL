// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import DesignSystem
import SwiftUI

/// Tab 3: pick today's three cards (13A, `b4_cards.html` left phone). The store feeds `CardsTabModel`;
/// `CardsTabSurface` lays it out from the CSS values. Fixtures draw the same surface with mockup data.
struct CardsScreen: View {
    @Environment(CardStore.self) private var store
    @EnvironmentObject private var rewards: RewardNavigation
    @Environment(\.locale) private var locale
    @State private var sheet: Destination?
    @State private var activeTraits: [TraitBonus] = []
    @State private var failed = false

    private enum Destination: Identifiable {
        case slot(Int), binder, detail(CardEngine.Card), slotCard(Int, CardEngine.Card)
        var id: String {
            switch self {
            case .slot(let n): "slot\(n)"
            case .slotCard(let n, let card): "slotCard\(n)." + card.id
            case .binder: "binder"
            case .detail(let card): card.id
            }
        }
    }

    private var formatter: CardEffectFormatter { .init(locale: locale) }
    private var owned: [CardEngine.Card] { store.catalog.cards.filter { store.collection.progress($0.id).star != nil } }

    // DECISION: give the preview two useful owned targets and one undiscovered drop.
    // Pinned wishes and cards closest to their next star lead their own group.
    private var preview: [CardEngine.Card] {
        let ranked = owned.sorted { lhs, rhs in
            if store.collection.wishID == lhs.id { return lhs.id != rhs.id }
            if store.collection.wishID == rhs.id { return false }
            let l = store.collection.progress(lhs.id).copiesToNextStar ?? Int.max
            let r = store.collection.progress(rhs.id).copiesToNextStar ?? Int.max
            return l == r ? lhs.id < rhs.id : l < r
        }
        var cards = Array(ranked.prefix(2))
        if let wish = store.collection.wishID.flatMap({ store.catalog[$0] }), !cards.contains(where: { $0.id == wish.id }) {
            cards.append(wish)
        }
        for card in store.catalog.cards where cards.count < 3 && store.collection.progress(card.id).star == nil && !cards.contains(where: { $0.id == card.id }) {
            cards.append(card)
        }
        if cards.count < 3 { cards.append(contentsOf: ranked.dropFirst(2).prefix(3 - cards.count)) }
        return cards
    }

    private var model: CardsTabModel {
        let slots = (0..<3).map { n -> CardsTabModel.Slot? in
            guard store.slotIDs.indices.contains(n), let id = store.slotIDs[n], let card = store.catalog[id] else { return nil }
            let progress = store.collection.progress(id)
            guard let star = progress.star else { return nil }
            return .init(card: card, star: star, foil: progress.foilUnlocked)
        }
        let selected = CardDeckPreset.allCases.first { store.presetIDs[$0] == store.slotIDs.compactMap { $0 } && !store.deck.cards.isEmpty }
        return CardsTabModel(
            slots: slots, locked: store.deckLocked, traits: activeTraits, selectedPreset: selected,
            ownedCount: owned.count, total: store.catalog.cards.count,
            preview: preview.map { card in
                let p = store.collection.progress(card.id)
                return .init(card: card, star: p.star, copies: p.copies, foil: p.foilUnlocked, wish: store.collection.wishID == card.id)
            },
            waitingPacks: store.waitingPacks.count)
    }

    var body: some View {
        CardsTabSurface(model: model, actions: CardsTabActions(
            slot: { sheet = .slot($0) },
            autoPick: { perform { try store.autoPick() } },
            applyPreset: { preset in perform { try store.applyPreset(preset) } },
            savePreset: { preset in perform { try store.savePreset(preset) } },
            binder: { sheet = .binder },
            detail: { sheet = .detail($0) },
            slotDetail: { sheet = .slotCard($0, $1) },
            waitingPacks: { rewards.showWaitingPacks() }))
        .onAppear {
            do { try store.refresh() } catch { failed = true }
            updateTraits()
        }
        .onChange(of: store.slotIDs) { _, _ in updateTraits() }
        .sheet(item: $sheet) { destination in
            switch destination {
            case .slot(let n): slotPicker(n)
            case .binder: FullBinderView()
            case .detail(let card): CardDetailView(card: card)
            // A card opened from today's deck: its detail, with the key that swaps it (hidden while the deck is locked).
            case .slotCard(let n, let card):
                CardDetailView(card: card, action: store.deckLocked ? nil : .init(title: "Swap this card", id: "cardDetail.swap") { sheet = .slot(n) })
            }
        }
        .alert("Couldn’t save your deck", isPresented: $failed) { Button("Close") {} }
    }

    private func updateTraits() {
        do { activeTraits = ScoreEngine.score(try store.representativeWorkout(), deck: store.deck).activeTraits }
        catch { activeTraits = []; failed = true }
    }

    private func perform(_ mutation: () throws -> Void) {
        do { try mutation(); updateTraits() } catch { failed = true }
    }

    private func slotPicker(_ n: Int) -> some View {
        CardSlotPicker(
            rows: owned.map { card in
                let progress = store.collection.progress(card.id)
                return .init(card: card, star: progress.star, foil: progress.foilUnlocked)
            },
            current: store.slotIDs.indices.contains(n) ? store.slotIDs[n] : nil,
            choose: { card in
                do { try store.equip(card.id, in: n); sheet = nil } catch { sheet = nil; failed = true }
            },
            clear: {
                do { try store.clear(slot: n); sheet = nil } catch { sheet = nil; failed = true }
            })
    }
}

/// The list a deck slot picks from. A tap on a card always shows the card (founder, 2026-11-29): a row opens its
/// detail page over the list, and the row's USE key puts the card in the slot; the detail page has the same key.
struct CardSlotPicker: View {
    struct Row {
        let card: CardEngine.Card
        let star: Star?
        let foil: Bool
    }
    let rows: [Row]
    let current: String?
    let choose: (CardEngine.Card) -> Void
    let clear: () -> Void
    @State private var detail: CardEngine.Card?
    @Environment(\.locale) private var locale
    private var formatter: CardEffectFormatter { .init(locale: locale) }

    var body: some View {
        SheetPage(title: "Choose a card") {
            ForEach(rows, id: \.card.id) { row in
                let inSlot = current == row.card.id
                Button { detail = row.card } label: {
                    HStack(spacing: 10) {
                        CardPrintView(card: row.card, star: row.star, foil: row.foil, starSize: 9,
                                      shadow: CGSize(width: 2, height: 3), showsStars: false).frame(width: 48)
                        Text(verbatim: formatter.localized(row.card.name)).font(BBFont.face(.barlow(700), 17))
                            .multilineTextAlignment(.leading)
                        Spacer()
                        // Room for the USE key (or the tick of the card already in this slot) laid over the row.
                        Color.clear.frame(width: inSlot ? 34 : 68, height: 1)
                    }.inkPanel()
                }.buttonStyle(BBPressStyle()).accessibilityIdentifier("ownedCard\(Int(row.card.id) ?? 0)")
                .accessibilityHint("Card detail")
                .overlay(alignment: .trailing) {
                    if inSlot {
                        BBIcon(.check).foregroundStyle(BBColor.lime).padding(.trailing, 16)
                            .accessibilityLabel(Text("In this slot"))
                    } else {
                        Button { choose(row.card) } label: {
                            Text("USE").font(BBFont.face(.anton, 16, relativeTo: .body)).tracking(bbTracking(0.06, 16))
                                .foregroundStyle(BBColor.ink)
                                .frame(minWidth: 58, minHeight: 36)
                                .background(RoundedRectangle(cornerRadius: 10).fill(BBColor.lime))
                                .background(RoundedRectangle(cornerRadius: 10).fill(BBColor.ink).offset(x: 2, y: 3))
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(BBPressStyle()).bbKeySound(.choice).padding(.trailing, 10)
                        .accessibilityLabel(Text("Use this card")).accessibilityValue(Text(verbatim: formatter.localized(row.card.name)))
                        .accessibilityIdentifier("ownedCardUse\(Int(row.card.id) ?? 0)")
                    }
                }
            }
            BBOutlinedButton("Leave slot empty", action: clear)
                .bbKeySound(.choice)
        }
        .sheet(item: $detail) { card in
            CardDetailView(card: card, action: current == card.id ? nil : .init(title: "Use this card", id: "cardDetail.use") { choose(card) })
        }
    }
}

/// The key on a deck card's corner that swaps it: the swap arrows (the logger's swap-exercise sign) in lime on an ink
/// disc with a hard drop, 28 pt, on a 44 pt target. The card itself opens its detail.
struct CardSwapKey: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            BBIcon(.swap, size: 15).foregroundStyle(BBColor.ink)
                .frame(width: 28, height: 28)
                .background(Circle().fill(BBColor.lime))
                .background(Circle().fill(BBColor.ink).padding(-2))
                .background(Circle().fill(BBColor.ink).padding(-2).offset(x: 2, y: 2))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle())
        .accessibilityLabel(Text("Swap card"))
        .accessibilityValue(Text(verbatim: name))
    }
}

/// What the Cards tab shows; built from the card store (or a fixture).
struct CardsTabModel {
    struct Slot {
        let card: CardEngine.Card
        let star: Star
        let foil: Bool
    }
    struct Tile {
        let card: CardEngine.Card
        let star: Star?
        let copies: Int
        let foil: Bool
        let wish: Bool
        /// Progress inside the current star: ★ counts copies of 3, ★★ the copies beyond 3, of 3 (docs: "x/3").
        var step: (done: Int, of: Int)? {
            switch star {
            case .one: return (min(copies, 3), 3)
            case .two: return (min(copies - 3, 3), 3)
            default: return nil
            }
        }
        var spares: Int { max(0, copies - [0, 1, 3, 6][star?.rawValue ?? 0]) }
    }
    var slots: [Slot?]
    var locked: Bool
    var traits: [TraitBonus]
    var selectedPreset: CardDeckPreset?
    var ownedCount: Int
    var total: Int
    var preview: [Tile]
    var waitingPacks: Int
}

struct CardsTabActions {
    var slot: (Int) -> Void = { _ in }
    var autoPick: () -> Void = {}
    var applyPreset: (CardDeckPreset) -> Void = { _ in }
    var savePreset: (CardDeckPreset) -> Void = { _ in }
    var binder: () -> Void = {}
    var detail: (CardEngine.Card) -> Void = { _ in }
    /// A filled deck slot's card was tapped: its detail, which can swap that slot.
    var slotDetail: (Int, CardEngine.Card) -> Void = { _, _ in }
    var waitingPacks: () -> Void = {}
}

/// 13A laid out from `b4_cards.html`: `.pad` 2 14 0, gap 10.
struct CardsTabSurface: View {
    let model: CardsTabModel
    let actions: CardsTabActions
    @SoundFX private var effects
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    private var formatter: CardEffectFormatter { .init(locale: locale) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                header
                deckBox
                binderHeader.zIndex(1)
                binderGrid
            }
            .frame(maxWidth: 650, alignment: .leading)
            .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 30)
            .frame(maxWidth: .infinity)
        }
        .bbFoilMotionScope()
    }

    // `.hdr`: Anton 34 / 1, .03em; the ghost key (40 pt, Anton 16, padding 0 14, gap 7, 18 pt icon) on the right.
    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("tab.cards").font(BBFont.face(.anton, 34, relativeTo: .largeTitle)).tracking(bbTracking(0.03, 34))
                .textCase(.uppercase).frame(height: 34).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if model.waitingPacks > 0 {
                Button(action: actions.waitingPacks) {
                    HStack(spacing: 7) {
                        Image("pack_standard").resizable().scaledToFit().frame(width: 22, height: 22).accessibilityHidden(true)
                        Text(verbatim: formatter.text("Packs waiting · %@", String(model.waitingPacks)))
                    }
                }
                .buttonStyle(BBButtonStyle(ghost: .init(height: 40, fontSize: 16, expands: false)))
                .accessibilityIdentifier("waitingPacks")
            }
        }
        .frame(minHeight: 40)
    }

    // `.darkcard.deckbox`: padding 10 11 11, 2 pt dashed `#3D5200`, `#12160A`, radius 16.
    private var deckBox: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("TODAY’S DECK").font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline)).tracking(bbTracking(0.14, 14))
                    .foregroundStyle(BBColor.bright)
                Spacer(minLength: 6)
                Text(model.locked ? "Deck locked" : "Locks with the first set")
                    .font(BBFont.face(.barlow(700), 13, relativeTo: .caption)).tracking(bbTracking(0.08, 13))
                    .textCase(.uppercase).foregroundStyle(BBColor.dim).lineLimit(1).minimumScaleFactor(0.75).fixedSize(horizontal: false, vertical: true)
            }
            .frame(height: 17)
            BBFrColumns(spacing: 12) {
                ForEach(0..<3, id: \.self) { n in slot(n) }
            }
            .padding(.top, 10)
            traitRow.padding(.top, 10)
            BBFrColumnsWeighted(weights: [1.25, 1, 1, 1], spacing: 6) {
                Button(action: actions.autoPick) { BBDeckKey(Text("AUTO-PICK"), style: .auto) }
                    .buttonStyle(BBPressStyle()).bbKeySound(.choice).accessibilityIdentifier("autoPick")
                ForEach(CardDeckPreset.allCases, id: \.rawValue) { preset in
                    Menu {
                        Button("Use this preset") { actions.applyPreset(preset) }
                        Button("Save current deck here") { actions.savePreset(preset) }
                    } label: {
                        BBDeckKey(Text(presetName(preset)), style: model.selectedPreset == preset ? .presetOn : .preset)
                    } primaryAction: {
                        // Not a key style (a system Menu): the tap answers with the choice click itself (TASK-031
                        // allow-list); holding it opens the menu, which is silent.
                        effects.cue(.choiceTapped)
                        actions.applyPreset(preset)
                    }
                    .accessibilityHint("Hold to save your current deck here.")
                    .accessibilityAction(named: Text("Save current deck here")) { actions.savePreset(preset) }
                    .accessibilityIdentifier("deckPreset\(preset.rawValue)")
                }
            }
            .frame(height: 40)
            .disabled(model.locked)
            .padding(.top, 11)
        }
        .padding(.top, 10 + 2).padding(.horizontal, 11 + 2).padding(.bottom, 11 + 2)
        .bbBox(16, fill: BBColor.limeWell, border: BBColor.limeLine, width: 2, dash: [6, 6])
    }

    @ViewBuilder private var traitRow: some View {
        if model.traits.isEmpty {
            Text("Pair two cards of one trait for a bonus.")
                .font(BBFont.face(.barlow(700), 14, relativeTo: .subheadline)).foregroundStyle(BBColor.dim)
                .frame(maxWidth: .infinity, minHeight: 30)
        } else {
            VStack(spacing: 8) {
                ForEach(model.traits, id: \.trait.rawValue) { bonus in
                    let label = traitLabel(bonus)
                    BBTraitBanner(label)
                        .accessibilityIdentifier("traitBonus")
                        .accessibilityLabel(Text(verbatim: ([label] + bonus.results.map { formatter.description(of: $0.effect) }).joined(separator: ". ")))
                }
            }
        }
    }

    // `.slot`: card 146 pt tall (−3° / 0 / 3°), name Barlow 700 15 / 1.1 9 pt below, chips 5 pt below that.
    private func slot(_ n: Int) -> some View {
        let item = model.slots.indices.contains(n) ? model.slots[n] : nil
        return Button { if let item { actions.slotDetail(n, item.card) } else { actions.slot(n) } } label: {
            VStack(alignment: .leading, spacing: 0) {
                if let item {
                    CardPrintView(card: item.card, star: item.star, foil: item.foil, printRatio: nil)
                        .frame(height: 146 * scale)
                        .rotationEffect(.degrees([-3, 0, 3][n]))
                    BBParagraph([BBRun(formatter.localized(item.card.name), .barlow(700), 15, color: BBColor.text)], lineHeight: 1.1,
                                relativeTo: .subheadline, lines: 2)
                        .padding(.top, 9)
                    let effects = item.card.effects(at: item.star)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) { chips(effects) }
                        VStack(alignment: .leading, spacing: 4) { chips(effects) }
                    }
                    .padding(.top, 5)
                } else {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(BBColor.dim, style: StrokeStyle(lineWidth: 2, dash: [6, 6]))
                        .frame(height: 146 * scale)
                        .overlay { BBIcon(.plus).foregroundStyle(BBColor.dim) }
                    Text("Empty slot").font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).foregroundStyle(BBColor.dim)
                        .padding(.top, 9)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: item.map { formatter.localized($0.card.name) } ?? formatter.text("Empty slot")))
            .accessibilityValue(Text(verbatim: slotValue(n, item)))
        }
        .buttonStyle(BBPressStyle())
        .disabled(model.locked && item == nil)
        .accessibilityHint(item == nil ? "Choose a card for this slot." : "Card detail")
        .accessibilityIdentifier("deckSlot\(n)")
        // A tap on a card always shows the card (founder, 2026-11-29), also while the deck is locked; swapping it is
        // the key on its corner, which a locked deck does not show. An empty slot has nothing to show: it picks.
        .overlay(alignment: .topTrailing) {
            if let item, !model.locked {
                CardSwapKey(name: formatter.localized(item.card.name)) { actions.slot(n) }
                    .offset(x: 10, y: -10)
                    .accessibilityIdentifier("deckSlotSwap\(n)")
            }
        }
    }

    private var scale: CGFloat { typeSize.isAccessibilitySize ? 1.2 : 1 }

    private func chips(_ effects: [Effect]) -> some View {
        ForEach(Array(effects.enumerated()), id: \.offset) { _, effect in CardEffectChip(effect: effect) }
    }

    private func slotValue(_ index: Int, _ item: CardsTabModel.Slot?) -> String {
        var parts = [formatter.text("Deck slot %@", String(index + 1))]
        if let item {
            parts.append(formatter.text("Stars: %@", String(item.star.rawValue)))
            parts.append(contentsOf: item.card.effects(at: item.star).map { formatter.description(of: $0) })
        }
        if model.locked { parts.append(formatter.text("Deck locked")) }
        return parts.joined(separator: ". ")
    }

    // `.bhd`: BINDER Anton 23 / 1 (.03em), count Mono 800 13 lime, SEE ALL Anton 16 (.06em) + 16 pt arrow.
    private var binderHeader: some View {
        HStack(alignment: .lastTextBaseline, spacing: 8) {
            Text("BINDER").font(BBFont.face(.anton, 23, relativeTo: .title2)).tracking(bbTracking(0.03, 23))
                .fixedSize().frame(height: 23)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: "\(model.ownedCount) / \(model.total)").font(BBFont.face(.mono(800), 13, relativeTo: .caption))
                .foregroundStyle(BBColor.lime)
            Spacer(minLength: 4)
            Button(action: actions.binder) {
                HStack(spacing: 4) {
                    Text("See all").font(BBFont.face(.anton, 16, relativeTo: .body)).tracking(bbTracking(0.06, 16)).textCase(.uppercase)
                    BBIcon(.arrow, size: 16, stroke: 3)
                }
                .foregroundStyle(BBColor.lime).frame(height: 24).contentShape(Rectangle())
            }
            .buttonStyle(BBPressStyle()).bbHitArea(width: 72, height: 26)
            .accessibilityIdentifier("allCards")
        }
        .frame(height: 26, alignment: .top)
    }

    private var binderGrid: some View {
        BBFrColumns(spacing: 11) {
            ForEach(model.preview, id: \.card.id) { tile in
                // The tile draws outside its box (wish pin, "1 MORE!" tag); keep its hit area to the box so it
                // cannot swallow taps meant for the SEE ALL link above it.
                Button { actions.detail(tile.card) } label: { CardsTile(tile: tile).contentShape(Rectangle()) }
                    .buttonStyle(BBPressStyle())
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("binderCard\(tile.card.id)")
            }
        }
    }

    private func presetName(_ preset: CardDeckPreset) -> LocalizedStringKey {
        switch preset {
        case .leg: "LEG DAY"
        case .upper: "UPPER"
        case .cardio: "CARDIO"
        }
    }

    private func traitLabel(_ bonus: TraitBonus) -> String {
        let headline = formatter.text("%@ · %@ of 3", formatter.trait(bonus.trait), String(bonus.pieces))
        let amounts = bonus.results.map { formatter.chip(for: $0.effect) }.joined(separator: " / ")
        if bonus.trait == .leg && bonus.pieces == 2 { return headline + " · " + formatter.text("%@ on leg days", amounts) }
        return headline + " · " + amounts
    }
}

/// `.tile`: a binder preview card (132 pt, 3 4 drop), name Barlow 700 14 / 1.1 (6 pt below), 6 pt bar (5 below),
/// caption Barlow 700 13 / 1.1 .03em dim with the lime count (4 below). Locked: back, `#8C8D9A` name, lime-olive hint.
struct CardsTile: View {
    let tile: CardsTabModel.Tile
    @Environment(\.locale) private var locale
    private var formatter: CardEffectFormatter { .init(locale: locale) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if tile.star == nil {
                    BBCardBack(locked: true)
                } else {
                    CardPrintView(card: tile.card, star: tile.star, foil: tile.foil, printRatio: nil, shadow: CGSize(width: 3, height: 4))
                }
            }
            .frame(height: 132)
            .overlay(alignment: .topTrailing) { if tile.wish { BBWishPin().offset(x: 4, y: -7) } }
            .overlay(alignment: .bottomLeading) {
                if tile.star != nil, tile.step.map({ $0.of - $0.done == 1 }) == true {
                    BBMiniTag(Text("1 MORE!")).offset(x: -3, y: -12)
                }
            }
            Text(verbatim: formatter.localized(tile.card.name))
                .font(BBFont.face(.barlow(700), 14, relativeTo: .subheadline))
                .foregroundStyle(tile.star == nil ? Color(bbRGB: 0x8C8D9A) : BBColor.text)
                .lineLimit(1).truncationMode(.tail)
                .frame(height: 15.4).padding(.top, 6)
            if let step = tile.step {
                BBCopyBar(progress: Double(step.done) / Double(step.of)).padding(.top, 5)
                caption(step).padding(.top, 4)
            } else if tile.star == nil {
                Text(verbatim: shortHint).font(BBFont.face(.barlow(700), 13, relativeTo: .caption)).tracking(bbTracking(0.03, 13))
                    .foregroundStyle(Color(bbRGB: 0x8FB31F)).lineLimit(1).fixedSize()
                    .frame(height: 14.3).padding(.top, 15)
            } else {
                Text("Max stars").font(BBFont.face(.barlow(700), 13, relativeTo: .caption)).foregroundStyle(BBColor.lime)
                    .frame(height: 14.3).padding(.top, 15)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: formatter.localized(tile.card.name)))
        .accessibilityValue(Text(verbatim: accessibilityValue))
    }

    private func caption(_ step: (done: Int, of: Int)) -> some View {
        let next = String(repeating: "★", count: min(3, (tile.star?.rawValue ?? 0) + 1))
        let tail: String
        if tile.wish { tail = " " + formatter.text("to %@", next) + " · " + formatter.text("wish card") }
        else if tile.spares > 0 { tail = " · " + (tile.spares == 1 ? formatter.text("1 spare") : formatter.text("%@ spares", String(tile.spares))) }
        else { tail = " " + formatter.text("to %@", next) }
        let face = BBFont.face(.barlow(700), 13, relativeTo: .caption)
        return (Text(verbatim: "\(step.done)/\(step.of)").foregroundColor(BBColor.lime) + Text(verbatim: tail).foregroundColor(BBColor.dim))
            .font(face).tracking(bbTracking(0.03, 13))
            .lineLimit(1).fixedSize()
            .frame(height: 14.3, alignment: .leading)
    }

    private var shortHint: String {
        switch tile.card.trait {
        case .leg: formatter.text("Leg days")
        case .upper: formatter.text("Upper-body days")
        case .cardio: formatter.text("Cardio days")
        case .blitz: formatter.text("No-overtime days")
        case .pr: formatter.text("PR days")
        case .streak: formatter.text("7-day streaks")
        }
    }

    private var accessibilityValue: String {
        var parts: [String] = []
        if let star = tile.star {
            parts.append(formatter.text("Stars: %@", String(star.rawValue)))
            if let step = tile.step { parts.append("\(step.done)/\(step.of)") } else { parts.append(formatter.text("Max stars")) }
            if tile.spares > 0 { parts.append(tile.spares == 1 ? formatter.text("1 spare") : formatter.text("%@ spares", String(tile.spares))) }
        } else {
            parts.append(formatter.text("Not collected"))
            parts.append(formatter.dropHint(tile.card.trait))
        }
        if tile.wish { parts.append(formatter.text("Wish card")) }
        return parts.joined(separator: ", ")
    }
}

/// `grid-template-columns: 1.25fr 1fr 1fr 1fr` and similar rows; a weight of 0 is an `auto` column (its ideal width).
struct BBFrColumnsWeighted: Layout {
    let weights: [CGFloat]
    let spacing: CGFloat
    func widths(_ total: CGFloat, _ subviews: Subviews) -> [CGFloat] {
        let n = subviews.count
        let w = (0..<n).map { $0 < weights.count ? weights[$0] : 1 }
        let autos = (0..<n).map { w[$0] == 0 ? subviews[$0].sizeThatFits(.unspecified).width : 0 }
        let free = max(0, total - spacing * CGFloat(max(0, n - 1)) - autos.reduce(0, +))
        let unit = free / max(0.001, w.reduce(0, +))
        return (0..<n).map { w[$0] == 0 ? autos[$0] : w[$0] * unit }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 360
        let h = zip(subviews, widths(total, subviews)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: total, height: h)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, w) in zip(subviews, widths(bounds.width, subviews)) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w + spacing
        }
    }
}

private struct FullBinderView: View {
    @Environment(CardStore.self) private var store
    @State private var detail: CardEngine.Card?

    var body: some View {
        SheetPage(title: "BINDER") {
            CardBinderGrid(cards: store.catalog.cards, collection: store.collection) { detail = $0 }
        }.sheet(item: $detail) { card in CardDetailView(card: card) }
    }
}
