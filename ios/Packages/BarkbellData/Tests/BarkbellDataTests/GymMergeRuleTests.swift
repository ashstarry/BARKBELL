// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import Foundation
import SwiftData
import XCTest
@testable import BarkbellData

/// The pure merge rules of `GymMerge` on in-memory stores (the app's `GymMergeTests` run the same rules end to end
/// with the real card and training stores).
final class GymMergeRuleTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }()
    let monday = Date(timeIntervalSince1970: 1_795_420_800)  // Mon 23 Nov 2026 08:00 UTC

    struct Fixed: RandomNumberGenerator {
        var state: UInt64 = 7
        mutating func next() -> UInt64 { state &+= 0x9E37_79B9_7F4A_7C15; return state }
    }

    func merge(_ container: ModelContainer, now: Date? = nil) throws -> GymMergeReport {
        var random = Fixed()
        return try GymMerge.run(in: container, now: now ?? monday.addingTimeInterval(86_400 * 3), calendar: calendar, random: &random)
    }

    // MARK: fixtures

    @discardableResult
    func profile(_ c: ModelContext, pact: Date?, coach: String, latest: UUID? = nil, routine: UUID? = nil,
                 shields: [[String: Any]]? = nil) throws -> UserProfile {
        let p = UserProfile(); p.pactSignedAt = pact; p.coachID = coach; p.tier = coach == "mack" ? "chill" : "savage"
        c.insert(p)
        var program: [String: Any] = ["rotation": routine.map { ["1": $0.uuidString] } ?? [:], "timedSlots": [],
                                      "remaining": 0, "goal": "build", "notes": [:]]
        if let latest { program["latestFinished"] = latest.uuidString }
        if let shields { program["shields"] = shields }
        let journal = TrainingProgramJournal(); journal.id = p.id
        journal.payload = try JSONSerialization.data(withJSONObject: program)
        c.insert(journal)
        return p
    }

    @discardableResult
    func workout(_ c: ModelContext, start: Date, minutes: Double = 50, kg: Double = 60, id: UUID = UUID(),
                 routine: UUID? = nil) -> WorkoutSession {
        let w = WorkoutSession(); w.id = id; w.name = "Lower"; w.startedAt = start
        w.endedAt = start.addingTimeInterval(minutes * 60); w.outcome = "completed"; w.routineID = routine; w.score = 1000
        c.insert(w)
        let e = ExerciseEntry(); e.exerciseID = "0025"; e.workout = w; c.insert(e)
        for i in 0..<3 {
            let s = SetEntry(); s.position = i; s.kg = kg; s.reps = 8; s.completedAt = start.addingTimeInterval(Double(i) * 120)
            s.exercise = e; c.insert(s)
        }
        return w
    }

    func journal(_ c: ModelContext, _ ledger: RewardLedger, starter: [UUID] = [], presets: [String: [String?]] = [:]) throws {
        let row = CardRewardJournal(); row.id = UUID(uuidString: "87D14BC9-F406-4343-94AE-9AE2AD21F540")!
        let ledgerJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ledger))
        let payload: [String: Any] = ["ledger": ledgerJSON, "rng": ["state": Int.random(in: 1...1_000_000)],
                                      "presets": presets.mapValues { $0.map { $0 as Any? ?? NSNull() } },
                                      "starterIDs": starter.map(\.uuidString), "starterDeck": [], "locks": [], "liveEvidence": []]
        row.payload = try JSONSerialization.data(withJSONObject: payload)
        c.insert(row)
    }

    func ledger(_ c: ModelContext) throws -> RewardLedger {
        let rows = try c.fetch(FetchDescriptor<CardRewardJournal>())
        XCTAssertEqual(rows.count, 1)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(rows.first).payload) as? [String: Any])
        return try JSONDecoder().decode(RewardLedger.self, from: JSONSerialization.data(withJSONObject: payload["ledger"]!))
    }

    // MARK: tests

    func testSameIDCopiesCollapseAndChildrenUnion() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        let id = UUID()
        let a = workout(c, start: monday, id: id)
        let b = workout(c, start: monday, id: id)
        b.endedAt = nil; b.outcome = "active"
        let extra = SetEntry(); extra.position = 9; extra.kg = 99; extra.exercise = b.entries?.first; c.insert(extra)
        try c.save()
        _ = a
        let report = try merge(store)
        let fresh = ModelContext(store)
        let rows = try fresh.fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertNotNil(rows.first?.endedAt, "the finished copy survives")
        XCTAssertEqual(rows.first?.entries?.count, 2, "the other copy's movement moved over (different entry id)")
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<SetEntry>()), 7)
        XCTAssertGreaterThanOrEqual(report.removedDuplicates, 1)
        XCTAssertFalse(try merge(store).changed)
    }

    func testIdenticalCopiesKeepOneAndSafetyCopyRestores() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        let id = UUID()
        workout(c, start: monday, id: id)
        let twin = workout(c, start: monday, id: id)
        // Same entry and set ids too: an exact copy (a restored backup next to the synced original).
        let original = try c.fetch(FetchDescriptor<WorkoutSession>()).first { $0.persistentModelID != twin.persistentModelID }!
        for (e1, e2) in zip(original.entries ?? [], twin.entries ?? []) {
            e2.id = e1.id
            for (s1, s2) in zip((e1.sets ?? []).sorted { $0.position < $1.position }, (e2.sets ?? []).sorted { $0.position < $1.position }) {
                s2.id = s1.id; s2.completedAt = s1.completedAt
            }
        }
        try c.save()
        let report = try merge(store)
        XCTAssertEqual(try ModelContext(store).fetchCount(FetchDescriptor<WorkoutSession>()), 1)
        XCTAssertEqual(try ModelContext(store).fetchCount(FetchDescriptor<SetEntry>()), 3)
        XCTAssertEqual(report.safetyCopies.count, 1)
        // Another device kept the other copy; both deletions crossed: nothing is left. The safety copy restores it.
        let wipe = ModelContext(store)
        for row in try wipe.fetch(FetchDescriptor<WorkoutSession>()) { wipe.delete(row) }
        try wipe.save()
        let kept = try GymMerge.restoreMissing(report.safetyCopies, in: store)
        XCTAssertEqual(kept.count, 1)
        let back = try ModelContext(store).fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(back.map(\.id), [id])
        XCTAssertEqual(back.first?.entries?.first?.sets?.count, 3)
        // Present again: a second call restores nothing more.
        _ = try GymMerge.restoreMissing(kept, in: store)
        XCTAssertEqual(try ModelContext(store).fetchCount(FetchDescriptor<WorkoutSession>()), 1)
    }

    func testTwoGymsWinnerSettingsDonorPlanAndShields() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        let oldRoutine = Routine(); oldRoutine.name = "Old plan"; c.insert(oldRoutine)
        let newRoutine = Routine(); newRoutine.name = "New plan"; c.insert(newRoutine)
        let done = workout(c, start: monday.addingTimeInterval(-86_400 * 30), routine: oldRoutine.id)
        let shieldDay = monday.addingTimeInterval(-86_400 * 10).timeIntervalSinceReferenceDate
        let old = try profile(c, pact: monday.addingTimeInterval(-86_400 * 60), coach: "mack", latest: done.id, routine: oldRoutine.id)
        let new = try profile(c, pact: monday, coach: "vera", routine: newRoutine.id,
                              shields: [["from": shieldDay, "through": shieldDay]])
        new.weightUnit = "lb"; new.restSeconds = 120
        for routine in [oldRoutine, newRoutine] {
            let day = PlannedWorkout(); day.day = monday.addingTimeInterval(86_400 * 2); day.routine = routine; c.insert(day)
        }
        try c.save()
        let report = try merge(store)
        XCTAssertTrue(report.mergedGyms)
        XCTAssertEqual(report.gymsBefore, 2)
        let f = ModelContext(store)
        let kept = try XCTUnwrap(f.fetch(FetchDescriptor<UserProfile>()).first)
        XCTAssertEqual(try f.fetchCount(FetchDescriptor<UserProfile>()), 1)
        XCTAssertEqual(kept.id, old.id, "the gym with workouts")
        XCTAssertEqual(kept.coachID, "vera", "settings from the most recently active profile")
        XCTAssertEqual(kept.weightUnit, "lb")
        XCTAssertEqual(kept.restSeconds, 120)
        XCTAssertEqual(try f.fetch(FetchDescriptor<Routine>()).map(\.name), ["Old plan"])
        XCTAssertEqual(try f.fetch(FetchDescriptor<PlannedWorkout>()).compactMap(\.routine?.name), ["Old plan"])
        let journals = try f.fetch(FetchDescriptor<TrainingProgramJournal>())
        XCTAssertEqual(journals.map(\.id), [old.id])
        let program = try XCTUnwrap(JSONSerialization.jsonObject(with: journals[0].payload) as? [String: Any])
        XCTAssertEqual((program["shields"] as? [Any])?.count, 1, "the other gym's shield still counts")
        XCTAssertEqual(try f.fetchCount(FetchDescriptor<WorkoutSession>()), 1)
        XCTAssertFalse(try merge(store).changed)
    }

    func testLedgerMergeKeepsEveryPaymentAndSumsWeeks() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        let w1 = UUID(), w2 = UUID(), shared = UUID()
        var a = RewardLedger()
        a.importHistory(id: w1, at: monday, eligible: true, earnedPR: false, points: 1_200, calendar: calendar)
        a.importHistory(id: shared, at: monday.addingTimeInterval(-86_400 * 7), eligible: true, earnedPR: false, points: 50, calendar: calendar)
        a.importWeek(at: monday.addingTimeInterval(-86_400 * 14), points: 70_000, calendar: calendar)
        _ = a.claimAttendance(month: monday.addingTimeInterval(-86_400 * 30), calendar: calendar)
        var b = RewardLedger()
        b.importHistory(id: w2, at: monday.addingTimeInterval(3_600), eligible: true, earnedPR: true, points: 800, calendar: calendar)
        b.importHistory(id: shared, at: monday.addingTimeInterval(-86_400 * 7), eligible: true, earnedPR: false, points: 50, calendar: calendar)
        try journal(c, a)
        try journal(c, b)
        try c.save()
        _ = try merge(store)
        let merged = try ledger(ModelContext(store))
        XCTAssertEqual(merged.settledPoints(for: w1), 1_200)
        XCTAssertEqual(merged.settledPoints(for: w2), 800)
        XCTAssertEqual(merged.settledPoints(for: shared), 50)
        XCTAssertTrue(merged.attendancePaid(month: monday.addingTimeInterval(-86_400 * 30), calendar: calendar))
        XCTAssertEqual(merged.weeklyPoints(at: monday.addingTimeInterval(-86_400 * 14), calendar: calendar), 70_000,
                       "a pre-ledger week keeps its total")
        XCTAssertEqual(merged.weeklyPoints(at: monday, calendar: calendar), 2_000, "both gyms' workouts count for the week")
        XCTAssertFalse(try merge(store).changed)
    }

    func testWeekKeyMatchesTheEngine() throws {
        for offset in stride(from: -400.0, through: 400, by: 37) {
            let date = monday.addingTimeInterval(offset * 3_600)
            var ledger = RewardLedger()
            let id = UUID()
            ledger.importHistory(id: id, at: date, eligible: false, earnedPR: false, points: 1, calendar: calendar)
            let json = try JSONValue(data: JSONEncoder().encode(ledger))
            let week = EncodedMap(json["settled"])[.string(id.uuidString)]?["week"]?.double
            XCTAssertEqual(week, RewardLedgerMerge.weekKey(date, calendar: calendar).timeIntervalSinceReferenceDate, "\(date)")
        }
    }

    func testLedgerRepairsAPaidWorkoutItLost() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        try profile(c, pact: monday.addingTimeInterval(-86_400 * 9), coach: "mack")
        let lost = workout(c, start: monday)
        let receipt = CardSettlementReceipt(); receipt.id = lost.id
        receipt.payload = try JSONSerialization.data(withJSONObject: ["name": "Lower", "weeklyBefore": 100.0, "weeklyAfter": 1_100.5])
        c.insert(receipt)
        var kept = RewardLedger()
        kept.importHistory(id: UUID(), at: monday.addingTimeInterval(3_600), eligible: true, earnedPR: false, points: 100, calendar: calendar)
        try journal(c, kept)
        try c.save()
        let report = try merge(store)
        XCTAssertEqual(report.repairedSettlements, 1)
        let merged = try ledger(ModelContext(store))
        XCTAssertEqual(merged.settledPoints(for: lost.id), 1_000.5)
        XCTAssertEqual(merged.weeklyPoints(at: monday, calendar: calendar), 1_100.5)
        XCTAssertFalse(try merge(store).changed)
    }

    func testCopiesAtLeastWhatOpenedPacksProve() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        try profile(c, pact: monday, coach: "mack")
        for copies in [3, 2] { let row = CardOwnership(); row.cardNumber = 7; row.copies = copies; c.insert(row) }
        for _ in 0..<2 {
            let receipt = CardPackReceipt()
            let items: [[String: Any]] = (0..<2).map { i in
                ["copy": ["id": "007", "foil": i == 1], "beforeCopies": 0, "afterCopies": 1, "star": 1]
            }
            receipt.sealed = Data("[]".utf8); receipt.opened = try JSONSerialization.data(withJSONObject: items)
            c.insert(receipt)
        }
        try c.save()
        _ = try merge(store)
        let rows = try ModelContext(store).fetch(FetchDescriptor<CardOwnership>())
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.copies, 4, "two opened packs with two #007 each prove four")
        XCTAssertEqual(rows.first?.foilCopies, 2)
        XCTAssertEqual(rows.first?.hasEverOwnedFoil, true)
        XCTAssertFalse(try merge(store).changed)
    }

    func testDeckComesFromTheMostRecentlyActiveGym() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        let done = workout(c, start: monday.addingTimeInterval(-86_400 * 20))
        let old = try profile(c, pact: monday.addingTimeInterval(-86_400 * 60), coach: "mack", latest: done.id)
        // The old gym's slots already carry its mark (an earlier merge stamped them); the new gym's are unmarked.
        for (position, card) in [(0, 11), (1, 12), (2, 13)] {
            let slot = DeckSlot(); slot.id = GymMerge.deckSlotID(profile: old.id, position: position)
            slot.position = position; slot.cardNumber = card; c.insert(slot)
        }
        try profile(c, pact: monday, coach: "roxie")
        for (position, card) in [(0, 21), (1, 22), (2, 23)] {
            let slot = DeckSlot(); slot.position = position; slot.cardNumber = card; c.insert(slot)
        }
        try c.save()
        _ = try merge(store)
        let slots = try ModelContext(store).fetch(FetchDescriptor<DeckSlot>()).sorted { $0.position < $1.position }
        XCTAssertEqual(slots.map(\.cardNumber), [21, 22, 23])
        XCTAssertEqual(slots.map(\.id), (0..<3).map { GymMerge.deckSlotID(profile: old.id, position: $0) })
        XCTAssertFalse(try merge(store).changed)
    }

    func testRepeatedRecordsAndCalendarRowsCollapse() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        let routine = Routine(); routine.name = "A"; c.insert(routine)
        try profile(c, pact: monday, coach: "mack", routine: routine.id)
        let a = workout(c, start: monday.addingTimeInterval(-86_400))
        let b = workout(c, start: monday.addingTimeInterval(-86_400))
        let keep = a.id.uuidString < b.id.uuidString ? a.id : b.id
        let pack = CardPack(); pack.workoutID = a.id == keep ? b.id : a.id; c.insert(pack)
        for _ in 0..<2 {
            let w = BodyweightEntry(); w.kg = 80.4; w.measuredAt = monday; c.insert(w)
            let day = PlannedWorkout(); day.day = calendar.startOfDay(for: monday.addingTimeInterval(86_400)); day.routine = routine; c.insert(day)
        }
        try c.save()
        _ = try merge(store)
        let f = ModelContext(store)
        XCTAssertEqual(try f.fetch(FetchDescriptor<WorkoutSession>()).map(\.id), [keep])
        XCTAssertEqual(try f.fetch(FetchDescriptor<CardPack>()).first?.workoutID, keep)
        XCTAssertEqual(try f.fetchCount(FetchDescriptor<BodyweightEntry>()), 2, "body weights are not gym data: never merged")
        XCTAssertEqual(try f.fetchCount(FetchDescriptor<PlannedWorkout>()), 1)
        XCTAssertFalse(try merge(store).changed)
    }

    func testRunningWorkoutIsNeverTouched() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        try profile(c, pact: monday, coach: "mack")
        let live = workout(c, start: monday)
        live.endedAt = nil; live.outcome = "active"
        let twin = workout(c, start: monday)
        twin.endedAt = nil; twin.outcome = "active"
        try c.save()
        _ = try merge(store)
        XCTAssertEqual(try ModelContext(store).fetchCount(FetchDescriptor<WorkoutSession>()), 2,
                       "two running workouts that look alike are two workouts (only exact id copies collapse)")
    }

    func testWatchReceiptsClearedADayAfterTheWorkout() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        let old = workout(c, start: monday.addingTimeInterval(-86_400 * 3))
        let recent = workout(c, start: monday.addingTimeInterval(86_400 * 3 - 3_600 * 3))
        for w in [old, recent] {
            let row = ActiveTrainingJournal(); row.id = w.id
            row.payload = try JSONSerialization.data(withJSONObject: [
                "targets": [:], "watch": ["revision": 4, "receipts": ["d/1": ["result": "ok"]]],
            ])
            c.insert(row)
        }
        try c.save()
        _ = try merge(store)
        for row in try ModelContext(store).fetch(FetchDescriptor<ActiveTrainingJournal>()) {
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: row.payload) as? [String: Any])
            let receipts = (json["watch"] as? [String: Any])?["receipts"] as? [String: Any]
            XCTAssertEqual(receipts?.isEmpty, row.id == old.id, row.id == old.id ? "old: cleared" : "recent: kept")
            XCTAssertEqual((json["watch"] as? [String: Any])?["revision"] as? Int, 4)
        }
    }

    /// FIXLIST-002: a heart rate in a journal that arrived (written by an older version) is dropped by the merge.
    func testHeartRateInAJournalIsDropped() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let c = ModelContext(store)
        let w = workout(c, start: monday)
        let row = ActiveTrainingJournal(); row.id = w.id
        row.payload = try JSONSerialization.data(withJSONObject: [
            "targets": [], "watch": ["revision": 2, "averageHeartRate": 140.0, "summary": ["averageHeartRate": 140.0, "logged": 9]],
        ])
        c.insert(row)
        try c.save()
        _ = try merge(store)
        let payload = try XCTUnwrap(ModelContext(store).fetch(FetchDescriptor<ActiveTrainingJournal>()).first?.payload)
        XCTAssertFalse(String(decoding: payload, as: UTF8.self).contains("HeartRate"))
        let watch = try XCTUnwrap((JSONSerialization.jsonObject(with: payload) as? [String: Any])?["watch"] as? [String: Any])
        XCTAssertEqual((watch["summary"] as? [String: Any])?["logged"] as? Int, 9)
        XCTAssertEqual(try ModelContext(store).fetchCount(FetchDescriptor<HealthObservation>()), 0, "never moved in from elsewhere")
        XCTAssertFalse(try merge(store).changed)
    }

    /// FIXLIST-002: reason-free excused days of two copies of the programme journal are a union.
    func testExcusedDaysUnion() throws {
        let a = JSONValue.object(["excusedDays": .array([.number(10), .number(30)])])
        let b = JSONValue.object(["excusedDays": .array([.number(20), .number(10)])])
        XCTAssertEqual(ProgramJournalMerge.merge(a, [b])["excusedDays"], .array([.number(10), .number(20), .number(30)]))
        let none = JSONValue.object(["notes": .object([:])])
        XCTAssertEqual(ProgramJournalMerge.merge(none, [none]).canonical, none.canonical)
    }

    func testDemoGymNeedsOnlyItsDeckMarkThenNothing() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        try DemoSeed.populate(in: store, endingAt: monday, calendar: calendar)
        let before = try BarkbellBackup.export(from: store)
        let first = try merge(store)
        XCTAssertEqual(first.removedDuplicates, 0)
        XCTAssertFalse(first.mergedGyms)
        let after = try XCTUnwrap(JSONSerialization.jsonObject(with: BarkbellBackup.export(from: store)) as? [String: Any])
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: before) as? [String: Any])
        // Only the deck slot ids changed (their gym mark).
        for key in Set(old.keys).subtracting(["deckSlot"]) {
            XCTAssertEqual((old[key] as? NSObject), (after[key] as? NSObject), key)
        }
        old.removeAll()
        XCTAssertFalse(try merge(store).changed)
    }

    func testDeviceOnlyListAndStoreAgree() throws {
        let synced = Set(BarkbellStore.syncedModels.map { String(describing: $0) })
        let device = Set(BarkbellStore.localModels.map { String(describing: $0) })
        XCTAssertEqual(device, DeviceOnlyState.deviceStoreModelNames)
        XCTAssertTrue(synced.isDisjoint(with: DeviceOnlyState.deviceStoreModelNames))
        let all = Set(Schema(versionedSchema: BarkbellSchemaV8.self).entities.map(\.name))
        XCTAssertEqual(synced.union(device), all, "every model is either synced or device-only")
        XCTAssertFalse(synced.contains("BodyweightEntry"), "FIXLIST-002: body weight never syncs")
        XCTAssertFalse(synced.contains("BodyMeasurement"), "b29: height and body fat never sync")
        XCTAssertTrue(BarkbellStore.bodyModels.contains { $0 == BodyMeasurement.self }, "b29: kept in the body store")
        // The simulator mirrors exactly the synced tables.
        XCTAssertEqual(cloudSimulatorTables.count, synced.count)
    }
}
