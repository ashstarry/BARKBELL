// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import OpenGymCore

/// Turns the live workout into what the lock screen shows (`BarkbellWorkoutAttributes.ContentState`). Pure reading:
/// the same session always gives the same state, so the controller can compare and skip identical updates.
@MainActor
enum LiveWorkoutProjection {
    typealias State = BarkbellWorkoutAttributes.ContentState

    struct Profile: Equatable {
        var coach = "mack", tier = "chill", language = "en"
    }

    /// Seconds from the set's end to red (`WorkoutClockPhase.redAfter`; DEBUG: `-training-system-rest` shortens it
    /// to 10 s so the system-surface test sees every colour in a short run).
    static var redAfter: TimeInterval {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-training-system-rest") { return 10 }
        #endif
        return WorkoutClockPhase.redAfter
    }

    /// The open row the keys act on: the first open row of the logger's current exercise, otherwise the first open
    /// row of the exercises after it in plan order (wrapping round), so the lock screen walks on to the next exercise
    /// by itself. Open = neither logged nor missed.
    static func target(_ s: TrainingSessionView) -> (TrainingEntryView, TrainingSetView)? {
        let entries = s.entries
        guard !entries.isEmpty else { return nil }
        let start = s.current.flatMap { c in entries.firstIndex { $0.id == c.id } } ?? 0
        for k in 0..<entries.count {
            let entry = entries[(start + k) % entries.count]
            if let row = entry.rows.first(where: isOpen) { return (entry, row) }
        }
        return nil
    }

    static func isOpen(_ row: TrainingSetView) -> Bool { row.completedAt == nil && !row.isFailed }

    /// The surface's phase. Every set in (and the cardio block done, or none planned) → `complete`, before any rest:
    /// after the last set there is nothing to rest for (the wrist does the same, `docs/02` §5.34).
    static func phase(_ s: TrainingSessionView) -> BarkbellWorkoutAttributes.Phase {
        let cardioOpen = s.cardioMinutes > 0 && !s.cardioDone
        let cardioBegan = s.cardioStartedAt != nil || s.cardioPaused
        if target(s) == nil { return cardioOpen ? .cardio : .complete }
        if cardioBegan && !s.cardioDone { return .cardio }
        return s.restDeadline != nil ? .resting : .working
    }

    static func state(
        of s: TrainingSessionView, store: TrainingStore, profile: Profile, now: Date
    ) -> State {
        let locale = TrainingNumber.appLocale(for: profile.language)
        let es = profile.language.hasPrefix("es")
        let unit = store.unit
        func weight(_ kg: Double) -> String { WorkoutCopy.number(Mass.kilograms(kg).value(in: unit), locale) }
        func name(_ id: String) -> String { WorkoutCopy.exercise(store.catalogue[id], locale) }
        func bodyweight(_ entry: TrainingEntryView) -> Bool {
            store.catalogue[entry.exerciseID]?.movement.equipment == "body weight"
        }
        /// "205 × 8", "BW × 12", "45 S".
        func amount(_ entry: TrainingEntryView, _ row: TrainingSetView) -> String {
            if entry.timed { return String(row.reps) + " S" }
            let load = row.kg == 0 && bodyweight(entry) ? SharedCopy.text("lock.bw", .lock, language: profile.language) : weight(row.kg)
            return load + " × " + String(row.reps)
        }
        let phase = phase(s)
        var state = State(
            phase: phase, coach: profile.coach, language: es ? "es" : "en", tier: profile.tier, rowID: nil,
            exercise: "", warmup: false, setIndex: 0, setTotal: 0, weight: "", unit: unit.rawValue.uppercased(),
            reps: "", timed: false, canLighter: false, canHeavier: false, canFewer: false, last: nil, nextLift: nil,
            nextSet: nil, pack: min(3, max(0, s.cardsGained)), rest: nil, undo: nil, undoRowID: nil, setsDone: 0,
            setsPlanned: 0, cardio: nil, cards: 0)
        let working = s.entries.flatMap(\.rows).filter { !$0.isWarmup }
        state.setsPlanned = working.count
        state.setsDone = working.filter { !isOpen($0) }.count
        if let id = s.undoableSetID, let entry = s.entries.first(where: { e in e.rows.contains { $0.id == id } }),
            let row = entry.rows.first(where: { $0.id == id })
        {
            state.undo = amount(entry, row)
            state.undoRowID = id
        }
        if let (entry, row) = target(s) {
            let group = entry.rows.filter { $0.isWarmup == row.isWarmup }
            state.rowID = row.id
            state.exercise = name(entry.exerciseID)
            state.warmup = row.isWarmup
            state.setIndex = (group.firstIndex { $0.id == row.id } ?? 0) + 1
            state.setTotal = group.count
            state.timed = entry.timed
            state.reps = String(row.reps)
            state.canFewer = row.reps > (entry.timed ? 5 : 1)
            let bw = !entry.timed && row.kg == 0 && bodyweight(entry)
            if !entry.timed && !bw {
                state.weight = weight(row.kg)
                state.canLighter = ((try? store.nextLoadableWeight(from: row.kg, exerciseID: entry.exerciseID, up: false)) ?? nil) != nil
                state.canHeavier = ((try? store.nextLoadableWeight(from: row.kg, exerciseID: entry.exerciseID, up: true)) ?? nil) != nil
            }
            if let kg = row.previousKg, let reps = row.previousReps {
                state.last = entry.timed ? String(reps) + " S" : weight(kg) + " × " + String(reps)
            }
            let lastOfExercise = entry.rows.filter(isOpen).count == 1
            if phase == .working, lastOfExercise,
                let following = ExerciseOrder.following(s.entries, after: entry.id)
            {
                state.nextLift = name(following.exerciseID)
            }
            if phase == .resting {
                // While resting, NEXT names the exercise when the next set is another exercise's.
                let lastLogged = s.entries.first { e in e.rows.contains { $0.id == s.undoableSetID } }
                if let lastLogged, lastLogged.id != entry.id { state.nextLift = name(entry.exerciseID) }
                else { state.nextSet = amount(entry, row) }
            }
        }
        if phase == .resting, let deadline = s.restDeadline {
            let start = min(s.lastLoggedAt ?? now, deadline)
            // TASK-027: white for the time the next set should take, yellow, then red (never on CHILL).
            let setEnd = deadline.addingTimeInterval(Double(s.nextSet?.seconds ?? 0))
            state.rest = .init(
                start: start, deadline: deadline, setEnd: setEnd,
                lateFrom: profile.tier == "chill" ? nil : setEnd.addingTimeInterval(redAfter),
                overtime: now >= setEnd, nearEnd: deadline.timeIntervalSince(now) <= 10)
            // "SET 3 OF 4" on the white clock: the set the rest leads to.
            if let next = s.nextSet, state.rowID == nil || state.rowID == next.rowID {
                state.setIndex = next.index
                state.setTotal = next.total
                state.warmup = next.warmup
            }
        }
        if phase == .working, let from = s.firstSetFrom, let next = s.nextSet, state.rowID == next.rowID {
            // TASK-030: the workout's first set: the white clock beside LOG, forgiving (never yellow or red).
            let setEnd = from.addingTimeInterval(Double(next.seconds))
            state.rest = .init(start: from, deadline: from, setEnd: setEnd, lateFrom: nil, overtime: false,
                               nearEnd: false, first: true)
        }
        // TASK-027: a paused workout shows PAUSED and RESUME only (a finished plan still shows FINISH).
        if s.pausedAt != nil, phase != .complete {
            state.phase = .paused
            state.rest = nil
        }
        if phase == .cardio {
            let run: BarkbellWorkoutAttributes.Cardio.Run =
                s.cardioStartedAt != nil ? .running : s.cardioPaused ? .paused : .ready
            state.exercise = WorkoutCopy.text(CardioWorkbenchView.name(s.suggestedCardio), locale)
            state.cardio = .init(
                run: run, elapsed: s.cardioElapsedSeconds, since: s.cardioStartedAt,
                goalSeconds: s.cardioGoalSeconds)
            state.rowID = nil
        }
        return state
    }

    /// The finished workout's last face: DONE! and the cards its pack holds.
    static func done(after state: State?, profile: Profile, cards: Int) -> State {
        var done = state ?? State(
            phase: .done, coach: profile.coach, language: profile.language, tier: profile.tier, rowID: nil,
            exercise: "", warmup: false, setIndex: 0, setTotal: 0, weight: "", unit: "", reps: "", timed: false,
            canLighter: false, canHeavier: false, canFewer: false, last: nil, nextLift: nil, nextSet: nil, pack: 0,
            rest: nil, undo: nil, undoRowID: nil, setsDone: 0, setsPlanned: 0, cardio: nil, cards: 0)
        done.phase = .done
        done.rowID = nil
        done.rest = nil
        done.undo = nil
        done.undoRowID = nil
        done.cardio = nil
        done.cards = cards
        done.pack = cards
        return done
    }
}
