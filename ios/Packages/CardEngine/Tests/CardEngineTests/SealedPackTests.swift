// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import XCTest

final class SealedPackTests: XCTestCase {
    func testSealedOpeningMatchesImmediateEngineDrawAndRetainsFoils() throws {
        let catalog = try CardCatalog()
        let opener = PackOpener(catalog: catalog)
        for type in PackType.allCases {
            for seed in 0..<60 {
                let wish = catalog.cards[seed]
                var a = try CardCollection(holdings: [:], wishID: wish.id, misses: wish.rarity.pityLimit,
                                           starterGranted: false, catalog: catalog)
                var b = a
                var direct = SeededCardGenerator(seed: UInt64(seed)), delayed = direct
                let pack = Pack(type, related: [.leg])
                let expected = opener.open(pack, collection: &a, using: &direct)
                let sealed = opener.seal(pack, using: &delayed)
                let opened = try opener.openSealed(sealed, type: type, collection: &b)
                XCTAssertEqual(opened, expected)
                XCTAssertEqual(opened[0], sealed[0])
                let deferred = type == .gold && wish.rarity == .common
                XCTAssertEqual(b.misses, deferred ? wish.rarity.pityLimit + 1 : 0)
                XCTAssertEqual(b.misses, a.misses)
                XCTAssertEqual(opened.contains { $0.id == wish.id }, !deferred)
            }
        }
    }

    func testReservedStarterDefersOwnershipAndHandlesOpeningTimePityInAnyOrder() throws {
        let catalog = try CardCatalog()
        let opener = PackOpener(catalog: catalog)
        var rng = SeededCardGenerator(seed: 372)
        var binder = CardCollection()
        let gift = try XCTUnwrap(opener.reserveStarter(focus: [.upper], collection: &binder, using: &rng))
        XCTAssertTrue(binder.starterGranted)
        XCTAssertEqual(binder.uniqueOwned, 0)
        XCTAssertEqual(gift.packs[0][0].id, "041")
        XCTAssertNil(try opener.reserveStarter(focus: [], collection: &binder, using: &rng))
        var all = gift.packs
        for index in [2, 0, 1] {
            let wish = try XCTUnwrap(catalog["002"])
            let holdings = Dictionary(uniqueKeysWithValues: catalog.cards.map { card in
                let progress = binder.progress(card.id)
                return (card.id, (progress.copies, progress.foils, progress.foilUnlocked))
            })
            binder = try CardCollection(holdings: holdings, wishID: wish.id, misses: wish.rarity.pityLimit,
                                        starterGranted: true, catalog: catalog)
            let other = all.indices.filter { $0 != index }.flatMap { all[$0] }
            all[index] = try opener.openSealed(all[index], type: .standard, otherStarterCards: other, collection: &binder)
            XCTAssertTrue(all[index].contains { $0.id == wish.id })
            XCTAssertEqual(all[index][0], gift.packs[index][0])
        }
        XCTAssertTrue(all.flatMap { $0 }.contains { catalog[$0.id]?.rarity == .rare })
        XCTAssertEqual(try opener.starterDeck(packs: all, focus: [.upper], collection: binder).cards.count, 3)
    }
}
