// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// One transferable physical copy; foil has identical numerical effects.
public struct CardCopy: Hashable, Codable, Sendable {
    public let id: String
    public let foil: Bool

    /// Identify a copy for a pull or a trade payload.
    public init(id: String, foil: Bool = false) {
        self.id = id
        self.foil = foil
    }
}

/// Binder row based on settled copies, excluding copies held for trading.
public struct CardProgress: Sendable {
    public let copies, foils: Int
    public let foilUnlocked: Bool
    let thresholds: StarThresholds

    public var star: Star? {
        if copies >= thresholds.three { return .three }
        if copies >= thresholds.two { return .two }
        if copies >= thresholds.one { return .one }
        return nil
    }
    public var spares: Int {
        switch star {
        case nil: return copies
        case .one: return copies - thresholds.one
        case .two: return copies - thresholds.two
        case .three: return copies - thresholds.three
        }
    }
    public var copiesToNextStar: Int? {
        switch star {
        case nil: return thresholds.one - copies
        case .one: return thresholds.two - copies
        case .two: return thresholds.three - copies
        case .three: return nil
        }
    }
}

/// Persist with the player's private workout data.
public struct CardCollection: Codable, Sendable {
    private var counts: [String: Int] = [:], foils: [String: Int] = [:]
    private var foilHistory: Set<String> = []
    public private(set) var wishID: String?, misses = 0
    public private(set) var starterGranted = false
    var holds: [UUID: TradeOffer] = [:]
    var reservedPayments: [UUID: TradeClaim] = [:]
    /// Public record IDs to reconcile after resuming the app, including expired posters.
    public var outstandingOffers: [TradeOffer] { holds.values.sorted { $0.id.uuidString < $1.id.uuidString } }
    /// Payments waiting for confirmation from CloudKit.
    public var pendingClaims: [TradeClaim] {
        reservedPayments.values.sorted { $0.offerID.uuidString < $1.offerID.uuidString }
    }
    var appliedClaims: Set<UUID> = []

    /// An empty binder before onboarding.
    public init() { self.init(starThresholds: .standard) }

    /// Creates a binder using the supplied cumulative copy thresholds.
    public init(starThresholds: StarThresholds) {
        customThresholds = starThresholds == .standard ? nil : starThresholds
    }

    // Older and default saves omit this key.
    private let customThresholds: StarThresholds?
    private var thresholds: StarThresholds { customThresholds ?? .standard }

    /// Permanently unlock the foil art on first receipt.
    public mutating func receive(_ copy: CardCopy, catalog: CardCatalog) throws {
        guard catalog[copy.id] != nil else { throw CardError.unknownCard }
        credit(copy)
    }

    mutating func credit(_ copy: CardCopy) {
        counts[copy.id, default: 0] += 1
        if copy.foil {
            foils[copy.id, default: 0] += 1
            foilHistory.insert(copy.id)
        }
    }

    /// Owned stars, next milestone and spare copies for one binder row.
    public func progress(_ id: String) -> CardProgress {
        CardProgress(
            copies: counts[id, default: 0], foils: foils[id, default: 0], foilUnlocked: foilHistory.contains(id),
            thresholds: thresholds)
    }

    public var uniqueOwned: Int { counts.values.filter { $0 > 0 }.count }
    public var maxStarCards: Int { counts.values.filter { $0 >= thresholds.three }.count }
    /// Number of settled copies contributing to a complete three-star binder.
    public var binderCopies: Int { counts.values.reduce(0) { $0 + min($1, thresholds.three) } }

    /// Set one wish. Re-selecting the same wish preserves its pity progress.
    public mutating func wish(for card: Card?) {
        // DECISION: A different wish starts its own counter at zero.
        if wishID != card?.id { misses = 0 }
        wishID = card?.id
    }

    mutating func opened(_ cards: [CardCopy]) {
        cards.forEach { credit($0) }
        guard let wishID else { return }
        if cards.contains(where: { $0.id == wishID }) {
            misses = 0
        } else if misses < Int.max {
            misses += 1
        }
    }

    mutating func markStarterGranted() { starterGranted = true }

    /// Number of copies of this finish that can leave without losing a star.
    public func available(_ copy: CardCopy) -> Int {
        let row = progress(copy.id)
        return min(row.spares, copy.foil ? row.foils : row.copies - row.foils)
    }

    mutating func debit(_ copy: CardCopy) throws {
        guard available(copy) > 0 else { throw CardError.unavailableCopy }
        counts[copy.id, default: 0] -= 1
        if copy.foil { foils[copy.id, default: 0] -= 1 }
    }
}

extension CardCollection {
    /// Restore the canonical settled inventory without re-running historical draws or losing past foil unlocks.
    public init(holdings: [String: (copies: Int, foils: Int, foilUnlocked: Bool)],
                wishID: String?, misses: Int, starterGranted: Bool, catalog: CardCatalog,
                starThresholds: StarThresholds = .standard) throws {
        self.init(starThresholds: starThresholds)
        self.init()
        for (id, stock) in holdings {
            guard catalog[id] != nil, stock.copies >= 0, (0...stock.copies).contains(stock.foils)
            else { throw CardError.invalidCatalogue }
            counts[id] = stock.copies
            foils[id] = stock.foils
            if stock.foilUnlocked || stock.foils > 0 { foilHistory.insert(id) }
        }
        if let wishID, catalog[wishID] == nil { throw CardError.unknownCard }
        self.wishID = wishID
        self.misses = max(0, misses)
        self.starterGranted = starterGranted
    }
}
