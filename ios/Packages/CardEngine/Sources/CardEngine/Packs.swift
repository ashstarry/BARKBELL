// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Published odds for an ordinary slot, before explicit starter/wish overrides.
public enum PackType: String, Codable, CaseIterable, Sendable {
    case standard, advanced, gold

    /// Percent weights ordered common, rare, epic, legendary.
    public var percentages: [Int] {
        switch self {
        case .standard: return [70, 22, 7, 1]
        case .advanced: return [45, 35, 16, 4]
        case .gold: return [0, 50, 38, 12]
        }
    }

    fileprivate var floorIndex: Int {
        switch self {
        case .standard: return 0
        case .advanced: return 1
        case .gold: return 2
        }
    }
}

/// One unopened pack, carrying its trait hint through delayed opening.
public struct Pack: Codable, Sendable {
    public let type: PackType
    public let related: [Trait]
    /// Number of reveal slots fixed at award time. Older packs have three.
    public let cardCount: Int

    private enum CodingKeys: String, CodingKey { case type, related, cardCount }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let n = try c.decodeIfPresent(Int.self, forKey: .cardCount) ?? 3
        let type = try c.decode(PackType.self, forKey:.type)
        guard (1...3).contains(n), type != .gold || n == 3 else {
            throw DecodingError.dataCorruptedError(forKey:.cardCount, in:c, debugDescription:"Expected one to three cards")
        }
        self.init(type, related:try c.decode([Trait].self,forKey:.related), cardCount:n)
    }

    /// Duplicate traits do not increase draw weight.
    public init(_ type: PackType, related: [Trait] = [], cardCount: Int = 3) {
        precondition((1...3).contains(cardCount) && (type != .gold || cardCount == 3))
        self.cardCount = cardCount
        self.type = type
        self.related = Trait.allCases.filter(related.contains)
    }
}

/// The three reveal sequences and ready-to-play initial deck.
public struct StarterGift: Sendable {
    public let packs: [[CardCopy]]
    public let deck: Deck
}

/// All draws consume the caller's RNG. Persist the mutated collection once per opening.
public struct PackOpener: Sendable {
    private let catalog: CardCatalog

    /// Reuse one immutable catalogue across draws.
    public init(catalog: CardCatalog) { self.catalog = catalog }

    private func rarities<R: RandomNumberGenerator>(_ type: PackType, _ rng: inout R) -> [Rarity] {
        let odds = type.percentages
        // DECISION: Randomize the guaranteed slot. Calibrate the other two slots
        // so every position still has the published marginal rarity distribution.
        let floorIndex = type.floorIndex
        let qualified = odds[floorIndex...].reduce(0, +)
        let guarantee = type == .standard ? nil : Int.random(in: 0..<3, using: &rng)
        return (0..<3).map { slot in
            let range: Range<Int>
            if guarantee == nil {
                range = odds.indices
            } else if slot == guarantee || Int.random(in: 0..<200, using: &rng) < 3 * qualified - 100 {
                range = floorIndex..<odds.count
            } else {
                range = 0..<floorIndex
            }
            var ticket = Int.random(in: 0..<odds[range].reduce(0, +), using: &rng)
            for index in range {
                ticket -= odds[index]
                if ticket < 0 { return Rarity.allCases[index] }
            }
            preconditionFailure("Invalid pack odds")
        }
    }

    private func applyingWish(to selected: [Card], type: PackType, binder: CardCollection,
                              forced: Card? = nil, requireRare: Bool = false, otherStarterIDs: Set<String>? = nil) -> [Card] {
        if let wish = binder.wishID.flatMap({ catalog[$0] }), binder.misses >= wish.rarity.pityLimit,
            type.percentages[Rarity.allCases.firstIndex(of: wish.rarity)!] > 0,
            !selected.contains(where: { $0.id == wish.id })
        {
            // DECISION: Use an untargeted slot for pity, preserving the pack floor.
            // At most one untargeted slot is protected by each of these
            // mutually exclusive paths (starter, advanced, or gold).
            for index in selected.indices.dropFirst().reversed() {
                var candidate = selected
                candidate[index] = wish
                if let forced, !candidate.contains(where: { $0.id == forced.id }) { continue }
                if let otherStarterIDs, otherStarterIDs.union(candidate.map(\.id)).count < 3 { continue }
                if requireRare && !candidate.contains(where: { $0.rarity == .rare }) { continue }
                let qualifying = Rarity.allCases[type.floorIndex...]
                if candidate.contains(where: { qualifying.contains($0.rarity) }) {
                    return candidate
                }
            }
        }
        return selected
    }

    private func draw<R: RandomNumberGenerator>(
        _ pack: Pack, binder: CardCollection,
        forced: Card? = nil, requireRare: Bool = false, starterIDs: Set<String>? = nil,
        rng: inout R
    ) -> [CardCopy] {
        let ranks = rarities(pack.type, &rng)
        let trait = pack.related.randomElement(using: &rng)
        var selected = ranks.enumerated().map { slot, rarity in
            let targeted = trait.flatMap { catalog.traitPools[$0]?[rarity] }
            // DECISION: Empty trait/rarity intersections fall back to the same rarity globally.
            let pool = slot == 0 ? targeted ?? catalog.pools[rarity]! : catalog.pools[rarity]!
            return pool.randomElement(using: &rng)!
        }
        if let forced { selected[1] = forced }
        if requireRare && !selected.contains(where: { $0.rarity == .rare }) {
            selected[2] = catalog.pools[.rare]!.randomElement(using: &rng)!
        }
        selected = applyingWish(to: selected, type: pack.type, binder: binder, forced: forced, requireRare: requireRare)
        if let starterIDs {
            let seen = starterIDs.union(selected.map(\.id))
            if seen.count < 3 {
                // Preserve the rarity and at least one of every pull (including any wish).
                // Only the last starter pack can reach this path.
                let index = [2, 1, 0].first { slot in
                    selected.enumerated().contains { $0.offset != slot && $0.element.id == selected[slot].id }
                }!
                selected[index] = catalog.pools[selected[index].rarity]!.filter { !seen.contains($0.id) }
                    .randomElement(using: &rng)!
            }
        }
        return selected.map { CardCopy(id: $0.id, foil: Int.random(in: 0..<100, using: &rng) < 4) }
    }

    /// Open the awarded slots and update ownership, foil unlocks and the active wish together.
    public func open<R: RandomNumberGenerator>(_ pack: Pack, collection: inout CardCollection, using rng: inout R)
        -> [CardCopy]
    {
        let sealed = seal(pack, using: &rng)
        let resolved = applyingWish(to:sealed.map { catalog[$0.id]! },type:pack.type,binder:collection)
        let result = zip(sealed,resolved).map { CardCopy(id:$1.id,foil:$0.foil) }
        collection.opened(result)
        return result
    }

    /// Grant onboarding once. Use the body-focus traits selected during onboarding.
    public func starter<R: RandomNumberGenerator>(
        focus: [Trait], collection: inout CardCollection,
        using rng: inout R
    ) throws -> StarterGift? {
        guard !collection.starterGranted else { return nil }
        let pack = Pack(.standard, related: focus)
        var binder = collection
        var packs: [[CardCopy]] = []
        var hasRare = false
        for index in 0..<3 {
            var result = draw(
                pack, binder: binder, forced: index == 0 ? catalog["041"] : nil,
                requireRare: index == 2 && !hasRare,
                starterIDs: index == 2 ? Set(packs.joined().map(\.id)) : nil, rng: &rng)
            if index == 2 {
                result = withShowpiece(result, focus: focus, seen: Set(packs.joined().map(\.id)), keepRare: !hasRare, rng: &rng)
            }
            packs.append(result)
            binder.opened(result)
            hasRare = hasRare || result.contains { catalog[$0.id]?.rarity == .rare }
        }
        // DECISION: Equip #041 then distinct owned focus cards, breaking ties by reveal order.
        let deck = try starterDeck(packs: packs, focus: focus, collection: binder)
        binder.markStarterGranted()
        collection = binder
        return StarterGift(packs: packs, deck: deck)
    }

    /// Rulebook §5.5 (v1.4): the third starter pack always holds one foil epic, so a new user sees the best reveal
    /// the app has on the first day. Which epic and which slot stay random (the user's focus first); it is not a
    /// legendary: that stays the long chase. Not told to the user.
    private func withShowpiece<R: RandomNumberGenerator>(
        _ pack: [CardCopy], focus: [Trait], seen: Set<String>, keepRare: Bool, rng: inout R
    ) -> [CardCopy] {
        var pack = pack
        // An epic (or better) the dice already gave: make that one the foil.
        if let slot = pack.firstIndex(where: { [.epic, .legendary].contains(catalog[$0.id]?.rarity ?? .common) }) {
            pack[slot] = CardCopy(id: pack[slot].id, foil: true)
            return pack
        }
        // Otherwise it takes the place of a common card (never the pack's only rare when the gift still needs one).
        let rares = pack.indices.filter { catalog[pack[$0].id]?.rarity == .rare }
        let free = pack.indices.filter { slot in
            catalog[pack[slot].id]?.rarity == .common || !(keepRare && rares == [slot])
        }
        let commons = free.filter { catalog[pack[$0].id]?.rarity == .common }
        guard let slot = (commons.isEmpty ? free : commons).randomElement(using: &rng) else { return pack }
        let taken = seen.union(pack.map(\.id))
        let wanted = focus.flatMap { catalog.traitPools[$0]?[.epic] ?? [] }.filter { !taken.contains($0.id) }
        let pool = wanted.isEmpty ? (catalog.pools[.epic] ?? []).filter { !taken.contains($0.id) } : wanted
        guard let card = pool.randomElement(using: &rng) else { return pack }
        pack[slot] = CardCopy(id: card.id, foil: true)
        return pack
    }

    /// Equip the three distinct starter cards using the actual revealed copies, including any wish replacement.
    public func starterDeck(packs: [[CardCopy]], focus: [Trait], collection: CardCollection) throws -> Deck {
        let ids = packs.flatMap { $0 }.map(\.id)
        let focusIDs = ids.filter { id in catalog[id].map { focus.contains($0.trait) } ?? false }
        var chosen: [String] = []
        for id in ["041"] + focusIDs + ids where chosen.count < 3 && !chosen.contains(id) { chosen.append(id) }
        return try Deck(ids: chosen, collection: collection, catalog: catalog)
    }
}

extension PackOpener {
    /// Reserve the one-time starter allocation while deferring credits until the packets are actually opened.
    public func reserveStarter<R: RandomNumberGenerator>(focus: [Trait], collection: inout CardCollection,
                                                        using rng: inout R) throws -> StarterGift? {
        var projected = collection
        let gift = try starter(focus: focus, collection: &projected, using: &rng)
        guard let gift else { return nil }
        collection.markStarterGranted()
        // Keep the guaranteed rookie on the first wrapper. Both hidden slots remain available to opening-time pity.
        var packs = gift.packs
        if let rookie = packs[0].firstIndex(where: { $0.id == "041" }) { packs[0].swapAt(0, rookie) }
        return StarterGift(packs: packs, deck: gift.deck)
    }

    /// Roll three slots at award time, trim to the award size, then freeze the wrapper preview.
    public func seal<R: RandomNumberGenerator>(_ pack: Pack, using rng: inout R) -> [CardCopy] {
        let roll = draw(pack, binder: CardCollection(), rng: &rng)
        guard pack.cardCount < roll.count else { return roll }
        var kept = Array(roll.prefix(pack.cardCount))
        if pack.type == .advanced, !kept.contains(where: { catalog[$0.id]!.rarity != .common }),
           let qualified = roll.dropFirst(pack.cardCount).first(where: { catalog[$0.id]!.rarity != .common }) {
            kept[kept.count - 1] = qualified
        }
        return kept
    }

    /// Credit one previously sealed pack, applying current wish progress to an unrevealed slot only.
    /// Starter guarantees are already part of their jointly prepared three-pack roll.
    public func openSealed(_ sealed: [CardCopy], type: PackType, otherStarterCards: [CardCopy]? = nil,
                           collection: inout CardCollection) throws -> [CardCopy] {
        let cards = try sealed.map { copy -> Card in
            guard let card = catalog[copy.id] else { throw CardError.unknownCard }
            return card
        }
        guard (1...3).contains(cards.count), type != .gold || cards.count == 3, otherStarterCards == nil || cards.count == 3 else { throw CardError.invalidCatalogue }
        let ids = otherStarterCards.map { Set($0.map(\.id)) }
        let preserveRare = otherStarterCards.map { !$0.contains { catalog[$0.id]?.rarity == .rare } } ?? false
        let resolved = applyingWish(to: cards, type: type, binder: collection, requireRare: preserveRare,
                                    otherStarterIDs: ids)
        let result = zip(sealed, resolved).map { CardCopy(id: $1.id, foil: $0.foil) }
        collection.opened(result)
        return result
    }
}
