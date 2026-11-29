// SPDX-License-Identifier: AGPL-3.0-only

@testable import CardEngine
import XCTest

private struct Stage: Decodable {
    struct Input: Decodable {
        let work_sets, warmup_sets, matched, prs: Int
        let cardio_min, interval_min: Double
        let full: Bool
    }
    struct Slot: Decodable {
        let id: String
        let star: Star
    }
    let stage: String, deck: [Slot], workout: Input
    let base, flat, add, times, score, weekly, threshold, frequency: Double
    let sessionsToTier: [Int]

    func workoutSummary() -> WorkoutSummary {
        var w = session(workout.work_sets)
        w.completionFraction = workout.full ? 1 : 0.75
        for i in 0..<workout.matched { w.sets[i].matchedPrevious = true }
        for i in 0..<workout.prs { w.sets[i].personalRecord = true }
        for _ in 0..<workout.warmup_sets {
            var set = WorkoutSet(exerciseID: "warmup")
            set.warmup = true
            w.sets.append(set)
        }
        if workout.cardio_min > 0 { w.cardio.append(segment(workout.cardio_min)) }
        if workout.interval_min > 0 { w.cardio.append(segment(workout.interval_min, intervals: true)) }
        return w
    }
}

final class GoldenTests: XCTestCase {
    private func stages() throws -> [Stage] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sim", withExtension: "json", subdirectory: "Golden"))
        return try JSONDecoder().decode([Stage].self, from: Data(contentsOf: url))
    }

    func testOriginalPythonScenarioArithmeticAndTierTimings() throws {
        let catalog = try CardCatalog()
        let empty = try deck([], [], catalog)
        let rows = try stages()
        XCTAssertEqual(rows.count, 7)
        for s in rows {
            let effort = ScoreEngine.score(s.workoutSummary(), deck: empty).base
            XCTAssertEqual(effort, s.base, s.stage)
            let single = ScoreEngine.final(base: effort, flat: s.flat, add: s.add, times: s.times)
            XCTAssertEqual(single, s.score, accuracy: 1e-8, s.stage)
            XCTAssertEqual(single * s.frequency, s.weekly, accuracy: 1e-8, s.stage)
            XCTAssertEqual(WeeklyRankLadder.v1.threshold(WeeklyRankLadder.v1.current(points: single * s.frequency)), s.threshold, s.stage)
            for (t, count) in zip(WeeklyTier.allCases, s.sessionsToTier) {
                XCTAssertGreaterThanOrEqual(WeeklyRankLadder.v1.current(points: single * Double(count)).rawValue, t.rawValue)
                if count > 0 {
                    XCTAssertLessThan(WeeklyRankLadder.v1.current(points: single * Double(count - 1)).rawValue, t.rawValue)
                }
            }
        }
    }

    func testSimulationDecksAgainstFinalizedRoster() throws {
        let catalog = try CardCatalog()
        for (offset, s) in try stages().enumerated() {
            var w = s.workoutSummary()
            switch offset {
            case 0, 1, 2:
                for i in 0..<8 { w.sets[i].equipment = .dumbbell }
                w.streakDays = 3
                w.usedSubstitute = true
                w.sets[0].region = .lower
                w.sets[0].movements = [.splitSquatOrLunge]
            case 3:
                w.start = date(2, 6)
                for i in 0..<10 {
                    w.sets[i].restOffsetSeconds = 0
                    w.sets[i].superset = true
                }
            case 4: w.cardio[0] = segment(15, .treadmill, incline: 10, bpm: 145)
            default:
                for i in 0..<12 { w.sets[i].region = .lower }
                for i in 0..<4 { w.sets[i].movements = [.squat] }
                w.sets[4].movements = [.hipThrust]
                w.sets[5].movements = [.splitSquatOrLunge]
                w.sets[1].restOffsetSeconds = 0
            }
            let d = try deck(s.deck.map(\.id), s.deck.map(\.star), catalog)
            let result = ScoreEngine.score(w, deck: d)
            let expected: Double
            switch offset {
            case 2: expected = 126_036  // #023 +1.3, #024 +1.6
            case 3: expected = 395_430  // Three blitz, ×2.5; no two-piece.
            case 4: expected = 144_614.4  // Three cardio; 0 interval minutes in FULL.
            default: expected = s.score
            }
            XCTAssertEqual(result.final, expected, accuracy: 1e-7, s.stage)
        }
    }
}
