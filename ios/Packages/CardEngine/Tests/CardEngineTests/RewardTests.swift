// SPDX-License-Identifier: AGPL-3.0-only

import CardEngine
import XCTest

final class RewardTests: XCTestCase {
    func testDropBoundariesLockAndRapidLogs() {
        var w = session(10)
        for (fraction, expected, locked) in [
            (0.199, 0, false), (0.20, 1, true), (0.5999, 1, true),
            (0.60, 2, true), (0.799, 2, true), (0.80, 3, true), (1.0, 3, true),
        ] {
            w.completionFraction = fraction
            let p = PackProgress(w)
            XCTAssertEqual(p.cardsGained, expected)
            XCTAssertEqual(p.milestones, expected > 0 ? [.workout] : [])
            XCTAssertEqual(p.locked, locked)
        }
        w.sets[2].secondsSincePreviousLog = 19.999
        XCTAssertEqual(PackProgress(w).fraction, 0.9)
        w.sets[2].secondsSincePreviousLog = 20
        XCTAssertEqual(PackProgress(w).fraction, 1)
        w.filteredPackCompletion = 0.15
        XCTAssertFalse(PackProgress(w).locked)
        XCTAssertEqual(PackProgress(w).milestones, [])
    }

    func testRewindKeepsShownCardsButSettlesFinalProgress() throws {
        let catalog = try CardCatalog()
        let d = try deck(["041"], [.one], catalog)
        let id = UUID()
        var ledger = RewardLedger()
        var w = session(10)
        w.completionFraction = 0.6
        w.sets[0].personalRecord = true
        XCTAssertEqual(ledger.recordProgress(id: id, score: ScoreEngine.score(w, deck: d)), [.workout, .record])
        XCTAssertEqual(ledger.workoutCardsGained(id: id), 2)
        XCTAssertTrue(ledger.workoutPackLocked(id: id))
        // Undo back under the first card (20 %), no record any more.
        w.completionFraction = 0.15
        w.sets[0].personalRecord = false
        ledger.rewindProgress(id: id, score: ScoreEngine.score(w, deck: d))
        XCTAssertEqual(ledger.workoutCardsGained(id: id), 2)
        XCTAssertFalse(ledger.workoutPackLocked(id: id))
        var probe = ledger
        var rng = Seeded()
        XCTAssertEqual(probe.settle(id: id, score: ScoreEngine.score(w, deck: d), exit: .abandoned, using: &rng).map(\.reason), [])
        // Logging again restores the lock (the workout pack is earned again); the record pack does not come back.
        w.completionFraction = 0.6
        XCTAssertEqual(ledger.recordProgress(id: id, score: ScoreEngine.score(w, deck: d)), [.workout])
        XCTAssertTrue(ledger.workoutPackLocked(id: id))
        rng = Seeded()
        let packs = ledger.settle(id: id, score: ScoreEngine.score(w, deck: d), exit: .abandoned, using: &rng)
        XCTAssertEqual(packs.map(\.reason), [.workout])
        XCTAssertEqual(packs.first?.pack.cardCount, 2)
        // Rewinding a settled workout is a no-op.
        ledger.rewindProgress(id: id, score: ScoreEngine.score(session(1), deck: d))
        XCTAssertEqual(ledger.workoutCardsGained(id: id), 0)
    }

    func testExitPathsAndEligibility() throws {
        let catalog = try CardCatalog()
        let d = try deck(["041"], [.one], catalog)
        func rewards(_ w: WorkoutSummary, _ exit: WorkoutExit) -> [PackReason] {
            var rng = Seeded()
            var ledger = RewardLedger()
            return ledger.settle(id: UUID(), score: ScoreEngine.score(w, deck: d), exit: exit, using: &rng).map(
                \.reason)
        }
        var w = session()
        w.completionFraction = 0.25
        XCTAssertEqual(rewards(w, .abandoned), [.workout])
        XCTAssertEqual(rewards(w, .automatic), [.workout])
        w.completionFraction = 0.15
        XCTAssertEqual(rewards(w, .abandoned), [])
        w.completionFraction = 0.25
        w.unwellExit = true
        XCTAssertEqual(rewards(w, .abandoned), [.workout])
        w.completionFraction = 0.1
        w.sets[0].personalRecord = true
        XCTAssertEqual(rewards(w, .abandoned), [.record])
        w.unwellExit = false
        w.completionFraction = 0.6
        XCTAssertEqual(rewards(w, .abandoned), [.workout, .record])
        w.sets.removeLast()
        XCTAssertEqual(rewards(w, .automatic), [])
        w.cardio = [segment(10)]
        XCTAssertEqual(rewards(w, .automatic), [.workout, .record])
        for source in [WorkoutSource.healthImport, .manualOutdoor] {
            w.source = source
            XCTAssertEqual(rewards(w, .automatic), [])
        }
    }

    func testDailyWeeklyCapsAndIdempotentSettlement() throws {
        let catalog = try CardCatalog()
        let d = try deck(["001", "008"], [.three, .three], catalog)
        var w = session()
        var ledger = RewardLedger()
        var rng = Seeded()
        w.completionFraction = 1
        w.sets[0].personalRecord = true
        w.sets[1].restOffsetSeconds = 2
        for (day, expected) in [(2, 3), (2, 3), (2, 0), (3, 2), (8, 2), (9, 3)] {
            w.start = date(day)
            w.end = date(day, 16)
            let id = UUID()
            let result = ScoreEngine.score(w, deck: d)
            let packs = ledger.settle(id: id, score: result, exit: .finished, using: &rng)
                .filter { $0.reason != .tier }
            XCTAssertEqual(packs.count, expected)
            XCTAssertEqual(packs.filter { $0.pack.type == .gold }.count, expected == 3 ? 1 : 0)
            XCTAssertEqual(packs.filter { $0.reason == .extra }.count, expected == 0 ? 0 : 1)
            XCTAssertEqual(ledger.settle(id: id, score: result, exit: .finished, using: &rng).count, 0)
        }
    }

    func testPRUpgradeAndRelatedTraits() throws {
        let catalog = try CardCatalog()
        let d = try deck(["041", "004", "008"], [.one, .one, .three], catalog)
        var w = session()
        var rng = Seeded()
        var ledger = RewardLedger()
        w.completionFraction = 1
        w.streakDays = 7
        w.sets[0].personalRecord = true
        w.sets[0].region = .upper
        w.sets[1].region = .lower
        w.sets[1].restOffsetSeconds = 0
        w.cardio = [segment(2)]
        let rewards = ledger.settle(id: UUID(), score: ScoreEngine.score(w, deck: d), exit: .finished, using: &rng)
            .filter { $0.reason != .tier }
        XCTAssertEqual(rewards.count, 3)
        XCTAssertEqual(rewards.filter { $0.pack.type == .advanced }.count, 1)
        XCTAssertEqual(rewards.filter { $0.pack.type == .gold }.count, 1)
        XCTAssertEqual(Set(rewards[0].pack.related), Set(Trait.allCases))
    }

    func testTierProgressAndMultipleFirstTimeRewards() throws {
        for t in WeeklyTier.allCases {
            XCTAssertEqual(WeeklyTier.current(points: t.threshold), t)
            XCTAssertEqual(WeeklyTier.progress(points: t.threshold), t == .legend ? 1 : 0)
        }
        XCTAssertEqual(WeeklyTier.progress(points: 180_000), 0.5)
        var w = session(120)
        var ledger = RewardLedger()
        var rng = Seeded()
        w.completionFraction = 1
        w.sets[0].movements = [.squat]
        let d = try deck(["002", "041"], [.three, .three], CardCatalog())
        let score = ScoreEngine.score(w, deck: d)
        let id = UUID()
        let packs = ledger.settle(id: id, score: score, exit: .finished, using: &rng)
        XCTAssertEqual(packs.filter { $0.reason == .tier }.map(\.pack.type), [.advanced, .advanced])
        let next = ledger.settle(id: UUID(), score: score, exit: .finished, using: &rng)
        XCTAssertEqual(next.filter { $0.reason == .tier }.count, 0)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc
        XCTAssertEqual(ledger.weeklyPoints(at: date(8), calendar: cal), score.final * 2)
        XCTAssertEqual(ledger.weeklyPoints(at: date(9), calendar: cal), 0)
    }

    func testMonthEndAllPlannedDaysAndShield() {
        var ledger = RewardLedger()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc
        let planned = [1, 8, 15, 22, 29].map { date($0) }
        var attendance: [Date: Attendance] = [
            date(1): .trained, date(8): .madeUp, date(15): .shielded, date(22): .unwell,
        ]
        func claim(_ asOf: Date, _ plan: [Date]) -> EarnedPack? {
            ledger.monthReward(containing: date(), asOf: asOf, calendar: cal, plannedDays: plan, attendance: attendance)
        }
        XCTAssertNil(claim(date(30), []))
        XCTAssertNil(claim(date(30), planned))
        attendance[date(29)] = .missed
        XCTAssertNil(claim(date(30), planned))
        attendance[date(29)] = .trained
        XCTAssertNil(claim(date(29), planned))
        XCTAssertEqual(claim(date(30), planned)?.pack.type, .gold)
        XCTAssertNil(claim(date(30), planned))
        XCTAssertEqual(Attendance.shielded.streak(after: 9), 9)
        XCTAssertEqual(Attendance.missed.streak(after: 9), 0)
        for state in [Attendance.unwell, .trained, .plannedRest, .madeUp] { XCTAssertEqual(state.streak(after: 9), 10) }
    }
}

extension RewardTests {
    func testUnwellExitPreservesAlreadyDroppedTraitPackAfterRestore() throws {
        let d = try deck(["003", "012", "019"], [.one, .one, .one], CardCatalog())
        var w = session(0)
        var ledger = RewardLedger()
        var rng = Seeded()
        w.completionFraction = 0.25
        w.cardio = [segment(15, .stairs)]
        let id = UUID()
        let preview = ScoreEngine.score(w, deck: d)
        XCTAssertEqual(ledger.recordProgress(id: id, score: preview), [.workout, .extra])
        XCTAssertEqual(ledger.recordProgress(id: id, score: preview), [])
        var restored = try JSONDecoder().decode(RewardLedger.self, from: JSONEncoder().encode(ledger))
        w.unwellExit = true
        let score = ScoreEngine.score(w, deck: d)
        XCTAssertEqual(score.final, 2250)
        XCTAssertEqual(
            restored.settle(id: id, score: score, exit: .abandoned, using: &rng).map(\.reason), [.workout, .extra])
        XCTAssertEqual(restored.recordProgress(id: id, score: preview), [])
    }

    func testScoreScreenExampleAndLootBeat() throws {
        let d = try deck(["002", "003", "001"], [.two, .one, .one], CardCatalog())
        var w = session(10)
        var rng = Seeded()
        var ledger = RewardLedger()
        w.completionFraction = 1
        w.cardio = [segment(17, .stairs)]
        for i in 0..<4 { w.sets[i].movements = [.squat] }
        for _ in 0..<4 {
            var set = WorkoutSet(exerciseID: "warmup")
            set.warmup = true
            w.sets.append(set)
        }
        w.sets[0].personalRecord = true
        w.sets[1].restOffsetSeconds = 1
        let score = ScoreEngine.score(w, deck: d)
        XCTAssertEqual(score.base, 9780)
        XCTAssertEqual(score.base + score.flat, 12980)
        XCTAssertEqual(1 + score.add, 1)
        XCTAssertEqual(score.times, 10.8)
        XCTAssertEqual(score.final, 140184)
        let loot = ledger.settle(id: UUID(), score: score, exit: .finished, using: &rng)
        XCTAssertEqual(loot.filter { $0.reason != .tier }.map(\.pack.type), [.standard, .gold])
    }
}

extension RewardTests {
    func testHealthBackfillRevisesOriginalWeekWithoutReissuingPacks() throws {
        let d = try deck(["028"], [.three], CardCatalog())
        var w = session(30)
        var ledger = RewardLedger()
        var rng = Seeded()
        w.completionFraction = 1
        w.cardio = [segment(15)]
        let id = UUID()
        let before = ScoreEngine.score(w, deck: d)
        // Start the original week one point below the current silver line after its first payment.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = utc
        let carried = WeeklyTier.silver.threshold - before.final - 1
        ledger.importWeek(at:w.end,points:carried,calendar:cal)
        XCTAssertFalse(ledger.settle(id:id,score:before,exit:.finished,using:&rng).contains { $0.reason == .tier })
        w.cardio[0].healthAverageBPM = 145
        let after = ScoreEngine.score(w, deck: d)
        XCTAssertEqual(ledger.reviseScore(id: id, to: after).map(\.reason), [.tier])
        XCTAssertTrue(ledger.reviseScore(id: id, to: after).isEmpty)
        XCTAssertTrue(ledger.reviseScore(id: id, to: before).isEmpty)
        XCTAssertTrue(ledger.reviseScore(id: id, to: after).isEmpty)
        cal.timeZone = TimeZone(secondsFromGMT: -5 * 3600)!
        XCTAssertEqual(ledger.weeklyPoints(at:w.end,calendar:cal), carried+after.final,accuracy:1e-7)
    }
}
