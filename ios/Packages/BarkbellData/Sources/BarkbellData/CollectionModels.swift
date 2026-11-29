// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftData

/// Inventory for a card number. Foils count toward copies and the foil appearance unlock is permanent.
@Model
public final class CardOwnership {
    public var id: UUID = UUID()
    public var cardNumber: Int = 0
    public var copies: Int = 0
    public var foilCopies: Int = 0
    public var hasEverOwnedFoil: Bool = false

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// A zero-based deck slot. Empty slots carry a nil card number.
@Model
public final class DeckSlot {
    public var id: UUID = UUID()
    public var position: Int = 0
    public var cardNumber: Int?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// One earned pack. State distinguishes pending, locked, available, opened and forfeited packs.
@Model
public final class CardPack {
    public var id: UUID = UUID()
    public var kind: String = "standard"
    public var state: String = "pending"
    public var source: String = ""
    public var workoutID: UUID?
    public var eligibleTraits: [String] = []
    public var earnedAt: Date = Date()
    public var openedAt: Date?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// Score ledger row for one calendar week, including reward redemption.
@Model
public final class WeeklyScore {
    public var id: UUID = UUID()
    public var weekStart: Date = Date()
    public var points: Int = 0
    public var rewardClaimed: Bool = false

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// Calendar-day streak counters and rest shield interval.
@Model
public final class StreakState {
    public var id: UUID = UUID()
    public var currentDays: Int = 0
    public var longestDays: Int = 0
    public var lastEvaluatedDay: Date?
    public var shieldFrom: Date?
    public var shieldUntil: Date?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// Serialized coach shuffle queues, trigger cooldowns and recent line history.
@Model
public final class CoachHistory {
    public var id: UUID = UUID()
    public var coachID: String = "mack"
    public var languageCode: String = "en-US"
    public var payload: Data = Data()
    public var updatedAt: Date?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// Local journal of offered or accepted trades and stock reservations.
@Model
public final class TradeRecord {
    public var id: UUID = UUID()
    public var offerCode: String = ""
    public var offeredCardNumber: Int = 0
    public var wantedCardNumber: Int = 0
    public var offeredFoil: Bool = false
    public var wantedFoil: Bool = false
    public var role: String = "maker"
    public var state: String = "open"
    public var createdAt: Date = Date()
    public var expiresAt: Date?
    public var inventoryAppliedAt: Date?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}
