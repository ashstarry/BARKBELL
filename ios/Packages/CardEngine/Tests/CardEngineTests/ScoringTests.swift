// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

@testable import CardEngine

final class ScoringTests: XCTestCase {
    func testEffortCapsAndGates() throws {
        let d = try deck([], [], CardCatalog())
        var w = session(9)
        for i in w.sets.indices {
            w.sets[i].matchedPrevious = true
            w.sets[i].personalRecord = true
            w.sets[i].weightKg = 900
        }
        w.sets[8].warmup = true
        w.cardio = [segment(75), segment(30, intervals: true)]
        w.completionFraction = 1
        XCTAssertEqual(ScoreEngine.score(w, deck: d).final, (3200 + 100 + 3600 + 2400 + 9000 + 6000) * 1.2)
        w.source = .healthImport
        XCTAssertEqual(ScoreEngine.score(w, deck: d).final, 0)
        w = session(5)
        w.cardio = [segment(9.99)]
        XCTAssertEqual(ScoreEngine.score(w, deck: d).final, 0)
        w.cardio = [segment(10)]
        XCTAssertEqual(ScoreEngine.score(w, deck: d).final, 3500)
        w.sets[0].matchedPrevious = true
        w.sets[1] = w.sets[0]
        XCTAssertEqual(ScoreEngine.score(w, deck: d).final, 4100)
    }

    func testTraitTiers() throws {
        let catalog = try CardCatalog()
        var w = session(20)
        for i in w.sets.indices {
            w.sets[i].region = i < 12 ? .lower : .upper
            w.sets[i].restOffsetSeconds = 15
            w.sets[i].weightKg = 10
            w.sets[i].reps = 5
        }
        w.averageUpperVolumeKg = 399
        w.completionFraction = 1
        w.streakDays = 42
        w.sets[0].personalRecord = true
        w.cardio = [segment(15.125)]
        let groups = [
            ["002", "009", "023"], ["007", "010", "011"], ["003", "012", "017"],
            ["001", "006", "013"], ["004", "008", "018"], ["005", "014", "015"],
        ]
        let pairs = [[1.5], [2000], [15.125 * 150 * 1.2, 1.2], [3], [2], [3]]
        let triples = [[6000.0, 3.5], [2.2], [1], [2.5], [3, 1], [w.effort, 3]]
        for (index, group) in groups.enumerated() {
            for size in 2...3 {
                let d = try deck(Array(group.prefix(size)), Array(repeating: .one, count: size), catalog)
                let score = ScoreEngine.score(w, deck: d)
                XCTAssertEqual(score.activeTraits.count, 1)
                let trait = score.activeTraits[0]
                XCTAssertEqual(trait.pieces, size)
                let expected = size == 2 ? pairs[index] : triples[index]
                XCTAssertEqual(trait.results.count, expected.count)
                for (e, v) in zip(trait.results, expected) {
                    XCTAssertEqual(e.operand, v, accuracy: 1e-8, group.description)
                }
            }
        }
    }

    func testBoundaryPredicates() throws {
        let catalog = try CardCatalog()
        func condition(_ id: String) -> Condition { catalog[id]!.effects(at: .one)[0].condition }
        var w = session()
        w.sets[1].restOffsetSeconds = -0.001
        XCTAssertEqual(w.measureFact(.punctual), 0)
        w.sets[1].restOffsetSeconds = 15.001
        XCTAssertEqual(w.measureFact(.zeroOvertime), 0)
        w.sets[0].personalRecord = true
        w.sets[1].warmup = true
        w.sets[2].warmup = true
        XCTAssertEqual(w.measureFact(.warmThenTarget), 0)
        w.sets[4].reps = 3
        w.sets[4].heavy = true
        w.sets[4].dropSet = true
        w.sets[4].planned = false
        XCTAssertFalse(condition("018").check(w).matched)
        XCTAssertFalse(condition("036").check(w).matched)
        w.firstWorkoutAfterShieldDays = 3
        w.daysSinceShieldBonus = 13
        XCTAssertFalse(condition("021").check(w).matched)
        w.cardio = [segment(10, .treadmill, incline: 12), segment(10, .treadmill, incline: 12)]
        XCTAssertEqual(condition("019").check(w).observed, 10)
        w.cardio[1].continuousWithPrevious = true
        XCTAssertEqual(condition("019").check(w).observed, 20)
        w.cardio[1].inclinePercent = 11.99
        XCTAssertEqual(condition("019").check(w).observed, 10)
        w.start = date(2, 9)
        w.completionFraction = 1
        XCTAssertFalse(condition("013").check(w).matched)
        w.timeZone = TimeZone(secondsFromGMT: -3600)!
        XCTAssertTrue(condition("013").check(w).matched)
        w.end = date(2, 15, 1)
        XCTAssertFalse(condition("056").check(w).matched)
        w.cardio = [segment(15, bpm: 155.01)]
        XCTAssertEqual(condition("028").check(w).observed, 0)
    }

    func testEverySuppressedEffectReportsItsReason() throws {
        var w = session()
        w.unwellExit = true
        let catalog = try CardCatalog()
        let d = try deck(["041", "004", "060"], [.three, .three, .three], catalog)
        let score = ScoreEngine.score(w, deck: d)
        XCTAssertEqual(score.final, 2400)
        XCTAssertTrue(
            (score.contributions.flatMap(\.results) + score.activeTraits.flatMap(\.results))
                .allSatisfy { $0.status == .unwellExit })
        XCTAssertEqual(score.extraPackChance, 0)
        XCTAssertFalse(score.upgradeOnePack)
    }
}

extension ScoringTests {
    func testCompoundPredicateEvidenceAndRestoredDeck() throws {
        let catalog = try CardCatalog()
        let d = try deck(["024", "038", "059"], [.two, .one, .three], catalog)
        let resumed = try JSONDecoder().decode(Deck.self, from: JSONEncoder().encode(d))
        var w = session()
        w.completionFraction = 1
        w.allPlannedSetsCompleted = false
        let checks = ScoreEngine.score(w, deck: resumed).contributions
        let monday = checks[0].results[0].check
        XCTAssertTrue(monday.withinRange)
        XCTAssertEqual(monday.required.map(\.matched), [true, false])
        XCTAssertEqual(checks[0].equipped.star, .two)
        XCTAssertEqual(checks[2].results[0].status, .unmet)
        w.allPlannedSetsCompleted = true
        w.sets[5].planned = false
        for index in 2...4 { w.sets[index].region = .core }
        XCTAssertEqual(ScoreEngine.score(w, deck: resumed).contributions[1].results[0].status, .fired)
    }
}
