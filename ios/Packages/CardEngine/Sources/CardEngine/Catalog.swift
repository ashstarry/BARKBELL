// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// The four Season One draw pools, in increasing rarity.
public enum Rarity: String, Codable, CaseIterable, Sendable {
    case common, rare, epic, legendary

    /// Number of consecutive misses allowed before the guaranteed wish.
    public var pityLimit: Int {
        switch self {
        case .common: return 6
        case .rare: return 12
        case .epic: return 25
        case .legendary: return 50
        }
    }
}

/// The six factions used by both deck bonuses and targeted pack draws.
public enum Trait: String, Codable, CaseIterable, Sendable {
    case leg, upper, cardio, blitz, pr, streak
}

/// Proprietary display copy in both shipping languages.
public struct CardText: Decodable, Sendable {
    public let en, es: String
}

/// Where a triggered effect contributes to the settlement.
public enum EffectKind: String, Decodable, Sendable {
    case flat, add, times, extraPack, baseFraction, cardioFraction, upgradePack
}

/// A typed operation; perUnits scales by complete units of its condition metric.
public struct Effect: Decodable, Sendable {
    public let kind: EffectKind
    public let amount: Double
    public let condition: Condition
    public var perUnits: Double? = nil
    public var maxStacks: Int? = nil
}

/// Valid strength of an equipped card.
public enum Star: Int, Codable, CaseIterable, Sendable {
    case one = 1
    case two, three
}

/// An immutable definition from the shipped bilingual catalogue.
public struct Card: Decodable, Identifiable, Sendable {
    public let id, slug: String
    public let name, flavour: CardText
    public let rarity: Rarity
    public let trait: Trait
    private struct Levels: Decodable, Sendable {
        let one, two, three: [Effect]
        enum CodingKeys: String, CodingKey {
            case one = "1"
            case two = "2"
            case three = "3"
        }
    }
    private let levels: Levels

    /// Ordered operations for this star.
    public func effects(at star: Star) -> [Effect] {
        switch star {
        case .one: return levels.one
        case .two: return levels.two
        case .three: return levels.three
        }
    }
}

/// Invalid input to a collection, deck, or trade operation.
public enum CardError: Error {
    case invalidCatalogue, unknownCard, invalidDeck, unavailableCopy, invalidOffer, offerLimit
}

/// Immutable resources shared by scoring, onboarding and pack opening.
public struct CardCatalog: Sendable {
    public struct Labels: Decodable, Sendable {
        public let traits, ranks: [String: CardText]
    }
    public let labels: Labels
    public let cards: [Card]
    private let byID: [String: Card]
    let pools: [Rarity: [Card]]
    let traitPools: [Trait: [Rarity: [Card]]]

    /// Load the bundled definitions once and pass this value to the feature that needs it.
    public init() throws {
        guard let url = Bundle.module.url(forResource: "cards", withExtension: "json") else {
            throw CardError.invalidCatalogue
        }
        guard let labelURL = Bundle.module.url(forResource: "labels", withExtension: "json") else { throw CardError.invalidCatalogue }
        labels = try JSONDecoder().decode(Labels.self, from: Data(contentsOf: labelURL))
        cards = try JSONDecoder().decode([Card].self, from: Data(contentsOf: url))
        let ids = (1...60).map { String(format: "%03d", $0) }
        guard cards.map(\.id) == ids, Set(cards.map(\.slug)).count == ids.count,
            Set(cards.map(\.rarity)) == Set(Rarity.allCases),
            cards.allSatisfy({ card in Star.allCases.allSatisfy { !card.effects(at: $0).isEmpty } })
        else { throw CardError.invalidCatalogue }
        byID = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        pools = Dictionary(grouping: cards, by: \.rarity)
        traitPools = Dictionary(grouping: cards, by: \.trait).mapValues { Dictionary(grouping: $0, by: \.rarity) }
    }

    /// Find a card by its zero-padded identifier.
    public subscript(id: String) -> Card? { byID[id] }
}

/// One immutable entry in the deck snapshot.
public struct EquippedCard: Sendable {
    public let card: Card
    public let star: Star
}

/// Freeze at the first set (or timed cardio start). At 60% only the earned packs lock.
public struct Deck: Sendable {
    public let cards: [EquippedCard]

    /// Resolve up to three distinct owned cards and snapshot their current stars.
    public init(ids: [String], collection: CardCollection, catalog: CardCatalog) throws {
        guard ids.count <= 3, Set(ids).count == ids.count else { throw CardError.invalidDeck }
        cards = try ids.map { id in
            guard let card = catalog[id], let star = collection.progress(id).star else { throw CardError.invalidDeck }
            return EquippedCard(card: card, star: star)
        }
    }
}

extension Deck: Codable {
    private struct Slot: Codable {
        let id: String, star: Star
    }

    /// Restore the exact starting deck after an interruption, independent of
    /// pack openings or trades that have since changed ownership.
    public init(from decoder: Decoder) throws {
        let slots = try decoder.singleValueContainer().decode([Slot].self)
        guard slots.count <= 3, Set(slots.map(\.id)).count == slots.count else { throw CardError.invalidDeck }
        let catalog = try CardCatalog()
        cards = try slots.map { slot in
            guard let card = catalog[slot.id] else { throw CardError.unknownCard }
            return EquippedCard(card: card, star: slot.star)
        }
    }

    /// Store just the IDs and stars from the workout-start snapshot.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(cards.map { Slot(id: $0.card.id, star: $0.star) })
    }
}

extension Deck {
    /// Rebuild the training-start snapshot directly from persisted ID/star slot pairs.
    public init(snapshot: [(String, Star)], catalog: CardCatalog) throws {
        guard snapshot.count <= 3, Set(snapshot.map { $0.0 }).count == snapshot.count else { throw CardError.invalidDeck }
        cards = try snapshot.map { id, star in
            guard let card = catalog[id] else { throw CardError.unknownCard }
            return EquippedCard(card: card, star: star)
        }
    }
}
