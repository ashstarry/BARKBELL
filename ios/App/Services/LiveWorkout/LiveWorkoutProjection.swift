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

    /// b34: the drop card's set while a drop chain runs (`dropRow`, no rest): its exercise, the logged set the drops
    /// hang on, the open drop's index and the set's place ("AFTER SET 3"). Nil otherwise.
    static func dropTarget(_ s: TrainingSessionView) -> (entry: TrainingEntryView, row: TrainingSetView, index: Int, next: TrainingNextSet)? {
        guard s.restDeadline == nil, let id = s.dropRow, let next = s.nextSet, next.rowID == id, let index = next.drop,
              let entry = s.entries.first(where: { $0.id == next.entryID }), let row = entry.rows.first(where: { $0.id == id }),
              row.drops.indices.contains(index)
        else { return nil }
        return (entry, row, index, next)
    }

    /// The surface's phase. Every set in (and the cardio block done, or none planned) → `complete`, before any rest:
    /// after the last set there is nothing to rest for (the wrist does the same, `docs/02` §5.34).
    static func phase(_ s: TrainingSessionView) -> BarkbellWorkoutAttributes.Phase {
        let cardioOpen = s.cardioMinutes > 0 && !s.cardioDone
        let cardioBegan = s.cardioStartedAt != nil || s.cardioPaused
        // b34: a drop chain runs (no rest): the drop card, even after the workout's last set.
        if dropTarget(s) != nil && !(cardioBegan && !s.cardioDone) { return .working }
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
        func bodyweight(_ entry: TrainingEntryView) -> Bool { entry.bodyweight }
        let words = { (key: String, values: [String]) in SharedCopy.text(key, .lock, language: profile.language, values: values) }
        /// "2:00".
        func clock(_ seconds: Int) -> String { String(seconds / 60) + ":" + String(format: "%02d", seconds % 60) }
        func upper(_ text: String) -> String { text.uppercased(with: locale) }
        /// A drop's load on a body-weight move ("BW+10").
        func dropLoad(_ row: TrainingSetView, _ kg: Double) -> String {
            BodyweightLift.label(kg: kg, assist: row.assist, unit: unit, word: SharedCopy.text("lock.bw", .lock, language: profile.language))
        }
        let bw = SharedCopy.text("lock.bw", .lock, language: profile.language)
        /// b29: "BW", "BW+10", "BW−20" ("PC…" in Spanish), as the phone's logger and the watch write it.
        func bodyLoad(_ row: TrainingSetView) -> String {
            BodyweightLift.label(kg: row.kg, assist: row.assist, unit: unit, word: bw)
        }
        /// "205 × 8", "BW × 12", "BW+10 × 8", "45 S".
        func amount(_ entry: TrainingEntryView, _ row: TrainingSetView) -> String {
            if entry.timed { return String(row.reps) + " S" }
            let load = bodyweight(entry) ? bodyLoad(row) : weight(row.kg)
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
            // b34: UNDO takes back the set's last logged drop first: it names that drop.
            if let drop = row.drops.last(where: \.done) {
                state.undo = entry.bodyweight ? dropLoad(row, drop.kg) + " × " + String(drop.reps) : weight(drop.kg) + " × " + String(drop.reps)
            } else {
                state.undo = amount(entry, row)
            }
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
            // b29: a body-weight move's load is written in the weight ("BW+10", no steppers, no unit); plain BW stays
            // empty (the surface writes BW).
            if !entry.timed && bodyweight(entry) && row.kg > 0 { state.weight = bodyLoad(row) }
            if !entry.timed && !bodyweight(entry) {
                state.weight = weight(row.kg)
                state.canLighter = ((try? store.nextLoadableWeight(from: row.kg, exerciseID: entry.exerciseID, up: false)) ?? nil) != nil
                state.canHeavier = ((try? store.nextLoadableWeight(from: row.kg, exerciseID: entry.exerciseID, up: true)) ?? nil) != nil
            }
            if let kg = row.previousKg, let reps = row.previousReps {
                state.last = entry.timed ? String(reps) + " S"
                    : (bodyweight(entry) ? BodyweightLift.label(kg: kg, assist: row.previousAssist, unit: unit, word: bw) : weight(kg))
                        + " × " + String(reps)
            }
            let lastOfExercise = entry.rows.filter(isOpen).count == 1
            if phase == .working, lastOfExercise,
                let following = ExerciseOrder.following(s.entries, after: entry.id)
            {
                state.nextLift = name(following.exerciseID)
            }
            // b34: a superset member's working set carries its tag ("A1 · SET 2 / 3"; warm-ups are done alone).
            let tag = row.isWarmup ? nil : entry.superset?.tag
            state.superset = tag
            if phase == .resting {
                // While resting, NEXT names the exercise when the next set is another exercise's — inside a superset
                // the member's tag and the set's numbers instead ("NEXT A1 · 205 × 8").
                let lastLogged = s.entries.first { e in e.rows.contains { $0.id == s.undoableSetID } }
                if let tag { state.nextSet = tag + " · " + amount(entry, row) }
                else if let lastLogged, lastLogged.id != entry.id { state.nextLift = name(entry.exerciseID) }
                else { state.nextSet = amount(entry, row) }
            }
            // b34: what logging this set leads to inside a superset (L1 "NO REST, THEN / A2 · HIP THRUST", L2 "THEN
            // REST / 2:00 · ROUND 2 OF 4"); a risky pair's reset reads "THEN REST / 0:30 · A2 · …".
            if phase == .working, tag != nil, s.current?.id == entry.id, let flow = s.flow {
                switch flow {
                case .partner(let id, let gap):
                    if let partner = s.entries.first(where: { $0.id == id }) {
                        let who = (partner.superset.map { $0.tag + " · " } ?? "") + upper(name(partner.exerciseID))
                        state.flowLabel = words(gap > 0 ? "lock.superset.thenRest" : "lock.superset.noRestThen", [])
                        state.flowValue = gap > 0 ? clock(gap) + " · " + who : who
                    }
                case .roundRest(let seconds, let round, let rounds):
                    state.flowLabel = words("lock.superset.thenRest", [])
                    state.flowValue = words("lock.superset.round", [clock(seconds), String(round), String(rounds)])
                }
            }
        }
        // b34: the drop card (L5): the drop's numbers on the keys, the grey DROP tag, and the set it follows.
        if phase == .working, let (entry, row, index, next) = dropTarget(s) {
            let drop = row.drops[index]
            state.rowID = row.id
            state.exercise = name(entry.exerciseID)
            state.warmup = false
            state.setIndex = next.index
            state.setTotal = next.total
            state.timed = false
            state.reps = String(drop.reps)
            state.canFewer = drop.reps > 1
            state.superset = nil
            state.last = nil
            state.nextLift = nil
            state.nextSet = nil
            state.rest = nil
            state.canLighter = false
            state.canHeavier = false
            if bodyweight(entry) {
                state.weight = drop.kg > 0 ? dropLoad(row, drop.kg) : ""
            } else {
                state.weight = weight(drop.kg)
                state.canLighter = ((try? store.nextLoadableWeight(from: drop.kg, exerciseID: entry.exerciseID, up: false)) ?? nil) != nil
                state.canHeavier = ((try? store.nextLoadableWeight(from: drop.kg, exerciseID: entry.exerciseID, up: true)) ?? nil) != nil
            }
            let planned = next.plannedDrops
            state.drop = planned > 0 && index < planned ? "\(index + 1) / \(planned)" : String(index + 1)
            state.flowLabel = words("lock.drop.after", [String(next.index)])
            state.flowValue = amount(entry, row) + " ✓"
        }
        if phase == .resting {
            // b34: ROUND REST / RESET, and the quiet "DROP 80?" after an exercise's last set.
            state.restKind = s.restKind == "round" || s.restKind == "gap" ? s.restKind : nil
            if let offer = s.dropOffer,
               let entry = s.entries.first(where: { e in e.rows.contains { $0.id == offer.rowID } }),
               let row = entry.rows.first(where: { $0.id == offer.rowID })
            {
                state.dropOffer = entry.bodyweight ? dropLoad(row, offer.kg) : weight(offer.kg)
                state.dropOfferRowID = offer.rowID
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
                if next.warmup { state.superset = nil }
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
