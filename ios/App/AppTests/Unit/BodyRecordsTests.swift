// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import ImportKit
import OpenGymCore
import SwiftData
import XCTest

@testable import BARKBELL

/// FIXLIST-001 item 10: the BODY tab's heaviest lifts.
@MainActor final class BodyRecordsTests: XCTestCase {
    func testBodyRecordsUseImportedButNotFilledSets() throws {
        let container = try BarkbellStore.makeContainer(inMemory: true)
        let ctx = ModelContext(container)
        let profile = UserProfile(); profile.weightUnit = "kg"; ctx.insert(profile); try ctx.save()
        // A Strong history: bench 100 kg, squat 140 kg, imported through the real service.
        let csv = """
        Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
        2026-10-04 07:12:45,"A",1h,"Bench Press (Barbell)",1,100,5,0,0,,,
        2026-10-04 07:12:45,"A",1h,"Squat (Barbell)",1,140,3,0,0,,,
        """
        let service = HistoryImportService(container: container, catalogue: try ExerciseCatalogue(),
                                           now: { Date(timeIntervalSince1970: 1_795_651_200) }, timeZone: TimeZone(identifier: "UTC")!)
        let preview = try service.preview(data: Data(csv.utf8), fileName: "strong.csv", assumedUnit: .kg)
        XCTAssertEqual(Set(preview.summary.matched.map(\.name)), ["Bench Press (Barbell)", "Squat (Barbell)"])
        XCTAssertNotNil(try service.confirm(preview))

        // A workout finished in BARKBELL: bench logged at 90, a set filled from the plan at 120, an open row at 130,
        // a failed set at 110 and a warm-up at 150 — only the 90 is a real lift.
        let workout = WorkoutSession()
        workout.startedAt = Date(timeIntervalSince1970: 1_795_000_000)
        workout.endedAt = workout.startedAt.addingTimeInterval(3600)
        workout.outcome = "completed"
        ctx.insert(workout)
        let entry = ExerciseEntry(); entry.exerciseID = "0025"; entry.workout = workout; ctx.insert(entry)
        func set(_ kg: Double, _ position: Int, done: Bool = true, filled: Bool = false, failed: Bool = false, warm: Bool = false) {
            let row = SetEntry()
            row.position = position; row.kg = kg; row.reps = 5; row.exercise = entry
            row.completedAt = done ? workout.startedAt.addingTimeInterval(Double(position) * 120) : nil
            row.isFilledFromPlan = filled; row.isFailed = failed; row.isWarmup = warm
            ctx.insert(row)
        }
        set(150, 0, warm: true)
        set(90, 1)
        set(110, 2, failed: true)
        set(120, 3, filled: true)
        set(130, 4, done: false)
        // A live (unfinished) workout does not count yet.
        let live = WorkoutSession(); ctx.insert(live)
        let liveEntry = ExerciseEntry(); liveEntry.exerciseID = "0025"; liveEntry.workout = live; ctx.insert(liveEntry)
        let liveRow = SetEntry(); liveRow.kg = 200; liveRow.reps = 1; liveRow.completedAt = .now; liveRow.exercise = liveEntry
        ctx.insert(liveRow)
        try ctx.save()

        let sessions = try ModelContext(container).fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(sessions.filter(\.isImported).count, 1)
        XCTAssertEqual(BodyRecords.heaviest(BodyRecords.bench, in: sessions), 100, "the imported 100 beats the logged 90")
        XCTAssertEqual(BodyRecords.heaviest(BodyRecords.squat, in: sessions), 140)
        XCTAssertNil(BodyRecords.heaviest(BodyRecords.deadlift, in: sessions))
        // Without the import, the logged 90 is the record (not the filled 120 or the open 130).
        XCTAssertEqual(BodyRecords.heaviest(BodyRecords.bench, in: sessions.filter { !$0.isImported }), 90)
    }
}
