// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import CoachDirector
import Foundation
import Observation
import SwiftData
import UIKit

/// TASK-016: the workout-long Live Activity and the lock-screen logger behind it.
///
/// - One activity per workout: shown when a workout is live, updated only when what it shows changed, ended with the
///   workout (with a short DONE! face when the workout was finished from the lock screen).
/// - Lock-screen keys arrive as `LockAction`s (from `LockLoggerIntents.swift`) and go through the same
///   `TrainingStore` entry points as the in-app logger, followed by what the logger does after them (rest
///   notification and clock through `RestSession`, coach events), so the app, the lock screen and the wrist agree.
/// - The app's own stores are attached by `ShellRoot`; when an intent wakes the app before any screen exists, the
///   controller opens the stores itself on the app's container (`boot`) and hands over once the screens attach theirs.
@MainActor
final class LiveWorkout {
    /// The app's controller (intents reach it through `LockLoggerRouter`). Tests make their own.
    static let shared = LiveWorkout()
    /// Where the intents go: `shared`, unless a unit test points them at its own controller (the test host's screens
    /// attach their own stores to `shared` whenever they launch).
    static var intentTarget: LiveWorkout { testTarget ?? shared }
    static var testTarget: LiveWorkout?

    struct Parts {
        let store: TrainingStore
        let rest: RestSession
        let coach: CoachSession
    }

    var sink: any LiveWorkoutSink
    /// How long the DONE! face stays on the lock screen after a lock-screen finish.
    var doneLinger: TimeInterval = 5 * 60
    let now: () -> Date
    private(set) var container: ModelContainer?
    private(set) var parts: Parts?
    /// The parts were opened here (cold start), not handed over by the screens.
    private(set) var cold = false
    private var enabled = true
    private var published: (id: UUID, state: BarkbellWorkoutAttributes.ContentState)?
    private var queue: Task<Void, Never>?
    /// The last error a lock-screen action met (the surface is re-drawn from the store either way).
    private(set) var problem: Error?

    init(container: ModelContainer? = nil, sink: (any LiveWorkoutSink)? = nil, now: @escaping () -> Date = AppClock.now) {
        self.container = container
        self.sink = sink ?? ActivityKitSink()
        self.now = now
    }

    // MARK: Wiring

    /// From `BarkbellApp.init`: the container an intent opens the stores on when no screen has yet.
    func boot(container: ModelContainer?) {
        self.container = container
        // Screen fixtures freeze a state for screenshots; their sample workouts get no activity.
        // (Matched by prefix: `FixtureListTests` treats files naming the flag in full as fixture dispatchers.)
        enabled = !ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-ui-fixt") }
        #if DEBUG
        LockLoggerFixture.startIfAsked()
        #endif
    }

    /// From `ShellRoot` once it has opened its stores: the controller follows these from now on.
    func attach(store: TrainingStore, rest: RestSession, coach: CoachSession) {
        if let parts, parts.store === store, parts.rest === rest, parts.coach === coach { return }
        let sameStore = parts?.store === store
        parts = Parts(store: store, rest: rest, coach: coach)
        cold = false
        Self.wire(rest, to: store)
        rest.surfaceChanged = { [weak self] in self?.publish() }
        // The watch link opens the store at launch and hands the same one to the screens (and to a cold intent):
        // then only the rest and coach change hands, and the store is already being followed.
        if !sameStore { track(store) }
        publish()
    }

    /// Opens the stores on the app's container when an intent arrives before any screen.
    private func ensureParts() throws -> Parts {
        if let parts { return parts }
        let container = try self.container ?? BarkbellStore.makeContainer(inMemory: false)
        self.container = container
        let coach = CoachSession()
        let rest = RestSession(coach: coach)
        // The one training writer: the watch link's launch-time store when it runs (it also reaches the wrist through
        // the store's own refresh hook), otherwise stores opened here as the shell would.
        let store: TrainingStore
        if PhoneWatchService.shared != nil {
            store = try PhoneWatchService.stores(container: container, seed: nil, restDuration: nil, coach: coach, rest: rest).1
        } else {
            store = try TrainingStore(container: container, cards: try CardStore(container: container), now: now)
        }
        if let profile = try store.profile(ModelContext(container)) {
            coach.configure(profile)
            rest.configure(profile)
        }
        if let s = store.active {
            if coach.workoutID != s.id.uuidString { coach.send(.workoutStarted(id: s.id.uuidString)) }
            rest.restore(workoutID: s.id, deadline: s.restDeadline.map(AppClock.real))
        }
        let made = Parts(store: store, rest: rest, coach: coach)
        parts = made
        cold = true
        Self.wire(rest, to: store)
        rest.surfaceChanged = { [weak self] in self?.publish() }
        track(store)
        // TASK-032: a lock-screen key that started the app follows the live workout's locked voice as the shell does.
        LockedVoice.shared.follow(store, coach: coach)
        // TASK-034: and its one-second loop, which runs with the screen locked while that session is held.
        WorkoutLoop.shared.attach(training: store, rest: rest, coach: coach)
        return made
    }

    /// TASK-027: the rest session reads the next set's length and the pause from the store it works with.
    static func wire(_ rest: RestSession, to store: TrainingStore) {
        rest.liftingWindow = { [weak store] in store?.active?.nextSet.map { Double($0.seconds) } }
        rest.workoutPaused = { [weak store] in store?.active?.pausedAt != nil }
    }

    /// Re-publishes after every change of the live workout, whoever made it (logger, workbench, lock screen, wrist).
    private func track(_ store: TrainingStore) {
        withObservationTracking {
            _ = store.active
            _ = store.unit
        } onChange: { [weak self, weak store] in
            Task { @MainActor in
                guard let self, let store, self.parts?.store === store else { return }
                self.publish()
                self.track(store)
            }
        }
    }

    // MARK: Publishing

    /// TASK-019: the Live Activity's times (rest, cardio) on the real clock; identity unless the admin clock is moved.
    static func onRealClock(_ state: LockState) -> LockState {
        var state = state
        if var rest = state.rest {
            rest.start = AppClock.real(rest.start)
            rest.deadline = AppClock.real(rest.deadline)
            rest.setEnd = rest.setEnd.map(AppClock.real)
            rest.lateFrom = rest.lateFrom.map(AppClock.real)
            state.rest = rest
        }
        if var cardio = state.cardio {
            cardio.since = cardio.since.map(AppClock.real)
            state.cardio = cardio
        }
        return state
    }

    /// Pushes the current state when it differs from the last one pushed. Never ticks: clocks are system timers.
    func publish() {
        guard enabled, let store = parts?.store else { return }
        if let s = store.active {
            // TASK-019: projected on the app's clock, shown by the system on the real one.
            let state = Self.onRealClock(LiveWorkoutProjection.state(of: s, store: store, profile: profile(store), now: now()))
            if let published, published.id == s.id, published.state == state { return }
            published = (s.id, state)
            let stale = state.phase == .resting ? state.rest.map { $0.deadline > Date() ? $0.deadline : nil } ?? nil : nil
            let sink = sink
            enqueue { await sink.show(s.id, state, staleDate: stale) }
        } else if let last = published {
            // Ended in the app (finish, discard, delete my data): the activity leaves with it.
            published = nil
            let sink = sink
            enqueue { await sink.end(last.id, final: nil, dismissAt: nil) }
        }
    }

    /// Waits until every queued ActivityKit call has run.
    func settle() async {
        while let task = queue {
            await task.value
            if queue == task { queue = nil }
        }
    }

    private func enqueue(_ op: @escaping @MainActor () async -> Void) {
        let previous = queue
        queue = Task { @MainActor in
            await previous?.value
            await op()
        }
    }

    private func profile(_ store: TrainingStore) -> LiveWorkoutProjection.Profile {
        guard let p = try? store.profile(ModelContext(store.container)) else { return .init() }
        return .init(coach: p.coachID, tier: p.tier, language: p.languageCode.hasPrefix("es") ? "es" : "en")
    }

    // MARK: Lock-screen actions

    /// Performs one lock-screen key. A tap that no longer matches the workout (another row is open now, the rest is
    /// over, the set to undo changed, the plan is not complete) changes nothing; the surface is re-drawn from the store.
    func perform(_ action: LockAction, workoutID: UUID) async throws {
        let p = try ensureParts()
        problem = nil
        if let s = p.store.active, s.id == workoutID {
            do { try apply(action, p, s) } catch { problem = error }
            publish()
        } else {
            publish()
        }
        await settle()
    }

    // MARK: Quick replies to the coach's texts (TASK-014 Part A)

    /// "Finish it" on the forgotten-workout notice: the workout it names ends as the automatic save does (honest end
    /// time, nothing filled in), from the notification, without the app on screen. Nil when that workout is no longer
    /// live (already settled, finished in the app, or another one is running): a second tap changes nothing.
    @discardableResult func settleForgotten(_ workoutID: UUID) async throws -> UUID? {
        let p = try ensureParts()
        try p.store.refresh()
        guard let s = p.store.active, s.id == workoutID else { await settle(); return nil }
        let id = try p.store.finish(.automatic)
        p.rest.finish()
        p.coach.endPresentation()
        // The app opens on the saved workout's result next time (the notification-tap path).
        UserDefaults.standard.set(id.uuidString, forKey: TrainingAppDelegate.pendingKey)
        publish()
        await settle()
        return id
    }

    /// "+30 s" (`more`) or "On it" on the rest-over alert. "+30 s" moves the rest's end to thirty seconds after the
    /// tap (however late the tap) and re-arms the alert; "On it" ends the rest and starts the next set, as GO does.
    /// Returns the seconds of rest left, or nil when the workout or its rest is over.
    @discardableResult func restReply(more: Bool, workoutID: UUID) async throws -> Int? {
        let p = try ensureParts()
        try p.store.refresh()
        guard let s = p.store.active, s.id == workoutID, let deadline = s.restDeadline else { await settle(); return nil }
        var left = 0
        if more {
            let late = max(0, now().timeIntervalSince(deadline))
            try p.store.adjustRest(seconds: 30 + Int(late.rounded(.up)))
            if let moved = p.store.active?.restDeadline {
                p.rest.adopt(deadline: AppClock.real(moved))
                left = max(0, Int(moved.timeIntervalSince(now()).rounded()))
            }
        } else {
            try apply(.go, p, s)
        }
        publish()
        await settle()
        return left
    }

    private func apply(_ action: LockAction, _ p: Parts, _ s: TrainingSessionView) throws {
        let store = p.store, rest = p.rest, coach = p.coach
        let target = LiveWorkoutProjection.target(s)
        // b34: the drop card's keys act on the open drop of the set it follows (`rowID` is that set).
        let drop = LiveWorkoutProjection.phase(s) == .working ? LiveWorkoutProjection.dropTarget(s) : nil
        switch action {
        case .log(let row):
            try log(p, s, row: row, failed: false)
        case .missed(let row):
            if let drop, drop.row.id == row {
                try store.skipDrops(rowID: row)
                if let deadline = store.active?.restDeadline {
                    rest.start(workoutID: s.id, deadline: AppClock.real(deadline), heavy: false)
                }
                return
            }
            try log(p, s, row: row, failed: true)
        case .reps(let rowID, let by) where drop?.row.id == rowID:
            guard let drop else { return }
            let value = max(1, drop.row.drops[drop.index].reps + by.signum())
            if value != drop.row.drops[drop.index].reps { try store.setOpenDrop(rowID, reps: value) }
        case .weight(let rowID, let by) where drop?.row.id == rowID:
            guard let drop, by != 0, !drop.entry.bodyweight else { return }
            let current = drop.row.drops[drop.index].kg
            guard let kg = try store.nextLoadableWeight(from: current, exerciseID: drop.entry.exerciseID, up: by > 0)
            else { return }
            if abs(kg - current) > 1e-6 { try store.setOpenDrop(rowID, kg: kg) }
        case .addDrop(let row):
            // Only the offer the surface shows, while its rest runs.
            guard LiveWorkoutProjection.phase(s) == .resting, s.dropOffer?.rowID == row else { return }
            try store.addDrop(rowID: row)
            rest.stop()
            coach.endPresentation()
        case .logDrop(let row):
            guard let drop, drop.row.id == row else { return }
            let open = drop.row.drops[drop.index]
            try store.logDrop(rowID: row, kg: open.kg, reps: open.reps)
            if let deadline = store.active?.restDeadline {
                // The drops are done: the exercise's rest runs (a superset moves on).
                rest.start(workoutID: s.id, deadline: AppClock.real(deadline), heavy: false)
            }
        case .reps(let rowID, let by):
            guard LiveWorkoutProjection.phase(s) == .working, let (entry, row) = target, row.id == rowID else { return }
            let step = entry.timed ? 5 : 1
            let value = max(step, row.reps + by.signum() * step)
            if value != row.reps { try store.setOpenRow(row.id, reps: value) }
        case .weight(let rowID, let by):
            guard LiveWorkoutProjection.phase(s) == .working, let (entry, row) = target, row.id == rowID, !entry.timed
            else { return }
            if row.kg == 0 && store.catalogue[entry.exerciseID]?.movement.equipment == "body weight" { return }
            // One loadable step per tap, whatever the caller asked for; nothing lighter / heavier → no change.
            guard by != 0, let kg = try store.nextLoadableWeight(from: row.kg, exerciseID: entry.exerciseID, up: by > 0)
            else { return }
            if abs(kg - row.kg) > 1e-6 { try store.setOpenRow(row.id, kg: kg) }
        case .restAdjust(let seconds):
            // TASK-027: −15 / +15 exist only while resting (a stale key after the rest's end changes nothing).
            guard let deadline = s.restDeadline, deadline > now(), abs(seconds) == 15 else { return }
            try store.adjustRest(seconds: seconds)
            if let deadline = store.active?.restDeadline { rest.adopt(deadline: AppClock.real(deadline)) }
        case .go:
            guard s.restDeadline != nil else { return }
            try store.endRest()
            rest.stop()
            coach.endPresentation()
            coach.send(.nextSetStarted)
        case .undo(let row):
            guard s.undoableSetID == row else { return }
            try store.undoLastSet()
            rest.stop()
            coach.send(.setUndone)
        case .finish:
            guard LiveWorkoutProjection.phase(s) == .complete else { return }
            try finish(p, s)
        case .cardioStart:
            guard s.cardioMinutes > 0 || s.cardioStartedAt != nil || s.cardioPaused, !s.cardioDone else { return }
            if s.cardioPaused {
                try store.resumeCardio()
            } else if s.cardioStartedAt == nil {
                if s.restDeadline != nil {
                    try store.endRest()
                    rest.stop()
                }
                try store.beginCardio(kind: s.suggestedCardio)
            }
        case .cardioPause:
            if s.cardioStartedAt != nil { try store.pauseCardio() }
        case .cardioDone:
            guard (s.cardioStartedAt != nil || s.cardioPaused) && !s.cardioDone else { return }
            let seconds = s.cardioElapsedSeconds + Int(max(0, s.cardioStartedAt.map { now().timeIntervalSince($0) } ?? 0))
            if seconds > 0 { try store.finishCardio(kind: s.suggestedCardio, seconds: seconds) }
        case .resume:
            guard s.pausedAt != nil else { return }
            try Self.resume(store: store, rest: rest)
        }
    }

    // MARK: Pause (TASK-027)

    /// The logger's pause key: the store stops the workout's clocks, the rest session withdraws its alerts and the
    /// coach's line goes.
    static func pause(store: TrainingStore, rest: RestSession) throws {
        guard let s = store.active, s.pausedAt == nil else { return }
        try store.pauseWorkout()
        rest.pause()
    }

    /// RESUME (the logger's bar or header key, the lock screen): everything goes on from where it stopped.
    static func resume(store: TrainingStore, rest: RestSession) throws {
        guard let s = store.active, s.pausedAt != nil else { return }
        try store.resumeWorkout()
        rest.coachResumed()
        let deadline = store.active?.restDeadline.map(AppClock.real)
        if rest.end == nil, let deadline, let id = store.active?.id {
            // The rest session let go of the rest meanwhile (a wrist change while paused sends no rest): pick it up.
            rest.restore(workoutID: id, deadline: deadline)
        } else {
            rest.resume(deadline: deadline)
        }
    }

    /// The logger's tick (or its "missed a set" with no reps), then what the logger does after a saved set.
    private func log(_ p: Parts, _ s: TrainingSessionView, row rowID: UUID, failed: Bool) throws {
        let store = p.store, rest = p.rest, coach = p.coach
        guard LiveWorkoutProjection.phase(s) == .working, let (entry, row) = LiveWorkoutProjection.target(s),
            row.id == rowID
        else { return }
        if s.current?.id != entry.id {
            try store.selectExercise(entry.id)
            if let move = store.catalogue[entry.exerciseID] { coach.send(.exercisePreview(CoachSession.exercise(move))) }
        }
        // DECISION: the lock screen logs the plan's numbers moved by single steps, so the typo check (made for typed
        // numbers) is confirmed; the in-app logger still asks when a number is typed.
        let response = try store.logSet(
            row.id, kg: row.kg, reps: failed ? 0 : row.reps, failed: failed, confirmTypo: true)
        guard case .saved = response else { return }
        if rest.end != nil { rest.stop() }
        let after = store.active
        if let move = store.catalogue[entry.exerciseID] {
            // The logger's own events. Locked (the usual case here) the set is state only, as for a wrist log
            // (`WristCoach`): the director keeps count and says nothing out loud.
            let foreground = UIApplication.shared.applicationState == .active
            let pr = after?.entries.first { $0.id == entry.id }?.rows.first { $0.id == row.id }?.isPR ?? false
            var event = LoggedSet(
                exercise: CoachSession.exercise(move), kg: entry.timed ? 0 : row.kg,
                reps: entry.timed || failed ? 0 : row.reps)
            event.personalRecord = pr
            event.previousKg = entry.previousKg
            event.targetReps = entry.timed ? nil : entry.targetReps
            let work = after?.entries.flatMap(\.rows).filter { !$0.isWarmup } ?? []
            event.plannedSets = work.count
            event.completedSets = work.filter { $0.completedAt != nil }.count
            event.stateOnly = !foreground
            if foreground {
                if failed {
                    coach.send(.setFailed)
                } else if row.isWarmup {
                    let remaining = after?.entries.first { $0.id == entry.id }?.rows
                        .contains { $0.isWarmup && LiveWorkoutProjection.isOpen($0) } ?? false
                    if !remaining { coach.send(.warmupCompleted) }
                } else {
                    coach.send(.setLogged(event))
                }
            } else if !row.isWarmup {
                // As `WristCoach`: a missed set away from the screen is a state-only set at RPE 10.
                if failed { event.rpe = 10 }
                coach.send(.setLogged(event))
            }
        }
        if let deadline = after?.restDeadline {
            rest.start(workoutID: s.id, deadline: AppClock.real(deadline), heavy: !row.isWarmup && entry.targetReps <= 5)
        }
    }

    /// FINISH from the lock screen: the workout ends as the in-app finish does; the activity shows DONE! with the
    /// pack's cards for `doneLinger`, and the app opens on the result next time (the notification-tap path).
    private func finish(_ p: Parts, _ s: TrainingSessionView) throws {
        let cards = try p.store.finishPreview().cards
        let before = published?.state
        let id = try p.store.finish(.completed)
        // Forget the workout before anything re-publishes, so its activity is not ended without the DONE! face.
        published = nil
        p.rest.finish()
        p.coach.endPresentation()
        UserDefaults.standard.set(id.uuidString, forKey: TrainingAppDelegate.pendingKey)
        let done = LiveWorkoutProjection.done(after: before, profile: profile(p.store), cards: cards)
        let sink = sink, until = now().addingTimeInterval(doneLinger)
        enqueue { await sink.end(id, final: done, dismissAt: until) }
    }
}
