// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

@testable import CardEngine

final class PackTests: XCTestCase {
    func testPublishedOddsPerSlotAndFoilFrequency() throws {
        let catalog = try CardCatalog()
        let opener = PackOpener(catalog: catalog)
        var rng = Seeded(0xbeef)
        var binder = CardCollection()
        let samples = 60_000
        let odds = [[0.70, 0.22, 0.07, 0.01], [0.45, 0.35, 0.16, 0.04], [0, 0.50, 0.38, 0.12]]
        for (index, type) in PackType.allCases.enumerated() {
            var counts = Array(repeating: Array(repeating: 0, count: 4), count: 3)
            var foils = 0
            var badFloor = 0
            for _ in 0..<samples {
                let cards = opener.open(Pack(type), collection: &binder, using: &rng)
                var highest = 0
                for (slot, copy) in cards.enumerated() {
                    let rank = Rarity.allCases.firstIndex(of: catalog[copy.id]!.rarity)!
                    counts[slot][rank] += 1
                    highest = max(highest, rank)
                    if copy.foil { foils += 1 }
                }
                if highest < index { badFloor += 1 }
            }
            XCTAssertEqual(badFloor, 0)
            for slot in counts {
                XCTAssertEqual(slot.reduce(0, +), samples)
                for (rank, count) in slot.enumerated() {
                    XCTAssertEqual(Double(count) / Double(samples), odds[index][rank], accuracy: 0.009)
                    if odds[index][rank] == 0 { XCTAssertEqual(count, 0) }
                }
            }
            XCTAssertEqual(Double(foils) / Double(samples * 3), 0.04, accuracy: 0.003)
        }
    }

    func testReplayAndFirstCardTargeting() throws {
        let catalog = try CardCatalog()
        let opener = PackOpener(catalog: catalog)
        var a = Seeded(11)
        var b = Seeded(11)
        var left = CardCollection()
        var right = CardCollection()
        var offTrait = false
        for trait in Trait.allCases {
            for _ in 0..<300 {
                let pack = Pack(.standard, related: [trait])
                let pulls = opener.open(pack, collection: &left, using: &a)
                XCTAssertEqual(pulls, opener.open(pack, collection: &right, using: &b))
                let first = catalog[pulls[0].id]!
                if catalog.cards.contains(where: { $0.rarity == first.rarity && $0.trait == trait }) {
                    XCTAssertEqual(first.trait, trait)
                }
                offTrait = offTrait || pulls.dropFirst().contains { catalog[$0.id]!.trait != trait }
            }
        }
        XCTAssertTrue(offTrait)
    }

    func testWishLimitsResetAndGoldFloor() throws {
        let catalog = try CardCatalog()
        let opener = PackOpener(catalog: catalog)
        XCTAssertEqual(Rarity.allCases.map(\.pityLimit), [6, 12, 25, 50])
        for id in ["041", "023", "009", "001"] {
            let card = catalog[id]!
            var binder = CardCollection()
            var rng = Seeded()
            binder.wish(for: card)
            for _ in 0..<card.rarity.pityLimit { binder.opened([CardCopy(id: "060")]) }
            binder.wish(for: card)
            XCTAssertEqual(binder.misses, card.rarity.pityLimit)
            let cards = opener.open(Pack(.gold, related: [.upper]), collection: &binder, using: &rng)
            XCTAssertEqual(cards.contains { $0.id == id }, card.rarity != .common)
            XCTAssertTrue(cards.contains { [.epic, .legendary].contains(catalog[$0.id]!.rarity) })
            XCTAssertEqual(binder.misses, card.rarity == .common ? card.rarity.pityLimit + 1 : 0)
            binder.opened([CardCopy(id: "060")])
            binder.wish(for: catalog["059"])
            XCTAssertEqual(binder.misses, 0)
            binder.opened([CardCopy(id: "060")])
            binder.opened([CardCopy(id: "059")])
            XCTAssertEqual(binder.misses, 0)
        }
        var binder = CardCollection()
        var rng = Seeded()
        binder.wish(for: catalog["041"])
        for expected in 1...6 {
            let cards = opener.open(Pack(.gold), collection: &binder, using: &rng)
            XCTAssertFalse(cards.contains { $0.id == "041" })
            XCTAssertEqual(binder.misses, expected)
        }
        for expected in 7...12 {
            let cards = opener.open(Pack(.gold), collection: &binder, using: &rng)
            XCTAssertFalse(cards.contains { catalog[$0.id]?.rarity == .common })
            XCTAssertEqual(binder.misses, expected)
        }
        binder = try CardCollection(holdings: [:], wishID: "041", misses: .max, starterGranted: false, catalog: catalog)
        XCTAssertFalse(opener.open(Pack(.gold), collection: &binder, using: &rng).contains { $0.id == "041" })
        XCTAssertEqual(binder.misses, .max)
        XCTAssertTrue(opener.open(Pack(.advanced), collection: &binder, using: &rng).contains { $0.id == "041" })
        XCTAssertEqual(binder.misses, 0)
    }

    func testStarterGiftPersistsAndEquipsOwnedCards() throws {
        let catalog = try CardCatalog()
        let opener = PackOpener(catalog: catalog)
        for seed in 0..<500 {
            var rng = Seeded(UInt64(seed))
            var binder = CardCollection()
            let gift = try XCTUnwrap(opener.starter(focus: [.leg], collection: &binder, using: &rng))
            XCTAssertEqual(gift.packs.map(\.count), [3, 3, 3])
            XCTAssertTrue(gift.packs[0].contains { $0.id == "041" })
            XCTAssertTrue(gift.packs.joined().contains { catalog[$0.id]?.rarity == .rare })
            // Rulebook §5.5 v1.4: the third pack always shows the app's best reveal short of a legendary.
            XCTAssertTrue(gift.packs[2].contains { $0.foil && [.epic, .legendary].contains(catalog[$0.id]?.rarity ?? .common) },
                          "seed \(seed): no foil epic in the third starter pack")
            XCTAssertGreaterThanOrEqual(Set(gift.packs.joined().map(\.id)).count, 3)
            XCTAssertEqual(gift.deck.cards.count, 3)
            XCTAssertEqual(gift.deck.cards.first?.card.id, "041")
            for slot in gift.deck.cards { XCTAssertEqual(slot.star, binder.progress(slot.card.id).star) }
            var restored = try JSONDecoder().decode(CardCollection.self, from: JSONEncoder().encode(binder))
            XCTAssertNil(try opener.starter(focus: [], collection: &restored, using: &rng))
        }
    }
}

extension PackTests {
    func testPersistedRNGContinuesExactly() throws {
        var live = SeededCardGenerator(seed: 0)
        XCTAssertEqual(live.next(), 0xe220_a839_7b1d_cdaf)
        var restored = try JSONDecoder().decode(SeededCardGenerator.self, from: JSONEncoder().encode(live))
        for _ in 0..<10 { XCTAssertEqual(live.next(), restored.next()) }
    }
}
