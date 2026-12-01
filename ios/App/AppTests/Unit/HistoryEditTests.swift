// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-022: a finished workout edited or deleted from LOG. Records, the day ledger and the streak follow the edited
/// history; rewards are never taken back or given again; the journal carries the tombstone and the edit mark.
@MainActor final class HistoryEditTests: XCTestCase {
    /// A finished bench workout on November `day` with logged working sets of `kg` (one per value).
    @discardableResult
    func bench(_ gym: RulesGym, day: Int, kg: [Double], pr: [Bool]? = nil) throws -> UUID {
        let ctx = ModelContext(gym.db)
        let w = WorkoutSession(); w.name = "Upper"; w.startedAt = gym.date(day, 18)
        w.endedAt = w.startedAt.addingTimeInterval(40 * 60); w.outcome = "completed"; w.score = 500
        ctx.insert(w)
        let e = ExerciseEntry(); e.exerciseID = "0025"; e.workout = w; ctx.insert(e)
        for (i, load) in kg.enumerated() {
            let s = SetEntry(); s.position = i; s.kg = load; s.reps = 5
            s.completedAt = w.startedAt.addingTimeInterval(Double(i + 1) * 180); s.isPR = pr?[i] ?? false
            s.exercise = e; ctx.insert(s)
        }
        try ctx.save()
        return w.id
    }

    func flags(_ gym: RulesGym, _ id: UUID) throws -> [Bool] {
        let w = try XCTUnwrap(ModelContext(gym.db).fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first)
        return (w.entries?.first?.sets ?? []).sorted { $0.position < $1.position }.map(\.isPR)
    }

    func program(_ gym: RulesGym) throws -> TrainingProgramData {
        let ctx = ModelContext(gym.db)
        let user = try XCTUnwrap(gym.store.profile(ctx))
        return try gym.store.program(ctx, user.id).1
    }

    func sessions(_ gym: RulesGym) throws -> [WorkoutSession] { try ModelContext(gym.db).fetch(FetchDescriptor<WorkoutSession>()) }

    // MARK: Records

    /// A typo (700 instead of 70) made a record and robbed the next workout of its own; fixing it gives both back.
    func testRecordsAreRecomputedAfterAnEdit() throws {
        let gym = try RulesGym()
        let first = try bench(gym, day: 3, kg: [60])
        let typo = try bench(gym, day: 5, kg: [700], pr: [true])
        let next = try bench(gym, day: 9, kg: [75])
        try gym.at(10, 9)
        var draft = try XCTUnwrap(gym.store.historyWorkout(typo))
        let row = try XCTUnwrap(draft.moves.first?.rows.first)
        draft.setRow(row.id, kg: 70, reps: 5, rpe: nil)
        let outcome = try gym.store.saveHistoryEdit(draft)
        XCTAssertEqual(outcome, .init(changed: true, moved: false))
        XCTAssertEqual(try flags(gym, first), [false], "nothing earlier to beat")
        XCTAssertEqual(try flags(gym, typo), [true], "70 still beats 60")
        XCTAssertEqual(try flags(gym, next), [true], "75 is a record again")
        XCTAssertEqual(BodyRecords.heaviest(BodyRecords.bench, in: try sessions(gym)), 75)
        // The mark for the merge: the content right after the edit.
        let mark = try XCTUnwrap(program(gym).workoutEdits?[typo.uuidString])
        let saved = try XCTUnwrap(sessions(gym).first { $0.id == typo })
        XCTAssertEqual(mark.signature, GymMerge.workoutSignature(saved))
        // Saving the same draft again changes nothing.
        XCTAssertEqual(try gym.store.saveHistoryEdit(XCTUnwrap(gym.store.historyWorkout(typo))).changed, false)
    }

    func testRecordsAreRecomputedAfterADelete() throws {
        let gym = try RulesGym()
        try bench(gym, day: 3, kg: [60])
        let typo = try bench(gym, day: 5, kg: [700], pr: [true])
        let next = try bench(gym, day: 9, kg: [75, 80])
        try gym.at(10, 9)
        try gym.store.deleteHistoryWorkout(typo)
        XCTAssertFalse(try sessions(gym).contains { $0.id == typo })
        XCTAssertEqual(try flags(gym, next), [true, true], "75 beats 60, then 80 beats 75")
        XCTAssertEqual(BodyRecords.heaviest(BodyRecords.bench, in: try sessions(gym)), 80)
        XCTAssertEqual(try program(gym).deletedWorkouts, [typo.uuidString], "the tombstone for the merge")
    }

    /// Edit mode's other moves: a set added (a copy of the last), a set removed, a movement removed.
    func testAddAndRemoveSetsAndMovements() throws {
        let gym = try RulesGym()
        let id = try bench(gym, day: 3, kg: [60, 62.5, 65])
        try gym.at(4, 9)
        var draft = try XCTUnwrap(gym.store.historyWorkout(id))
        let move = try XCTUnwrap(draft.moves.first)
        draft.removeRow(move.rows[0].id)
        draft.addRow(to: move.id)
        try gym.store.saveHistoryEdit(draft)
        let rows = try XCTUnwrap(sessions(gym).first?.entries?.first?.sets).sorted { $0.position < $1.position }
        XCTAssertEqual(rows.map(\.kg), [62.5, 65, 65])
        XCTAssertEqual(rows.map(\.position), [0, 1, 2])
        XCTAssertNotNil(rows.last?.completedAt, "an added set counts as done")
        XCTAssertFalse(rows.last?.isFilledFromPlan ?? true)
        let saved = try XCTUnwrap(sessions(gym).first)
        XCTAssertEqual(try program(gym).workoutEdits?[id.uuidString]?.signature, GymMerge.workoutSignature(saved),
                       "the mark matches the saved workout, removed set and all")
        var empty = try XCTUnwrap(gym.store.historyWorkout(id))
        empty.removeMove(move.id)
        try gym.store.saveHistoryEdit(empty)
        XCTAssertEqual(try ModelContext(gym.db).fetchCount(FetchDescriptor<SetEntry>()), 0)
        XCTAssertNotEqual(try gym.ledger().kind(on: gym.day(3)), .trained, "an emptied workout is no longer a trained day")
    }

    // MARK: b34 drops and supersets

    /// A bench workout whose last set has two logged drops and a planned one never done, and a row move linked to it
    /// as a superset.
    func dropsAndPair(_ gym: RulesGym) throws -> UUID {
        let id = try bench(gym, day: 3, kg: [60, 70])
        let ctx = ModelContext(gym.db)
        let w = try XCTUnwrap(ctx.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first)
        let benchEntry = try XCTUnwrap(w.entries?.first)
        benchEntry.supersetGroup = "sg-0-1"; benchEntry.supersetRestSeconds = 90; benchEntry.supersetGapSeconds = 30
        let last = try XCTUnwrap(benchEntry.sets?.first { $0.position == 1 })
        last.drops = [SetDrop(kg: 55, reps: 8, done: true), SetDrop(kg: 45, reps: 8, done: true), SetDrop(kg: 35, reps: 8, done: false)]
        let row = ExerciseEntry(); row.exerciseID = "0027"; row.position = 1; row.workout = w
        row.supersetGroup = "sg-0-1"; row.supersetRestSeconds = 90; row.supersetGapSeconds = 30
        ctx.insert(row)
        let s = SetEntry(); s.kg = 50; s.reps = 10; s.completedAt = w.startedAt.addingTimeInterval(400); s.exercise = row
        ctx.insert(s)
        try ctx.save()
        return id
    }

    func entries(_ gym: RulesGym, _ id: UUID) throws -> [ExerciseEntry] {
        let w = try XCTUnwrap(ModelContext(gym.db).fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first)
        return (w.entries ?? []).sorted { $0.position < $1.position }
    }

    /// Editing a set's own numbers keeps its drops (logged and planned) and the superset as they were.
    func testEditingASetKeepsItsDropsAndTheSuperset() throws {
        let gym = try RulesGym()
        let id = try dropsAndPair(gym)
        try gym.at(4, 9)
        var draft = try XCTUnwrap(gym.store.historyWorkout(id))
        XCTAssertEqual(draft.moves.map(\.supersetGroup), ["sg-0-1", "sg-0-1"], "the page reads the pair")
        let row = try XCTUnwrap(draft.moves.first?.rows.last)
        XCTAssertEqual(row.drops.count, 3)
        draft.setRow(row.id, kg: 72.5, reps: 6, rpe: 9)
        draft.addRow(to: try XCTUnwrap(draft.moves.first?.id))
        try gym.store.saveHistoryEdit(draft)
        let saved = try entries(gym, id)
        let sets = (saved[0].sets ?? []).sorted { $0.position < $1.position }
        XCTAssertEqual(sets[1].kg, 72.5)
        XCTAssertEqual(sets[1].drops, [SetDrop(kg: 55, reps: 8, done: true), SetDrop(kg: 45, reps: 8, done: true),
                                       SetDrop(kg: 35, reps: 8, done: false)], "the drops ride along untouched")
        XCTAssertEqual(sets[2].drops, [], "an added set is a fresh set, without the drops of the one it copies")
        XCTAssertEqual(saved.map(\.supersetGroup), ["sg-0-1", "sg-0-1"])
        XCTAssertEqual(saved.map(\.supersetRestSeconds), [90, 90])
        XCTAssertEqual(saved.map(\.supersetGapSeconds), [30, 30])
        let workout = try XCTUnwrap(sessions(gym).first { $0.id == id })
        XCTAssertEqual(try program(gym).workoutEdits?[id.uuidString]?.signature, GymMerge.workoutSignature(workout))
    }

    /// Changing, removing and adding a drop is saved, and the merge mark covers it.
    func testChangingRemovingAndAddingDrops() throws {
        let gym = try RulesGym()
        let id = try dropsAndPair(gym)
        try gym.at(4, 9)
        var draft = try XCTUnwrap(gym.store.historyWorkout(id))
        let row = try XCTUnwrap(draft.moves.first?.rows.last)
        draft.setDrop(row: row.id, index: 0, kg: 57.5, reps: 7)
        draft.removeDrop(row: row.id, index: 1)
        try gym.store.saveHistoryEdit(draft)
        func drops() throws -> [SetDrop] {
            try XCTUnwrap(entries(gym, id).first?.sets?.first { $0.position == 1 }).drops
        }
        XCTAssertEqual(try drops(), [SetDrop(kg: 57.5, reps: 7, done: true), SetDrop(kg: 35, reps: 8, done: false)])
        let marked = try XCTUnwrap(program(gym).workoutEdits?[id.uuidString]?.signature)
        XCTAssertEqual(marked, GymMerge.workoutSignature(try XCTUnwrap(sessions(gym).first { $0.id == id })))
        var again = try XCTUnwrap(gym.store.historyWorkout(id))
        let move = try XCTUnwrap(again.moves.first)
        XCTAssertEqual(again.dropRow(of: move.id)?.id, row.id, "a new drop hangs on the last logged working set")
        again.addDrop(to: move.id, kg: 50, limit: TrainingStore.dropLimit)
        try gym.store.saveHistoryEdit(again)
        XCTAssertEqual(try drops().last, SetDrop(kg: 50, reps: 7, done: true), "the reps of the drop before it")
        XCTAssertNotEqual(try program(gym).workoutEdits?[id.uuidString]?.signature, marked, "the drops are in the signature")
    }

    /// Removing one move of a pair leaves its partner unlinked; the pair is never half-linked.
    func testRemovingAPartnerUnlinksTheOther() throws {
        let gym = try RulesGym()
        let id = try dropsAndPair(gym)
        try gym.at(4, 9)
        var draft = try XCTUnwrap(gym.store.historyWorkout(id))
        draft.removeMove(try XCTUnwrap(draft.moves.last?.id))
        try gym.store.saveHistoryEdit(draft)
        XCTAssertEqual(try entries(gym, id).map(\.supersetGroup), [nil])
    }

    // MARK: Ledger and streak

    /// The only workout of a day deleted: the day is no longer trained, the streak follows, the calendar row is open
    /// again; the longest streak (a high-water mark that unlocks icons) stays.
    func testDeletingTheOnlyWorkoutOfADay() throws {
        let gym = try RulesGym()
        let monday = try gym.train(on: 2)
        try gym.at(2, 20)
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(2)), .trained)
        XCTAssertEqual(gym.streak, 1)
        try gym.store.deleteHistoryWorkout(monday)
        XCTAssertNotEqual(try gym.ledger().kind(on: gym.day(2)), .trained)
        XCTAssertEqual(gym.streak, 0)
        XCTAssertEqual(gym.longest, 1, "the longest streak is never lowered")
        XCTAssertFalse(try gym.rows(on: 2).contains { $0.workoutID == monday }, "no calendar row points at it")
        XCTAssertEqual(try ModelContext(gym.db).fetchCount(FetchDescriptor<ActiveTrainingJournal>(
            predicate: #Predicate { $0.id == monday })), 0)
        XCTAssertNil(try program(gym).latestFinished, "no finished workout left")
        // The next day the past planned day is open again: missed, or held for the shift (pending).
        try gym.at(3, 9)
        XCTAssertTrue([.missed, .pending].contains(try gym.ledger().kind(on: gym.day(2))))
        XCTAssertEqual(gym.streak, 0)
    }

    /// A workout moved to another day: the ledger counts it there; never later than now.
    func testMovingTheDate() throws {
        let gym = try RulesGym()
        let id = try gym.train(on: 4)
        try gym.at(6, 9)
        var draft = try XCTUnwrap(gym.store.historyWorkout(id))
        let length = try XCTUnwrap(draft.length)
        draft.startedAt = gym.date(3, 7)
        let outcome = try gym.store.saveHistoryEdit(draft)
        XCTAssertTrue(outcome.moved)
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(3)), .trained)
        let saved = try XCTUnwrap(sessions(gym).first { $0.id == id })
        XCTAssertEqual(saved.endedAt?.timeIntervalSince(saved.startedAt), length, "the length is kept")
        // Into the future: clamped so it ends now.
        var future = try XCTUnwrap(gym.store.historyWorkout(id))
        future.startedAt = gym.date(9, 7)
        try gym.store.saveHistoryEdit(future)
        let clamped = try XCTUnwrap(sessions(gym).first { $0.id == id })
        XCTAssertLessThanOrEqual(try XCTUnwrap(clamped.endedAt), gym.clock.date)
    }

    // MARK: Rewards

    func testRewardsAreUntouchedByEditAndDelete() throws {
        let gym = try RulesGym()
        let id = try gym.train(on: 2)
        try gym.at(2, 20)
        func snapshot() throws -> [String] {
            let ctx = ModelContext(gym.db)
            let packs = try ctx.fetch(FetchDescriptor<CardPack>()).map { "\($0.id)/\($0.state)/\($0.source)" }.sorted()
            let receipts = try ctx.fetch(FetchDescriptor<CardSettlementReceipt>()).map { "\($0.id)/\($0.payload.count)" }.sorted()
            let owned = try ctx.fetch(FetchDescriptor<CardOwnership>()).map { "\($0.cardNumber)x\($0.copies)" }.sorted()
            let weeks = try ctx.fetch(FetchDescriptor<WeeklyScore>()).map { "\($0.weekStart)=\($0.points)" }.sorted()
            return packs + ["|"] + receipts + ["|"] + owned + ["|"] + weeks
        }
        let before = try snapshot()
        let score = try XCTUnwrap(sessions(gym).first { $0.id == id }).score
        XCTAssertFalse(try packsFor(gym, id).isEmpty, "the workout paid a pack")
        let settled = try XCTUnwrap(gym.cards.settle(workoutID: id))
        var draft = try XCTUnwrap(gym.store.historyWorkout(id))
        let row = try XCTUnwrap(draft.moves.first?.rows.first)
        draft.setRow(row.id, kg: row.kg + 200, reps: row.reps + 5, rpe: nil)
        try gym.store.saveHistoryEdit(draft)
        XCTAssertEqual(try snapshot(), before, "an edit pays nothing and takes nothing")
        let replay = try gym.cards.settle(workoutID: id)
        XCTAssertEqual(replay.packs.map(\.id), settled.packs.map(\.id), "the stored result, not a new settlement")
        XCTAssertEqual(replay.score.final, settled.score.final)
        XCTAssertEqual(try XCTUnwrap(sessions(gym).first { $0.id == id }).score, score, "the rating stays")
        try gym.store.deleteHistoryWorkout(id)
        XCTAssertEqual(try snapshot(), before, "a deletion takes nothing back")
    }

    func packsFor(_ gym: RulesGym, _ id: UUID) throws -> [CardPack] {
        try ModelContext(gym.db).fetch(FetchDescriptor<CardPack>()).filter { $0.workoutID == id }
    }

    // MARK: Apple Health is told

    func testDeleteAndMoveNotifyHealth() throws {
        let gym = try RulesGym()
        let id = try gym.train(on: 2)
        try gym.at(3, 9)
        var deleted: [UUID] = [], moved: [UUID] = []
        let centre = NotificationCenter.default
        let a = centre.addObserver(forName: .historyWorkoutDeleted, object: nil, queue: nil) { deleted.append($0.object as! UUID) }
        let b = centre.addObserver(forName: .historyWorkoutMoved, object: nil, queue: nil) { moved.append($0.object as! UUID) }
        defer { centre.removeObserver(a); centre.removeObserver(b) }
        var draft = try XCTUnwrap(gym.store.historyWorkout(id))
        let row = try XCTUnwrap(draft.moves.first?.rows.first)
        draft.setRow(row.id, kg: row.kg + 5, reps: row.reps, rpe: nil)
        try gym.store.saveHistoryEdit(draft)
        XCTAssertEqual(moved, [], "set edits never touch Health")
        var later = try XCTUnwrap(gym.store.historyWorkout(id))
        later.startedAt = later.startedAt.addingTimeInterval(-3600)
        try gym.store.saveHistoryEdit(later)
        XCTAssertEqual(moved, [id])
        try gym.store.deleteHistoryWorkout(id)
        XCTAssertEqual(deleted, [id])
    }

    /// Imported workouts are edited and deleted the same way.
    func testImportedWorkoutIsEditableAndDeletable() throws {
        let gym = try RulesGym()
        let id = try bench(gym, day: 3, kg: [100])
        let ctx = ModelContext(gym.db)
        let w = try XCTUnwrap(ctx.fetch(FetchDescriptor<WorkoutSession>()).first)
        w.outcome = importedWorkoutOutcome
        try ctx.save()
        var draft = try XCTUnwrap(gym.store.historyWorkout(id))
        XCTAssertTrue(draft.isImported)
        draft.setRow(try XCTUnwrap(draft.moves.first?.rows.first).id, kg: 90, reps: 6, rpe: 8)
        try gym.store.saveHistoryEdit(draft)
        let row = try XCTUnwrap(sessions(gym).first?.entries?.first?.sets?.first)
        XCTAssertEqual([row.kg, Double(row.reps), row.rpe ?? 0], [90, 6, 8])
        try gym.store.deleteHistoryWorkout(id)
        XCTAssertTrue(try sessions(gym).isEmpty)
    }
}

/// TASK-022: Apple Health when a past workout is deleted or moved.
@MainActor final class HealthHistoryTests: XCTestCase {
    final class Fake: WorkoutHealthStore {
        var saved: [UUID: UUID] = [:], deleted: [UUID] = [], watchSamples: Set<UUID> = [], allowed = true
        func contains(sampleID: UUID) async throws -> Bool { saved.values.contains(sampleID) }
        func savedWorkout(externalID: UUID) async throws -> UUID? { saved[externalID] }
        func save(_ plan: WorkoutWritePlan, externalID: UUID) async throws -> UUID {
            let id = UUID(); saved[externalID] = id; return id
        }
        func heartRates(from: Date, to: Date) async throws -> [Double] { [] }
        func canDeleteWorkouts() -> Bool { allowed }
        func deleteWorkout(sampleID: UUID) async throws -> Bool {
            deleted.append(sampleID)
            guard let key = saved.first(where: { $0.value == sampleID })?.key else { return false }
            saved[key] = nil
            return true
        }
        func isFromWatch(sampleID: UUID) async throws -> Bool? { watchSamples.contains(sampleID) }
    }

    struct Setup {
        let db: ModelContainer, fake: Fake, writer: HealthWriter, id: UUID
    }

    func makeSetup(written: Bool = true, unit: String = "") throws -> Setup {
        let now = Task004Cases.date("2026-11-26T12:00")
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let ctx = ModelContext(db)
        let s = WorkoutSession(); s.startedAt = now.addingTimeInterval(-3600); s.endedAt = now.addingTimeInterval(-600)
        ctx.insert(s)
        let entry = ExerciseEntry(); entry.workout = s; ctx.insert(entry)
        let set = SetEntry(); set.reps = 8; set.completedAt = s.endedAt; set.exercise = entry; ctx.insert(set)
        try ctx.save()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "healthWriteEnabled")
        let fake = Fake()
        let writer = HealthWriter(container: db, store: fake, defaults: defaults, calendar: Task004Cases.calendar, now: { now })
        if written {
            let sample = UUID()
            fake.saved[s.id] = sample
            let record = HealthObservation(); record.kind = "workoutWrite"; record.workoutID = s.id; record.sampleID = sample
            record.unit = unit
            ctx.insert(record)
            let rate = HealthObservation(); rate.kind = "avgHeartRate"; rate.workoutID = s.id; rate.value = 120
            ctx.insert(rate)
            try ctx.save()
        }
        return Setup(db: db, fake: fake, writer: writer, id: s.id)
    }

    func records(_ setup: Setup) throws -> Int {
        let id = setup.id
        return try ModelContext(setup.db).fetchCount(FetchDescriptor<HealthObservation>(predicate: #Predicate { $0.workoutID == id }))
    }

    func testPhoneWrittenSampleIsDeleted() async throws {
        let setup = try makeSetup()
        let sample = try XCTUnwrap(setup.fake.saved[setup.id])
        let origin = await setup.writer.origin(of: setup.id)
        XCTAssertEqual(origin, .phone)
        _ = await setup.writer.removeDeleted(setup.id)
        XCTAssertEqual(setup.fake.deleted, [sample])
        XCTAssertNil(setup.fake.saved[setup.id])
        XCTAssertEqual(try records(setup), 0)
    }

    func testWatchWrittenSampleStays() async throws {
        for marked in [true, false] {
            let setup = try makeSetup(unit: marked ? HealthWriter.watchWritten : "")
            if !marked { setup.fake.watchSamples.insert(try XCTUnwrap(setup.fake.saved[setup.id])) }
            let origin = await setup.writer.origin(of: setup.id)
            XCTAssertEqual(origin, .watch, "marked: \(marked)")
            _ = await setup.writer.removeDeleted(setup.id)
            XCTAssertEqual(setup.fake.deleted, [], "the phone never deletes the watch's sample")
            XCTAssertNotNil(setup.fake.saved[setup.id])
            XCTAssertEqual(try records(setup), 0, "the device's own records of the deleted workout go")
        }
    }

    func testNoPermissionSkipsSilentlyAndNothingWrittenMeansNothing() async throws {
        let blocked = try makeSetup()
        blocked.fake.allowed = false
        _ = await blocked.writer.removeDeleted(blocked.id)
        XCTAssertEqual(blocked.fake.deleted, [])
        let none = try makeSetup(written: false)
        let origin = await none.writer.origin(of: none.id)
        XCTAssertEqual(origin, .none)
        _ = await none.writer.removeDeleted(none.id)
        XCTAssertEqual(none.fake.deleted, [])
    }

    func testMovedPhoneSampleIsRewrittenAndWatchSampleIsLeft() async throws {
        let setup = try makeSetup()
        let old = try XCTUnwrap(setup.fake.saved[setup.id])
        _ = await setup.writer.rewriteMoved(setup.id)
        XCTAssertEqual(setup.fake.deleted, [old])
        let fresh = try XCTUnwrap(setup.fake.saved[setup.id])
        XCTAssertNotEqual(fresh, old, "written again under the same external id")
        let watch = try makeSetup(unit: HealthWriter.watchWritten)
        _ = await watch.writer.rewriteMoved(watch.id)
        XCTAssertEqual(watch.fake.deleted, [])
    }
}
