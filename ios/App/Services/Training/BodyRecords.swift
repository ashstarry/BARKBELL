// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation

/// The BODY tab's lift records (FIXLIST-001 item 10): the heaviest load lifted per main lift.
enum BodyRecords {
    /// Catalogue ids behind each record (the ones `BodyScreen` shows).
    static let squat: Set<String> = ["3593", "0043"]
    static let bench: Set<String> = ["0025"]
    static let deadlift: Set<String> = ["0032"]
    /// b29: the overhead press joins as the fourth tile (openGym's "press" standard).
    static let press: Set<String> = ["1162"]

    /// The heaviest load in kg on any of `exercises` across finished workouts — workouts imported from Strong or Hevy
    /// included (they are finished workouts) — counting only sets the user really did: working sets with a completion
    /// time, not failed, at least one rep and some weight. Sets filled in from the plan at the finish are never a
    /// record (rulebook §5.4), and open rows of a workout that ended are not either. Nil when there is none.
    static func heaviest(_ exercises: Set<String>, in sessions: [WorkoutSession]) -> Double? {
        var best: Double?
        for session in sessions where session.endedAt != nil {
            for entry in session.entries ?? [] where exercises.contains(entry.exerciseID) {
                for set in entry.sets ?? [] where counts(set) { best = max(best ?? set.kg, set.kg) }
            }
        }
        return best
    }

    /// A set the user really lifted: working, completed, not failed, not filled from the plan, reps and weight.
    static func counts(_ set: SetEntry) -> Bool { lifted(set) && set.kg > 0 }

    /// `counts` without the weight: a body-weight set ("BW") is lifted too (b29: its record is its effective load).
    static func lifted(_ set: SetEntry) -> Bool {
        guard !set.isWarmup, !set.isFailed, !set.isFilledFromPlan, set.completedAt != nil else { return false }
        return set.reps > 0
    }
}
