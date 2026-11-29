// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Rulebook §5.4, "sets not logged when the workout ends" and "undo the last set".
///
/// When the user ends a workout, planned working sets that are neither logged nor marked missed are filled in from
/// the plan as far as session time backs them: ``secondsPerSet`` seconds per set, counted from the last logged set
/// (from the session start when nothing was logged), minus recorded cardio after that moment. Plan order; warm-up
/// sets are never filled. All times are whole seconds from an arbitrary zero: truncate dates before calling.
///
/// The executable reference is `handoff/checks/task010_reference.py` (`fill`, `preview`, `undo`).
public enum FinishFill {
    /// Seconds of session time that back one filled-in set (default 90 s rest plus about 30 s for the set).
    public static let secondsPerSet = 120

    /// What happened to one planned row by the moment the workout ends.
    public enum State: String, Codable, Sendable {
        /// Logged by the user (on either device). `at` holds when.
        case logged
        /// Explicitly marked as not done. Never filled, never counted.
        case missed
        /// Neither logged nor marked. A working row in this state may be filled.
        case open
    }

    /// One row of the workout, in plan order.
    public struct Row: Codable, Equatable, Sendable {
        /// Warm-up rows (and any row that is not part of the plan) are never filled and never counted as planned.
        public var warmup: Bool
        public var state: State
        /// When it was logged, in whole seconds. Nil unless `state == .logged`.
        public var at: Int?

        /// Describe one row.
        public init(warmup: Bool, state: State, at: Int? = nil) {
            self.warmup = warmup
            self.state = state
            self.at = at
        }
    }

    /// A row to fill: its index in the input and the completion time to store for it.
    public struct Filled: Codable, Equatable, Sendable {
        public let index: Int
        public let at: Int
        /// Create a fill instruction.
        public init(index: Int, at: Int) {
            self.index = index
            self.at = at
        }
    }

    /// The figures the confirm page shows before the user ends a workout.
    public struct Preview: Codable, Equatable, Sendable {
        /// Working (non-warm-up) rows in the plan.
        public let planned: Int
        /// Working rows the user logged.
        public let logged: Int
        /// Working rows that ending now fills from the plan.
        public let filled: Int
        /// `logged + filled`.
        public let counted: Int
        /// Create a preview.
        public init(planned: Int, logged: Int, filled: Int, counted: Int) {
            self.planned = planned
            self.logged = logged
            self.filled = filled
            self.counted = counted
        }
    }

    /// The moment the fill counts from: the latest logged row, or the session start when nothing was logged.
    public static func anchor(_ rows: [Row], started: Int) -> Int {
        rows.compactMap { $0.state == .logged ? $0.at : nil }.max() ?? started
    }

    /// The open working rows filled when the user ends the workout at `ended`, in plan order, with their times.
    /// - Parameter cardioAfterAnchor: seconds of recorded cardio after the anchor; they back no strength set.
    public static func fill(_ rows: [Row], started: Int, ended: Int, cardioAfterAnchor: Int = 0) -> [Filled] {
        let anchor = anchor(rows, started: started)
        let free = max(0, ended - anchor - max(0, cardioAfterAnchor))
        let candidates = rows.indices.filter { rows[$0].state == .open && !rows[$0].warmup }
        let count = min(candidates.count, free / secondsPerSet)
        return candidates.prefix(count).enumerated().map { k, index in
            Filled(index: index, at: anchor + secondsPerSet * (k + 1))
        }
    }

    /// Planned / logged / filled / counted working rows if the user ends the workout at `ended`.
    public static func preview(_ rows: [Row], started: Int, ended: Int, cardioAfterAnchor: Int = 0) -> Preview {
        let filled = fill(rows, started: started, ended: ended, cardioAfterAnchor: cardioAfterAnchor).count
        let working = rows.filter { !$0.warmup }
        let logged = working.filter { $0.state == .logged }.count
        return Preview(planned: working.count, logged: logged, filled: filled, counted: logged + filled)
    }

    /// The row an undo takes back: the latest logged row (warm-ups included); ties go to the later row in the plan.
    /// Nil when nothing is logged.
    public static func undo(_ rows: [Row]) -> Int? {
        var best: Int?
        for (index, row) in rows.enumerated() where row.state == .logged {
            guard let at = row.at else { continue }
            if let current = best, let latest = rows[current].at, at < latest { continue }
            best = index
        }
        return best
    }
}
