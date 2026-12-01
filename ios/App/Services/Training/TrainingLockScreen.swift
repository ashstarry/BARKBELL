// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import SwiftData

/// TASK-016: the entry point the lock-screen logger needs that the in-app logger did not have. Additive only.
/// (The weight step uses the main line's `nextLoadableWeight(from:exerciseID:up:)`.)
extension TrainingStore {
    /// Changes the values of an open (not logged, not missed) row: what the logger shows as the set about to be logged
    /// and what a tick logs. `reps` is seconds on a timed row. Values are validated like `logSet`; a logged row is
    /// refused (`TrainingError.invalidInput`). A change counts as activity for the forgotten-workout clock.
    func setOpenRow(_ rowID: UUID, kg: Double? = nil, reps: Int? = nil) throws {
        if let kg { guard kg.isFinite, kg >= 0 else { throw TrainingError.invalidInput } }
        if let reps { guard reps > 0 else { throw TrainingError.invalidInput } }
        try change { _, s, rt in
            guard let row = ordered(s).flatMap({ $0.sets ?? [] }).first(where: { $0.id == rowID }),
                let entry = row.exercise, let target = rt.targets[entry.id]
            else { throw TrainingError.missingRow }
            guard row.completedAt == nil, !row.isFailed else { throw TrainingError.invalidInput }
            if let kg, !target.timed { row.kg = kg }
            if let reps {
                if target.timed {
                    var durations = rt.holdSeconds ?? [:]
                    durations[row.id] = reps
                    rt.holdSeconds = durations
                } else {
                    row.reps = reps
                }
            }
            rt.lastActivity = now()
        }
    }
}

/// b34: the drop card on the lock screen (and the wrist, if it wants them) — what the in-app number sheet does for a
/// drop, by single steps. Additive only.
extension TrainingStore {
    /// Changes the numbers of the open drop of the running drop chain (`rowID` is the logged set the drops hang on;
    /// `reps` > 0). What LOG on the drop card then logs. Refused when that set has no drop chain running.
    func setOpenDrop(_ rowID: UUID, kg: Double? = nil, reps: Int? = nil) throws {
        if let kg { guard kg.isFinite, kg >= 0 else { throw TrainingError.invalidInput } }
        if let reps { guard reps > 0 else { throw TrainingError.invalidInput } }
        try change { _, s, rt in
            guard rt.dropRow == rowID, let row = ordered(s).flatMap({ $0.sets ?? [] }).first(where: { $0.id == rowID }),
                  let index = row.drops.firstIndex(where: { !$0.done })
            else { throw TrainingError.missingRow }
            var drops = row.drops
            if let kg { drops[index].kg = kg }
            if let reps { drops[index].reps = reps }
            row.drops = drops
            rt.lastActivity = now()
        }
    }

    /// MISSED on the drop card: the drop chain of `rowID` ends here — its open drops go (nothing is logged for them)
    /// and the exercise's rest runs from now, as after its last drop (a superset moves on as usual). No "Add a drop?"
    /// right after a skipped one.
    // DECISION: the lock card keeps MISSED where it always is (L5); on a drop it means "could not do it": the drop
    // is not logged, the rest begins. The in-app logger reaches the same by moving on.
    func skipDrops(rowID: UUID) throws {
        try change { tx, s, rt in
            guard rt.dropRow == rowID, let row = ordered(s).flatMap({ $0.sets ?? [] }).first(where: { $0.id == rowID }),
                  let entry = row.exercise
            else { throw TrainingError.missingRow }
            let date = now()
            resume(&rt, at: date)
            rt.batch = nil
            row.drops = row.drops.filter(\.done)
            rt.dropRow = nil
            rt.setFrom = nil
            rt.lastActivity = date
            let rest = restOverride ?? tx.profile?.restSeconds ?? 90
            rt.restDeadline = date.addingTimeInterval(Double(rest))
            afterSetOrDrops(row, entry: entry, session: s, state: &rt, at: date, rest: rest)
            rt.dropOffer = nil
            try bank(s, &rt, tx: tx)
        }
    }
}
