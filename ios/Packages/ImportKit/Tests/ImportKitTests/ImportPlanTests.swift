// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import ImportKit
import OpenGymCore
import SwiftData
import XCTest

final class ImportPlanTests: XCTestCase {
    func count<T: PersistentModel>(_ type: T.Type, _ container: ModelContainer) throws -> Int {
        try ModelContext(container).fetchCount(FetchDescriptor<T>())
    }

    func sessions(_ container: ModelContainer) throws -> [WorkoutSession] {
        try ModelContext(container).fetch(FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt)]))
    }

    /// A workout logged in BARKBELL on 5 March 2025, 18:00-19:00 UTC, with one bench set of 70 kg.
    func addNative(_ container: ModelContainer, day: Int = 5, kg: Double = 70) throws -> UUID {
        let ctx = ModelContext(container)
        var utc = Calendar(identifier: .gregorian); utc.timeZone = Fixture.utc
        let start = utc.date(from: DateComponents(year: 2025, month: 3, day: day, hour: 18))!
        let s = WorkoutSession(); s.startedAt = start; s.endedAt = start.addingTimeInterval(3600); s.outcome = "completed"
        s.score = 40; s.completionFraction = 1; s.lockedCardNumbers = [1, 2, 3]
        ctx.insert(s)
        let e = ExerciseEntry(); e.exerciseID = "0025"; e.workout = s; ctx.insert(e)
        let set = SetEntry(); set.kg = kg; set.reps = 5; set.completedAt = start.addingTimeInterval(600); set.exercise = e; ctx.insert(set)
        try ctx.save()
        return s.id
    }

    func testImportedWorkoutsPayNothing() throws {
        let container = try Fixture.store()
        try Fixture.importInto(container, Fixture.hevyKg)
        try Fixture.importInto(container, Fixture.strongOld)
        let all = try sessions(container)
        XCTAssertEqual(all.count, 4)
        for s in all {
            XCTAssertTrue(s.isImported)
            XCTAssertEqual(s.outcome, importedWorkoutOutcome)
            XCTAssertNotNil(s.endedAt, "finished, so history and previous best read it")
            XCTAssertEqual(s.score, 0)
            XCTAssertEqual(s.completionFraction, 0, "the monthly reward counts only completionFraction >= 1")
            XCTAssertTrue(s.lockedCardNumbers.isEmpty)
            XCTAssertNil(s.routineID)
            XCTAssertTrue((s.entries ?? []).flatMap { $0.sets ?? [] }.allSatisfy { $0.completedAt != nil })
        }
        // Nothing that pays, ranks, counts attendance or reaches Apple Health was written.
        XCTAssertEqual(try count(CardPack.self, container), 0)
        XCTAssertEqual(try count(CardPackReceipt.self, container), 0)
        XCTAssertEqual(try count(CardSettlementReceipt.self, container), 0)
        XCTAssertEqual(try count(CardRewardJournal.self, container), 0)
        XCTAssertEqual(try count(CardOwnership.self, container), 0)
        XCTAssertEqual(try count(WeeklyScore.self, container), 0)
        XCTAssertEqual(try count(StreakState.self, container), 0)
        XCTAssertEqual(try count(PlannedWorkout.self, container), 0)
        XCTAssertEqual(try count(HealthObservation.self, container), 0)
        XCTAssertEqual(try count(ImportBatchRecord.self, container), 2)
        // Stored history does count for records: later sets above earlier ones are flagged, and the store reports
        // the bests a new workout's "previous best" reads.
        let history = try ImportWriter.existingHistory(in: ModelContext(container))
        XCTAssertEqual(history.bests["0025"]?.map(\.kg).max(), 82.5)
        XCTAssertTrue(history.loggedWorkouts.isEmpty, "imported workouts are not logged-in-BARKBELL workouts")
        let squat = try XCTUnwrap(all.first { $0.name == "Leg Day" }?.entries?.first { $0.exerciseID == "0043" })
        let flags = (squat.sets ?? []).sorted { $0.position < $1.position }.map(\.isPR)
        // Hevy's 100 kg squat that morning is the best to beat: 100 ties it, 105 is a record.
        XCTAssertEqual(flags, [false, true])
        // Lengths: known when the file says; unknown (not "1 min") for Strong's 2019 layout without Duration.
        XCTAssertEqual(all.first { $0.name == "Pull Day" }?.knownDuration, 72 * 60)
        let noLength = "Date,Workout Name,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE\n2019-10-14 13:32:50,\"Midday\",\"Squat (Barbell)\",1,85.0,5,0,0,\"\",\"\","
        try Fixture.importInto(container, noLength)
        let midday = try XCTUnwrap(try sessions(container).first { $0.name == "Midday" })
        XCTAssertEqual(midday.endedAt, midday.startedAt)
        XCTAssertNil(midday.knownDuration)
    }

    func testSameFileTwiceAddsNothing() throws {
        let container = try Fixture.store()
        let first = try Fixture.importInto(container, Fixture.strongNew)
        XCTAssertEqual(first.workouts.count, 2)
        let sets = try count(SetEntry.self, container)
        let second = try Fixture.importInto(container, Fixture.strongNew)
        XCTAssertEqual(second.workouts.count, 0)
        XCTAssertEqual(second.alreadyImported.count, 2)
        XCTAssertEqual(try count(WorkoutSession.self, container), 2)
        XCTAssertEqual(try count(SetEntry.self, container), sets)
        XCTAssertEqual(try count(ImportBatchRecord.self, container), 1, "an import that adds nothing leaves no batch")
        // Applying one stale plan twice is caught at write time too.
        let other = try Fixture.store()
        let ctx = ModelContext(other)
        let plan = ImportPlanner.plan(try Fixture.parse(Fixture.hevyKg), fileName: "h.csv",
                                      existing: try ImportWriter.existingHistory(in: ctx), catalogue: Fixture.catalogue)
        XCTAssertNotNil(try ImportWriter.apply(plan, in: ctx))
        XCTAssertNil(try ImportWriter.apply(plan, in: ctx))
        XCTAssertEqual(try count(WorkoutSession.self, other), 2)
        // The key is the start minute: Strong's seconds and a different title do not make a new workout.
        let retitled = Fixture.strongNew.replacingOccurrences(of: "\"Push A\"", with: "\"Push (renamed)\"")
            .replacingOccurrences(of: "09:30:00", with: "09:30:41")
        XCTAssertEqual(try Fixture.importInto(container, retitled).workouts.count, 0)
    }

    /// TASK-028 B3: workouts starting before `keepFrom` are left out and counted; the rest import as before.
    func testHistoryOlderThanKeepFromIsLeftOut() throws {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = Fixture.utc
        let keepFrom = utc.date(from: DateComponents(year: 2025, month: 3, day: 3))!
        let plan = ImportPlanner.plan(try Fixture.parse(Fixture.hevyDays([1, 2, 3, 4])), fileName: "h.csv",
                                      existing: ExistingHistory(), catalogue: Fixture.catalogue, keepFrom: keepFrom)
        XCTAssertEqual(plan.workouts.map(\.name), ["Day 3", "Day 4"])
        XCTAssertEqual(plan.tooOld.count, 2)
        XCTAssertEqual(ImportPlanner.plan(try Fixture.parse(Fixture.hevyDays([1, 2])), fileName: "h.csv",
                                          existing: ExistingHistory(), catalogue: Fixture.catalogue).tooOld, [])
    }

    func testOverlappingFilesMerge() throws {
        let container = try Fixture.store()
        let native = try addNative(container, day: 5)
        // March: first export 1-3, later export 2-6. The 5th falls inside a workout logged in BARKBELL.
        let a = try Fixture.importInto(container, Fixture.hevyDays([1, 2, 3]), name: "march.csv")
        let b = try Fixture.importInto(container, Fixture.hevyDays([2, 3, 4, 5, 6]), name: "march-later.csv")
        XCTAssertEqual(a.workouts.count, 3)
        XCTAssertEqual(b.workouts.map(\.name), ["Day 4", "Day 6"])
        XCTAssertEqual(b.alreadyImported.count, 2)
        XCTAssertEqual(b.overlapsLogged.count, 1)
        let all = try sessions(container)
        XCTAssertEqual(all.filter(\.isImported).map(\.name), ["Day 1", "Day 2", "Day 3", "Day 4", "Day 6"])
        XCTAssertEqual(all.filter { !$0.isImported }.map(\.id), [native])
        let batches = try ImportWriter.batches(in: ModelContext(container))
        XCTAssertEqual(batches.map(\.workoutCount).sorted(), [2, 3])
        XCTAssertEqual(Set(batches.map(\.fileName)), ["march.csv", "march-later.csv"])
        // Records run through the merged history in date order, the native 70 kg included.
        let pr = all.filter(\.isImported).map { ($0.entries?.first?.sets?.first?.isPR ?? false) }
        // 61 (first ever), 62, 63, 64 are records; 66 on the 6th is not, the native 70 kg on the 5th stands.
        XCTAssertEqual(pr, [false, true, true, true, false])
    }

    func testUndoRemovesExactlyTheBatch() throws {
        let container = try Fixture.store()
        let native = try addNative(container, day: 20)
        try Fixture.importInto(container, Fixture.hevyDays([1, 2]), name: "a.csv")
        try Fixture.importInto(container, Fixture.strongNew, name: "b.csv")
        let ctx = ModelContext(container)
        let batches = try ImportWriter.batches(in: ctx)
        XCTAssertEqual(batches.count, 2)
        let a = try XCTUnwrap(batches.first { $0.fileName == "a.csv" })
        let setsBefore = try count(SetEntry.self, container)
        XCTAssertEqual(try ImportWriter.undo(batch: a.id, in: ctx), 2)
        let left = try sessions(container)
        XCTAssertEqual(left.filter { !$0.isImported }.map(\.id), [native])
        XCTAssertEqual(left.filter(\.isImported).map(\.name), ["Push A", "Cardio"])
        XCTAssertEqual(try count(SetEntry.self, container), setsBefore - 2, "the batch's entries and sets cascade away")
        XCTAssertEqual(try ImportWriter.batches(in: ctx).map(\.fileName), ["b.csv"])
        XCTAssertEqual(try ImportWriter.undo(batch: a.id, in: ctx), 0, "undo twice is harmless")
        // After undo the same file can come back.
        XCTAssertEqual(try Fixture.importInto(container, Fixture.hevyDays([1, 2])).workouts.count, 2)
        // Hold seconds and workout notes are read back per batch.
        try Fixture.importInto(container, Fixture.strongOld)
        XCTAssertEqual(Array(try ImportLedger.holdSeconds(in: ctx).values), [60])
        XCTAssertTrue(try ImportLedger.workoutNotes(in: ctx).values.contains("Strong session; new belt"))
    }

    func testUndoRestoresRecordsOnLoggedWorkouts() throws {
        let container = try Fixture.store()
        // An import with an 80 kg bench on 1 March, then workouts logged in BARKBELL judged against it.
        try Fixture.importInto(container, Fixture.hevyDays([1]).replacingOccurrences(of: ",61,5,", with: ",80,5,"))
        let ctx = ModelContext(container)
        func native(day: Int, kg: [Double], pr: [Bool], filled: [Bool]? = nil) throws -> WorkoutSession {
            var utc = Calendar(identifier: .gregorian); utc.timeZone = Fixture.utc
            let start = utc.date(from: DateComponents(year: 2025, month: 3, day: day, hour: 18))!
            let s = WorkoutSession(); s.startedAt = start; s.endedAt = start.addingTimeInterval(3600); s.outcome = "completed"
            ctx.insert(s)
            let e = ExerciseEntry(); e.exerciseID = "0025"; e.workout = s; ctx.insert(e)
            for (i, w) in kg.enumerated() {
                let set = SetEntry(); set.position = i; set.kg = w; set.reps = 5; set.isPR = pr[i]
                set.isFilledFromPlan = filled?[i] ?? false
                set.completedAt = start.addingTimeInterval(Double(i + 1) * 300); set.exercise = e; ctx.insert(set)
            }
            return s
        }
        let first = try native(day: 5, kg: [60], pr: [false])        // first native: nothing earlier but the import
        let second = try native(day: 10, kg: [70, 75], pr: [false, false]) // blocked by the imported 80 kg
        let filled = try native(day: 12, kg: [90], pr: [false], filled: [true])
        let lighter = try native(day: 14, kg: [95], pr: [false])     // a train-lighter day: never a record
        let earned = try native(day: 16, kg: [85], pr: [true])        // already a record when logged: stays one
        try ctx.save()
        let batch = try XCTUnwrap(ImportWriter.batches(in: ctx).first)
        XCTAssertEqual(try ImportWriter.undo(batch: batch.id, in: ctx) { $0.id != lighter.id }, 1)
        func flags(_ s: WorkoutSession) -> [Bool] {
            (s.entries?.first?.sets ?? []).sorted { $0.position < $1.position }.map(\.isPR)
        }
        let fresh = ModelContext(container)
        func reload(_ s: WorkoutSession) throws -> WorkoutSession {
            let id = s.id
            return try XCTUnwrap(fresh.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first)
        }
        XCTAssertEqual(flags(try reload(first)), [false], "the first set left has nothing to beat")
        XCTAssertEqual(flags(try reload(second)), [true, true], "70 beats 60, 75 beats 70 once the 80 is gone")
        XCTAssertEqual(flags(try reload(filled)), [false], "filled from the plan: never a record, never the bar")
        XCTAssertEqual(flags(try reload(lighter)), [false])
        XCTAssertEqual(flags(try reload(earned)), [true])
        XCTAssertEqual(try ImportWriter.restoreRecords(in: fresh) { $0.id != lighter.id }, 0, "idempotent")
    }

    func testUnitsConvertedOnce() throws {
        let pounds = try Fixture.parse(Fixture.strongNewLb)
        let bench = try XCTUnwrap(pounds.workouts.first?.exercises.first)
        // The app's own exact conversion (OpenGymCore Mass, as the logger uses), no extra rounding.
        XCTAssertEqual(bench.sets.map(\.weightKg), [Mass(135, unit: .lb).kilograms, Mass(185.5, unit: .lb).kilograms])
        let container = try Fixture.store()
        try Fixture.importInto(container, Fixture.strongNewLb)
        let stored = try ModelContext(container).fetch(FetchDescriptor<SetEntry>()).sorted { $0.position < $1.position }
        XCTAssertEqual(stored.map(\.kg), bench.sets.compactMap(\.weightKg), "written as parsed, not converted again")
        XCTAssertEqual(Mass.kilograms(stored[0].kg).value(in: .lb), 135, accuracy: 1e-9)
        XCTAssertEqual(Mass.kilograms(stored[1].kg).value(in: .lb), 185.5, accuracy: 1e-9)
        // Hevy pounds and miles.
        let hevy = try Fixture.parse(Fixture.hevyLb)
        XCTAssertEqual(hevy.summary.weightUnit, .lb)
        XCTAssertEqual(hevy.workouts[0].exercises[0].sets[0].weightKg, Mass(135, unit: .lb).kilograms)
        XCTAssertEqual(hevy.workouts[0].exercises[1].sets[0].metres ?? 0, 3.1 * 1609.344, accuracy: 1e-9)
        // Kilogram files are untouched; an assumed unit applies to Strong's older export only.
        XCTAssertEqual(try Fixture.parse(Fixture.hevyKg, unit: .lb).workouts[1].exercises[0].sets[0].weightKg, 100)
        let assumed = try Fixture.parse(Fixture.strongOld, unit: .lb)
        XCTAssertTrue(assumed.summary.weightUnitAssumed)
        XCTAssertEqual(assumed.workouts[1].exercises[0].sets[0].weightKg, Mass(100, unit: .lb).kilograms)
        XCTAssertEqual(assumed.workouts[0].exercises.first { $0.name == "Running" }?.sets[0].metres ?? 0, 5 * 1609.344, accuracy: 1e-9)
    }
}
