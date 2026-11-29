// SPDX-License-Identifier: AGPL-3.0-only

import CardEngine
import XCTest

final class TradeTests: XCTestCase {
    func testOwnershipStarsSpareCopiesAndFoilUnlock() throws {
        let catalog = try CardCatalog()
        let id = "001"
        var b = CardCollection()
        let stars: [Star?] = [nil, .one, .one, .two, .two, .two, .three, .three]
        let spares = [0, 0, 1, 0, 1, 2, 0, 1]
        let needed: [Int?] = [1, 2, 1, 3, 2, 1, nil, nil]
        for n in 0...7 {
            if n > 0 { try b.receive(CardCopy(id: id, foil: n == 7), catalog: catalog) }
            let row = b.progress(id)
            XCTAssertEqual(row.star, stars[n])
            XCTAssertEqual(row.spares, spares[n])
            XCTAssertEqual(row.copiesToNextStar, needed[n])
            XCTAssertEqual(b.binderCopies, min(n, 6))
            XCTAssertEqual(b.maxStarCards, n >= 6 ? 1 : 0)
            XCTAssertEqual(b.uniqueOwned, n == 0 ? 0 : 1)
        }
        XCTAssertEqual(b.available(CardCopy(id: id, foil: true)), 1)
        XCTAssertThrowsError(try b.receive(CardCopy(id: "000"), catalog: catalog))
        let offer = try b.post(
            id: UUID(), code: "A1", owner: "me", offered: CardCopy(id: id, foil: true),
            requesting: catalog["041"]!, at: date())
        XCTAssertEqual(b.progress(id).foils, 0)
        XCTAssertTrue(b.progress(id).foilUnlocked)
        XCTAssertEqual(b.wishID, "041")
        XCTAssertEqual(offer.offered.foil, true)
    }

    func testDeckSnapshotAndInvalidSelections() throws {
        let c = try CardCatalog()
        let id = "041"
        var b = CardCollection()
        XCTAssertThrowsError(try Deck(ids: [id], collection: b, catalog: c))
        try b.receive(CardCopy(id: id), catalog: c)
        let deck = try Deck(ids: [id], collection: b, catalog: c)
        for _ in 0..<2 { try b.receive(CardCopy(id: id), catalog: c) }
        XCTAssertEqual(deck.cards[0].star, .one)
        XCTAssertEqual(b.progress(id).star, .two)
        for ids in [[id, id], ["060"], ["001", "002", "003", "004"]] {
            XCTAssertThrowsError(try Deck(ids: ids, collection: b, catalog: c))
        }
    }

    func testPostCapExpiryCancellationAndSpareOnly() throws {
        let c = try CardCatalog()
        let copy = CardCopy(id: "041")
        let wanted = c["001"]!
        var b = CardCollection()
        func post() throws -> TradeOffer {
            try b.post(id: UUID(), code: "AB12", owner: "owner", offered: copy, requesting: wanted, at: date())
        }
        try b.receive(copy, catalog: c)
        XCTAssertThrowsError(try post())
        for _ in 0..<9 { try b.receive(copy, catalog: c) }
        let offers = try (0..<3).map { _ in try post() }
        XCTAssertThrowsError(try post())
        XCTAssertTrue(offers[0].isLive(at: offers[0].expires.addingTimeInterval(-1)))
        XCTAssertFalse(offers[0].isLive(at: offers[0].expires))
        XCTAssertThrowsError(try offers[0].closing(as: .expired, at: date()))
        try b.release(offers[0].closing(as: .expired, at: offers[0].expires), at: offers[0].expires)
        let cancelled = try offers[1].closing(as: .cancelled, at: date())
        try b.release(cancelled, at: date())
        try b.release(cancelled, at: date())
        XCTAssertEqual(b.progress(copy.id).copies, 9)
    }

    func testFirstClaimSettlementOnBothDevicesAndReplay() throws {
        let c = try CardCatalog()
        let send = CardCopy(id: "001", foil: true)
        let pay = CardCopy(id: "060")
        var owner = CardCollection()
        var peer = CardCollection()
        for _ in 0..<2 { try owner.receive(send, catalog: c) }
        try peer.receive(pay, catalog: c)
        let offer = try owner.post(
            id: UUID(), code: "ABC123", owner: "a", offered: send, requesting: c[pay.id]!, at: date())
        XCTAssertThrowsError(try peer.claim(offer, paying: pay, claimant: "b", at: date()))
        try peer.receive(pay, catalog: c)
        XCTAssertThrowsError(try peer.claim(offer, paying: pay, claimant: "a", at: date()))
        XCTAssertThrowsError(try peer.claim(offer, paying: pay, claimant: "b", at: offer.expires))
        let claim = try peer.claim(offer, paying: pay, claimant: "b", at: date())
        let closed = try offer.closing(as: .claimed, at: date())
        XCTAssertThrowsError(try peer.claim(closed, paying: pay, claimant: "c", at: date()))
        XCTAssertThrowsError(try peer.settle(claim, offer: offer, localUser: "b", catalog: c))
        for _ in 0..<2 {
            try peer.settle(claim, offer: closed, localUser: "b", catalog: c)
            try owner.settle(claim, offer: closed, localUser: "a", catalog: c)
        }
        XCTAssertEqual(peer.progress(send.id).foils, 1)
        XCTAssertEqual(peer.progress(pay.id).copies, 1)
        XCTAssertEqual(owner.progress(send.id).foils, 1)
        XCTAssertEqual(owner.progress(pay.id).copies, 1)
    }
}

extension TradeTests {
    func testPaymentReservationSurvivesRetryConflictAndRestart() throws {
        let catalog = try CardCatalog()
        let payment = CardCopy(id: "041")
        var owner = CardCollection()
        var peer = CardCollection()
        for _ in 0..<2 {
            try owner.receive(CardCopy(id: "001"), catalog: catalog)
            try peer.receive(payment, catalog: catalog)
        }
        let offer = try owner.post(
            id: UUID(), code: "ABC", owner: "owner", offered: CardCopy(id: "001"),
            requesting: catalog["041"]!, at: date())
        let claim = try peer.claim(offer, paying: payment, claimant: "peer", at: date())
        XCTAssertEqual(try peer.claim(offer, paying: payment, claimant: "peer", at: date(3)), claim)
        XCTAssertEqual(peer.available(payment), 0)
        var restored = try JSONDecoder().decode(CardCollection.self, from: JSONEncoder().encode(peer))
        XCTAssertEqual(restored.pendingClaims, [claim])
        restored.reject(claim)
        restored.reject(claim)
        XCTAssertEqual(restored.progress(payment.id).copies, 2)
        XCTAssertEqual(owner.outstandingOffers.first?.id, offer.id)
    }
}
