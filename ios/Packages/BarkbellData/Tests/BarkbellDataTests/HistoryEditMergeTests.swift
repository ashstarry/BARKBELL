// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftData
import XCTest
@testable import BarkbellData

/// TASK-022: a deleted or edited workout never comes back from an older copy (another device, a restored backup, a
/// safety copy). Deletions are tombstones in the programme journal (`deletedWorkouts`), edits carry a mark with the
/// content signature right after the edit (`workoutEdits`), the way the journal already carries shields and excused days.
final class HistoryEditMergeTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }()
    let monday = Date(timeIntervalSince1970: 1_795_420_800)  // Mon 23 Nov 2026 08:00 UTC

    struct Fixed: RandomNumberGenerator {
        var state: UInt64 = 11
        mutating func next() -> UInt64 { state &+= 0x9E37_79B9_7F4A_7C15; return state }
    }

    func merge(_ container: ModelContainer) throws -> GymMergeReport {
        var random = Fixed()
        return try GymMerge.run(in: container, now: monday.addingTimeInterval(86_400 * 3), calendar: calendar, random: &random)
    }

    // MARK: fixtures

    @discardableResult
    func gym(_ c: ModelContext, program: [String: Any] = [:]) throws -> UserProfile {
        let p = UserProfile(); p.pactSignedAt = monday.addingTimeInterval(-86_400 * 30); p.coachID = "mack"
        c.insert(p)
        var payload: [String: Any] = ["rotation": [:], "timedSlots": [], "remaining": 0, "goal": "build", "notes": [:]]
        for (key, value) in program { payload[key] = value }
        let journal = TrainingProgramJournal(); journal.id = p.id
        journal.payload = try JSONSerialization.data(withJSONObject: payload)
        c.insert(journal)
        return p
    }

    /// One finished bench workout with three sets; `copyOf` gives every row the same ids as that workout's.
    @discardableResult
    func workout(_ c: ModelContext, id: UUID, copyOf original: WorkoutSession? = nil) -> WorkoutSession {
        let w = WorkoutSession(); w.id = id; w.name = "Upper"; w.startedAt = monday
        w.endedAt = monday.addingTimeInterval(50 * 60); w.outcome = "completed"; w.score = 900
        c.insert(w)
        let e = ExerciseEntry(); e.exerciseID = "0025"; e.workout = w; c.insert(e)
        if let source = original?.entries?.first { e.id = source.id }
        let sources = (original?.entries?.first?.sets ?? []).sorted { $0.position < $1.position }
        for i in 0..<3 {
            let s = SetEntry(); s.position = i; s.kg = 60; s.reps = 8; s.completedAt = monday.addingTimeInterval(Double(i) * 120)
            if sources.indices.contains(i) { s.id = sources[i].id }
            s.exercise = e; c.insert(s)
        }
        return w
    }

    func setProgram(_ c: ModelContext, _ edit: (inout [String: Any]) -> Void) throws {
        let row = try XCTUnwrap(c.fetch(FetchDescriptor<TrainingProgramJournal>()).first)
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: row.payload) as? [String: Any])
        edit(&payload)
        row.payload = try JSONSerialization.data(withJSONObject: payload)
    }

    // MARK: delete

    /// Deleted here (tombstone written), then an older copy of the same workout arrives (a device that had not seen
    /// the deletion, a restored backup): the merge removes it again, with its journal and its calendar link; the
    /// packs and receipts it earned stay.
    func testDeleteThenMergeWithAnOlderCopy() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        try gym(c)
        let id = UUID()
        let original = workout(c, id: id)
        let journal = ActiveTrainingJournal(); journal.id = id; journal.payload = Data("{}".utf8); c.insert(journal)
        let day = PlannedWorkout(); day.day = monday; day.status = "completed"; day.workoutID = id; c.insert(day)
        let pack = CardPack(); pack.workoutID = id; pack.source = "workout"; pack.state = "opened"; c.insert(pack)
        let receipt = CardSettlementReceipt(); receipt.id = id; receipt.payload = Data("{}".utf8); c.insert(receipt)
        try c.save()

        // The user deletes it: the row goes and the journal remembers it.
        c.delete(original)
        try setProgram(c) { $0["deletedWorkouts"] = [id.uuidString] }
        try c.save()
        XCTAssertEqual(try merge(store).removedDeleted, 0, "nothing to remove yet")

        // An older copy comes back as records of its own (a device that had not seen the deletion; the mirror keeps
        // record identity apart from the row id): the workout with its sets, its journal, the calendar link.
        let old = ModelContext(store)
        workout(old, id: id)
        let oldJournal = ActiveTrainingJournal(); oldJournal.id = id; oldJournal.payload = Data("{}".utf8); old.insert(oldJournal)
        try XCTUnwrap(old.fetch(FetchDescriptor<PlannedWorkout>()).first).workoutID = id
        try old.save()
        XCTAssertEqual(try ModelContext(store).fetchCount(FetchDescriptor<WorkoutSession>()), 1, "the older copy is in")
        let report = try merge(store)
        XCTAssertEqual(report.removedDeleted, 1)
        let fresh = ModelContext(store)
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<WorkoutSession>()), 0)
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<SetEntry>()), 0, "its sets went with it")
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<ActiveTrainingJournal>()), 0, "its workout journal too")
        let row = try XCTUnwrap(fresh.fetch(FetchDescriptor<PlannedWorkout>()).first)
        XCTAssertNil(row.workoutID, "the calendar row forgets it")
        XCTAssertEqual(row.status, "planned", "open again; the app's day ledger settles it")
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<CardPack>()), 1, "rewards are never taken back")
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<CardSettlementReceipt>()), 1)
        XCTAssertFalse(try merge(store).changed, "a second run changes nothing")
    }

    /// The deletion crosses devices through the mirror; a device that pushes the old workout again later (it had it
    /// from an earlier restore under a second record) loses it at its next merge.
    func testDeleteCrossesDevicesAndAStaleRecordIsRemoved() throws {
        let cloud = CloudRemoteSimulator()
        let phone = try BarkbellStore.makeContainer(inMemory: true)
        let pad = try BarkbellStore.makeContainer(inMemory: true)
        let a = cloud.device(phone), b = cloud.device(pad)
        let c = ModelContext(phone)
        try gym(c)
        let id = UUID()
        workout(c, id: id)
        try c.save()
        try cloud.sync(a)
        try cloud.sync(b)
        XCTAssertEqual(try ModelContext(pad).fetchCount(FetchDescriptor<WorkoutSession>()), 1)
        // The pad also holds a second record of the same workout (a backup restored there before the sync).
        let stale = ModelContext(pad)
        let first = try XCTUnwrap(stale.fetch(FetchDescriptor<WorkoutSession>()).first)
        workout(stale, id: id, copyOf: first)
        try stale.save()
        try cloud.push(b)

        // Deleted on the phone.
        let edit = ModelContext(phone)
        for row in try edit.fetch(FetchDescriptor<WorkoutSession>()) { edit.delete(row) }
        try setProgram(edit) { $0["deletedWorkouts"] = [id.uuidString] }
        try edit.save()
        try cloud.push(a)
        try cloud.pull(a)
        try cloud.pull(b)
        // Each device merges after its import.
        _ = try merge(phone)
        _ = try merge(pad)
        try cloud.sync(a)
        try cloud.sync(b)
        for store in [phone, pad] {
            XCTAssertEqual(try ModelContext(store).fetchCount(FetchDescriptor<WorkoutSession>()), 0)
            XCTAssertEqual(try ModelContext(store).fetchCount(FetchDescriptor<SetEntry>()), 0)
        }
    }

    /// A safety copy of a workout the user later deleted is never restored, and is no longer kept.
    func testSafetyCopyOfADeletedWorkoutIsDropped() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        try gym(c)
        let id = UUID()
        let original = workout(c, id: id)
        workout(c, id: id, copyOf: original)
        try c.save()
        let report = try merge(store)
        XCTAssertEqual(report.safetyCopies.count, 1, "two identical copies leave a safety copy")
        let wipe = ModelContext(store)
        for row in try wipe.fetch(FetchDescriptor<WorkoutSession>()) { wipe.delete(row) }
        try setProgram(wipe) { $0["deletedWorkouts"] = [id.uuidString] }
        try wipe.save()
        let kept = try GymMerge.restoreMissing(report.safetyCopies, in: store)
        XCTAssertTrue(kept.isEmpty)
        XCTAssertEqual(try ModelContext(store).fetchCount(FetchDescriptor<WorkoutSession>()), 0)
    }

    // MARK: edit

    /// Edited here (a weight changed, a set removed, a set added; the mark written), then an older copy of the same
    /// workout meets it: the edited copy survives as it is and the removed set does not come back.
    func testEditThenMergeKeepsTheEditedCopy() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        try gym(c)
        let id = UUID()
        let mine = workout(c, id: id)
        workout(c, id: id, copyOf: mine)  // the older copy, as it was before the edit
        try c.save()
        let sets = (mine.entries?.first?.sets ?? []).sorted { $0.position < $1.position }
        sets[0].kg = 62.5
        let removed = sets[2].id
        c.delete(sets[2])
        let added = SetEntry(); added.position = 3; added.kg = 62.5; added.reps = 6
        added.completedAt = monday.addingTimeInterval(400); added.exercise = mine.entries?.first; c.insert(added)
        try c.save()
        let signature = GymMerge.workoutSignature(mine)
        try setProgram(c) {
            $0["workoutEdits"] = [id.uuidString: ["at": monday.addingTimeInterval(86_400).timeIntervalSinceReferenceDate,
                                                  "signature": signature]]
        }
        try c.save()

        _ = try merge(store)
        let fresh = ModelContext(store)
        let rows = try fresh.fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(rows.count, 1)
        let kept = try XCTUnwrap(rows.first)
        XCTAssertEqual(GymMerge.workoutSignature(kept), signature, "the edited copy survives unchanged")
        let ids = Set((kept.entries?.first?.sets ?? []).map(\.id))
        XCTAssertFalse(ids.contains(removed), "a removed set never comes back")
        XCTAssertTrue(ids.contains(added.id))
        XCTAssertEqual((kept.entries?.first?.sets ?? []).map(\.kg).max(), 62.5)
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<SetEntry>()), 3, "the older copy's sets are gone")
        XCTAssertFalse(try merge(store).changed)
    }

    /// Without the mark the old rule holds (the copy with more sets wins and takes what it lacks): the mark is what
    /// protects an edit.
    func testWithoutAMarkTheOlderCopyWouldWin() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        try gym(c)
        let id = UUID()
        let mine = workout(c, id: id)
        workout(c, id: id, copyOf: mine)
        try c.save()
        let sets = (mine.entries?.first?.sets ?? []).sorted { $0.position < $1.position }
        c.delete(sets[2])
        try c.save()
        _ = try merge(store)
        XCTAssertEqual(try ModelContext(store).fetchCount(FetchDescriptor<SetEntry>()), 3)
    }

    /// Two copies of the programme journal: tombstones are a union, and per workout the later edit mark wins.
    func testJournalCopiesUnionTombstonesAndKeepTheLaterEdit() throws {
        let w1 = UUID().uuidString, w2 = UUID().uuidString, w3 = UUID().uuidString
        let a = JSONValue.object([
            "deletedWorkouts": .array([.string(w1)]),
            "workoutEdits": .object([w3: .object(["at": .number(10), "signature": .string("old")])]),
        ])
        let b = JSONValue.object([
            "deletedWorkouts": .array([.string(w2), .string(w1.lowercased())]),
            "workoutEdits": .object([w3: .object(["at": .number(20), "signature": .string("new")])]),
        ])
        let merged = ProgramJournalMerge.merge(a, [b])
        XCTAssertEqual(ProgramJournalMerge.deletedWorkouts(merged),
                       Set([w1, w2].compactMap(UUID.init(uuidString:))))
        XCTAssertEqual(ProgramJournalMerge.editedSignatures(merged)[UUID(uuidString: w3)!]?.signature, "new")
        XCTAssertEqual(ProgramJournalMerge.merge(b, [a]).canonical, merged.canonical, "the same result either way")
        let none = JSONValue.object(["notes": .object([:])])
        XCTAssertEqual(ProgramJournalMerge.merge(none, [none]).canonical, none.canonical, "nothing added when absent")
    }

    /// The signature follows every edit the detail page can make and nothing else.
    func testSignatureFollowsContent() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        let w = workout(c, id: UUID())
        try c.save()
        let before = GymMerge.workoutSignature(w)
        XCTAssertEqual(GymMerge.workoutSignature(w), before)
        w.entries?.first?.sets?.first?.reps = 9
        let reps = GymMerge.workoutSignature(w)
        XCTAssertNotEqual(reps, before)
        w.startedAt = w.startedAt.addingTimeInterval(-86_400)
        XCTAssertNotEqual(GymMerge.workoutSignature(w), reps)
    }
}
