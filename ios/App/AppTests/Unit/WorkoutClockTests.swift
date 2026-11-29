// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import CoachDirector
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-027: the workout clock's logic that can silently go wrong — how long a set should take, the clock's look from
/// the times and the tier, the coach's overtime stages on the new clock, the pause (the phase is kept, paused time is
/// left out, alerts are withdrawn and armed again) and "all sets done" (what the finish fill would write; one undo).
final class WorkoutClockTests: XCTestCase {
    final class Clock {
        var date = Date(timeIntervalSince1970: 1_795_622_400)
        func advance(_ seconds: Double) { date.addTimeInterval(seconds) }
    }

    // MARK: How long a set should take

    func testSetLengthFounderExamples() {
        func seconds(_ equipment: String, _ name: String, _ reps: Int, category: String = "strength") -> Int {
            SetLength.seconds(equipment: equipment, category: category, name: name,
                              perSide: SetLength.oneLimb(name: name), timed: false, amount: reps)
        }
        XCTAssertEqual(seconds("barbell", "barbell bench press", 8), 75)
        XCTAssertEqual(seconds("dumbbell", "dumbbell biceps curl", 12), 75)
        XCTAssertEqual(seconds("leverage machine", "lever seated row", 15), 88)  // 87.5, half up
        XCTAssertEqual(seconds("body weight", "push-up", 20, category: "calisthenics"), 98)  // 97.5
        XCTAssertEqual(seconds("dumbbell", "dumbbell one arm bent-over row", 10), 128)  // 127.5, a side each
        // Olympic: 6 s a rep; a slow name +2 s a rep; a hold: its seconds + 20; never under 60 or over 240.
        XCTAssertEqual(seconds("olympic barbell", "power clean", 5, category: "olympic"), 63)  // (30 + 20) × 1.25 = 62.5
        XCTAssertEqual(seconds("barbell", "barbell tempo squat", 8), 95)  // (56 + 20) × 1.25
        XCTAssertEqual(SetLength.seconds(equipment: "body weight", category: "isometric", name: "front plank",
                                         perSide: false, timed: true, amount: 45), 81)  // 81.25
        XCTAssertEqual(SetLength.seconds(equipment: "body weight", category: "isometric", name: "side plank",
                                         perSide: true, timed: true, amount: 40), 125)  // (80 + 20) × 1.25
        XCTAssertEqual(seconds("body weight", "push-up", 3, category: "calisthenics"), 60)
        XCTAssertEqual(seconds("barbell", "barbell deadlift", 60), 240)
        XCTAssertFalse(SetLength.oneLimb(name: "single leg push up"))
        XCTAssertTrue(SetLength.oneLimb(name: "lever unilateral row"))
    }

    // MARK: The look from the times and the tier

    func testPhaseBoundaries() {
        let end = Date(timeIntervalSince1970: 1_000_000)
        func at(_ offset: Double, window: Double = 75, gentle: Bool = false) -> WorkoutClockPhase {
            WorkoutClockPhase.at(end.addingTimeInterval(offset), restEnd: end, window: window, gentle: gentle)
        }
        XCTAssertEqual(at(-0.01), .rest)
        XCTAssertEqual(at(0), .set)
        XCTAssertEqual(at(74.99), .set)
        XCTAssertEqual(at(75), .runningLate)
        XCTAssertEqual(at(75 + 119.99), .runningLate)
        XCTAssertEqual(at(75 + 120), .late)
        XCTAssertEqual(at(10_000), .late)
        // CHILL never turns red.
        XCTAssertEqual(at(75 + 120, gentle: true), .runningLate)
        XCTAssertEqual(at(10_000, gentle: true), .runningLate)
        XCTAssertEqual(at(10, gentle: true), .set)
        // No set length known: yellow from the rest's end.
        XCTAssertEqual(at(0, window: 0), .runningLate)
        // The lock screen's state reads the same ladder from its dates (red only when it has a red date).
        let rest = BarkbellWorkoutAttributes.Rest(
            start: end.addingTimeInterval(-90), deadline: end, setEnd: end.addingTimeInterval(75),
            lateFrom: end.addingTimeInterval(195), overtime: false, nearEnd: false)
        for offset in [-1.0, 0, 74, 75, 194, 195, 600] {
            XCTAssertEqual(rest.phase(at: end.addingTimeInterval(offset)), at(offset), "\(offset)")
        }
        var chill = rest
        chill.lateFrom = nil
        XCTAssertEqual(chill.phase(at: end.addingTimeInterval(600)), .runningLate)
    }

    // MARK: The coach's overtime stages on the new clock

    func testOvertimeStagesCountFromTheSetsEnd() {
        let end = Date(timeIntervalSince1970: 1_000_000)
        func stage(_ offset: Double, window: Double) -> Int {
            WorkoutClockPhase.overtimeStage(
                lateness: WorkoutClockPhase.lateness(end.addingTimeInterval(offset), restEnd: end, window: window))
        }
        // Before: 30 s after the rest's end was already the first stage. Now the set's time comes first.
        XCTAssertEqual(stage(30, window: 75), 0)
        XCTAssertEqual(stage(75 + 29, window: 75), 0)
        XCTAssertEqual(stage(75 + 30, window: 75), 1)  // the gentle line, 30 s into yellow
        XCTAssertEqual(stage(75 + 119, window: 75), 1)
        XCTAssertEqual(stage(75 + 120, window: 75), 2)  // the change to red
        XCTAssertEqual(stage(75 + 239, window: 75), 2)
        XCTAssertEqual(stage(75 + 240, window: 75), 3)  // the full-screen interrupt
        XCTAssertEqual(stage(5000, window: 75), 3)  // and nothing after it
        XCTAssertEqual(stage(128 + 30, window: 128), 1)
    }

    /// The rest session arms the rest-over notice at zero and the overtime notice for the change to red (the
    /// director's stage rules on the new clock are in the CoachDirector package's tests).
    @MainActor func testRestSessionArmsTheOvertimeNoticeForTheChangeToRed() throws {
        let coach = CoachSession(persist: false, automaticDismissal: false, audio: CoachAudio(muted: true))
        let profile = UserProfile()
        profile.tier = "drill"
        coach.configure(profile)
        coach.send(.workoutStarted(id: "w"))
        let rest = RestSession(coach: coach)
        rest.liftingWindow = { 75 }
        var alerts: [(RestNotifications.Kind, Date?)] = []
        rest.alertTrace = { alerts.append(($0, $1)) }
        defer { rest.finish(); coach.send(.workoutFinished()) }
        let deadline = Date().addingTimeInterval(60)
        rest.start(workoutID: UUID(), deadline: deadline, heavy: false)
        XCTAssertEqual(alerts.first { $0.0 == .timer }?.1, deadline)
        if let overtime = alerts.first(where: { $0.0 == .overtime })?.1 {
            XCTAssertEqual(overtime, deadline.addingTimeInterval(75 + 120))
        }
    }

    // MARK: Pause

    private func saved(_ result: TrainingLogResult) throws {
        guard case .saved = result else { return XCTFail("the set was not saved") }
    }

    @MainActor private func gym() throws -> (ModelContainer, TrainingStore, Clock) {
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
        t.chooseVenue("home", in: &setup)
        setup.equipment = []
        setup.machineKinds = []
        try t.completeSetup(setup)
        return (db, t, clock)
    }

    @MainActor private func session(_ db: ModelContainer, _ id: UUID) throws -> WorkoutSession {
        try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == id })
    }

    @MainActor func testPauseKeepsThePhaseAndLeavesPausedTimeOut() throws {
        let (db, store, clock) = try gym()
        let id = try store.startQuick(minutes: 40)
        let start = clock.date
        clock.advance(60)
        let row = try XCTUnwrap(store.active?.nextSet?.rowID)
        let first = try XCTUnwrap(store.active?.entries.flatMap(\.rows).first { $0.id == row })
        try saved(store.logSet(row, kg: first.kg, reps: first.reps))
        let window = Double(try XCTUnwrap(store.active?.nextSet?.seconds))
        for (wait, pause) in [(30.0, 2 * 3600.0), (90 + window / 2, 61), (90 + window + 50, 7), (90 + window + 200, 999)] {
            // Log a fresh set so each case starts from a new rest.
            let open = try XCTUnwrap(store.active?.nextSet)
            let r = try XCTUnwrap(store.active?.entries.flatMap(\.rows).first { $0.id == open.rowID })
            try saved(store.logSet(r.id, kg: r.kg, reps: r.reps))
            let deadline = try XCTUnwrap(store.active?.restDeadline)
            let window = Double(try XCTUnwrap(store.active?.nextSet?.seconds))
            clock.advance(wait)
            let before = WorkoutClockPhase.at(clock.date, restEnd: deadline, window: window, gentle: false)
            let lateBefore = WorkoutClockPhase.lateness(clock.date, restEnd: deadline, window: window)
            let activeBefore = try XCTUnwrap(store.active).activeSeconds(at: clock.date)
            try store.pauseWorkout()
            clock.advance(pause)
            XCTAssertEqual(try XCTUnwrap(store.active).activeSeconds(at: clock.date), activeBefore, accuracy: 0.001)
            try store.adjustRest(seconds: 15)  // the clock is stopped: nothing moves it while paused
            XCTAssertEqual(store.active?.restDeadline, deadline)
            XCTAssertEqual(try store.resumeWorkout(), pause, accuracy: 0.001)
            let moved = try XCTUnwrap(store.active?.restDeadline)
            XCTAssertEqual(moved.timeIntervalSince(deadline), pause, accuracy: 0.001)
            XCTAssertEqual(WorkoutClockPhase.at(clock.date, restEnd: moved, window: window, gentle: false), before)
            XCTAssertEqual(WorkoutClockPhase.lateness(clock.date, restEnd: moved, window: window), lateBefore, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(store.active).activeSeconds(at: clock.date), activeBefore, accuracy: 0.001)
        }
        // A pause that the finish ends: it counts up to the end and no further.
        try store.pauseWorkout()
        clock.advance(300)
        try store.finish(.completed)
        let s = try session(db, id)
        let paused = 2 * 3600.0 + 61 + 7 + 999 + 300
        let ctx = ModelContext(db)
        XCTAssertEqual(TrainingStore.pausedSeconds(s, in: ctx), paused, accuracy: 0.001)
        let wall = try XCTUnwrap(s.endedAt).timeIntervalSince(start)
        XCTAssertEqual(try XCTUnwrap(s.endedAt), clock.date)
        // Apple Health gets the same pauses (as pause / resume events), so its length is the wall time minus them.
        let health = TrainingStore.pauses(s, in: ctx)
        XCTAssertEqual(health.count, 5)
        XCTAssertEqual(wall - health.reduce(0) { $0 + $1.duration }, wall - paused, accuracy: 0.001)
    }

    @MainActor func testLoggingWhilePausedResumesAtTheTap() throws {
        let (_, store, clock) = try gym()
        _ = try store.startQuick(minutes: 40)
        clock.advance(60)
        try store.pauseWorkout()
        clock.advance(600)
        let open = try XCTUnwrap(store.active?.nextSet)
        let r = try XCTUnwrap(store.active?.entries.flatMap(\.rows).first { $0.id == open.rowID })
        try saved(store.logSet(r.id, kg: r.kg, reps: r.reps))
        XCTAssertNil(store.active?.pausedAt)
        XCTAssertEqual(store.active?.pausedSeconds ?? 0, 600, accuracy: 0.001)
        // The new rest is not moved by the pause that ended before it began.
        XCTAssertEqual(try XCTUnwrap(store.active?.restDeadline).timeIntervalSince(clock.date), 90, accuracy: 1)
    }

    @MainActor func testPauseWithdrawsTheAlertsAndResumeArmsThemAtTheMovedTimes() throws {
        let (_, store, clock) = try gym()
        _ = try store.startQuick(minutes: 40)
        let coach = CoachSession(persist: false, automaticDismissal: false, audio: CoachAudio(muted: true))
        let rest = RestSession(coach: coach)
        LiveWorkout.wire(rest, to: store)
        var alerts: [(RestNotifications.Kind, Date?)] = []
        rest.alertTrace = { alerts.append(($0, $1)) }
        defer { rest.finish() }
        let open = try XCTUnwrap(store.active?.nextSet)
        let r = try XCTUnwrap(store.active?.entries.flatMap(\.rows).first { $0.id == open.rowID })
        try saved(store.logSet(r.id, kg: r.kg, reps: r.reps))
        let deadline = try XCTUnwrap(store.active?.restDeadline)
        rest.start(workoutID: try XCTUnwrap(store.active?.id), deadline: AppClock.real(deadline), heavy: false)
        XCTAssertEqual(alerts.last { $0.0 == .timer }?.1, AppClock.real(deadline))
        alerts.removeAll()
        clock.advance(20)
        try LiveWorkout.pause(store: store, rest: rest)
        XCTAssertEqual(alerts.map(\.0), [.timer, .overtime])
        XCTAssertTrue(alerts.allSatisfy { $0.1 == nil })
        alerts.removeAll()
        rest.tick(at: AppClock.real(deadline).addingTimeInterval(500))  // paused: no ticks, nothing armed
        XCTAssertTrue(alerts.isEmpty)
        clock.advance(400)
        try LiveWorkout.resume(store: store, rest: rest)
        let moved = AppClock.real(deadline.addingTimeInterval(400))
        XCTAssertEqual(alerts.first { $0.0 == .timer }?.1, moved)
        XCTAssertEqual(rest.end, moved)
    }

    // MARK: TASK-030, the first set's clock from the start

    @MainActor private func openRow(_ store: TrainingStore) throws -> TrainingSetView {
        let open = try XCTUnwrap(store.active?.nextSet)
        return try XCTUnwrap(store.active?.entries.flatMap(\.rows).first { $0.id == open.rowID })
    }

    @MainActor func testFirstSetClockRunsFromTheStartWhiteAndForgiving() throws {
        let (_, store, clock) = try gym()
        _ = try store.startQuick(minutes: 40)
        let start = clock.date
        let s = try XCTUnwrap(store.active)
        let next = try XCTUnwrap(s.nextSet)
        XCTAssertEqual(s.firstSetFrom, start)
        XCTAssertNil(s.restDeadline)
        let entry = try XCTUnwrap(s.entries.first { $0.id == next.entryID })
        let row = try XCTUnwrap(entry.rows.first { $0.id == next.rowID })
        XCTAssertEqual(next.seconds, SetLength.seconds(store.catalogue[entry.exerciseID], timed: entry.timed, amount: row.reps))
        let window = Double(next.seconds)
        // White from the start, and still white long after zero (CHILL or not): never yellow or red.
        for offset in [0.0, window - 0.01, window, window + 119, window + 120, window + 3600] {
            for gentle in [false, true] {
                XCTAssertEqual(WorkoutClockPhase.at(start.addingTimeInterval(offset), restEnd: start, window: window,
                                                    gentle: gentle, forgiving: true), .set, "\(offset)")
            }
        }
        // The same on the lock screen: the card stays `working` (LOG, −1 / +1) with the white clock beside it.
        let lock = LiveWorkoutProjection.state(of: s, store: store, profile: .init(tier: "drill"), now: clock.date)
        XCTAssertEqual(lock.phase, .working)
        XCTAssertEqual(lock.rowID, next.rowID)
        let rest = try XCTUnwrap(lock.clock)
        XCTAssertEqual(rest.first, true)
        XCTAssertEqual(rest.deadline, start)
        XCTAssertEqual(rest.setEnd, start.addingTimeInterval(window))
        XCTAssertNil(rest.lateFrom)
        XCTAssertEqual(rest.plusFrom, start.addingTimeInterval(window))
        XCTAssertEqual(rest.switches.map(\.0), [.set])
        for offset in [0.0, window, window + 300] { XCTAssertEqual(rest.phase(at: start.addingTimeInterval(offset)), .set) }
        // And on the wrist: no rest, the first set's window end.
        let port = TrainingWatchPort(store: store)
        port.clock = { clock.date }
        port.invalidate()
        XCTAssertNil(port.snapshot.restEnd)
        XCTAssertEqual(port.snapshot.setEnd, start.addingTimeInterval(window))
        // The logger draws the same clock.
        let model = LoggerModel.make(
            session: s, entry: entry, catalogue: { store.catalogue[$0] }, unit: .kg, plates: nil, deckIDs: [],
            liveCards: [], sound: nil, shakes: 0, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(model.firstSetFrom, start)
        XCTAssertNil(model.restEnd)
    }

    @MainActor func testTheFirstLoggedSetEndsTheWindowAndTheLadderIsUnchanged() throws {
        let (_, store, clock) = try gym()
        _ = try store.startQuick(minutes: 40)
        clock.advance(400)  // long past the first set's zero
        let row = try openRow(store)
        try saved(store.logSet(row.id, kg: row.kg, reps: row.reps))
        let s = try XCTUnwrap(store.active)
        XCTAssertNil(s.firstSetFrom)
        let deadline = try XCTUnwrap(s.restDeadline)
        let window = Double(try XCTUnwrap(s.nextSet?.seconds))
        let lock = LiveWorkoutProjection.state(of: s, store: store, profile: .init(tier: "drill"), now: clock.date)
        XCTAssertEqual(lock.phase, .resting)
        let rest = try XCTUnwrap(lock.clock)
        XCTAssertNil(rest.first)
        XCTAssertNil(rest.plusFrom)
        XCTAssertEqual(rest.lateFrom, deadline.addingTimeInterval(window + LiveWorkoutProjection.redAfter))
        XCTAssertEqual(rest.switches.map(\.0), [.set, .runningLate, .late])
        XCTAssertEqual(WorkoutClockPhase.at(deadline.addingTimeInterval(window), restEnd: deadline, window: window,
                                            gentle: false), .runningLate)
        // GO after the rest: no clock until the next log (the "NEXT UP" place), as before.
        try store.endRest()
        XCTAssertNil(store.active?.firstSetFrom)
        XCTAssertNil(LiveWorkoutProjection.state(of: try XCTUnwrap(store.active), store: store, profile: .init(),
                                                 now: clock.date).clock)
    }

    @MainActor func testAMissedSetOrAllSetsDoneEndsTheWindowToo() throws {
        let (_, a, _) = try gym()
        _ = try a.startQuick(minutes: 40)
        let row = try openRow(a)
        try saved(a.logSet(row.id, kg: row.kg, reps: 0, failed: true, confirmTypo: true))
        XCTAssertNil(a.active?.firstSetFrom)
        let (_, b, clock) = try gym()
        _ = try b.startQuick(minutes: 40)
        clock.advance(300)
        XCTAssertEqual(try b.logRemainingSets(entryID: try XCTUnwrap(b.active?.entries.first).id), 3)
        XCTAssertNil(b.active?.firstSetFrom)
    }

    @MainActor func testAnotherExerciseAnUndoOrATapRestartTheWindow() throws {
        let (_, store, clock) = try gym()
        _ = try store.startQuick(minutes: 40)
        clock.advance(30)
        let second = try XCTUnwrap(store.active?.entries.dropFirst().first)
        try store.selectExercise(second.id)
        XCTAssertEqual(store.active?.firstSetFrom, clock.date)
        XCTAssertEqual(store.active?.nextSet?.entryID, second.id)
        clock.advance(20)
        try store.endRest()  // a tap on the clock: the set starts now
        XCTAssertEqual(store.active?.firstSetFrom, clock.date)
        clock.advance(10)
        try store.selectExercise(second.id)  // the same exercise again: no restart
        XCTAssertEqual(store.active?.firstSetFrom, clock.date.addingTimeInterval(-10))
        let row = try openRow(store)
        try saved(store.logSet(row.id, kg: row.kg, reps: row.reps))
        clock.advance(40)
        XCTAssertNotNil(try store.undoLastSet())  // back to nothing logged: the window starts again
        XCTAssertEqual(store.active?.firstSetFrom, clock.date)
        XCTAssertNil(store.active?.restDeadline)
        let row2 = try openRow(store)
        try saved(store.logSet(row2.id, kg: row2.kg, reps: row2.reps))
        try store.endRest()
        try store.selectExercise(try XCTUnwrap(store.active?.entries.first).id)  // once a set is in: no window
        XCTAssertNil(store.active?.firstSetFrom)
    }

    @MainActor func testPauseFreezesTheFirstSetClockAndResumeContinuesIt() throws {
        let (_, store, clock) = try gym()
        _ = try store.startQuick(minutes: 40)
        let start = clock.date
        let window = Double(try XCTUnwrap(store.active?.nextSet?.seconds))
        clock.advance(window - 20)
        try store.pauseWorkout()
        XCTAssertNotNil(store.active?.pausedAt)
        clock.advance(3600)
        XCTAssertEqual(try store.resumeWorkout(), 3600, accuracy: 0.001)
        let from = try XCTUnwrap(store.active?.firstSetFrom)
        XCTAssertEqual(from, start.addingTimeInterval(3600))
        // Twenty seconds were left when it paused, and twenty are left after it.
        XCTAssertEqual(from.addingTimeInterval(window).timeIntervalSince(clock.date), 20, accuracy: 0.001)
        // A second pause adds up; a restart after it counts from the restart only.
        clock.advance(10)
        try store.pauseWorkout()
        clock.advance(50)
        try store.resumeWorkout()
        XCTAssertEqual(store.active?.firstSetFrom, start.addingTimeInterval(3650))
        try store.selectExercise(try XCTUnwrap(store.active?.entries.dropFirst().first).id)
        XCTAssertEqual(store.active?.firstSetFrom, clock.date)
        // The lock card shows PAUSED (no clock) while paused.
        try store.pauseWorkout()
        let lock = LiveWorkoutProjection.state(of: try XCTUnwrap(store.active), store: store, profile: .init(), now: clock.date)
        XCTAssertEqual(lock.phase, .paused)
        XCTAssertNil(lock.rest)
    }

    @MainActor func testNoOvertimeLineOrNoticeBeforeTheFirstSet() throws {
        let (_, store, clock) = try gym()
        _ = try store.startQuick(minutes: 40)
        let coach = CoachSession(persist: false, automaticDismissal: false, audio: CoachAudio(muted: true))
        let profile = UserProfile()
        profile.tier = "savage"
        coach.configure(profile)
        let id = try XCTUnwrap(store.active?.id)
        coach.send(.workoutStarted(id: id.uuidString))
        let rest = RestSession(coach: coach)
        rest.configure(profile)
        LiveWorkout.wire(rest, to: store)
        var alerts: [(RestNotifications.Kind, Date?)] = []
        rest.alertTrace = { alerts.append(($0, $1)) }
        defer { rest.finish(); coach.send(.workoutFinished()) }
        rest.restore(workoutID: id, deadline: store.active?.restDeadline)
        let window = Double(try XCTUnwrap(store.active?.nextSet?.seconds))
        for offset in [window, window + 30, window + 120, window + 240, window + 900] {
            rest.tick(at: AppClock.real(clock.date.addingTimeInterval(offset)))
        }
        XCTAssertNil(rest.end)
        XCTAssertTrue(alerts.isEmpty, "\(alerts)")
        let overtime: Set<String> = ["over30", "over120", "over240"]
        XCTAssertFalse(overtime.contains(coach.current?.line.scenario.rawValue ?? ""))
        // From the first logged set on, the rest arms its notices as before.
        let row = try openRow(store)
        try saved(store.logSet(row.id, kg: row.kg, reps: row.reps))
        let deadline = try XCTUnwrap(store.active?.restDeadline)
        rest.start(workoutID: id, deadline: AppClock.real(deadline), heavy: false)
        XCTAssertEqual(alerts.first { $0.0 == .timer }?.1, AppClock.real(deadline))
    }

    // MARK: All sets done

    @MainActor func testAllSetsDoneWritesWhatTheFinishFillWouldAndOneUndoTakesItBack() throws {
        // Two identical gyms: one ends the workout after 10 minutes (the finish fill), the other taps "all sets done"
        // on the first exercise at the same moment. The first exercise's rows must come out the same.
        let (dbA, a, clockA) = try gym()
        let (dbB, b, clockB) = try gym()
        let idA = try a.startQuick(minutes: 40)
        let idB = try b.startQuick(minutes: 40)
        let startA = clockA.date, startB = clockB.date
        clockA.advance(600)
        clockB.advance(600)
        let entry = try XCTUnwrap(b.active?.entries.first)
        XCTAssertEqual(try b.logRemainingSets(entryID: entry.id), 3)
        XCTAssertNil(b.active?.restDeadline)  // no rest clock from it
        try a.finish(.completed)
        func firstRows(_ db: ModelContainer, _ id: UUID) throws -> [SetEntry] {
            let s = try session(db, id)
            let e = try XCTUnwrap((s.entries ?? []).min { $0.position < $1.position })
            return (e.sets ?? []).filter { !$0.isWarmup }.sorted { $0.position < $1.position }
        }
        let filled = try firstRows(dbA, idA), batched = try firstRows(dbB, idB)
        XCTAssertEqual(filled.count, 3)
        for (f, g) in zip(filled, batched) {
            XCTAssertEqual(try XCTUnwrap(f.completedAt).timeIntervalSince(startA),
                           try XCTUnwrap(g.completedAt).timeIntervalSince(startB), accuracy: 0.001)
            XCTAssertTrue(f.isFilledFromPlan)
            XCTAssertTrue(g.isFilledFromPlan)
            XCTAssertEqual(f.kg, g.kg)
            XCTAssertEqual(f.reps, g.reps)
            XCTAssertEqual(f.isFailed, g.isFailed)
            XCTAssertEqual(f.isPR, g.isPR)
            XCTAssertNil(g.rpe)
        }
        // The pack and the score count them as the fill would: three planned sets 120 s apart, all in.
        let live = try XCTUnwrap(b.active)
        XCTAssertEqual(live.progress, 3.0 / 12.0, accuracy: 0.0001)
        // The undo of the last action takes the whole batch back.
        let undoable = try XCTUnwrap(live.undoableSetID)
        XCTAssertEqual(undoable, batched.last?.id)
        XCTAssertNotNil(try b.undoLastSet())
        let back = try XCTUnwrap(b.active?.entries.first { $0.id == entry.id })
        XCTAssertTrue(back.rows.filter { !$0.isWarmup }.allSatisfy { $0.completedAt == nil && !$0.isFilledFromPlan })
        XCTAssertEqual(back.rows.filter { !$0.isWarmup }.map(\.reps), entry.rows.filter { !$0.isWarmup }.map(\.reps))
        XCTAssertEqual(b.active?.progress ?? -1, 0, accuracy: 0.0001)
        XCTAssertNil(b.active?.undoableSetID)
    }

    @MainActor func testAllSetsDoneLogsSetsTimeDoesNotBackWithoutPackProgress() throws {
        let (_, store, clock) = try gym()
        _ = try store.startQuick(minutes: 40)
        let start = clock.date
        clock.advance(150)  // backs one set (120 s each)
        let entry = try XCTUnwrap(store.active?.entries.first)
        XCTAssertEqual(try store.logRemainingSets(entryID: entry.id), 3)
        let rows = try XCTUnwrap(store.active?.entries.first).rows.filter { !$0.isWarmup }
        XCTAssertTrue(rows.allSatisfy { $0.completedAt != nil && $0.isFilledFromPlan })
        XCTAssertEqual(rows.map { $0.completedAt!.timeIntervalSince(start) }, [120, 120, 120])
        // Only the backed set moves the pack (the others are "rapid"), as only it would have been filled.
        XCTAssertEqual(try XCTUnwrap(store.active).progress, 1.0 / 12.0, accuracy: 0.0001)
        // A set logged after it ends the batch's undo: the undo takes that set back only.
        let next = try XCTUnwrap(store.active?.nextSet)
        let r = try XCTUnwrap(store.active?.entries.flatMap(\.rows).first { $0.id == next.rowID })
        clock.advance(60)
        try saved(store.logSet(r.id, kg: r.kg, reps: r.reps))
        XCTAssertEqual(try store.undoLastSet(), r.id)
        XCTAssertTrue(try XCTUnwrap(store.active?.entries.first).rows.filter { !$0.isWarmup }.allSatisfy { $0.completedAt != nil })
    }
}
