// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData

/// TASK-027: the pause key and "ALL SETS DONE" (`docs/02` §5.52).
extension TrainingStore {
    // MARK: Pause

    /// Pauses the live workout (the toilet, a machine someone else is on). Everything that counts stops: the
    /// workout's own clock and the rest / set / late clock (it resumes exactly where it was). Nothing is lost and no
    /// rule changes. The forgotten-workout rule keeps running on real time: a workout left paused for hours is still
    /// saved for the user. The caller stops the rest session's alerts and the coach (`RestSession.pause()`).
    func pauseWorkout() throws {
        try change { _, _, rt in
            guard rt.pausedAt == nil else { return }
            let now = now()
            rt.pausedAt = now
            // Pausing is the user's own action: the forgotten-workout clock counts from it.
            rt.lastActivity = now
        }
    }

    /// Ends the pause. Returns how long it lasted (0 when the workout was not paused); the running rest's deadline
    /// moved by that much, so the clock's look and numbers are exactly what they were when the pause began.
    @discardableResult func resumeWorkout() throws -> TimeInterval {
        try change { _, _, rt in resume(&rt, at: now()) }
    }

    /// The body of `resumeWorkout()` inside the caller's transaction. Every training action (a logged set, GO, an
    /// undo, "all sets done") resumes first, at the moment it happened.
    @discardableResult func resume(_ rt: inout TrainingRuntime, at date: Date) -> TimeInterval {
        guard let start = rt.pausedAt else { return 0 }
        let end = max(start, date)
        var spans = rt.pauses ?? []
        spans.append(WorkoutPause(start: start, end: end))
        rt.pauses = spans
        rt.pausedAt = nil
        let length = end.timeIntervalSince(start)
        if let deadline = rt.restDeadline { rt.restDeadline = deadline.addingTimeInterval(length) }
        if let from = rt.setFrom { rt.setFrom = from.addingTimeInterval(length) }
        rt.lastActivity = max(rt.lastActivity ?? end, end)
        return length
    }

    /// The pauses of a finished workout, inside its start and end (empty without a journal or a pause). The
    /// workout's length is `endedAt − startedAt` minus their total (`pausedSeconds`). Apple Health gets them as
    /// pause / resume events.
    static func pauses(_ session: WorkoutSession, in ctx: ModelContext) -> [DateInterval] {
        let id = session.id
        guard let end = session.endedAt,
              let row = try? ctx.fetch(FetchDescriptor<ActiveTrainingJournal>(predicate: #Predicate { $0.id == id })).first,
              let rt = try? JSONDecoder().decode(TrainingRuntime.self, from: row.payload)
        else { return [] }
        return rt.pauseIntervals(from: session.startedAt, to: end)
    }

    /// Seconds a finished workout was paused.
    static func pausedSeconds(_ session: WorkoutSession, in ctx: ModelContext) -> TimeInterval {
        pauses(session, in: ctx).reduce(0) { $0 + $1.duration }
    }

    // MARK: All sets done

    /// "ALL SETS DONE" on an exercise card: every open planned working set of that exercise is logged as planned in
    /// one go, marked the way the finish fill marks a "by plan" set, and counted (pack progress, score) exactly as
    /// the finish fill would. No rest clock starts (the user is moving on). The undo of the last action takes the
    /// whole batch back. Returns the number of sets logged.
    ///
    /// The times: the sets session time backs get the finish fill's own times (`FinishFill.fill` on this exercise's
    /// open rows, ending now); the rest are logged at the last of those times (the anchor when none), so they are
    /// in but, like the finish fill, earn no pack progress for time that was not there.
    // DECISION: the finish fill would leave sets that session time does not back open; the founder's key logs every
    // remaining set, so those are logged too, stamped at the last backed moment: the pack's 20-second rule then
    // gives them no progress, which is the closest to the fill's "not counted".
    @discardableResult func logRemainingSets(entryID: UUID) throws -> Int {
        try change { tx, s, rt in
            let now = now()
            resume(&rt, at: now)
            let (rows, plan) = finishRows(s, rt)
            let mine = Set(rows.indices.filter {
                rows[$0].exercise?.id == entryID && plan[$0].state == .open && !plan[$0].warmup
            })
            guard !mine.isEmpty else { return 0 }
            // Only this exercise's open sets may be filled: the others are taken out of the fill's reach.
            let restricted = plan.indices.map { i in
                plan[i].state == .open && !mine.contains(i) ? FinishFill.Row(warmup: true, state: .open) : plan[i]
            }
            let started = Self.seconds(s.startedAt), ended = Self.seconds(now)
            let fills = FinishFill.fill(
                restricted, started: started, ended: ended, cardioAfterAnchor: cardioAfterLastLog(rows, rt, at: now))
            let backed = Dictionary(uniqueKeysWithValues: fills.map { ($0.index, $0.at) })
            let last = fills.last?.at ?? FinishFill.anchor(plan, started: started)
            _ = try cards.frozenDeck(s, in: tx)
            var batch: [UUID] = []
            for index in mine.sorted() {
                let row = rows[index]
                row.completedAt = Date(timeIntervalSince1970: Double(backed[index] ?? last))
                row.isFilledFromPlan = true
                row.isFailed = false
                row.rpe = nil
                row.isPR = false
                rt.measuredRest[row.id] = nil
                batch.append(row.id)
            }
            rt.batch = batch
            rt.restDeadline = nil
            rt.setFrom = nil
            rt.nextRestOffset = nil
            rt.lastLoggedAt = rows.compactMap(\.completedAt).max()
            rt.lastActivity = now
            try bank(s, &rt, tx: tx)
            return batch.count
        }
    }

    /// The batch's last row while the batch is the last thing logged (its rows still in), else nil.
    func batchUndo(_ rt: TrainingRuntime, _ rows: [SetEntry]) -> UUID? {
        guard let batch = rt.batch, let last = batch.last else { return nil }
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        let intact = batch.allSatisfy { byID[$0]?.completedAt != nil && byID[$0]?.isFilledFromPlan == true }
        return intact ? last : nil
    }

    /// Takes the batch back (inside `undoLast`): its rows are open again with their planned numbers.
    func undoBatch(_ tx: CardInventoryTransaction, _ s: WorkoutSession, _ rt: inout TrainingRuntime) throws -> UUID? {
        guard let batch = rt.batch else { return nil }
        let (rows, _) = finishRows(s, rt)
        guard batchUndo(rt, rows) != nil else {
            rt.batch = nil
            return nil
        }
        let ids = Set(batch)
        for row in rows where ids.contains(row.id) {
            row.completedAt = nil
            row.isFilledFromPlan = false
            row.isFailed = false
            row.rpe = nil
            row.isPR = false
            rt.measuredRest[row.id] = nil
            if let entry = row.exercise { rt.cursor = entry.id }
        }
        rt.batch = nil
        rt.lastLoggedAt = rows.compactMap(\.completedAt).max()
        rt.restDeadline = nil
        rt.setFrom = nil
        rt.lastActivity = now()
        let score = try scored(s, rt, tx: tx)
        s.completionFraction = score.workout.completionFraction
        tx.journal.ledger.rewindProgress(id: s.id, score: score)
        tx.journal.liveEvidence[s.id] = score.workout
        return batch.first
    }
}
