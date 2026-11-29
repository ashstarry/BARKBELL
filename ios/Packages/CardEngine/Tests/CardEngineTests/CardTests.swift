// SPDX-License-Identifier: AGPL-3.0-only

import CardEngine
import XCTest

/// Hand-authored workouts and expected operands independent of the catalogue interpreter.
final class CardTests: XCTestCase {
    func testBundledRoster() throws {
        let catalog = try CardCatalog()
        XCTAssertEqual(catalog.cards.map(\.id), (1...60).map { String(format: "%03d", $0) })
        XCTAssertEqual(Set(catalog.cards.map(\.slug)).count, 60)
        XCTAssertEqual(
            Rarity.allCases.map { rank in catalog.cards.filter { $0.rarity == rank }.count }, [20, 18, 14, 8])
        XCTAssertEqual(Set(catalog.cards.map(\.trait)), Set(Trait.allCases))
        for card in catalog.cards {
            for text in [card.name.en, card.name.es, card.flavour.en, card.flavour.es] {
                XCTAssertFalse(text.isEmpty)
                XCTAssertNil(text.range(of: #"\p{Han}"#, options: .regularExpression))
            }
            for star in Star.allCases { XCTAssertFalse(card.effects(at: star).isEmpty) }
        }
    }

    // Each line is the primary triggered operand at stars one, two and three.
    let values: [[Double]] = [
        [2, 3, 4.5], [800, 1600, 3000], [1.8, 2.8, 4.5], [1.8, 2.8, 4.2], [2.4, 4.8, 10],
        [1200, 2400, 5000], [2, 4, 8], [1.2, 1.5, 2], [0.6, 1.6, 3], [900, 1800, 3600],
        [0.6, 1.5, 2.8], [3000, 6000, 12000], [0.7, 1.7, 3.2], [0.6, 1.6, 3], [0.8, 1.8, 3.5],
        [600, 1300, 2600], [0.6, 1.5, 2.8], [0.6, 1.5, 2.8], [5000, 10000, 22000], [1.2, 3, 6],
        [1, 2.2, 4], [0.6, 1.5, 2.8], [0.5, 1.3, 2.5], [0.7, 1.6, 3], [700, 1400, 2800],
        [0.4, 1.1, 2.2], [0.4, 1.1, 2.2], [0.4, 1.1, 2.2], [2500, 5000, 10000], [1000, 2000, 4000],
        [0.4, 1, 2], [0.4, 1.1, 2.2], [0.4, 1.2, 2.3], [0.4, 1.1, 2.2], [2200, 4500, 9000],
        [0.4, 1.1, 2.2], [600, 1200, 2400], [0.35, 1, 2], [0.6, 1.5, 3], [0.4, 1.1, 2.2],
        [1000, 2200, 4500], [400, 900, 1800], [1500, 3200, 6500], [440, 960, 1920], [1500, 3200, 6500],
        [480, 1000, 2000], [0.2, 0.6, 1.4], [520, 1100, 2200], [460, 960, 1960], [0.2, 0.6, 1.3],
        [2000, 4200, 8500], [0.2, 0.6, 1.3], [1400, 3000, 6000], [0.2, 0.5, 1.2], [0.2, 0.6, 1.4],
        [0.3, 0.8, 1.7], [1600, 3400, 7000], [0.2, 0.6, 1.3], [0.25, 0.7, 1.6], [432, 1008, 2160],
    ]

    func positive(_ id: Int) -> WorkoutSummary {
        var w = session()
        func first(_ n: Int, _ change: (inout WorkoutSet) -> Void) {
            for index in 0..<n { change(&w.sets[index]) }
        }
        func moves(_ tag: Movement) { first(2) { $0.movements.insert(tag) } }
        switch id {
        case 1, 6: first(2) { $0.restOffsetSeconds = 15 }
        case 2: moves(.squat)
        case 3: w.cardio = [segment(15, .treadmill, incline: 10)]
        case 4: first(3) { $0.personalRecord = true }
        case 5: w.streakDays = 50
        case 7:
            w.averageVolumeKg = 100
            first(2) {
                $0.weightKg = 10
                $0.reps = 7
            }
        case 8, 59, 60: w.completionFraction = 1
        case 9: moves(.hipThrust)
        case 10: moves(.benchOrChestPress)
        case 11:
            w = session(8)
            first(8) { $0.movements = [.backRowPulldownPullup] }
        case 12: w.cardio = [segment(12, .stairs)]
        case 13:
            w.start = date(2, 5)
            w.completionFraction = 1
        case 14:
            w.start = date(2, 21)
            w.end = date(2, 22)
            w.completionFraction = 1
        case 15:
            w.start = date(6, 17)
            w.end = date(6, 18)
            w.completionFraction = 1
        case 16:
            w.sets[0].equipment = .cable
            w.sets[1].equipment = .fixedMachine
        case 17: w.cardio = [segment(0.5, intervals: true)]
        case 18:
            first(1) {
                $0.heavy = true
                $0.reps = 5
            }
        case 19: w.cardio = [segment(20, .treadmill, incline: 12)]
        case 20: first(4) { $0.progressionReady = true }
        case 21:
            w.firstWorkoutAfterShieldDays = 3
            w.daysSinceShieldBonus = 14
        case 22:
            w.sets[0].region = .upper
            w.sets[1].region = .lower
        case 23: moves(.splitSquatOrLunge)
        case 24:
            w.sets[0].region = .lower
            w.completionFraction = 1
        case 25: moves(.shoulderPressOrLateralRaise)
        case 26: first(4) { $0.superset = true }
        case 27:
            w.usedSubstitute = true
            w.completionFraction = 1
        case 28: w.cardio = [segment(7, bpm: 130), segment(8, bpm: 155)]
        case 29: w.cardio = [segment(0.5, .airBike)]
        case 30: moves(.deadlift)
        case 31:
            w = session(8)
            first(2) { $0.warmup = true }
            w.sets[2].metPlannedTarget = true
        case 32: w.sleepHours = 7.5
        case 33:
            w.outdoorSyncThisWeek = true
            w.completionFraction = 1
        case 34:
            w.completionFraction = 1
            w.plannedMinutes = 60
            w.end = date(2, 16, 6)
        case 35: first(6) { $0.equipment = .fixedMachine }
        case 36: first(1) { $0.dropSet = true }
        case 37: moves(.curlOrPushdown)
        case 38:
            w.completionFraction = 1
            for i in 3...5 { w.sets[i].region = .core }
        case 39:
            w.completionFraction = 1
            w.lastPlannedWorkoutOfPerfectWeek = true
        case 40: w.sharedPlanThisMonth = true
        case 41: break
        case 42: first(2) { $0.equipment = .dumbbell }
        case 43:
            first(3) { $0.restOffsetSeconds = 0 }
            w.sets[3].restOffsetSeconds = 20
        case 44:
            first(2) {
                $0.region = .lower
                $0.equipment = .fixedMachine
            }
        case 45: w.cardio = [segment(10)]
        case 46: first(2) { $0.equipment = .barbell }
        case 47: first(1) { $0.minimumIncrease = true }
        case 48:
            first(2) {
                $0.equipment = .bodyweight
                $0.movements = [.pullupDipPushup]
            }
        case 49: moves(.pulling)
        case 50: first(5) { $0.restOffsetSeconds = 15 }
        case 51:
            w = session(12)
            first(1) { $0.region = .lower }
        case 52: moves(.facePullOrReverseFly)
        case 53: w.cardio = [segment(8, fast: true)]
        case 54: w.planContainsNote = true
        case 55: w.streakDays = 3
        case 56:
            w.start = date(2, 11)
            w.end = date(2, 11, 30)
            w.completionFraction = 1
        case 57: moves(.calfRaise)
        case 58:
            w.completionFraction = 1
            w.headphonesEnabledThroughout = true
        default: XCTFail("Unexpected card")
        }
        return w
    }

    func testAllCardsAtEveryStarAgainstIndependentWorkouts() throws {
        let catalog = try CardCatalog()
        let flats = [2, 6, 10, 12, 16, 19, 25, 29, 30, 35, 37, 41, 42, 43, 44, 45, 46, 48, 49, 51, 53, 57]
        let products = [1, 3, 4, 8]
        for card in catalog.cards {
            let id = try XCTUnwrap(Int(card.id))
            for star in Star.allCases {
                let label = "\(card.id) at \(star)"
                let d = try deck([card.id], [star], catalog)
                let result = ScoreEngine.score(positive(id), deck: d)
                let effects = result.contributions[0].results
                let index = star.rawValue - 1
                XCTAssertEqual(effects[0].operand, values[id - 1][index], accuracy: 1e-8, label)
                let kind: EffectKind =
                    flats.contains(id) ? .flat : products.contains(id) ? .times : id == 60 ? .baseFraction : .add
                XCTAssertEqual(effects[0].effect.kind, kind, label)
                XCTAssertTrue(effects.allSatisfy { $0.status == .fired }, label)
                switch id {
                case 1: XCTAssertEqual(result.extraPackChance, star == .three ? 1 : 0, label)
                case 2: XCTAssertEqual(result.times, [1.8, 3, 5][index], label)
                case 4: XCTAssertEqual(result.times, values[3][index] * 1.3, accuracy: 1e-8, label)
                case 8: XCTAssertEqual(result.extraPackChance, [0.35, 0.65, 1][index], accuracy: 1e-8, label)
                case 12: XCTAssertEqual(result.add, [0.5, 1.2, 2.2][index], label)
                default: XCTAssertEqual(effects.count, 1, label)
                }
                let off = ScoreEngine.score(session(id == 41 ? 5 : 6), deck: d)
                XCTAssertTrue(off.contributions[0].results.allSatisfy { $0.status != .fired }, label)
            }
        }
    }
}
