// SPDX-License-Identifier: AGPL-3.0-only
// b34 (`docs/02` §5.57, mock-up `b34_superset_dropset_v4` L1–L5): the lock-screen card in a superset and around drop
// sets — what the projection puts on the card (tags, blocks, which key shows) and the drop keys through the store.
import BarkbellData
import CardEngine
import Foundation
import OpenGymCore
import SwiftData
import XCTest

@testable import BARKBELL

@MainActor
final class LockSupersetDropTests: XCTestCase {
    final class Clock {
        var date = Date(timeIntervalSince1970: 1_795_622_400)
        func advance(_ seconds: Double) { date.addTimeInterval(seconds) }
    }
    struct Gym {
        let store: TrainingStore, clock: Clock, rest: RestSession, hub: LiveWorkout, sink: RecordingLockSink
        let routine: UUID
    }

    override func setUp() async throws {
        UserDefaults.standard.removeObject(forKey: "training.rest.system.v1")
    }
    override func tearDown() async throws {
        LiveWorkout.testTarget = nil
        UserDefaults.standard.removeObject(forKey: "training.rest.system.v1")
    }

    /// A gym plan on every day; today's routine is `moves` (exercise id, sets), 8 reps at 40 kg; the hub attached as
    /// `ShellRoot` does.
    private func gym(_ moves: [(String, Int)]) throws -> Gym {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let clock = Clock()
        let c = try CardStore(container: db, seed: 34, now: { clock.date })
        let t = try TrainingStore(container: db, cards: c, now: { clock.date })
        var setup = try t.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.sex = "female"
        setup.trainingDays = Array(1...7)
        setup.cardioPreference = "none"
        t.chooseVenue("gym", in: &setup)
        try t.completeSetup(setup)
        let routineID = try XCTUnwrap(t.nextWorkout?.routineID)
        let ctx = ModelContext(db)
        let routine = try XCTUnwrap(ctx.fetch(FetchDescriptor<Routine>()).first { $0.id == routineID })
        for slot in routine.exercises ?? [] { ctx.delete(slot) }
        for (i, move) in moves.enumerated() {
            let slot = RoutineExercise()
            slot.exerciseID = move.0
            slot.position = i
            slot.targetSets = move.1
            slot.targetReps = 8
            slot.targetKg = 40
            slot.routine = routine
            ctx.insert(slot)
        }
        try ctx.save()
        try t.refresh()
        let coach = CoachSession(clock: { clock.date }, seed: 7, persist: false)
        let rest = RestSession(coach: coach)
        let sink = RecordingLockSink()
        let hub = LiveWorkout(container: db, sink: sink, now: { clock.date })
        hub.attach(store: t, rest: rest, coach: coach)
        LiveWorkout.testTarget = hub
        return Gym(store: t, clock: clock, rest: rest, hub: hub, sink: sink, routine: routineID)
    }

    private func slot(_ g: Gym, _ index: Int) throws -> UUID {
        try XCTUnwrap(g.store.planWorkouts().first { $0.id == g.routine }?.moves[index].id)
    }

    /// What the lock screen shows right now (projected from the store, as `publish` does).
    private func card(_ g: Gym) throws -> LockState {
        let s = try XCTUnwrap(g.store.active)
        return LiveWorkoutProjection.state(of: s, store: g.store, profile: .init(), now: g.clock.date)
    }

    private func flush(_ hub: LiveWorkout) async {
        for _ in 0..<4 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(30))
        await hub.settle()
    }

    /// LOG on the card, through the App Intent (GO first when a rest runs).
    private func logOnCard(_ g: Gym) async throws {
        g.clock.advance(40)
        if try card(g).phase == .resting {
            _ = try await LockGoIntent(workout: try XCTUnwrap(g.store.active?.id)).perform()
            await flush(g.hub)
        }
        let state = try card(g)
        XCTAssertEqual(state.phase, .working)
        XCTAssertNil(state.drop)
        let id = try XCTUnwrap(g.store.active?.id)
        _ = try await LockLogSetIntent(workout: id, row: try XCTUnwrap(state.rowID)).perform()
        await flush(g.hub)
    }

    private func entryID(_ g: Gym, row: UUID?) -> String? {
        g.store.active?.entries.first { $0.rows.contains { $0.id == row } }?.exerciseID
    }

    private func word(_ key: String, _ values: String...) -> String {
        let text = SharedCopy.text(key, .lock, language: "en", values: values)
        XCTAssertNotEqual(text, key, "\(key) is in LockLogger.xcstrings")
        return text
    }

    // MARK: Supersets

    func testSupersetCardsFollowTheSupersetOrder() async throws {
        // Leg extension 2 sets + leg curl 3 sets linked (A1 / A2), then a cable curl.
        let g = try gym([("0585", 2), ("0586", 3), ("0868", 2)])
        try g.store.setSuperset(slotID: slot(g, 0), routineID: g.routine, linked: true)
        try g.store.startToday()
        await flush(g.hub)
        // L1: A1's set, the tag and "NO REST, THEN / A2 · LEG CURL".
        var state = try card(g)
        XCTAssertEqual(entryID(g, row: state.rowID), "0585")
        XCTAssertEqual(state.superset, "A1")
        XCTAssertEqual(state.setIndex, 1)
        XCTAssertEqual(state.setTotal, 2)
        XCTAssertEqual(state.flowLabel, word("lock.superset.noRestThen"))
        XCTAssertTrue(state.flowValue?.hasPrefix("A2 · ") == true, state.flowValue ?? "nil")
        XCTAssertNil(state.last, "nothing to compare with yet")
        XCTAssertEqual(g.sink.last?.superset, "A1", "the published card says the same")
        // Logged from the lock screen: A2 next with no rest (L2: "THEN REST / 1:30 · ROUND 1 OF 3").
        try await logOnCard(g)
        state = try card(g)
        XCTAssertEqual(state.phase, .working)
        XCTAssertNil(g.store.active?.restDeadline, "no rest between members")
        XCTAssertNil(g.rest.end, "no rest clock armed")
        XCTAssertEqual(entryID(g, row: state.rowID), "0586")
        XCTAssertEqual(state.superset, "A2")
        XCTAssertEqual(state.setTotal, 3)
        XCTAssertEqual(state.flowLabel, word("lock.superset.thenRest"))
        XCTAssertEqual(state.flowValue, word("lock.superset.round", "1:30", "1", "3"))
        XCTAssertEqual(g.sink.last?.flowValue, state.flowValue)
        // The round ends: one rest, ROUND REST, next A1's set with its tag (L3).
        try await logOnCard(g)
        state = try card(g)
        XCTAssertEqual(state.phase, .resting)
        XCTAssertEqual(state.restKind, "round")
        XCTAssertEqual(state.superset, "A1")
        XCTAssertTrue(state.nextSet?.hasPrefix("A1 · ") == true, state.nextSet ?? "nil")
        XCTAssertNil(state.nextLift)
        XCTAssertNil(state.flowLabel)
        XCTAssertNil(state.dropOffer, "not the exercise's last set")
        XCTAssertEqual(g.rest.end, g.store.active?.restDeadline.map(AppClock.real))
        // GO, then round 2 starts on A1 again.
        let id = try XCTUnwrap(g.store.active?.id)
        _ = try await LockGoIntent(workout: id).perform()
        await flush(g.hub)
        state = try card(g)
        XCTAssertEqual(entryID(g, row: state.rowID), "0585")
        XCTAssertEqual(state.setIndex, 2)
        XCTAssertNil(state.restKind)
    }

    func testRiskyPairResetReadsResetAndWarmUpsCarryNoTag() async throws {
        // Barbell squat + barbell hip thrust: two heavy barbell lifts, a 0:30 reset between them.
        let g = try gym([("3593", 3), ("1060", 3)])
        try g.store.setSuperset(slotID: slot(g, 0), routineID: g.routine, linked: true)
        try g.store.startToday()
        var state = try card(g)
        var warmups = 0
        while state.warmup {
            XCTAssertNil(state.superset, "warm-ups are done alone")
            XCTAssertNil(state.flowLabel)
            try await logOnCard(g)
            XCTAssertNil(g.store.active?.restKind)
            if try card(g).phase == .resting {
                _ = try await LockGoIntent(workout: try XCTUnwrap(g.store.active?.id)).perform()
                await flush(g.hub)
            }
            state = try card(g)
            warmups += 1
        }
        XCTAssertGreaterThan(warmups, 0)
        XCTAssertEqual(state.superset, "A1")
        XCTAssertEqual(state.flowLabel, word("lock.superset.thenRest"))
        XCTAssertTrue(state.flowValue?.hasPrefix("0:30 · A2 · ") == true, state.flowValue ?? "nil")
        try await logOnCard(g)
        state = try card(g)
        XCTAssertEqual(state.phase, .resting)
        XCTAssertEqual(state.restKind, "gap")
        XCTAssertEqual(state.restWord(LockWords(language: "en")), word("lock.superset.reset"))
        XCTAssertEqual(entryID(g, row: state.rowID), "1060", "the partner is next")
    }

    // MARK: Drops

    func testDropOfferAddLogAndUndoFromTheLockScreen() async throws {
        let g = try gym([("0868", 2), ("0585", 2)])
        try g.store.startToday()
        await flush(g.hub)
        try await logOnCard(g)
        XCTAssertNil(try card(g).dropOffer, "never after an earlier set")
        try await logOnCard(g)
        // L4c: the rest after the exercise's last set; UNDO and the quiet DROP key, GO unchanged.
        var state = try card(g)
        let offer = try XCTUnwrap(g.store.active?.dropOffer)
        let last = try XCTUnwrap(g.store.active?.entries.first?.rows.last)
        XCTAssertEqual(state.phase, .resting)
        XCTAssertEqual(state.dropOfferRowID, last.id)
        XCTAssertEqual(state.dropOffer, WorkoutCopy.number(Mass.kilograms(offer.kg).value(in: g.store.unit),
                                                           TrainingNumber.appLocale(for: "en")))
        XCTAssertEqual(state.undoRowID, last.id)
        XCTAssertNil(state.restKind)
        // A stale key (another row) changes nothing.
        let id = try XCTUnwrap(g.store.active?.id)
        _ = try await LockAddDropIntent(workout: id, row: UUID()).perform()
        XCTAssertNil(g.store.active?.dropRow)
        // "DROP 80?": the drop card, no rest (L5).
        _ = try await LockAddDropIntent(workout: id, row: last.id).perform()
        await flush(g.hub)
        XCTAssertEqual(g.store.active?.dropRow, last.id)
        XCTAssertNil(g.store.active?.restDeadline)
        XCTAssertNil(g.rest.end, "the rest clock stopped")
        state = try card(g)
        XCTAssertEqual(state.phase, .working)
        XCTAssertEqual(state.drop, "1")
        XCTAssertEqual(state.rowID, last.id)
        XCTAssertNil(state.superset)
        XCTAssertNil(state.dropOffer)
        XCTAssertNil(state.rest)
        XCTAssertEqual(state.reps, "8")
        XCTAssertEqual(state.flowLabel, word("lock.drop.after", "2"))
        XCTAssertTrue(state.flowValue?.hasSuffix(" × 8 ✓") == true, state.flowValue ?? "nil")
        XCTAssertEqual(g.sink.last?.drop, "1")
        // The steppers act on the drop, not on the logged set.
        try await g.hub.perform(.reps(row: last.id, by: -1), workoutID: id)
        XCTAssertEqual(g.store.active?.entries.first?.rows.last?.drops.first?.reps, 7)
        XCTAssertEqual(g.store.active?.entries.first?.rows.last?.reps, last.reps)
        let before = try XCTUnwrap(g.store.active?.entries.first?.rows.last?.drops.first?.kg)
        if try card(g).canLighter {
            try await g.hub.perform(.weight(row: last.id, by: -1), workoutID: id)
            XCTAssertLessThan(try XCTUnwrap(g.store.active?.entries.first?.rows.last?.drops.first?.kg), before)
        }
        let shown = try card(g)
        let drop = try XCTUnwrap(g.store.active?.entries.first?.rows.last?.drops.first)
        // LOG on the drop card logs the drop as shown; the set itself stays; the rest runs again.
        g.clock.advance(30)
        _ = try await LockLogDropIntent(workout: id, row: last.id).perform()
        await flush(g.hub)
        let logged = try XCTUnwrap(g.store.active?.entries.first?.rows.last)
        XCTAssertEqual(logged.drops, [SetDrop(kg: drop.kg, reps: 7, done: true)])
        XCTAssertEqual(logged.kg, last.kg)
        XCTAssertEqual(logged.reps, last.reps)
        state = try card(g)
        XCTAssertEqual(state.phase, .resting)
        XCTAssertNil(state.drop)
        XCTAssertEqual(state.undo, shown.weight + " × 7", "UNDO names the drop it takes back")
        XCTAssertNotNil(state.dropOffer, "another drop may follow while the rest runs")
        XCTAssertEqual(g.rest.end, g.store.active?.restDeadline.map(AppClock.real))
        // UNDO takes the drop back: the drop card again.
        _ = try await LockUndoIntent(workout: id, row: last.id).perform()
        await flush(g.hub)
        state = try card(g)
        XCTAssertEqual(state.drop, "1")
        XCTAssertEqual(g.store.active?.entries.first?.rows.last?.drops.map(\.done), [false])
    }

    func testPlannedDropsShowTheDropCardAndMissedSkipsThem() async throws {
        let g = try gym([("0585", 2), ("0868", 2)])
        try g.store.setFinisher(slotID: slot(g, 0), routineID: g.routine, drops: 2, percent: 20)
        try g.store.startToday()
        try await logOnCard(g)
        XCTAssertNil(try card(g).drop, "never on an earlier set")
        let id = try XCTUnwrap(g.store.active?.id)
        try await logOnCard(g)
        // The last set logged: the first planned drop at once, no rest.
        var state = try card(g)
        let row = try XCTUnwrap(g.store.active?.entries.first?.rows.last)
        XCTAssertEqual(state.phase, .working)
        XCTAssertEqual(state.drop, "1 / 2")
        XCTAssertEqual(state.rowID, row.id)
        XCTAssertNil(g.store.active?.restDeadline)
        _ = try await LockLogDropIntent(workout: id, row: row.id).perform()
        await flush(g.hub)
        state = try card(g)
        XCTAssertEqual(state.drop, "2 / 2")
        XCTAssertNil(g.store.active?.restDeadline)
        // MISSED on a drop: the drop is not logged, the rest begins, no offer right after.
        _ = try await LockMissedSetIntent(workout: id, row: row.id).perform()
        await flush(g.hub)
        state = try card(g)
        XCTAssertEqual(state.phase, .resting)
        XCTAssertNil(state.drop)
        XCTAssertNil(state.dropOffer)
        XCTAssertEqual(g.store.active?.entries.first?.rows.last?.drops.map(\.done), [true])
        XCTAssertNotNil(g.rest.end)
        XCTAssertNotNil(g.store.active?.entries.first?.rows.last?.completedAt, "the set itself stays logged")
        XCTAssertEqual(g.store.active?.entries.first?.rows.last?.isFailed, false)
    }

    func testDropCardShowsEvenAfterTheWorkoutsLastSet() async throws {
        let g = try gym([("0585", 1)])
        try g.store.setFinisher(slotID: slot(g, 0), routineID: g.routine, drops: 1, percent: 20)
        try g.store.startToday()
        try await logOnCard(g)
        let state = try card(g)
        XCTAssertEqual(state.phase, .working, "the drop comes before FINISH")
        XCTAssertEqual(state.drop, "1 / 1")
        let row = try XCTUnwrap(state.rowID)
        let id = try XCTUnwrap(g.store.active?.id)
        _ = try await LockLogDropIntent(workout: id, row: row).perform()
        XCTAssertEqual(try card(g).phase, .complete)
    }

    // MARK: Older states

    func testContentStateFromBeforeSupersetsStillDecodes() throws {
        var state = LockLoggerFixture.make(.working, coach: "mack", language: "en", tier: "drill", now: Date())
        let old = try JSONEncoder().encode(state)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any]).keys
        for key in ["superset", "drop", "flowLabel", "flowValue", "restKind", "dropOffer", "dropOfferRowID"] {
            XCTAssertFalse(keys.contains(key), "\(key) is left out when empty")
        }
        let decoded = try JSONDecoder().decode(LockState.self, from: old)
        XCTAssertEqual(decoded, state)
        XCTAssertNil(decoded.superset)
        state.superset = "A1"
        state.drop = "1 / 2"
        state.dropOfferRowID = UUID()
        XCTAssertEqual(try JSONDecoder().decode(LockState.self, from: JSONEncoder().encode(state)), state)
    }
}
