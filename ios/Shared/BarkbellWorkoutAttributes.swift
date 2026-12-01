// SPDX-License-Identifier: AGPL-3.0-only
import ActivityKit
import Foundation

/// The workout-long Live Activity (TASK-016): one activity from the first tap of a workout to its end, drawn on the
/// lock screen and the Dynamic Island, with buttons that log from the locked phone (`LockLoggerIntents.swift`).
/// Everything the views print is formatted by the app (numbers, names, language); the extension only lays it out.
struct BarkbellWorkoutAttributes: ActivityAttributes {
    /// What the surface is for right now.
    enum Phase: String, Codable, Hashable {
        /// A set is waiting: steppers, LOG, MISSED.
        case working
        /// The rest clock runs: −15, +15, GO, UNDO.
        case resting
        /// The cardio block of the workout: START, PAUSE / RESUME, DONE.
        case cardio
        /// Every planned set is in: FINISH and UNDO, no clock.
        case complete
        /// The workout was finished from the lock screen: DONE! and the cards in the pack.
        case done
        /// TASK-027: the workout is paused (the logger's pause key): PAUSED and one key, RESUME.
        case paused
    }

    /// The rest clock. All dates are absolute, so the system draws the countdowns and changes the looks without
    /// updates (TASK-027: lime until `deadline`, paper white until `setEnd`, yellow until `lateFrom`, then red).
    struct Rest: Codable, Hashable {
        var start: Date
        var deadline: Date
        /// TASK-027: the end of the time the next set should take (nil: white is skipped, as before).
        var setEnd: Date? = nil
        /// TASK-027: when yellow turns red (nil: never, the CHILL tier).
        var lateFrom: Date? = nil
        /// The deadline had passed when this state was written (a fallback; the views switch at the deadline anyway).
        var overtime: Bool
        /// Ten seconds or less were left when this state was written.
        var nearEnd: Bool
        /// TASK-030: the workout's first set (nothing logged yet; the card stays `working`, with LOG). There is no
        /// rest: `start` and `deadline` are the window's start. Forgiving: paper white from there on, never yellow or
        /// red; from `setEnd` on the white clock counts "+m:ss" up (`plusFrom`). Nil: false.
        var first: Bool? = nil

        /// The look at `date` (`WorkoutClockPhase`, from the dates above).
        func phase(at date: Date) -> WorkoutClockPhase {
            if date < deadline { return .rest }
            if first == true { return .set }
            if let setEnd, date < setEnd { return .set }
            if let lateFrom, date >= lateFrom { return .late }
            return .runningLate
        }
        /// When each later look begins, in ladder order (white, yellow, red), for the system-switched masks.
        var switches: [(WorkoutClockPhase, Date)] {
            var list: [(WorkoutClockPhase, Date)] = [(.set, deadline)]
            if first == true { return list }
            list.append((.runningLate, setEnd ?? deadline))
            if let lateFrom { list.append((.late, lateFrom)) }
            return list
        }
        /// The date the clock's numbers count to (and then from, with "+"): the rest's end while resting, then the
        /// set's end.
        func countTarget(_ phase: WorkoutClockPhase) -> Date { phase == .rest ? deadline : setEnd ?? deadline }
        /// TASK-030: when the first set's white clock passes zero and shows "+" (nil: never; the late looks carry
        /// their own "+").
        var plusFrom: Date? { first == true ? setEnd ?? deadline : nil }
    }

    /// The cardio block.
    struct Cardio: Codable, Hashable {
        enum Run: String, Codable, Hashable { case ready, running, paused }
        var run: Run
        /// Seconds recorded before the running slice (or in total while paused).
        var elapsed: Int
        /// Start of the running slice; nil unless running.
        var since: Date?
        var goalSeconds: Int
    }

    struct ContentState: Codable, Hashable {
        var phase: Phase
        /// Coach id (`mack`, `roxie`, `rocco`, `vera`), app language (`en` / `es`) and tier (`chill`, `drill`, `savage`).
        var coach: String
        var language: String
        var tier: String
        /// The open row the keys act on (nil when none is open). Intents carry it, so a tap on a stale surface is refused.
        var rowID: UUID?
        /// Exercise (or cardio machine) name, already in the app's language.
        var exercise: String
        /// `true` for a warm-up row ("WARM-UP 1 / 2"); working rows count only working rows ("SET 2 / 4").
        var warmup: Bool
        var setIndex: Int
        var setTotal: Int
        /// The row's weight in the display unit ("205"), empty for body weight and timed sets.
        var weight: String
        /// "LB" / "KG".
        var unit: String
        /// Reps, or seconds when `timed`.
        var reps: String
        var timed: Bool
        var canLighter: Bool
        var canHeavier: Bool
        var canFewer: Bool
        /// The row's last performance ("195 × 8"), if any.
        var last: String?
        /// The next exercise's name when the set on the keys is the last open one of its exercise (working), or when
        /// the next set belongs to another exercise (resting).
        var nextLift: String?
        /// The next set's numbers while resting ("205 × 8"), when it is the same exercise.
        var nextSet: String?
        /// Cards lit in today's pack (0–3).
        var pack: Int
        var rest: Rest?
        /// The set UNDO takes back ("205 × 8") and its row.
        var undo: String?
        var undoRowID: UUID?
        /// Working sets logged and planned (the complete state's "12 / 12").
        var setsDone: Int
        var setsPlanned: Int
        var cardio: Cardio?
        /// Cards in the finished workout's pack (done state).
        var cards: Int

        // b34 (supersets and drop sets, mock-up `b34_superset_dropset_v4` L1–L5). All optional with no value by
        // default, so a state written before them still decodes (and a user who never links or drops sees none).
        /// The superset member's tag in front of the set count ("A1" → "A1 · SET 2 / 3"): the set on the keys while
        /// working, the set the rest leads to while resting. Nil outside a superset (and on warm-ups).
        var superset: String? = nil
        /// The drop card: the drop's number ("1", or "1 / 2" when planned) for the grey "DROP 1" tag. Set: the keys
        /// act on the open drop of `rowID`'s (logged) set, and LOG logs that drop.
        var drop: String? = nil
        /// The working card's lower block when it says what logging leads to (replaces LAST / NEXT), app-formatted:
        /// "NO REST, THEN" / "A2 · HIP THRUST", "THEN REST" / "2:00 · ROUND 2 OF 4", "NO REST · AFTER SET 3" /
        /// "100 × 8 ✓".
        var flowLabel: String? = nil
        var flowValue: String? = nil
        /// What the running rest is: "round" (ROUND REST, after a superset's round), "gap" (RESET, a risky pair's
        /// reset between members); nil: the ordinary REST.
        var restKind: String? = nil
        /// The quiet "DROP 80?" key beside UNDO while the rest after an exercise's last set runs: the drop's weight in
        /// the display unit, and the set it hangs on.
        var dropOffer: String? = nil
        var dropOfferRowID: UUID? = nil

        /// The tier's gentle over-run look (yellow "Rest is over") applies.
        var gentle: Bool { tier == "chill" }
        /// The clock the surface draws: the rest's (resting), or TASK-030's first set's (working, nothing logged yet).
        var clock: Rest? { phase == .resting || (phase == .working && rest?.first == true) ? rest : nil }
    }

    let workoutID: UUID
}
