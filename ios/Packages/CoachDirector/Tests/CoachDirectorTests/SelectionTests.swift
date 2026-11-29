// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

final class SelectionTests: XCTestCase {
    func testTenThousandSeededDealsAcrossReshufflesAndPersistence() throws {
        var deck = ShuffleDeck(), rng = Dice(seed: 1234)
        let weights = ["a": 9,"b": 3,"c": 5,"d": 2,"e": 1]
        var prior: [String] = []
        for round in 0..<2000 {
            var cycle: [String] = []
            for _ in 0..<5 {
                cycle.append(try XCTUnwrap(deck.deal(weights: weights, eligible: Set(weights.keys), using: &rng)))
            }
            XCTAssertEqual(Set(cycle), Set(weights.keys))
            XCTAssertFalse(prior.suffix(2).contains(cycle[0]))
            if round % 67 == 0 { deck = try JSONDecoder().decode(ShuffleDeck.self, from: JSONEncoder().encode(deck)) }
            prior = cycle
        }
    }

    func testIneligibleCardsAreNotBurnedOrReplaced() {
        var deck = ShuffleDeck(), rng = Dice(seed: 2)
        let weights = ["a": 1,"b": 2,"c": 3]
        XCTAssertNil(deck.deal(weights: weights, eligible: [], using: &rng))
        XCTAssertEqual(deck.deal(weights: weights, eligible: ["a"], using: &rng), "a")
        XCTAssertNil(deck.deal(weights: weights, eligible: ["a"], using: &rng))
        XCTAssertEqual(deck.deal(weights: weights, eligible: ["c"], using: &rng), "c")
        XCTAssertEqual(deck.deal(weights: weights, eligible: ["b"], using: &rng), "b")
    }

    func testHistoryPersistsAcrossSessionsLocalesAndTierAliases() throws {
        let a = row("first", en: "Nice lift!", es: "¡Buena serie!")
        let b = row("alias", .record, .drill, en: "Nice lift!", es: "¡Buena serie!")
        let second = row("other", en: "More ink!", es: "¡Más tinta!")
        let fresh = row("fresh", .record, .drill, en: "Fresh ink!", es: "¡Tinta fresca!")
        let pack = try LinePack.load(data([a,b,second,fresh]))
        let t = Timebox()
        var d = director(pack, t)
        _ = d.handle(.workoutStarted(id: "one"))
        let first = try XCTUnwrap(d.handle(.setLogged(logged(pr: true)))?.line.id)
        let next = try XCTUnwrap(d.handle(.setLogged(logged(pr: true)))?.line.id)
        XCTAssertEqual(Set([first,next].compactMap { $0 }), ["first","other"])
        t.seconds = 4 * 86400
        // TASK-035: the pool is spent inside the workout: it is shuffled again, never the same line twice in a row.
        let again = try XCTUnwrap(d.handle(.setLogged(logged(pr: true)))?.line.id, "a spent pool deals again")
        XCTAssertNotEqual(again, next)
        _ = d.handle(.workoutFinished())
        _ = d.handle(.workoutStarted(id: "two"))
        XCTAssertNotNil(d.handle(.setLogged(logged(pr: true))))
        XCTAssertNotNil(d.handle(.setLogged(logged(pr: true))))
        _ = d.handle(.workoutFinished())
        let snapshot = try JSONDecoder().decode(DirectorState.self, from: JSONEncoder().encode(d.state))
        var restored = director(pack, t, .drill, state: snapshot)
        restored.settings.language = .es
        _ = restored.handle(.workoutStarted(id: "three"))
        t.seconds += 3 * 86400 - 1
        // The three days' history (by text, across tiers and languages) still comes first.
        XCTAssertEqual(restored.handle(.setLogged(logged(pr: true)))?.line.id, "fresh")
        t.seconds += 1
        XCTAssertEqual(restored.handle(.setLogged(logged(pr: true)))?.line.id, "alias")
    }

    func testExternalPackUpdateAndLowerTierSharing() throws {
        var shared = row("shared", .record, .chill)
        shared["tags"] = ["reviewed","shareDown"]
        let pack = try LinePack.load(data([shared,row("private"),row("own", .record,.savage)]))
        var d = director(pack, Timebox(), .savage)
        _ = d.handle(.workoutStarted(id: "s"))
        let one = d.handle(.setLogged(logged(pr: true)))?.line.id
        let two = d.handle(.setLogged(logged(pr: true)))?.line.id
        XCTAssertEqual(Set([one,two].compactMap { $0 }), ["shared","own"])
        // TASK-035: spent inside the workout: shuffled again, not the last line again.
        let three = try XCTUnwrap(d.handle(.setLogged(logged(pr: true)))?.line.id)
        XCTAssertNotEqual(three, two)
    }
}
