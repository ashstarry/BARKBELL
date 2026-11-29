// SPDX-License-Identifier: AGPL-3.0-only
// openGym plates.js, warmup-ramp.js, forgotten-workout.js and progression.js @ e4a68a94
import Foundation
import OpenGymCore
import XCTest

final class WorkoutIntegrationTests: XCTestCase {
    func testLoggedSetFeedsSharingTheSameSessionWithRemindersAndProgression() throws {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let completion = start.addingTimeInterval(300)
        let unit = MassUnit.lb
        let target = ProgressionTarget(exerciseID: "0025", sets: 1, reps: 5, weight: .pounds(135), policy: .linear)
        let row = WorkoutSetRecord(
            repetitions: 5, load: .kilograms(135 * 0.45359237), recordingUnit: unit,
            completedAt: completion)
        let entry = ActiveExerciseEntry(exerciseID: "0025", sets: [row], target: target, recordingUnit: unit)
        let session = ActiveExerciseSession(id: "session", startedAt: start, entries: [entry])
        XCTAssertEqual(
            ForgottenWorkout.reminder(for: session, now: completion.addingTimeInterval(60)),
            .active(askAt: completion.addingTimeInterval(45 * 60)))
        let askAt = completion.addingTimeInterval(45 * 60)
        XCTAssertEqual(
            ForgottenWorkout.reminder(for: session, now: askAt),
            .ask(askAt: askAt, deadline: askAt.addingTimeInterval(5 * 60), notifyNow: true))
        XCTAssertEqual(
            ForgottenWorkout.reminder(for: session, now: askAt.addingTimeInterval(5 * 60), askedAt: askAt),
            .finish(reason: .idle, endAt: completion.addingTimeInterval(90)))
        let rules = try TrainingRules(year: 2026)
        let history = TrainingHistory(unit: unit, workouts: [session.record])
        XCTAssertEqual(try rules.prescription(for: target, history: history).weight, .pounds(140))
    }

    func testWarmupsAndPlatesUseTheSameGym() throws {
        let squat = try XCTUnwrap(ExerciseCatalogue()["0043"]?.movement)
        let profile = LoadingProfile(record: ["unit": "kg", "warmupAuto": "all", "plates": ["kg": ["20": 1, "5": 1]]])
        let rows = try XCTUnwrap(profile.warmups(for: squat, slot: [:], rows: [["w": 70, "r": 5]]))
        XCTAssertEqual(rows.compactMap { $0["w"] }, [20, 30])
        XCTAssertEqual(
            profile.calculator.row(kind: profile.kind(for: squat), total: .kilograms(30), base: .kilograms(20))?.stack
                .plates,
            [.kilograms(5)])
    }
}
