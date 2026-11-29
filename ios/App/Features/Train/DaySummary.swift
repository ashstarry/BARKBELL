// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// The one-line truth about a workout, used by the Train home's card and the START entrance (TASK-025):
/// "6 MOVES · ABOUT 50 MIN".
enum DaySummary {
    /// DECISION: the day's length is an estimate — 3 minutes per planned working set (work and rest) plus the cardio
    /// finisher, rounded to 5 minutes, at least 5. The planner has no duration of its own.
    static func minutes(sets: Int, cardioMinutes: Int) -> Int {
        max(5, Int((Double(max(0, sets) * 3 + max(0, cardioMinutes)) / 5).rounded()) * 5)
    }

    /// DECISION: the cardio finisher counts as one move (it is one tile in the lane, the last one).
    static func moves(exercises: Int, cardioMinutes: Int) -> Int {
        max(0, exercises) + (cardioMinutes > 0 ? 1 : 0)
    }

    /// The localization key and its two arguments (moves, minutes).
    static func key(moves: Int) -> String { moves == 1 ? "summary.moves.one" : "summary.moves.other" }

    /// "6 MOVES · ABOUT 50 MIN" in the app's language.
    static func line(moves: Int, minutes: Int, copy: TrainingCopy) -> String {
        copy.text(key(moves: moves), String(moves), String(minutes))
    }
}
