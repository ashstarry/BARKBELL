// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import ImportKit
import OpenGymCore
import SwiftData

// TASK-022 (`docs/02` §5.51): a finished workout can be opened from LOG, corrected and deleted. No "edited" mark, no
// limit on how old or how often. Everything derived follows the edited history; rewards already given stay as they
// are and are never given again.
//
// What is derived and what was cached (the report lists the same):
// - Records (`SetEntry.isPR`) are stamped when a set is logged: a cache. `restampRecords` recomputes them for the
//   movements an edit or a deletion touched, from the earliest day it touched onwards.
// - The streak and the longest streak (`StreakState`), the calendar rows of this and last week and the month check are
//   written by `refreshDay()`, which every edit and deletion runs. The longest streak is a high-water mark (icons are
//   unlocked by it) and is never lowered.
// - The day ledger, month progress, LOG's day kinds, BODY's records and charts, suggested weights, strength level and
//   the typo check's previous best are computed on read from the workouts.
// - The finish's streak-day flag (`TrainingRuntime.streakDay`) only counts while the workout still records something.
// - Widgets reload on every save (`WidgetSnapshotWriter` watches `ModelContext.didSave`); the watch's snapshot is sent
//   after every `refresh()` (`didRefresh`).
// - Never touched: the workout's score, completion and outcome, its packs, cards, stars, receipts, the reward ledger,
//   weekly scores, unlocked icons and shown milestones (the rating history).

extension Notification.Name {
    /// TASK-022: a finished workout was deleted (object: its id). Apple Health removes the phone's own sample.
    static let historyWorkoutDeleted = Notification.Name("barkbell.history.workoutDeleted")
    /// TASK-022: a finished workout's start moved (object: its id). Apple Health rewrites the phone's own sample.
    static let historyWorkoutMoved = Notification.Name("barkbell.history.workoutMoved")
}

/// A finished workout as the LOG detail page shows and edits it: a value, so every edit happens on a copy and
/// `TrainingStore.saveHistoryEdit(_:)` writes the whole result in one save ("Done"), or nothing ("Cancel").
struct WorkoutDraft: Equatable, Identifiable {
    struct Row: Equatable, Identifiable {
        var id: UUID
        var kg: Double
        var reps: Int
        var rpe: Double?
        var isWarmup: Bool
        var isFailed: Bool
        var isFilledFromPlan: Bool
        var completedAt: Date?
        var isPR: Bool
        /// Seconds held, for a timed movement (plank); nil otherwise.
        var hold: Int?
        /// b29: the stored load direction of a body-weight set (`SetEntry.assistLoad`; nil = the exercise's default).
        var assist: Bool? = nil
        /// b34: the set's drops as stored (`SetEntry.drops`, logged and still-planned ones), oldest first. The page
        /// shows the logged ones; an edit keeps the array whole unless a drop is changed, removed or added.
        var drops: [SetDrop] = []
    }
    struct Move: Equatable, Identifiable {
        var id: UUID
        var exerciseID: String
        var note: String
        var rows: [Row]
        var timed: Bool
        /// b29: a body-weight move (cells say BW, BW+10, BW−20), its default direction, and the weigh-in nearest the
        /// workout (kg; the card's "body weight that day" line), nil without one.
        var bodyweight = false
        var assistsByDefault = false
        var bodyKg: Double? = nil
        /// Its body weight counts in its records (openGym gives the move a share).
        var countsBodyweight = false
        /// b34: the superset this move belonged to (`ExerciseEntry.supersetGroup`); shown, never edited here.
        var supersetGroup: String? = nil
    }
    struct Cardio: Equatable, Identifiable {
        var id: UUID
        var kind: String
        var exerciseID: String?
        var durationSeconds: Int
        var distanceMeters: Double?
        var speedKPH: Double?
        var inclinePercent: Double?
        var resistance: Int?
    }

    let id: UUID
    var name: String
    var startedAt: Date
    /// Ended minus started; nil for an imported workout whose file gave no length.
    var length: TimeInterval?
    var moves: [Move]
    var cardio: [Cardio]
    let isImported: Bool

    /// Add a copy of the movement's last set (a fresh id, never a record, never "by plan").
    mutating func addRow(to move: UUID) {
        guard let index = moves.firstIndex(where: { $0.id == move }), let last = moves[index].rows.last else { return }
        var row = last
        row.id = UUID()
        row.isPR = false
        row.isFilledFromPlan = false
        row.isFailed = false
        row.drops = []
        row.completedAt = last.completedAt.map { $0.addingTimeInterval(1) } ?? startedAt.addingTimeInterval(length ?? 0)
        moves[index].rows.append(row)
    }

    mutating func removeRow(_ row: UUID) {
        for index in moves.indices { moves[index].rows.removeAll { $0.id == row } }
    }

    mutating func removeMove(_ move: UUID) { moves.removeAll { $0.id == move } }

    /// `assist` (body-weight moves): the direction chosen on the sheet; nil leaves it.
    mutating func setRow(_ id: UUID, kg: Double, reps: Int, rpe: Double?, assist: Bool? = nil) {
        for m in moves.indices {
            guard let r = moves[m].rows.firstIndex(where: { $0.id == id }) else { continue }
            if moves[m].timed {
                moves[m].rows[r].hold = reps
            } else {
                moves[m].rows[r].kg = kg
                moves[m].rows[r].reps = reps
                if moves[m].bodyweight, let assist,
                   assist != (moves[m].rows[r].assist ?? moves[m].assistsByDefault) {
                    moves[m].rows[r].assist = assist
                }
            }
            moves[m].rows[r].rpe = rpe
        }
    }

    // MARK: b34 drops (the page shows and edits the logged ones; `index` is the place in the row's whole array)

    /// Correct one drop of a set.
    mutating func setDrop(row id: UUID, index: Int, kg: Double, reps: Int) {
        for m in moves.indices {
            guard let r = moves[m].rows.firstIndex(where: { $0.id == id }),
                  moves[m].rows[r].drops.indices.contains(index) else { continue }
            moves[m].rows[r].drops[index].kg = kg
            moves[m].rows[r].drops[index].reps = reps
        }
    }

    /// Take one drop off a set.
    mutating func removeDrop(row id: UUID, index: Int) {
        for m in moves.indices {
            guard let r = moves[m].rows.firstIndex(where: { $0.id == id }),
                  moves[m].rows[r].drops.indices.contains(index) else { continue }
            moves[m].rows[r].drops.remove(at: index)
        }
    }

    /// The set a new drop hangs on: the move's last logged working set (a drop set follows the last set), nil for a
    /// timed move or when none is logged.
    func dropRow(of move: UUID) -> Row? {
        guard let m = moves.first(where: { $0.id == move }), !m.timed else { return nil }
        return m.rows.last { !$0.isWarmup && !$0.isFailed && $0.completedAt != nil }
    }

    /// Hang one logged drop of `kg` on the move's last logged working set (its reps); nothing past `limit` drops.
    mutating func addDrop(to move: UUID, kg: Double, limit: Int) {
        guard let row = dropRow(of: move), row.drops.count < limit,
              let m = moves.firstIndex(where: { $0.id == move }),
              let r = moves[m].rows.firstIndex(where: { $0.id == row.id }) else { return }
        moves[m].rows[r].drops.append(SetDrop(kg: kg, reps: row.drops.last(where: \.done)?.reps ?? row.reps, done: true))
    }

    mutating func setCardio(_ id: UUID, seconds: Int, distanceMeters: Double?, speedKPH: Double?, incline: Double?,
                            resistance: Int?) {
        guard let index = cardio.firstIndex(where: { $0.id == id }) else { return }
        cardio[index].durationSeconds = seconds
        cardio[index].distanceMeters = distanceMeters
        cardio[index].speedKPH = speedKPH
        cardio[index].inclinePercent = incline
        cardio[index].resistance = resistance
    }

    /// The latest start the date picker allows: the workout must end by `now` (never in the future).
    func latestStart(now: Date) -> Date { now.addingTimeInterval(-(length ?? 0)) }

    /// Nothing recorded any more (every set and block removed).
    var isEmpty: Bool { moves.allSatisfy { $0.rows.isEmpty } && cardio.isEmpty }
}

extension TrainingStore {
    /// A finished workout of the journal as a draft; nil for an unknown id or a workout still running.
    func historyWorkout(_ id: UUID) throws -> WorkoutDraft? {
        let ctx = ModelContext(container)
        guard let s = try ctx.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first,
              s.endedAt != nil else { return nil }
        let rt = try runtime(ctx, s).1
        let holds = s.isImported ? try ImportLedger.holdSeconds(in: ctx) : (rt.holdSeconds ?? [:])
        let body = Self.bodyKg(try bodyweightTimeline(ctx), at: s.startedAt)
        let moves = ordered(s).map { entry -> WorkoutDraft.Move in
            let rows = (entry.sets ?? []).sorted { $0.position < $1.position }
            let work = rows.filter { !$0.isWarmup }
            let timed = rt.targets[entry.id]?.timed ?? (!work.isEmpty && work.allSatisfy { holds[$0.id] != nil })
            let movement = catalogue[entry.exerciseID]?.movement
            let bodyweight = !timed && BodyweightLift.applies(to: movement)
            let byDefault = BodyweightLift.assistsByDefault(movement)
            return WorkoutDraft.Move(
                id: entry.id, exerciseID: entry.exerciseID, note: entry.note,
                rows: rows.map {
                    WorkoutDraft.Row(id: $0.id, kg: $0.kg, reps: $0.reps, rpe: $0.rpe, isWarmup: $0.isWarmup,
                                     isFailed: $0.isFailed, isFilledFromPlan: $0.isFilledFromPlan,
                                     completedAt: $0.completedAt, isPR: $0.isPR, hold: timed ? holds[$0.id] : nil,
                                     assist: $0.assistLoad, drops: $0.drops)
                }, timed: timed, bodyweight: bodyweight, assistsByDefault: byDefault, bodyKg: bodyweight ? body : nil,
                countsBodyweight: bodyweight && BodyweightLift.countsBodyweight(movement, assist: byDefault),
                supersetGroup: entry.supersetGroup)
        }
        let cardio = (s.segments ?? []).sorted { $0.position < $1.position }.map {
            WorkoutDraft.Cardio(id: $0.id, kind: $0.kind, exerciseID: $0.exerciseID, durationSeconds: $0.durationSeconds,
                                distanceMeters: $0.distanceMeters, speedKPH: $0.speedKPH,
                                inclinePercent: $0.inclinePercent, resistance: $0.resistance)
        }
        return WorkoutDraft(id: s.id, name: s.name, startedAt: s.startedAt, length: s.knownDuration, moves: moves,
                            cardio: cardio, isImported: s.isImported)
    }

    /// What `saveHistoryEdit` changed, for the caller (the coach's line, Apple Health).
    struct HistoryEditOutcome: Equatable {
        var changed: Bool
        var moved: Bool
    }

    /// Write `draft` over its finished workout: numbers, added and removed sets, removed movements, cardio fields and
    /// the start (the end moves with it; never into the future). Records are recomputed, the day ledger rerun; no
    /// reward is paid, taken back or replayed (the workout keeps its id, score, completion and outcome, and nothing
    /// here calls the card store's settlement). The programme journal gets the edit mark for the gym merge.
    @discardableResult func saveHistoryEdit(_ draft: WorkoutDraft) throws -> HistoryEditOutcome {
        let ctx = ModelContext(container)
        ctx.autosaveEnabled = false
        let id = draft.id
        guard let s = try ctx.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first,
              let end = s.endedAt else { throw TrainingError.missingSession }
        guard let original = try historyWorkout(id) else { throw TrainingError.missingSession }
        guard original != draft else { return HistoryEditOutcome(changed: false, moved: false) }
        let touched = Set(original.moves.map(\.exerciseID))
        let earliest = min(s.startedAt, draft.startedAt)
        // The start: never later than now minus the length; the end and every set's time move with it.
        let start = min(draft.startedAt, draft.latestStart(now: now()))
        let delta = start.timeIntervalSince(s.startedAt)
        if delta != 0 {
            s.startedAt = start
            s.endedAt = end.addingTimeInterval(delta)
            for row in (s.entries ?? []).flatMap({ $0.sets ?? [] }) {
                if let at = row.completedAt { row.completedAt = at.addingTimeInterval(delta) }
            }
        }
        let (journal, stored) = try runtime(ctx, s)
        var rt = stored
        var holds = rt.holdSeconds ?? [:]
        let keepMoves = Dictionary(draft.moves.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for entry in s.entries ?? [] {
            guard let move = keepMoves[entry.id] else { ctx.delete(entry); continue }
            let rows = Dictionary((entry.sets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let kept = Set(move.rows.map(\.id))
            for row in entry.sets ?? [] where !kept.contains(row.id) { ctx.delete(row) }
            for (position, value) in move.rows.enumerated() {
                let row: SetEntry
                if let existing = rows[value.id] {
                    row = existing
                } else {
                    row = SetEntry()
                    row.id = value.id
                    row.isWarmup = value.isWarmup
                    row.completedAt = value.completedAt.map { $0.addingTimeInterval(delta) }
                    row.exercise = entry
                    ctx.insert(row)
                }
                if row.position != position { row.position = position }
                if !move.timed {
                    if row.kg != value.kg { row.kg = value.kg }
                    if row.reps != value.reps { row.reps = value.reps }
                    if row.assistLoad != value.assist { row.assistLoad = value.assist }
                }
                if row.rpe != value.rpe { row.rpe = value.rpe }
                // b34: drops ride along with their set (never dropped by an edit); only a changed array is written.
                if !move.timed, row.drops != value.drops { row.drops = value.drops }
                // DECISION: holds of an imported workout live in its import batch and are shown, not edited.
                if move.timed, !s.isImported, let hold = value.hold { holds[value.id] = hold }
            }
        }
        // b34: a removed move leaves its superset partner alone; ids without an adjacent partner go (openGym
        // `cleanupSg`). Pairs the edit did not touch keep their group, rest and reset as they were.
        if (s.entries ?? []).contains(where: { keepMoves[$0.id] == nil }) {
            let kept = ordered(s).filter { keepMoves[$0.id] != nil }
            let clean = SupersetGroups.cleanup(kept.map { SupersetGroups.Item(group: $0.supersetGroup) })
            for (entry, item) in zip(kept, clean) where entry.supersetGroup != item.group { entry.supersetGroup = item.group }
        }
        let keepCardio = Dictionary(draft.cardio.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for segment in s.segments ?? [] {
            guard let value = keepCardio[segment.id] else { ctx.delete(segment); continue }
            if segment.durationSeconds != value.durationSeconds { segment.durationSeconds = max(0, value.durationSeconds) }
            if segment.distanceMeters != value.distanceMeters { segment.distanceMeters = value.distanceMeters }
            if segment.speedKPH != value.speedKPH { segment.speedKPH = value.speedKPH }
            if segment.inclinePercent != value.inclinePercent { segment.inclinePercent = value.inclinePercent }
            if segment.resistance != value.resistance { segment.resistance = value.resistance }
        }
        if !s.isImported, holds != (rt.holdSeconds ?? [:]) {
            rt.holdSeconds = holds
            try save(rt, to: journal, in: ctx)
        }
        try ctx.save()
        // The mark: the content right after the edit (read back once saved, so removed rows are really gone), so an
        // older copy of this workout never wins a merge.
        let marks = ModelContext(container)
        marks.autosaveEnabled = false
        if let user = try profile(marks),
           let saved = try marks.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first {
            let (row, stored) = try program(marks, user.id)
            var data = stored
            var edits = data.workoutEdits ?? [:]
            edits[id.uuidString] = WorkoutEditMark(at: now(), signature: GymMerge.workoutSignature(saved))
            data.workoutEdits = edits
            try save(data, to: row, in: marks)
            try marks.save()
        }
        try restampRecords(exercises: touched.union(draft.moves.map(\.exerciseID)), from: earliest)
        try refreshDay()
        if delta != 0 { NotificationCenter.default.post(name: .historyWorkoutMoved, object: id) }
        return HistoryEditOutcome(changed: true, moved: delta != 0)
    }

    /// Delete a finished workout: it leaves the calendar, the records and every chart. Its packs, cards, receipts and
    /// the reward ledger stay (rewards are never taken back); calendar rows that pointed at it are open again and the
    /// day ledger decides what the day now is. A tombstone in the programme journal keeps older copies from bringing
    /// it back. Apple Health is told by `.historyWorkoutDeleted`.
    func deleteHistoryWorkout(_ id: UUID) throws {
        let ctx = ModelContext(container)
        ctx.autosaveEnabled = false
        guard let s = try ctx.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first,
              s.endedAt != nil else { throw TrainingError.missingSession }
        let touched = Set((s.entries ?? []).map(\.exerciseID))
        let start = s.startedAt
        ctx.delete(s)
        for row in try ctx.fetch(FetchDescriptor<ActiveTrainingJournal>(predicate: #Predicate { $0.id == id })) {
            ctx.delete(row)
        }
        for day in try ctx.fetch(FetchDescriptor<PlannedWorkout>()) where day.workoutID == id {
            day.workoutID = nil
            // DECISION: open again; `refreshDay()` settles this and last week's rows from the ledger (missed, made up,
            // rest …); an older row keeps "planned", which no screen reads for a past day.
            day.status = "planned"
        }
        if let user = try profile(ctx) {
            let (row, stored) = try program(ctx, user.id)
            var data = stored
            var tombstones = data.deletedWorkouts ?? []
            if !tombstones.contains(id.uuidString) { tombstones.append(id.uuidString) }
            data.deletedWorkouts = tombstones
            data.workoutEdits?[id.uuidString] = nil
            if data.workoutEdits?.isEmpty == true { data.workoutEdits = nil }
            if data.latestFinished == id {
                let others = try ctx.fetch(FetchDescriptor<WorkoutSession>()).filter { $0.id != id && $0.endedAt != nil }
                data.latestFinished = others.max { ($0.endedAt ?? .distantPast) < ($1.endedAt ?? .distantPast) }?.id
            }
            try save(data, to: row, in: ctx)
        }
        try ctx.save()
        try restampRecords(exercises: touched, from: start)
        try refreshDay()
        NotificationCenter.default.post(name: .historyWorkoutDeleted, object: id)
    }

    /// Recompute the record flags of `exercises` for every finished workout that started at or after `from`, from the
    /// history before it. A set is a record when it is one the user really lifted (`BodyRecords.counts`), not on a
    /// "train lighter" day, and heavier than every earlier such set of the movement (earlier sets of the same workout
    /// included), with some earlier set to beat. Only flags change: no pack, no celebration, no coach fanfare.
    /// DECISION: the live logger also weighed the previous best it showed at the time; the recompute uses only the
    /// workouts in the journal, so a flag can differ from the one shown live where that best came from elsewhere.
    func restampRecords(exercises: Set<String>, from: Date) throws {
        guard !exercises.isEmpty else { return }
        let ctx = ModelContext(container)
        ctx.autosaveEnabled = false
        let sessions = try ctx.fetch(FetchDescriptor<WorkoutSession>())
        let timeline = try bodyweightTimeline(ctx)
        Self.restampRecords(sessions, exercises: exercises, from: from, lighter: { [lowSleep] in
            lowSleep.choice(on: $0) == .trainLighter
        }, load: { row, exerciseID, start in
            // b29: a body-weight move's record is its effective load (the day's body weight ± the added load).
            guard BodyweightLift.applies(to: self.catalogue[exerciseID]?.movement) else { return nil }
            return self.effectiveKg(row, exerciseID: exerciseID, bodyKg: Self.bodyKg(timeline, at: start))
        })
        if ctx.hasChanges { try ctx.save() }
    }

    /// The pure rule of `restampRecords(exercises:from:)` on fetched rows.
    /// `load`: a set's effective load (b29, body-weight moves), nil = its logged kg.
    static func restampRecords(
        _ sessions: [WorkoutSession], exercises: Set<String>, from: Date, lighter: (Date) -> Bool,
        load: (SetEntry, String, Date) -> Double? = { _, _, _ in nil }
    ) {
        let finished = sessions.filter { $0.endedAt != nil }.sorted {
            $0.startedAt == $1.startedAt ? $0.id.uuidString < $1.id.uuidString : $0.startedAt < $1.startedAt
        }
        var best: [String: Double] = [:]
        for session in finished {
            let recompute = session.startedAt >= from
            let light = lighter(session.startedAt)
            let entries = (session.entries ?? []).filter { exercises.contains($0.exerciseID) }
                .sorted { $0.position == $1.position ? $0.id.uuidString < $1.id.uuidString : $0.position < $1.position }
            for entry in entries {
                let rows = (entry.sets ?? []).sorted {
                    let a = $0.completedAt ?? .distantFuture, b = $1.completedAt ?? .distantFuture
                    return a == b ? $0.position < $1.position : a < b
                }
                for row in rows {
                    let effective = load(row, entry.exerciseID, session.startedAt)
                    let value = effective ?? row.kg
                    let counted = (effective == nil ? BodyRecords.counts(row) : BodyRecords.lifted(row) && value > 0) && !light
                    let previous = best[entry.exerciseID] ?? 0
                    if recompute {
                        let record = counted && previous > 0 && value > previous
                        if row.isPR != record { row.isPR = record }
                    }
                    if counted { best[entry.exerciseID] = max(previous, value) }
                }
            }
        }
    }

    /// The live logger's typo check for a corrected set of a past workout: the typed numbers against the previous
    /// best of the rest of the history and the set's numbers before the edit.
    func historyTypoWarnings(workoutID: UUID, exerciseID: String, kg: Double, reps: Int, before: (kg: Double, reps: Int))
        throws -> [TypoWarning]
    {
        let ctx = ModelContext(container)
        let (_, hist) = try history(ctx, excluding: workoutID)
        let best = TypoCheck.bests(for: exerciseID, in: hist)
        let last = LiftNumbers(weight: .kilograms(before.kg), repetitions: Double(before.reps))
        let safeBest = LiftNumbers(weight: .kilograms(max(best.weight.kilograms, before.kg)),
                                   repetitions: max(best.repetitions, Double(before.reps)))
        let typed = LiftNumbers(weight: Mass(Mass.kilograms(kg).value(in: unit), unit: unit), repetitions: Double(reps))
        return TypoCheck.warnings(for: typed, best: safeBest, last: last,
                                  assisted: catalogue[exerciseID]?.movement.equipment == "assisted")
    }
}
