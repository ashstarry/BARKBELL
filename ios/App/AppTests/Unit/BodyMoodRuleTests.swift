// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-026 (docs/02 §5.52): the BODY figure counts only real workouts — a one-minute quit, a workout ended feeling
/// unwell and an empty workout never earn the praise figure.
@MainActor final class BodyMoodRuleTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_651_200)
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    private func workout(_ ctx: ModelContext, daysAgo: Int, outcome: String, exercise: String? = "0025", done: Bool = true,
                         filled: Bool = false, cardio: Int = 0) -> WorkoutSession {
        let session = WorkoutSession()
        session.startedAt = now.addingTimeInterval(Double(-daysAgo) * 86_400)
        session.endedAt = session.startedAt.addingTimeInterval(60)
        session.outcome = outcome
        ctx.insert(session)
        if let exercise {
            let entry = ExerciseEntry(); entry.exerciseID = exercise; entry.workout = session; ctx.insert(entry)
            let row = SetEntry(); row.kg = 60; row.reps = 8; row.exercise = entry
            row.completedAt = done ? session.startedAt : nil
            row.isFilledFromPlan = filled
            ctx.insert(row)
        }
        if cardio > 0 {
            let segment = CardioSegment(); segment.durationSeconds = cardio; segment.workout = session; ctx.insert(segment)
        }
        return session
    }

    private func mood(_ sessions: [WorkoutSession]) -> BodyModel.Mood {
        let parts = ["0025": "chest", "0043": "upper legs"]
        return BodyMoodRule.resolve(sessions: sessions, now: now, calendar: calendar) { parts[$0] }.0
    }

    func testQuitUnwellAndEmptyWorkoutsDoNotCount() throws {
        let ctx = ModelContext(try BarkbellStore.makeContainer(inMemory: true))
        // The founder's case: one workout quit after a minute → still the fresh start, not praise.
        XCTAssertEqual(mood([workout(ctx, daysAgo: 0, outcome: "abandoned")]), .fresh)
        XCTAssertEqual(mood([workout(ctx, daysAgo: 0, outcome: "unwell")]), .fresh)
        XCTAssertEqual(mood([workout(ctx, daysAgo: 0, outcome: "completed", exercise: nil)]), .fresh, "empty")
        XCTAssertEqual(mood([workout(ctx, daysAgo: 0, outcome: "completed", done: false)]), .fresh, "nothing logged")
        XCTAssertEqual(mood([workout(ctx, daysAgo: 0, outcome: "completed", filled: true)]), .fresh, "only filled sets")
        // A real workout counts; cardio alone counts too.
        XCTAssertEqual(mood([workout(ctx, daysAgo: 0, outcome: "completed")]), .praise)
        XCTAssertEqual(mood([workout(ctx, daysAgo: 0, outcome: "completed", exercise: nil, cardio: 1_200)]), .praise)
        // A quit today does not hide two idle weeks behind it.
        let old = workout(ctx, daysAgo: 20, outcome: "completed", exercise: "0043")
        XCTAssertEqual(mood([old, workout(ctx, daysAgo: 0, outcome: "abandoned")]), .vacation)
    }

    private func figure(_ sessions: [WorkoutSession], cardioGoal: Int = 0) -> BodyModel.Mood {
        let parts = ["0025": "chest", "0043": "upper legs"]
        return BodyMoodRule.figure(sessions: sessions, now: now, calendar: calendar, cardioGoal: cardioGoal) { parts[$0] }.0
    }

    /// docs/02 §5.53: the praise picture follows what the training looked like; a tease from the older rule stands.
    func testThePraisePictureFollowsTheTraining() throws {
        let ctx = ModelContext(try BarkbellStore.makeContainer(inMemory: true))
        func done(_ daysAgo: Int, _ exercise: String? = "0025", cardio: Int = 0) -> WorkoutSession {
            workout(ctx, daysAgo: daysAgo, outcome: "completed", exercise: exercise, cardio: cardio)
        }
        XCTAssertEqual(figure([done(0, "0043")]), .legsDone)
        XCTAssertEqual(figure([done(1)]), .upperDone, "yesterday still shows")
        XCTAssertEqual(figure([done(0, nil, cardio: 1_200)]), .cardioDone)
        let best = done(0)
        best.entries?.first?.sets?.first?.isPR = true
        XCTAssertEqual(figure([done(3, "0043"), best]), .record)
        // Two days on, the picture is the general one again: the classic, or on a roll with four days in the week.
        XCTAssertEqual(figure([done(4, "0043"), done(2)]), .praise)
        XCTAssertEqual(figure([done(6, "0043"), done(5), done(3, "0043"), done(2)]), .onARoll)
        // Cardio in the plan and none for two weeks: the dusty treadmill, unless there is no cardio in the plan.
        let lifting = [done(16, "0043"), done(9), done(5, "0043"), done(2)]
        XCTAssertEqual(figure(lifting, cardioGoal: 40), .cardioDusty)
        XCTAssertEqual(figure(lifting, cardioGoal: 0), .praise)
        // A tease from the older rule stands: legs untouched for nine days, even with a workout today.
        XCTAssertEqual(figure([done(9, "0043"), done(0)]), .asleep)
        XCTAssertEqual(figure([workout(ctx, daysAgo: 0, outcome: "abandoned")]), .fresh)
    }
}
