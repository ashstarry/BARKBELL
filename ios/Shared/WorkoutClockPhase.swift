// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// TASK-027: the workout clock under the logger, on the lock screen and in the island has four looks in one ladder
/// (`docs/02` §5.52, `ui-screens-v2/b11_clock_states.png`):
///
/// | look | from → to | counts |
/// |---|---|---|
/// | `rest` (lime) | a logged set → the rest's end | down to the rest's end |
/// | `set` (paper white) | the rest's end → the end of the time this set should take | down to the set's end |
/// | `runningLate` (yellow) | the set's end → 2 min after it | up from the set's end ("+0:48") |
/// | `late` (red, digits lean) | from 2 min after the set's end on | up from the set's end ("+2:18") |
///
/// The CHILL tier never turns red: it stays `runningLate`. Compiled into the app and the widget extension.
///
/// TASK-030: the workout's first set has no rest before it. Its window runs from the workout's start (or from the
/// change to another exercise before anything is logged) and is forgiving: `set` from its start on, never yellow or
/// red; past the set's end the white clock counts "+m:ss" up. From the first logged set on, the ladder is as above.
enum WorkoutClockPhase: String, Codable, Hashable, CaseIterable {
    case rest, set, runningLate, late

    /// Seconds after the set's end at which yellow turns red (and the coach's sharper line comes).
    static let redAfter: TimeInterval = 120

    /// The look at `now` for a rest ending at `restEnd`, followed by a set that should take `window` seconds.
    /// `gentle` is the CHILL tier; `forgiving` is the workout's first set (`restEnd` is then the window's start: it
    /// stays `set`). Each boundary belongs to the later look (at exactly the rest's end the set begins).
    static func at(_ now: Date, restEnd: Date, window: TimeInterval, gentle: Bool, forgiving: Bool = false,
                   redAfter: TimeInterval = WorkoutClockPhase.redAfter) -> WorkoutClockPhase {
        if now < restEnd { return .rest }
        if forgiving { return .set }
        let setEnd = restEnd.addingTimeInterval(max(0, window))
        if now < setEnd { return .set }
        if gentle || now < setEnd.addingTimeInterval(redAfter) { return .runningLate }
        return .late
    }

    /// How late the set is at `now`: seconds since the set's end (negative before it).
    static func lateness(_ now: Date, restEnd: Date, window: TimeInterval) -> TimeInterval {
        now.timeIntervalSince(restEnd.addingTimeInterval(max(0, window)))
    }

    /// The coach's overtime stage on this clock (`docs/02` §5.52): 1 (the gentle line, 30 s into yellow), 2 (the
    /// sharper line, the change to red at 2 min), 3 (the full-screen interrupt at 4 min), 0 before any of them.
    /// The same on CHILL (its colour stays yellow; the coach's tier decides the wording).
    static func overtimeStage(lateness: TimeInterval) -> Int {
        lateness >= 240 ? 3 : lateness >= redAfter ? 2 : lateness >= 30 ? 1 : 0
    }

    var isLate: Bool { self == .runningLate || self == .late }
}
