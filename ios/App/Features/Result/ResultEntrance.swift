// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// TASK-025: FINISH hands its closed panel to the result. The logger marks the workout; the result for that workout,
/// created next, starts covered and opens the panel (`ComicWipeReveal`). Taken once.
@MainActor enum ResultEntrance {
    private static var pending: UUID?

    static func prepare(_ workoutID: UUID) { pending = workoutID }

    /// True (once) when this result follows the FINISH of its workout.
    static func take(_ route: RewardRoute) -> Bool {
        guard case .workout(let id) = route, pending == id else { return false }
        pending = nil
        return true
    }
}
