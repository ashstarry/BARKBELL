// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import SwiftData

/// Versioned JSON kept in `ImportBatchRecord.payload`.
struct ImportBatchPayload: Codable, Equatable {
    var version = 1
    var workoutIDs: [UUID] = []
    var keys: [String] = []
    /// Set UUID → seconds of a timed hold.
    var holdSeconds: [UUID: Int] = [:]
    /// Set UUID → metres of a loaded carry.
    var carryMetres: [UUID: Double] = [:]
    /// Workout UUID → the workout's own note (WorkoutSession has no note field).
    var workoutNotes: [UUID: String] = [:]
    /// Entry UUID → the exercise name as the file wrote it.
    var originalNames: [UUID: String] = [:]
    /// Supersets are not stored: BARKBELL has no superset model yet.
}

/// A finished import, for the "undo last import" row.
public struct ImportBatchInfo: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var source: ImportSource?
    public var fileName: String
    public var importedAt: Date
    public var workoutCount: Int
    public var setCount: Int
    public var firstWorkoutAt: Date?
    public var lastWorkoutAt: Date?
}

/// Applies an `ImportPlan` to the data layer, reads what earlier imports wrote, and undoes a batch.
///
/// Writes only rows BARKBELL already has for finished workouts (`WorkoutSession`, `ExerciseEntry`, `SetEntry`,
/// `CardioSegment`) plus one `ImportBatchRecord`. It never creates card packs, weekly scores, streak state, card
/// receipts, plan links or Health records.
public enum ImportWriter {
    /// Everything the planner needs to know about the store.
    public static func existingHistory(in context: ModelContext) throws -> ExistingHistory {
        var history = ExistingHistory()
        for batch in try context.fetch(FetchDescriptor<ImportBatchRecord>()) {
            history.importedKeys.formUnion(payload(batch).keys)
        }
        for session in try context.fetch(FetchDescriptor<WorkoutSession>()) {
            guard let end = session.endedAt else { continue }
            if !session.isImported { history.loggedWorkouts.append(DateInterval(start: session.startedAt, end: max(end, session.startedAt))) }
            for entry in session.entries ?? [] {
                for set in entry.sets ?? [] where set.completedAt != nil && !set.isWarmup && !set.isFailed && !set.isFilledFromPlan && set.kg > 0 {
                    history.bests[entry.exerciseID, default: []].append((session.startedAt, set.kg))
                }
            }
        }
        return history
    }

    /// Writes the plan's workouts and one batch record, and saves. Re-checks duplicates against the store first, so a
    /// plan applied twice (or after another import) still adds nothing twice.
    /// - Returns: the batch, or nil when nothing was new.
    @discardableResult
    public static func apply(_ plan: ImportPlan, in context: ModelContext, now: Date = Date()) throws -> ImportBatchInfo? {
        let existing = try existingHistory(in: context)
        let workouts = plan.workouts.filter { !existing.importedKeys.contains($0.key) }
        guard !workouts.isEmpty else { return nil }
        var payload = ImportBatchPayload()
        for planned in workouts {
            let session = WorkoutSession()
            session.id = planned.id
            session.name = planned.name
            session.startedAt = planned.startedAt
            session.endedAt = planned.endedAt
            session.outcome = importedWorkoutOutcome
            session.completionFraction = 0
            session.score = 0
            session.lockedCardNumbers = []
            session.lockedCardStars = []
            context.insert(session)
            payload.workoutIDs.append(planned.id)
            payload.keys.append(planned.key)
            if !planned.notes.isEmpty { payload.workoutNotes[planned.id] = planned.notes }
            for e in planned.entries {
                let entry = ExerciseEntry()
                entry.id = e.id
                entry.exerciseID = e.exerciseID
                entry.position = e.position
                entry.note = e.note
                entry.workout = session
                context.insert(entry)
                payload.originalNames[e.id] = e.originalName
                for s in e.sets {
                    let row = SetEntry()
                    row.id = s.id
                    row.position = s.position
                    row.kg = s.kg
                    row.reps = s.reps
                    row.rpe = s.rpe
                    row.isWarmup = s.isWarmup
                    row.isFailed = s.isFailed
                    row.isPR = s.isPR
                    row.completedAt = s.completedAt
                    row.exercise = entry
                    context.insert(row)
                    if let hold = s.holdSeconds { payload.holdSeconds[s.id] = hold }
                    if let carry = s.carryMetres { payload.carryMetres[s.id] = carry }
                }
            }
            for c in planned.cardio {
                let row = CardioSegment()
                row.id = c.id
                row.position = c.position
                row.exerciseID = c.exerciseID
                row.kind = c.kind
                row.durationSeconds = c.durationSeconds
                row.distanceMeters = c.distanceMeters
                row.speedKPH = c.speedKPH
                row.workout = session
                context.insert(row)
            }
        }
        let batch = ImportBatchRecord()
        batch.id = plan.batchID
        batch.source = plan.source.rawValue
        batch.layout = plan.layout.rawValue
        batch.fileName = plan.fileName
        batch.importedAt = now
        batch.workoutCount = workouts.count
        batch.setCount = workouts.reduce(0) { $0 + $1.setCount }
        batch.firstWorkoutAt = workouts.map(\.startedAt).min()
        batch.lastWorkoutAt = workouts.map(\.startedAt).max()
        batch.payload = try JSONEncoder().encode(payload)
        context.insert(batch)
        do { try context.save() } catch { context.rollback(); throw error }
        return info(batch)
    }

    /// Removes exactly the workouts one batch created, and the batch. Native workouts and other batches stay.
    /// Then gives back the personal-record flags the removed history had blocked (`restoreRecords`).
    /// - Parameter eligible: whether a remaining workout may hold records at all (the app passes "not a
    ///   train-lighter low-sleep day", the logger's own rule).
    /// - Returns: the number of workouts removed.
    @discardableResult
    public static func undo(batch id: UUID, in context: ModelContext,
                            eligible: (WorkoutSession) -> Bool = { _ in true }) throws -> Int {
        guard let batch = try context.fetch(FetchDescriptor<ImportBatchRecord>(predicate: #Predicate { $0.id == id })).first
        else { return 0 }
        let ids = Set(payload(batch).workoutIDs)
        var removed = 0
        for session in try context.fetch(FetchDescriptor<WorkoutSession>()) where ids.contains(session.id) && session.isImported {
            context.delete(session)
            removed += 1
        }
        context.delete(batch)
        do {
            try context.save()
            try restoreRecords(in: context, eligible: eligible)
            if context.hasChanges { try context.save() }
        } catch { context.rollback(); throw error }
        return removed
    }

    /// Walks the remaining history in date order with the logger's record rule — a completed working set (not a
    /// warm-up, not missed, not filled from the plan, not a timed hold) heavier than every earlier such set of the
    /// same exercise, with an earlier one to beat — and sets `isPR` where it now holds. Never clears a flag: a record
    /// judged when it was logged stays one. Workouts that are not `eligible` neither get records nor raise the bar.
    /// - Returns: the number of sets newly flagged. Does not save.
    @discardableResult
    public static func restoreRecords(in context: ModelContext, eligible: (WorkoutSession) -> Bool = { _ in true }) throws -> Int {
        let holds = try ImportLedger.holdSeconds(in: context)
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt)]))
            .filter { $0.endedAt != nil && eligible($0) }
        var best: [String: Double] = [:]
        var flagged = 0
        for session in sessions {
            let rows = (session.entries ?? []).flatMap { entry in (entry.sets ?? []).map { (entry.exerciseID, entry.position, $0) } }
                .sorted { a, b in
                    switch (a.2.completedAt, b.2.completedAt) {
                    case let (x?, y?) where x != y: return x < y
                    case (nil, _?): return false
                    case (_?, nil): return true
                    default: return a.1 == b.1 ? a.2.position < b.2.position : a.1 < b.1
                    }
                }
            for (exercise, _, set) in rows {
                guard set.completedAt != nil, !set.isWarmup, !set.isFailed, !set.isFilledFromPlan, set.kg > 0,
                      holds[set.id] == nil else { continue }
                let previous = best[exercise] ?? 0
                if !set.isPR, previous > 0, set.kg > previous { set.isPR = true; flagged += 1 }
                best[exercise] = max(previous, set.kg)
            }
        }
        return flagged
    }

    /// All batches, newest first.
    public static func batches(in context: ModelContext) throws -> [ImportBatchInfo] {
        try context.fetch(FetchDescriptor<ImportBatchRecord>()).map(info).sorted { $0.importedAt > $1.importedAt }
    }

    static func payload(_ batch: ImportBatchRecord) -> ImportBatchPayload {
        (try? JSONDecoder().decode(ImportBatchPayload.self, from: batch.payload)) ?? ImportBatchPayload()
    }

    static func info(_ batch: ImportBatchRecord) -> ImportBatchInfo {
        ImportBatchInfo(id: batch.id, source: ImportSource(rawValue: batch.source), fileName: batch.fileName,
                        importedAt: batch.importedAt, workoutCount: batch.workoutCount, setCount: batch.setCount,
                        firstWorkoutAt: batch.firstWorkoutAt, lastWorkoutAt: batch.lastWorkoutAt)
    }
}

/// Read-side extras of imported workouts, for the training store and the screens.
public enum ImportLedger {
    /// Set UUID → seconds, for imported timed holds (planks). The training store merges these where it reads the
    /// active-workout journal's `holdSeconds`, so imported holds count as seconds, not as zero-rep sets.
    public static func holdSeconds(in context: ModelContext) throws -> [UUID: Int] {
        try context.fetch(FetchDescriptor<ImportBatchRecord>()).reduce(into: [:]) { all, batch in
            all.merge(ImportWriter.payload(batch).holdSeconds) { a, _ in a }
        }
    }

    /// Workout UUID → the imported workout's own note.
    public static func workoutNotes(in context: ModelContext) throws -> [UUID: String] {
        try context.fetch(FetchDescriptor<ImportBatchRecord>()).reduce(into: [:]) { all, batch in
            all.merge(ImportWriter.payload(batch).workoutNotes) { a, _ in a }
        }
    }
}
