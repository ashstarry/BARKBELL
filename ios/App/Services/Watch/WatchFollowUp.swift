// SPDX-License-Identifier: AGPL-3.0-only
import CoachDirector
import Foundation
import WatchLink

/// FIXLIST-001 item 6: a workout the watch finished takes the phone to its result once.
///
/// `PhoneWatchService` tells it about every watch-made change (`watchChanged(from:to:)`); a change that ends the
/// workout on the wrist (a summary appears) queues that workout's result. The shell asks `take(...)` while the app is
/// active (its one-second loop, so both "active when the watch finished" and "becomes active later" are covered) and,
/// when it returns an id, routes it exactly like the in-app finish: `navigation.finish(workoutID:)`, which presents
/// `RewardNavigation.showResult(workoutID:)`. A result is handed out once: it is then remembered as seen, also across
/// launches (device-only defaults; "Delete my data" removes them with the app's defaults).
@MainActor final class WatchFinishedResults {
    private let defaults: UserDefaults
    private let now: () -> Date
    static let pendingKey = "training.watch.finishedResult"
    static let seenKey = "training.watch.seenResults"
    /// How many shown results are remembered (the watch addresses workouts of the last two days only).
    static let seenLimit = 20
    /// DECISION: a queued result older than this is dropped instead of popping up much later (the list is silent).
    static let lifetime: TimeInterval = 12 * 3600

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = AppClock.now) {
        self.defaults = defaults
        self.now = now
    }

    /// The workout whose result waits to be shown, if any.
    var pending: UUID? {
        (defaults.dictionary(forKey: Self.pendingKey)?["id"] as? String).flatMap(UUID.init(uuidString:))
    }

    private var queuedAt: Date? { defaults.dictionary(forKey: Self.pendingKey)?["at"] as? Date }

    /// Results already shown (newest last).
    var seen: [UUID] { (defaults.stringArray(forKey: Self.seenKey) ?? []).compactMap(UUID.init(uuidString:)) }

    /// A watch message changed the workout from `before` to `after`. When the wrist ended it (finish or unwell: the
    /// summary appears and the workout no longer runs), its result is queued — unless it was already shown.
    func watchChanged(from before: WorkoutState, to after: WorkoutState) {
        guard !after.running, after.summary != nil, before.summary == nil || before.session != after.session else {
            return
        }
        queue(after.session)
    }

    /// Queue the result of a workout the watch ended. A result already shown is never queued again.
    func queue(_ workoutID: UUID) {
        guard !seen.contains(workoutID) else { return }
        defaults.set(["id": workoutID.uuidString, "at": now()], forKey: Self.pendingKey)
    }

    /// Remember a result as shown (also when the user reached it another way) and drop it from the queue.
    func markSeen(_ workoutID: UUID) {
        var ids = (defaults.stringArray(forKey: Self.seenKey) ?? []).filter { $0 != workoutID.uuidString }
        ids.append(workoutID.uuidString)
        defaults.set(Array(ids.suffix(Self.seenLimit)), forKey: Self.seenKey)
        if pending == workoutID { defaults.removeObject(forKey: Self.pendingKey) }
    }

    /// The result to present now, or nil; a returned id is marked seen, so it comes back only once.
    /// - Parameters:
    ///   - appActive: the scene is in the foreground (`scenePhase == .active`).
    ///   - presenting: something else is up: the Settings sheet, a reward or result flow, or a reward request
    ///     waiting to be presented. Then the result waits.
    ///   - route: the workout cover's route. Nil, or the finished workout's own logger / cardio page (now showing
    ///     a workout that ended), lets it through; any other page (exercise detail, setup, another workout) waits.
    ///   - liveWorkout: the workout running on the phone now. Another workout running drops the queued result
    ///     (DECISION: the user moved on; a result popping up mid-workout would get in the way).
    func take(appActive: Bool, presenting: Bool, route: TrainingRoute?, liveWorkout: UUID?) -> UUID? {
        guard let id = pending else { return nil }
        if seen.contains(id) || (queuedAt.map { now().timeIntervalSince($0) > Self.lifetime } ?? true)
            || (liveWorkout != nil && liveWorkout != id)
        {
            defaults.removeObject(forKey: Self.pendingKey)
            return nil
        }
        guard appActive, !presenting else { return nil }
        switch route {
        case nil: break
        case .workout(let shown), .cardio(let shown): guard shown == id else { return nil }
        case .detail, .setup: return nil
        }
        markSeen(id)
        return id
    }
}

/// FIXLIST-001 item 7: the phone's coach hears every set logged on the wrist.
///
/// The event is the one the phone's own logger sends for the same set (`WorkoutLoggerView`), so budgets, cool-downs
/// and the day's story stay true whichever device logged. While the phone is locked or in the background the set is
/// `LoggedSet.stateOnly`: the director updates its state and issues no moment (the watch already gave the feedback).
enum WristCoach {
    /// The coach events for what a watch message just logged (`before` → `after`), read back from the store's live
    /// workout; empty when the message logged nothing (an undo, a rest change, a finish…).
    /// - Parameter foreground: the phone app is active and unlocked; then the events are exactly the logger's.
    @MainActor static func events(
        from before: WorkoutState, to after: WorkoutState, store: TrainingStore, foreground: Bool
    ) -> [CoachEvent] {
        guard before.running, after.running, before.session == after.session,
            done(after) > done(before), let live = store.active, live.id == after.session,
            let rowID = live.undoableSetID,
            let entry = live.entries.first(where: { $0.rows.contains { $0.id == rowID } }),
            let row = entry.rows.first(where: { $0.id == rowID }), let move = store.catalogue[entry.exerciseID]
        else { return [] }
        let work = live.entries.flatMap(\.rows).filter { !$0.isWarmup }
        let awayMiss = !foreground && row.isFailed
        var set = LoggedSet(
            exercise: CoachSession.exercise(move), kg: entry.timed ? 0 : row.kg,
            reps: entry.timed || awayMiss ? 0 : row.reps)
        set.personalRecord = row.isPR
        set.previousKg = entry.previousKg
        set.targetReps = entry.timed ? nil : entry.targetReps
        set.plannedSets = work.count
        set.completedSets = work.filter { $0.completedAt != nil }.count
        set.stateOnly = !foreground
        if foreground {
            if row.isFailed { return [.setFailed] }
            if row.isWarmup {
                let remaining = entry.rows.contains { $0.isWarmup && $0.completedAt == nil && !$0.isFailed }
                return remaining ? [] : [.warmupCompleted]
            }
            return [.setLogged(set)]
        }
        // Away from the phone: warm-ups carry no coach state; a missed set is a failure for the director's state.
        // DECISION: `.setFailed` has no state-only form, so a wrist miss is sent as a state-only set at RPE 10 (the
        // director's own failure mark: the next sets are protected from teasing, as after the phone's `.setFailed`).
        if row.isWarmup { return [] }
        if awayMiss { set.rpe = 10 }
        return [.setLogged(set)]
    }

    private static func done(_ state: WorkoutState) -> Int {
        state.moves.reduce(0) { $0 + $1.rows.filter { $0.status != .pending }.count }
    }
}
