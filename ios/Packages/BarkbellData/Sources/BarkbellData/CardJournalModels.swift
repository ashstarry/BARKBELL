// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftData

/// Per-gym durable engine state: reward quotas, starter entitlement, presets and the random stream.
@Model public final class CardRewardJournal {
    public var id: UUID = UUID()
    public var payload: Data = Data()
    public init() {}
}

/// Immutable workout evidence and weekly balances used to replay an already-paid result.
@Model public final class CardSettlementReceipt {
    /// Same UUID as its workout. No inverse is required across an imported or removed workout.
    public var id: UUID = UUID()
    public var payload: Data = Data()
    public init() {}
}

/// A sealed roll and its eventual opening receipt. Its stable ID equals the CardPack ID.
@Model public final class CardPackReceipt {
    public var id: UUID = UUID()
    public var position: Int = 0
    public var sealed: Data = Data()
    public var opened: Data?
    public init() {}
}
