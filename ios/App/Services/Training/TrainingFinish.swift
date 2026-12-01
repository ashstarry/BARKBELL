// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData

/// Rulebook §5.4: ending with unlogged sets (filled from the plan) and taking back the last logged set.
extension TrainingStore {
    /// Whole seconds, as `FinishFill` expects. Truncated toward the past.
    static func seconds(_ date: Date) -> Int { Int(date.timeIntervalSince1970.rounded(.down)) }

    /// Every row of the session in plan order, with its `FinishFill` reading.
    /// Rows the user added are not part of the plan: like warm-ups they are never filled or counted as planned,
    /// but a logged one still moves the anchor. A logged row (failed included) is `.logged`.
    // DECISION: the phone has no "marked missed" state of its own; a row only reads `.missed` when it is flagged
    // failed without a completion time, which no current path writes.
    func finishRows(_ s: WorkoutSession, _ rt: TrainingRuntime) -> ([SetEntry], [FinishFill.Row]) {
        let rows = ordered(s).flatMap { ($0.sets ?? []).sorted { $0.position < $1.position } }
        return (
            rows,
            rows.map { row in
                FinishFill.Row(
                    warmup: row.isWarmup || rt.addedRows.contains(row.id),
                    state: row.completedAt != nil ? .logged : row.isFailed ? .missed : .open,
                    at: row.completedAt.map(Self.seconds))
            }
        )
    }

    /// Cardio seconds recorded by `date`, including a running slice.
    func cardioElapsed(_ rt: TrainingRuntime, at date: Date) -> Int {
        rt.cardioSeconds + (rt.cardioStartedAt.map { max(0, Int(date.timeIntervalSince($0))) } ?? 0)
    }

    /// Cardio recorded after the last logged row (all of it when nothing is logged).
    // DECISION: a last row logged by an older build has no cardio snapshot; then all cardio counts as after it
    // (the conservative reading: fewer filled sets).
    func cardioAfterLastLog(_ rows: [SetEntry], _ rt: TrainingRuntime, at end: Date) -> Int {
        let total = cardioElapsed(rt, at: end)
        let logged = rows.filter { $0.completedAt != nil }
        guard let last = logged.max(by: { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }),
            let before = rt.cardioAtLog?[last.id]
        else { return total }
        return max(0, total - before)
    }

    /// Fill open planned sets when the user ends the workout (`.completed` / `.abandoned`); other exits only
    /// count. A filled row keeps its current weight and reps, is completed at the reference's time, carries the
    /// flag, and has no failure, RPE, record or measured rest.
    func fillOpenSets(
        _ exit: TrainingExit, session s: WorkoutSession, state rt: inout TrainingRuntime, end: Date,
        tx: CardInventoryTransaction
    ) throws -> FinishFill.Preview {
        let (rows, plan) = finishRows(s, rt)
        let started = Self.seconds(s.startedAt)
        guard exit == .completed || exit == .abandoned else {
            return FinishFill.preview(plan, started: started, ended: FinishFill.anchor(plan, started: started))
        }
        let ended = Self.seconds(end), cardio = cardioAfterLastLog(rows, rt, at: end)
        let fills = FinishFill.fill(plan, started: started, ended: ended, cardioAfterAnchor: cardio)
        if !fills.isEmpty { _ = try cards.frozenDeck(s, in: tx) }
        for fill in fills {
            let row = rows[fill.index]
            row.completedAt = Date(timeIntervalSince1970: Double(fill.at))
            row.isFilledFromPlan = true
            row.isFailed = false
            row.rpe = nil
            row.isPR = false
            rt.measuredRest[row.id] = nil
        }
        return FinishFill.preview(plan, started: started, ended: ended, cardioAfterAnchor: cardio)
    }

    /// What `finish(.completed)` would do right now: planned / logged / filled / counted working sets, the
    /// completion fraction after the fill, the cards the workout pack would hold (0–3), whether shown cards would
    /// be lost (void pack) and whether the workout would be valid. No side effects: the whole finish runs on a
    /// transaction that is rolled back and never saved.
    /// - Throws: `TrainingError.missingSession` when no workout is live.
    func finishPreview() throws -> FinishPreview {
        try finishPreview(.completed, at: nil)
    }

    /// `finishPreview()` for another exit (the watch's unwell exit previews `.unwell`) or a tap time (WATCH-002).
    func finishPreview(_ exit: TrainingExit, at: Date?) throws -> FinishPreview {
        let tx = try CardInventoryTransaction(container: container, catalog: cards.catalog, seed: 0, calendar: calendar)
        defer { tx.context.rollback() }
        guard let s = try running(tx.context) else { throw TrainingError.missingSession }
        var (_, rt) = try runtime(tx.context, s)
        return try close(exit, at: at, tx: tx, session: s, state: &rt)
    }

    /// Take back the most recently logged set of the live workout (latest completion time; ties go to the later
    /// row in the plan; warm-ups included). One set per call; call again to undo the one before.
    ///
    /// The row becomes "not done" and keeps the logged weight and reps. Its completion time, failed flag, RPE,
    /// record flag and measured rest are cleared; "last logged" moves to the previous logged set; the running rest
    /// ends (no rest deadline). Progress, records and the card ledger are recomputed; cards already shown stay
    /// shown (`cardsGained`), but settlement uses the final progress. The caller cancels the rest notification and
    /// Live Activity exactly as after `endRest()` (`RestSession.stop()`) and sends `CoachEvent.setUndone`.
    /// - Returns: the row's id, or nil when nothing is logged.
    @discardableResult func undoLastSet() throws -> UUID? {
        try change { tx, s, rt in try undoLast(tx, s, &rt) }
    }

    /// The body of `undoLastSet()` inside the caller's transaction (the watch's undo shares it, WATCH-002).
    func undoLast(_ tx: CardInventoryTransaction, _ s: WorkoutSession, _ rt: inout TrainingRuntime) throws -> UUID? {
        do {
            resume(&rt, at: now())
            // TASK-027: the last action was "all sets done": the whole batch goes back.
            if let first = try undoBatch(tx, s, &rt) { return first }
            let (rows, plan) = finishRows(s, rt)
            guard let index = FinishFill.undo(plan) else { return nil }
            let row = rows[index]
            // b34: a drop logged after the set is taken back first (one drop per call), the set stays logged.
            if try undoDrop(row, s, &rt, tx: tx) { return row.id }
            // The set itself goes back: its open drops wait again (planned ones) or go (added on the spot).
            if rt.dropRow == row.id || rt.dropOffer == row.id { rt.dropRow = nil; rt.dropOffer = nil }
            pruneSpotDrops(row)
            rt.restKind = nil
            row.completedAt = nil
            row.isFailed = false
            row.rpe = nil
            row.isPR = false
            row.isFilledFromPlan = false
            // DECISION: the rest measured before this set becomes pending again, so logging the set again
            // measures it the same way a single log did.
            rt.nextRestOffset = rt.measuredRest.removeValue(forKey: row.id)
            rt.cardioAtLog?[row.id] = nil
            rt.lastLoggedAt = rows.compactMap(\.completedAt).max()
            rt.restDeadline = nil
            rt.setFrom = nil
            // An undo is activity: the forgotten-workout clock restarts from now, not from the earlier set.
            rt.lastActivity = now()
            // DECISION: the logger returns to the undone set's exercise so it can be corrected.
            if let entry = row.exercise { rt.cursor = entry.id }
            let score = try scored(s, rt, tx: tx)
            s.completionFraction = score.workout.completionFraction
            tx.journal.ledger.rewindProgress(id: s.id, score: score)
            tx.journal.liveEvidence[s.id] = score.workout
            return row.id
        }
    }
}
