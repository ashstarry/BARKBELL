// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Public-record states for conditional CloudKit writes.
public enum TradeState: String, Codable, Sendable { case open, claimed, cancelled, expired }

/// One poster, one offered copy and one requested ID of any rarity.
public struct TradeOffer: Codable, Sendable {
    public let id: UUID, shortCode: String, ownerID: String
    public let offered: CardCopy, requestedID: String
    public let created: Date
    public internal(set) var state: TradeState = .open
    public var expires: Date { created.addingTimeInterval(7 * 86400) }

    /// Construct the structured offer returned by the CloudKit adapter.
    public init(
        id: UUID, shortCode: String, ownerID: String, offered: CardCopy, requestedID: String,
        created: Date, state: TradeState = .open
    ) {
        self.id = id
        self.shortCode = shortCode
        self.ownerID = ownerID
        self.offered = offered
        self.requestedID = requestedID
        self.created = created
        self.state = state
    }

    /// Whether this poster may accept a new claim at the supplied instant.
    public func isLive(at date: Date) -> Bool { state == .open && created <= date && date < expires }
}

/// Conditional-write payload. Apply only the winner returned by the public database.
public struct TradeClaim: Equatable, Codable, Sendable {
    public let offerID: UUID, claimantID: String, payment: CardCopy, claimedAt: Date

    /// Reconstruct a winning claim from the public record.
    public init(offerID: UUID, claimantID: String, payment: CardCopy, claimedAt: Date) {
        self.offerID = offerID
        self.claimantID = claimantID
        self.payment = payment
        self.claimedAt = claimedAt
    }

}

extension CardCollection {
    /// Create a poster, hold its copy, and select the requested card as the wish.
    /// Commit the mutated binder and public-record intent together in app storage.
    public mutating func post(
        id: UUID, code: String, owner: String, offered: CardCopy, requesting card: Card,
        at date: Date
    ) throws -> TradeOffer {
        guard holds[id] == nil, !appliedClaims.contains(id), !code.isEmpty, !owner.isEmpty else {
            throw CardError.invalidOffer
        }
        guard holds.values.filter({ $0.isLive(at: date) }).count < 3 else { throw CardError.offerLimit }
        // DECISION: Keep escrow outside spendable counts; earning a copy while a poster
        // is live cannot cause settlement to take back a newly earned star.
        try debit(offered)
        let offer = TradeOffer(
            id: id, shortCode: code, ownerID: owner, offered: offered,
            requestedID: card.id, created: date)
        holds[id] = offer
        wish(for: card)
        return offer
    }

    /// Reserve the payment locally before submitting a conditional claim. Persist
    /// the mutated binder first. Retrying an identical pending request reuses it.
    public mutating func claim(_ offer: TradeOffer, paying copy: CardCopy, claimant: String, at date: Date) throws
        -> TradeClaim
    {
        guard offer.isLive(at: date), offer.requestedID == copy.id, claimant != offer.ownerID, !claimant.isEmpty,
            !appliedClaims.contains(offer.id)
        else { throw CardError.invalidOffer }
        if let pending = reservedPayments[offer.id] {
            guard pending.payment == copy, pending.claimantID == claimant else { throw CardError.invalidOffer }
            return pending
        }
        try debit(copy)
        let claim = TradeClaim(offerID: offer.id, claimantID: claimant, payment: copy, claimedAt: date)
        reservedPayments[offer.id] = claim
        return claim
    }

    /// Refund the held payment after a definitive rejection. A transport timeout
    /// needs reconciliation with the cloud record before the app calls this.
    public mutating func reject(_ claim: TradeClaim) {
        guard reservedPayments[claim.offerID] == claim else { return }
        reservedPayments.removeValue(forKey: claim.offerID)
        credit(claim.payment)
    }

    /// Apply a confirmed claim on either device, idempotently keyed by offer ID.
    public mutating func settle(_ claim: TradeClaim, offer: TradeOffer, localUser: String, catalog: CardCatalog) throws
    {
        guard !appliedClaims.contains(offer.id) else { return }
        guard offer.state == .claimed, claim.offerID == offer.id, claim.payment.id == offer.requestedID,
            claim.claimantID != offer.ownerID, claim.claimedAt >= offer.created, claim.claimedAt < offer.expires,
            catalog[claim.payment.id] != nil, catalog[offer.offered.id] != nil
        else { throw CardError.invalidOffer }
        if localUser == offer.ownerID {
            guard let hold = holds[offer.id], hold.offered == offer.offered,
                hold.requestedID == offer.requestedID
            else { throw CardError.invalidOffer }
            holds.removeValue(forKey: offer.id)
            credit(claim.payment)
        } else {
            guard localUser == claim.claimantID, reservedPayments[offer.id] == claim else {
                throw CardError.invalidOffer
            }
            reservedPayments.removeValue(forKey: offer.id)
            credit(offer.offered)
        }
        appliedClaims.insert(offer.id)
    }

    /// Release a confirmed cancellation or expiry. Reconciliation must check the
    /// authoritative public record first because a remote claim can arrive offline.
    public mutating func release(_ offer: TradeOffer, at date: Date) throws {
        guard offer.state == .cancelled || (offer.state == .expired && date >= offer.expires) else {
            throw CardError.invalidOffer
        }
        if let held = holds.removeValue(forKey: offer.id) { credit(held.offered) }
    }
}

extension TradeOffer {
    /// Return the record to write conditionally; final states cannot be reopened.
    public func closing(as newState: TradeState, at date: Date) throws -> TradeOffer {
        guard state == .open, newState != .open, date >= created,
            newState == .expired ? date >= expires : isLive(at: date)
        else { throw CardError.invalidOffer }
        var copy = self
        copy.state = newState
        return copy
    }
}
