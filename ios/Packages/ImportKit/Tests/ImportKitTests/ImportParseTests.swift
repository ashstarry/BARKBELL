// SPDX-License-Identifier: AGPL-3.0-only
import ImportKit
import OpenGymCore
import XCTest

final class ImportParseTests: XCTestCase {
    func exercise(_ result: ImportResult, _ name: String, workout: Int = 0) throws -> ImportedExercise {
        try XCTUnwrap(result.workouts[workout].exercises.first { $0.name == name }, name)
    }

    func testQuotedNewlinesAndSeparators() throws {
        let result = try Fixture.parse(Fixture.strongOld)
        XCTAssertEqual(result.workouts.count, 2)
        let morning = result.workouts[0]
        XCTAssertEqual(morning.title, "Morning Grind")
        // A doubled quote and a comma inside a quoted cell.
        XCTAssertEqual(morning.notes, "Slept fine, felt \"ok\"")
        // A line break inside a quoted set note does not split the row; the set keeps its first line number.
        let bench = try exercise(result, "Bench Press (Barbell)")
        XCTAssertEqual(bench.sets.count, 4)
        XCTAssertEqual(bench.sets[1].note, "Paused, then\npressed")
        XCTAssertEqual(bench.sets[1].line, 3)
        XCTAssertEqual(bench.sets[2].line, 5)
        // A comma inside a quoted exercise name stays in the name.
        XCTAssertNotNil(morning.exercises.first { $0.name == "Snatch, Hang (Barbell)" })
        // Strong's duration, "1h 5m", is the workout's length.
        XCTAssertEqual(morning.end?.timeIntervalSince(morning.start), 65 * 60)
        XCTAssertEqual(result.workouts[1].end?.timeIntervalSince(result.workouts[1].start), 52 * 60)
        // Hevy writes a note's line break as the two characters \n; quoted commas in titles and notes stay.
        let hevy = try Fixture.parse(Fixture.hevyKg)
        XCTAssertEqual(hevy.workouts[0].notes, "Back, then arms")
        XCTAssertEqual(try exercise(hevy, "Lat Pulldown (Cable)").notes, ["Full stretch\nslow negative"])
        XCTAssertEqual(hevy.workouts[0].end?.timeIntervalSince(hevy.workouts[0].start), 72 * 60)
        // Wall-clock times are read in the given zone.
        var utc = Calendar(identifier: .gregorian); utc.timeZone = Fixture.utc
        XCTAssertEqual(utc.dateComponents([.year, .month, .day, .hour, .minute], from: hevy.workouts[0].start),
                       DateComponents(year: 2025, month: 3, day: 4, hour: 18, minute: 30))
    }

    func testDecimalCommaAndSemicolon() throws {
        let result = try Fixture.parse(Fixture.strongNew)
        XCTAssertEqual(result.format.separator, ";")
        XCTAssertEqual(result.workouts.count, 2)
        let bench = try exercise(result, "Bench Press (Barbell)")
        XCTAssertEqual(bench.sets.map(\.weightKg), [40, 62.5, 62.5])
        XCTAssertEqual(bench.sets.map(\.rpe), [nil, 7.5, 8])
        XCTAssertEqual(try exercise(result, "Lateral Raise (Dumbbell)").sets.first?.weightKg, 7.5)
        // Duration (sec) is the workout's length; Rest Timer rows are read and ignored; the Note row becomes the
        // exercise note, before any set notes.
        XCTAssertEqual(result.workouts[0].end?.timeIntervalSince(result.workouts[0].start), 3720)
        XCTAssertEqual(bench.notes, ["Elbows tucked"])
        XCTAssertEqual(result.workouts[0].notes, "Strong session; new belt")
        XCTAssertEqual(result.summary.ignoredRows, 2)
        XCTAssertTrue(result.summary.skipped.isEmpty)
        // Distance (meters) and Seconds on a rowing machine.
        let row = try exercise(result, "Rowing (Machine)", workout: 1)
        XCTAssertEqual(row.sets.first?.metres, 5000)
        XCTAssertEqual(row.sets.first?.seconds, 1200)
        // Spanish header names with decimal commas.
        let spanish = try Fixture.parse(Fixture.strongSpanish)
        XCTAssertEqual(spanish.workouts.first?.exercises.first?.sets.first?.weightKg, 90.5)
        XCTAssertEqual(spanish.workouts.first?.end?.timeIntervalSince(spanish.workouts[0].start), 70 * 60)
    }

    func testBodyweightAndTimedSets() throws {
        let result = try Fixture.parse(Fixture.strongOld)
        let pull = try exercise(result, "Pull Up")
        XCTAssertEqual(pull.sets.map(\.weightKg), [nil, nil])
        XCTAssertEqual(pull.sets.map(\.reps), [8, 6])
        let plank = try exercise(result, "Plank")
        XCTAssertEqual(plank.sets.first?.seconds, 60)
        XCTAssertNil(plank.sets.first?.reps)
        XCTAssertNil(plank.sets.first?.weightKg)
        // Strong's older export writes distance in the user's unit; kg users get km.
        let run = try exercise(result, "Running")
        XCTAssertEqual(run.sets.first?.metres, 5000)
        XCTAssertEqual(run.sets.first?.seconds, 1500)
        // Reps written as "5.0" are whole reps.
        XCTAssertEqual(try exercise(result, "Squat (Barbell)", workout: 1).sets.map(\.reps), [5, 5])
        // Hevy: a plank by duration_seconds, a treadmill by distance_km.
        let hevy = try Fixture.parse(Fixture.hevyKg)
        XCTAssertEqual(try exercise(hevy, "Plank").sets.first?.seconds, 75)
        XCTAssertEqual(try exercise(hevy, "Treadmill").sets.first?.metres ?? 0, 2400, accuracy: 1e-9)
        // Planned rows: the hold keeps its seconds, the runs become cardio segments.
        let plan = ImportPlanner.plan(result, fileName: "s.csv", existing: ExistingHistory(), catalogue: Fixture.catalogue)
        let morning = plan.workouts[0]
        let plankRow = try XCTUnwrap(morning.entries.first { $0.originalName == "Plank" }?.sets.first)
        XCTAssertEqual(plankRow.holdSeconds, 60)
        XCTAssertEqual(plankRow.reps, 0)
        XCTAssertEqual(morning.cardio.count, 1)
        XCTAssertEqual(morning.cardio.first?.durationSeconds, 1500)
        XCTAssertEqual(morning.cardio.first?.distanceMeters, 5000)
        XCTAssertEqual(morning.cardio.first?.speedKPH ?? 0, 12, accuracy: 1e-9)
        XCTAssertEqual(morning.cardio.first?.exerciseID, "Running")
        XCTAssertFalse(morning.entries.contains { $0.originalName == "Running" })
        let hevyPlan = ImportPlanner.plan(hevy, fileName: "h.csv", existing: ExistingHistory(), catalogue: Fixture.catalogue)
        XCTAssertEqual(hevyPlan.workouts[0].cardio.map(\.kind), ["inclineWalk"])
    }

    func testSetKinds() throws {
        let strong = try Fixture.parse(Fixture.strongOld)
        XCTAssertEqual(try exercise(strong, "Bench Press (Barbell)").sets.map(\.kind), [.warmup, .normal, .normal, .drop])
        XCTAssertEqual(try exercise(strong, "Pull Up").sets.map(\.kind), [.normal, .failure])
        XCTAssertEqual(try exercise(strong, "Pull Up").sets.last?.rpe, 10)
        let newer = try Fixture.parse(Fixture.strongNew)
        XCTAssertEqual(try exercise(newer, "Bench Press (Barbell)").sets.first?.kind, .warmup)
        let hevy = try Fixture.parse(Fixture.hevyKg)
        XCTAssertEqual(try exercise(hevy, "Lat Pulldown (Cable)").sets.map(\.kind), [.warmup, .normal, .drop])
        XCTAssertEqual(try exercise(hevy, "Hammer Curl (Dumbbell)").sets.map(\.kind), [.failure])
        XCTAssertEqual(try exercise(hevy, "Hammer Curl (Dumbbell)").sets.first?.rpe, 9.5)
        // Two exercises sharing superset 0 stay a superset; a lone superset 1 is not one.
        XCTAssertEqual(try exercise(hevy, "Bicep Curl (Cable)").supersetGroup, "0")
        XCTAssertEqual(try exercise(hevy, "Hammer Curl (Dumbbell)").supersetGroup, "0")
        XCTAssertNil(try exercise(hevy, "Zorblax Pull (Cable)").supersetGroup)
        // Written: warm-ups flagged; "to failure" is a completed set, not BARKBELL's "missed set".
        let plan = ImportPlanner.plan(hevy, fileName: "h.csv", existing: ExistingHistory(), catalogue: Fixture.catalogue)
        let rows = plan.workouts[0].entries.flatMap(\.sets)
        XCTAssertEqual(rows.filter(\.isWarmup).count, 1)
        XCTAssertFalse(rows.contains(where: \.isFailed))
        XCTAssertEqual(rows.filter { $0.kind == .failure }.count, 1)
    }

    func testBadRowsAreSkippedNotFatal() throws {
        let result = try Fixture.parse(Fixture.strongBad)
        XCTAssertEqual(result.workouts.count, 1)
        XCTAssertEqual(result.workouts[0].exercises.first?.sets.map(\.weightKg), [80, 82.5])
        let s = result.summary
        XCTAssertEqual(s.skipped.count, 11)
        XCTAssertEqual(s.skippedByReason, [.badDate: 2, .futureDate: 1, .missingExercise: 1, .badNumber: 3, .outOfRange: 2,
                                           .nothingMeasured: 2])
        XCTAssertEqual(s.skipped.map(\.line), [3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14])
        XCTAssertEqual(s.skipped.first?.detail, "not-a-date")
        // A file of nothing but bad rows is still not an error: it imports nothing and says why.
        let allBad = "Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE\nnope,X,1h,Squat,1,1,1,0,0,,,"
        let empty = try Fixture.parse(allBad)
        XCTAssertEqual(empty.workouts.count, 0)
        XCTAssertEqual(empty.summary.skippedByReason[.badDate], 1)
        // An unterminated quote ends at the end of the file instead of crashing.
        XCTAssertNoThrow(try Fixture.parse(Fixture.hevyLb + "\n\"Upper,\"1 Jun 2025"))
    }
}
