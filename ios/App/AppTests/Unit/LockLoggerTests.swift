// SPDX-License-Identifier: AGPL-3.0-only
import AppIntents
import BarkbellData
import CardEngine
import Foundation
import OpenGymCore
import SwiftData
import XCTest

@testable import BARKBELL

/// Records what the controller sends to ActivityKit.
@MainActor
final class RecordingLockSink: LiveWorkoutSink {
    var shows: [(id: UUID, state: LockState)] = []
    var ends: [(id: UUID, final: LockState?, dismissAt: Date?)] = []
    func show(_ workoutID: UUID, _ state: LockState, staleDate: Date?) async { shows.append((workoutID, state)) }
    func end(_ workoutID: UUID, final: LockState?, dismissAt: Date?) async { ends.append((workoutID, final, dismissAt)) }
    var last: LockState? { shows.last?.state }
}

/// TASK-016: the lock-screen logger goes through the in-app logger's store entry points and keeps one activity.
@MainActor
final class LockLoggerTests: XCTestCase {
    final class Clock {
        var date = Date(timeIntervalSince1970: 1_795_622_400)
        func advance(_ seconds: Double) { date.addTimeInterval(seconds) }
    }
    struct Gym {
        let db: ModelContainer, cards: CardStore, store: TrainingStore, clock: Clock
        let coach: CoachSession, rest: RestSession, hub: LiveWorkout, sink: RecordingLockSink
    }

    override func setUp() async throws {
        UserDefaults.standard.removeObject(forKey: "training.rest.system.v1")
        UserDefaults.standard.removeObject(forKey: TrainingAppDelegate.pendingKey)
    }
    override func tearDown() async throws {
        UserDefaults.standard.removeObject(forKey: "training.rest.system.v1")
        UserDefaults.standard.removeObject(forKey: TrainingAppDelegate.pendingKey)
    }

    /// A pact signed in kilograms; the hub attached like `ShellRoot` does.
    private func gym(_ venue: String = "home", attach: Bool = true, hub shared: LiveWorkout? = nil) throws -> Gym {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let clock = Clock()
        let c = try CardStore(container: db, seed: 34, now: { clock.date })
        let t = try TrainingStore(container: db, cards: c, now: { clock.date })
        var setup = try t.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.sex = "female"
        setup.weightUnit = "kg"
        setup.trainingDays = Array(1...7)
        setup.cardioPreference = "none"
        t.chooseVenue(venue, in: &setup)
        // TASK-024: the home preset now starts with dumbbells, a bench and bands; these tests want body weight only.
        if venue == "home" { setup.equipment = []; setup.machineKinds = [] }
        try t.completeSetup(setup)
        let coach = CoachSession(clock: { clock.date }, seed: 7, persist: false)
        let rest = RestSession(coach: coach)
        let sink = RecordingLockSink()
        let hub = shared ?? LiveWorkout(container: db, sink: sink, now: { clock.date })
        hub.sink = sink
        if attach { hub.attach(store: t, rest: rest, coach: coach) }
        return Gym(db: db, cards: c, store: t, clock: clock, coach: coach, rest: rest, hub: hub, sink: sink)
    }

    /// Lets observation-triggered publishes run, then waits for the ActivityKit queue.
    private func flush(_ hub: LiveWorkout) async {
        for _ in 0..<4 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(30))
        await hub.settle()
    }

    private func row(_ store: TrainingStore, _ id: UUID?) throws -> TrainingSetView {
        let id = try XCTUnwrap(id)
        return try XCTUnwrap(store.active?.entries.flatMap(\.rows).first { $0.id == id })
    }

    private func perform(_ g: Gym, _ action: LockAction) async throws {
        try await g.hub.perform(action, workoutID: try XCTUnwrap(g.store.active?.id))
        await flush(g.hub)
    }

    // MARK: Accept

    func testLogIntentLogsTheCurrentSetAsShown() async throws {
        let g = try gym()
        // The App Intent itself, as SpringBoard runs it, routed to this test's controller.
        LiveWorkout.testTarget = g.hub
        defer { LiveWorkout.testTarget = nil }
        let id = try g.store.startQuick(minutes: 40)
        await flush(g.hub)
        let shown = try XCTUnwrap(g.sink.last)
        XCTAssertEqual(shown.phase, .working)
        let before = try row(g.store, shown.rowID)
        XCTAssertEqual(shown.reps, String(before.reps))
        // Through the App Intent itself, as SpringBoard runs it.
        _ = try await LockLogSetIntent(workout: id, row: try XCTUnwrap(shown.rowID)).perform()
        await flush(g.hub)
        let logged = try row(g.store, shown.rowID)
        XCTAssertNotNil(logged.completedAt)
        XCTAssertFalse(logged.isFailed)
        XCTAssertEqual(logged.kg, before.kg)
        XCTAssertEqual(logged.reps, before.reps)
        XCTAssertNotNil(g.store.active?.restDeadline)
        XCTAssertEqual(g.rest.end, g.store.active?.restDeadline, "The rest notification and clock follow the store")
        let resting = try XCTUnwrap(g.sink.last)
        XCTAssertEqual(resting.phase, .resting)
        XCTAssertEqual(resting.rest?.deadline, g.store.active?.restDeadline)
        XCTAssertEqual(resting.undoRowID, shown.rowID)
        // A second tap on the same (now stale) LOG changes nothing.
        let count = g.store.active?.entries.flatMap(\.rows).filter { $0.completedAt != nil }.count
        _ = try await LockLogSetIntent(workout: id, row: try XCTUnwrap(shown.rowID)).perform()
        XCTAssertEqual(g.store.active?.entries.flatMap(\.rows).filter { $0.completedAt != nil }.count, count)
    }

    func testAdjustRepsAndWeightStepBeforeLogging() async throws {
        let g = try gym("gym")
        _ = try g.store.startQuick(minutes: 60)
        let entries = try XCTUnwrap(g.store.active).entries
        let barbell = try XCTUnwrap(entries.first { g.store.catalogue[$0.exerciseID]?.movement.equipment == "barbell" },
                                    "The 60-minute gym workout has a barbell lift")
        try g.store.selectExercise(barbell.id)
        await flush(g.hub)
        var shown = try XCTUnwrap(g.sink.last)
        let rowID = try XCTUnwrap(shown.rowID)
        // Barbell in kg: the lightest pair (2 × 1.25 kg) on the bar; never below the 20 kg bar.
        try g.store.setOpenRow(rowID, kg: 60)
        await flush(g.hub)
        try await perform(g, .weight(row: rowID, by: 1))
        XCTAssertEqual(try row(g.store, rowID).kg, 62.5, accuracy: 1e-9)
        try await perform(g, .weight(row: rowID, by: -1))
        try await perform(g, .weight(row: rowID, by: -1))
        XCTAssertEqual(try row(g.store, rowID).kg, 57.5, accuracy: 1e-9)
        // One step per tap, whatever the caller asks.
        try await perform(g, .weight(row: rowID, by: 4))
        XCTAssertEqual(try row(g.store, rowID).kg, 60, accuracy: 1e-9)
        try g.store.setOpenRow(rowID, kg: 20)
        await flush(g.hub)
        XCTAssertFalse(try XCTUnwrap(g.sink.last).canLighter, "The bar is the floor")
        try await perform(g, .weight(row: rowID, by: -1))
        XCTAssertEqual(try row(g.store, rowID).kg, 20, accuracy: 1e-9)
        try g.store.setOpenRow(rowID, kg: 61)  // off the grid: snaps to the nearest pair first
        try await perform(g, .weight(row: rowID, by: 1))
        XCTAssertEqual(try row(g.store, rowID).kg, 62.5, accuracy: 1e-9)
        // A non-barbell lift moves on its own grid (openGym: 2.5 kg, 5 kg for lower body).
        if let other = entries.first(where: {
            let eq = g.store.catalogue[$0.exerciseID]?.movement.equipment
            return eq != "barbell" && eq != "body weight" && !$0.timed && $0.rows.contains { $0.kg > 0 }
        }), let move = g.store.catalogue[other.exerciseID]?.movement {
            let heavy = ["upper legs", "lower legs", "back", "hips", "glutes"].contains(move.bodyPart)
            if PlateLoading.resolve(equipment: move.equipment) == .none {
                let start = try XCTUnwrap(g.store.nextLoadableWeight(from: 30, exerciseID: other.exerciseID, up: true))
                let next = try XCTUnwrap(g.store.nextLoadableWeight(from: start, exerciseID: other.exerciseID, up: true))
                XCTAssertEqual(next - start, heavy ? 5 : 2.5, accuracy: 1e-9, move.equipment)
            }
        }
        // Reps: one per tap, never below one.
        let reps = try row(g.store, rowID).reps
        try await perform(g, .reps(row: rowID, by: 1))
        XCTAssertEqual(try row(g.store, rowID).reps, reps + 1)
        try await perform(g, .reps(row: rowID, by: -1))
        try await perform(g, .reps(row: rowID, by: -1))
        XCTAssertEqual(try row(g.store, rowID).reps, reps - 1)
        try g.store.setOpenRow(rowID, reps: 1)
        try await perform(g, .reps(row: rowID, by: -1))
        XCTAssertEqual(try row(g.store, rowID).reps, 1)
        XCTAssertFalse(try XCTUnwrap(g.sink.last).canFewer)
        // The in-app logger shows the same values (they are the row's), and LOG logs exactly them.
        try g.store.setOpenRow(rowID, reps: 6)
        try await perform(g, .weight(row: rowID, by: 1))
        await flush(g.hub)
        shown = try XCTUnwrap(g.sink.last)
        XCTAssertEqual(shown.reps, "6")
        XCTAssertEqual(shown.weight, "65")
        try await perform(g, .log(row: rowID))
        let logged = try row(g.store, rowID)
        XCTAssertNotNil(logged.completedAt)
        XCTAssertEqual(logged.kg, 65, accuracy: 1e-9)
        XCTAssertEqual(logged.reps, 6)
        // Steps are refused once the row is logged.
        try await perform(g, .reps(row: rowID, by: 1))
        XCTAssertEqual(try row(g.store, rowID).reps, 6)
    }

    func testRestAdjustAndGo() async throws {
        let g = try gym()
        _ = try g.store.startQuick(minutes: 40)
        await flush(g.hub)
        try await perform(g, .log(row: try XCTUnwrap(g.sink.last?.rowID)))
        let deadline = try XCTUnwrap(g.store.active?.restDeadline)
        try await perform(g, .restAdjust(seconds: 15))
        XCTAssertEqual(g.store.active?.restDeadline, deadline.addingTimeInterval(15))
        XCTAssertEqual(g.rest.end, deadline.addingTimeInterval(15))
        XCTAssertEqual(g.sink.last?.rest?.deadline, deadline.addingTimeInterval(15))
        try await perform(g, .restAdjust(seconds: -15))
        try await perform(g, .restAdjust(seconds: -15))
        XCTAssertEqual(g.store.active?.restDeadline, deadline.addingTimeInterval(-15))
        // Only ±15 per tap.
        try await perform(g, .restAdjust(seconds: 120))
        XCTAssertEqual(g.store.active?.restDeadline, deadline.addingTimeInterval(-15))
        g.clock.advance(20)
        try await perform(g, .go)
        XCTAssertNil(g.store.active?.restDeadline)
        XCTAssertNil(g.rest.end)
        XCTAssertEqual(g.sink.last?.phase, .working)
        XCTAssertNil(g.sink.last?.rest)
        // GO without a rest does nothing.
        let shows = g.sink.shows.count
        try await perform(g, .go)
        XCTAssertEqual(g.sink.shows.count, shows)
    }

    func testUndoFromLockScreenRestoresTheRow() async throws {
        let g = try gym()
        _ = try g.store.startQuick(minutes: 40)
        await flush(g.hub)
        let rowID = try XCTUnwrap(g.sink.last?.rowID)
        try await perform(g, .reps(row: rowID, by: -1))
        let reps = try row(g.store, rowID).reps
        try await perform(g, .log(row: rowID))
        let resting = try XCTUnwrap(g.sink.last)
        XCTAssertEqual(resting.undoRowID, rowID)
        XCTAssertNotNil(resting.undo)
        // A stale undo (another row) is refused.
        try await perform(g, .undo(row: UUID()))
        XCTAssertNotNil(try row(g.store, rowID).completedAt)
        try await perform(g, .undo(row: rowID))
        let back = try row(g.store, rowID)
        XCTAssertNil(back.completedAt)
        XCTAssertFalse(back.isFailed)
        XCTAssertEqual(back.reps, reps, "The row keeps the numbers it was logged with")
        XCTAssertNil(g.store.active?.restDeadline)
        XCTAssertNil(g.rest.end)
        let shown = try XCTUnwrap(g.sink.last)
        XCTAssertEqual(shown.phase, .working)
        XCTAssertEqual(shown.rowID, rowID)
        XCTAssertEqual(shown.reps, String(reps))
    }

    func testMissedFromLockScreen() async throws {
        let g = try gym()
        _ = try g.store.startQuick(minutes: 40)
        await flush(g.hub)
        let rowID = try XCTUnwrap(g.sink.last?.rowID)
        try await perform(g, .missed(row: rowID))
        let missed = try row(g.store, rowID)
        XCTAssertTrue(missed.isFailed)
        XCTAssertNotNil(missed.completedAt)
        XCTAssertEqual(missed.reps, 0, "Missed as the logger's default: no reps")
        XCTAssertNotNil(g.store.active?.restDeadline, "A missed set rests like any set")
        let shown = try XCTUnwrap(g.sink.last)
        XCTAssertEqual(shown.phase, .resting)
        XCTAssertNotEqual(LiveWorkoutProjection.target(try XCTUnwrap(g.store.active))?.1.id, rowID)
        XCTAssertEqual(shown.undoRowID, rowID)
    }

    /// Logs every open set from the lock screen, two minutes apart.
    private func logEverything(_ g: Gym) async throws {
        var guardCount = 0
        while let s = g.store.active, LiveWorkoutProjection.phase(s) != .complete, guardCount < 60 {
            guardCount += 1
            XCTAssertNotEqual(g.sink.last?.phase, .complete)
            if g.sink.last?.phase == .resting { try await perform(g, .go) }
            g.clock.advance(120)
            try await perform(g, .finish)
            XCTAssertNotNil(g.store.active, "FINISH did something before the plan was complete")
            try await perform(g, .log(row: try XCTUnwrap(g.sink.last?.rowID)))
        }
    }

    func testFinishAppearsOnlyWhenPlanComplete() async throws {
        let g = try gym()
        _ = try g.store.startQuick(minutes: 40)
        await flush(g.hub)
        XCTAssertEqual(g.sink.last?.phase, .working)
        try await logEverything(g)
        let shown = try XCTUnwrap(g.sink.last)
        XCTAssertEqual(shown.phase, .complete, "After the last set: ALL SETS IN. and FINISH, no rest clock")
        XCTAssertEqual(shown.setsDone, shown.setsPlanned)
        XCTAssertEqual(shown.setsPlanned, 12)
        XCTAssertNil(shown.rest)
        XCTAssertNotNil(shown.undoRowID, "The last set can still be taken back")
        XCTAssertTrue(g.sink.shows.dropLast().allSatisfy { $0.state.phase != .complete })
        // Taking the last set back hides FINISH again.
        try await perform(g, .undo(row: try XCTUnwrap(shown.undoRowID)))
        XCTAssertEqual(g.sink.last?.phase, .working)
        try await perform(g, .finish)
        XCTAssertNotNil(g.store.active)
    }

    func testFinishIntentSettlesOnceAndShowsCards() async throws {
        let g = try gym()
        let id = try g.store.startQuick(minutes: 40)
        await flush(g.hub)
        try await logEverything(g)
        let expected = try g.store.finishPreview().cards
        XCTAssertEqual(expected, 3)
        try await perform(g, .finish)
        XCTAssertNil(g.store.active)
        let session = try XCTUnwrap(ModelContext(g.db).fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == id })
        XCTAssertEqual(session.outcome, "completed")
        let ended = session.endedAt
        XCTAssertEqual(g.sink.ends.count, 1)
        let done = try XCTUnwrap(g.sink.ends.first?.final)
        XCTAssertEqual(done.phase, .done)
        XCTAssertEqual(done.cards, expected)
        XCTAssertEqual(g.sink.ends.first?.dismissAt, g.clock.date.addingTimeInterval(g.hub.doneLinger))
        XCTAssertEqual(UserDefaults.standard.string(forKey: TrainingAppDelegate.pendingKey), id.uuidString,
                       "The app opens on the result next time")
        XCTAssertEqual(try g.cards.settle(workoutID: id).packs.first { $0.reason == .workout }?.cardCount, expected)
        // A second FINISH (a double tap) settles nothing again and sends nothing.
        g.clock.advance(30)
        try await g.hub.perform(.finish, workoutID: id)
        await flush(g.hub)
        XCTAssertEqual(g.sink.ends.count, 1)
        let again = try XCTUnwrap(ModelContext(g.db).fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == id })
        XCTAssertEqual(again.endedAt, ended)
        XCTAssertEqual(try ModelContext(g.db).fetchCount(FetchDescriptor<WorkoutSession>()), 1)
    }

    func testActivityLivesForWholeWorkout() async throws {
        let g = try gym()
        let id = try g.store.startQuick(minutes: 40)
        await flush(g.hub)
        XCTAssertEqual(g.sink.shows.first?.state.phase, .working, "The activity starts with the workout, not with the first rest")
        try await logEverything(g)
        XCTAssertTrue(g.sink.shows.allSatisfy { $0.id == id })
        XCTAssertTrue(g.sink.ends.isEmpty, "Nothing ends the activity mid-workout")
        XCTAssertTrue(Set(g.sink.shows.map(\.state.phase)).isSuperset(of: [.working, .resting, .complete]))
        try await perform(g, .finish)
        XCTAssertEqual(g.sink.ends.map(\.id), [id])
        // A workout finished in the app ends its activity at once.
        let second = try g.store.startQuick(minutes: 20)
        await flush(g.hub)
        XCTAssertEqual(g.sink.shows.last?.id, second)
        _ = try g.store.finish(.abandoned)
        await flush(g.hub)
        XCTAssertEqual(g.sink.ends.last?.id, second)
        XCTAssertNil(g.sink.ends.last?.final)
        XCTAssertNil(g.sink.ends.last?.dismissAt)
    }

    func testActivityUpdatesOnlyOnChange() async throws {
        let g = try gym()
        _ = try g.store.startQuick(minutes: 40)
        await flush(g.hub)
        XCTAssertEqual(g.sink.shows.count, 1)
        let first = try XCTUnwrap(g.sink.last?.rowID)
        // Nothing changed: no update, however often the app re-reads.
        for _ in 0..<3 { g.hub.publish() }
        try g.store.refresh()
        try g.store.refresh()
        await flush(g.hub)
        XCTAssertEqual(g.sink.shows.count, 1)
        // A scripted workout: each real change is one update.
        let heavier = try XCTUnwrap(g.sink.last).canHeavier ? 1 : 0
        let script: [(LockAction?, Int)] = [
            (.reps(row: first, by: 1), 1), (.reps(row: first, by: -1), 1), (.weight(row: first, by: 1), heavier),
            (.log(row: first), 1), (.restAdjust(seconds: 15), 1), (.restAdjust(seconds: 40), 0), (.go, 1),
            (.go, 0), (.undo(row: UUID()), 0), (.log(row: first), 0),
        ]
        var expected = 1
        for (action, more) in script {
            if let action { try await perform(g, action) }
            expected += more
            XCTAssertEqual(g.sink.shows.count, expected, "\(String(describing: action))")
        }
        // The in-app logger's own changes reach the activity the same way.
        let next = try XCTUnwrap(g.sink.last?.rowID)
        g.clock.advance(60)
        _ = try g.store.logSet(next, kg: try row(g.store, next).kg, reps: try row(g.store, next).reps)
        await flush(g.hub)
        XCTAssertEqual(g.sink.shows.count, expected + 1)
        XCTAssertEqual(g.sink.last?.phase, .resting)
        // Consecutive updates always differ.
        for (a, b) in zip(g.sink.shows, g.sink.shows.dropFirst()) { XCTAssertNotEqual(a.state, b.state) }
    }

    func testIntentsWorkWhenAppWasNotRunning() async throws {
        // The app's stores start the workout, then the process is gone; only the container remains.
        let g = try gym(attach: false)
        let id = try g.store.startQuick(minutes: 40)
        let view = try XCTUnwrap(g.store.active)
        let rowID = try XCTUnwrap(LiveWorkoutProjection.target(view)?.1.id)
        let sink = RecordingLockSink()
        let cold = LiveWorkout(container: g.db, sink: sink, now: { g.clock.date })
        XCTAssertNil(cold.parts)
        try await cold.perform(.log(row: rowID), workoutID: id)
        await flush(cold)
        XCTAssertTrue(cold.cold, "The intent opened the stores itself")
        XCTAssertNotNil(try XCTUnwrap(cold.parts).store.active?.entries.flatMap(\.rows).first { $0.id == rowID }?.completedAt)
        XCTAssertEqual(sink.last?.phase, .resting)
        XCTAssertNotNil(cold.parts?.rest.end, "The rest notification is armed by the cold controller")
        // The app's own store sees the change once it reads again, and takes over when the screens attach.
        try g.store.refresh()
        XCTAssertNotNil(try row(g.store, rowID).completedAt)
        cold.attach(store: g.store, rest: g.rest, coach: g.coach)
        XCTAssertFalse(cold.cold)
        try await cold.perform(.go, workoutID: id)
        XCTAssertNil(g.store.active?.restDeadline)
    }
}

/// Device report 2026-11-28 (on the phone the lock-screen keys did not act in place): every key states that it runs
/// on the locked phone without asking to unlock, and (iOS 27) that it runs in the app, never in the widget extension
/// whose copy of the key does nothing. The simulator's lock screen has no passcode, so the UI test cannot catch a
/// key that would ask.
final class LockKeyPolicyTests: XCTestCase {
    private let keys: [any AppIntent.Type] = [
        LockLogSetIntent.self, LockMissedSetIntent.self, LockRepsIntent.self, LockWeightIntent.self,
        LockRestAdjustIntent.self, LockGoIntent.self, LockUndoIntent.self, LockFinishIntent.self,
        LockCardioIntent.self, LockResumeIntent.self, LockAddDropIntent.self, LockLogDropIntent.self,
    ]

    func testEveryKeyActsOnTheLockedPhoneInTheApp() {
        for key in keys {
            XCTAssertEqual(key.authenticationPolicy, .alwaysAllowed, "\(key)")
            XCTAssertFalse(key.isDiscoverable, "\(key)")
        }
    }
}
