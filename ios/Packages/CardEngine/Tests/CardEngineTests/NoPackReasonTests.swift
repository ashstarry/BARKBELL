// SPDX-License-Identifier: AGPL-3.0-only

import CardEngine
import XCTest

/// TASK-036 Part B: the loot page names the rule that kept a workout from paying, from the engine's own facts.
final class NoPackReasonTests: XCTestCase {
    private func breakdown(_ w: WorkoutSummary) throws -> ScoreBreakdown {
        ScoreEngine.score(w, deck: try deck(["041"], [.one], try CardCatalog()))
    }

    /// Asks the reason, then settles, and checks the two agree: a reason exactly when no workout pack is paid.
    private func check(_ w: WorkoutSummary, _ exit: WorkoutExit, ledger: inout RewardLedger, id: UUID = UUID(),
                       expect: NoPackReason?, file: StaticString = #filePath, line: UInt = #line) throws {
        let score = try breakdown(w)
        XCTAssertEqual(ledger.noPackReason(id: id, score: score, exit: exit), expect, file: file, line: line)
        var rng = Seeded()
        let paid = ledger.settle(id: id, score: score, exit: exit, using: &rng).contains { $0.reason == .workout }
        XCTAssertEqual(paid, expect == nil, "a reason exactly when no workout pack is paid", file: file, line: line)
        XCTAssertNil(ledger.noPackReason(id: id, score: score, exit: exit), "settled: nothing to explain", file: file, line: line)
    }

    func testEachRule() throws {
        var ledger = RewardLedger()
        // Under 6 working sets and under 10 minutes.
        var short = session(5)
        short.completionFraction = 1
        try check(short, .finished, ledger: &ledger, expect: .notEligible)
        // 10 minutes of cardio is enough without sets.
        var cardio = session(0)
        cardio.cardio = [segment(10)]
        cardio.completionFraction = 1
        var fresh = RewardLedger()
        try check(cardio, .finished, ledger: &fresh, expect: nil)
        // Under a quarter of the plan.
        var little = session(6)
        little.completionFraction = 0.2
        fresh = RewardLedger()
        try check(little, .finished, ledger: &fresh, expect: .underQuarter)
        // Rapid sets: 70 % logged, two of eight planned sets under 20 s apart take it to 50 %, under the 60 % that a
        // workout ended by hand needs.
        var rapid = session(8)
        rapid.completionFraction = 0.7
        rapid.plannedSetFraction = 0.1
        rapid.sets[1].secondsSincePreviousLog = 5
        rapid.sets[2].secondsSincePreviousLog = 19.9
        fresh = RewardLedger()
        try check(rapid, .finished, ledger: &fresh, expect: .rapidSets)
        // At 20 s apart they count.
        rapid.sets[2].secondsSincePreviousLog = 20
        fresh = RewardLedger()
        try check(rapid, .finished, ledger: &fresh, expect: nil)
        // Left (the forgotten-workout save) at 30 %, filtered to 20 %: under the first card only because of them.
        var left = session(8)
        left.completionFraction = 0.3
        left.plannedSetFraction = 0.05
        left.sets[1].secondsSincePreviousLog = 5
        left.sets[2].secondsSincePreviousLog = 5
        fresh = RewardLedger()
        try check(left, .automatic, ledger: &fresh, expect: .rapidSets)
        // The same workout ended by hand would not have paid anyway (under 60 %): its own reason is named.
        fresh = RewardLedger()
        try check(left, .finished, ledger: &fresh, expect: .underQuarter)
    }

    func testEndedEarlyAndWhereRapidSetsCostTheLock() throws {
        var w = session(8)
        w.completionFraction = 0.4
        var ledger = RewardLedger()
        // Ended by hand under 60 % (FINISH or END) voids the pack.
        for exit in [WorkoutExit.abandoned, .finished] {
            ledger = RewardLedger()
            try check(w, exit, ledger: &ledger, expect: .endedEarly)
        }
        // Left (the forgotten-workout save) or ended unwell keeps it.
        ledger = RewardLedger()
        try check(w, .automatic, ledger: &ledger, expect: nil)
        w.unwellExit = true
        ledger = RewardLedger()
        try check(w, .abandoned, ledger: &ledger, expect: nil)
        // Abandoned at 65 % with rapid sets filtered down to 55 %: the rapid sets cost the lock.
        w.unwellExit = false
        w.completionFraction = 0.65
        w.plannedSetFraction = 0.05
        w.sets[3].secondsSincePreviousLog = 2
        w.sets[4].secondsSincePreviousLog = 2
        ledger = RewardLedger()
        try check(w, .abandoned, ledger: &ledger, expect: .rapidSets)
    }

    func testTwoPayingWorkoutsADay() throws {
        var w = session(6)
        w.completionFraction = 1
        var ledger = RewardLedger()
        try check(w, .finished, ledger: &ledger, expect: nil)
        try check(w, .finished, ledger: &ledger, expect: nil)
        try check(w, .finished, ledger: &ledger, expect: .dailyLimit)
        // The quota is the eligible workouts of the day: an eligible one that paid nothing still used a slot.
        ledger = RewardLedger()
        var little = w
        little.completionFraction = 0.1
        try check(little, .finished, ledger: &ledger, expect: .underQuarter)
        try check(w, .finished, ledger: &ledger, expect: nil)
        try check(w, .finished, ledger: &ledger, expect: .dailyLimit)
        // The next day pays again; a short workout never touches the quota.
        var tomorrow = w
        tomorrow.start = date(3, 15)
        tomorrow.end = date(3, 16)
        try check(tomorrow, .finished, ledger: &ledger, expect: nil)
        var short = session(5)
        short.start = date(3, 17); short.end = date(3, 18)
        try check(short, .finished, ledger: &ledger, expect: .notEligible)
        try check(tomorrow, .finished, ledger: &ledger, expect: nil)
    }

    func testBankedProgressPays() throws {
        // A live high banked by `recordProgress` pays even if the final evidence reads lower (as `settle` does).
        let id = UUID()
        var ledger = RewardLedger()
        var w = session(8)
        w.completionFraction = 0.7
        _ = ledger.recordProgress(id: id, score: try breakdown(w))
        w.completionFraction = 0.5
        XCTAssertNil(ledger.noPackReason(id: id, score: try breakdown(w), exit: .finished))
    }
}
