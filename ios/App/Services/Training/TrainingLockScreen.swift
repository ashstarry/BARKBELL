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
