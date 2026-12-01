// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import ActivityKit
import Foundation
import os

/// DEBUG: starts the workout Live Activity with fixed content so every state can be screenshotted on the real lock
/// screen and island without walking through a workout.
/// `-lock-fixture <state>` with `-lock-coach mack|roxie|rocco|vera`, `-lock-lang en|es`, `-lock-tier chill|drill|savage`.
/// SEAM: fixture numbers and names, not a workout. The keys are live but no workout matches, so a tap changes nothing.
enum LockLoggerFixture {
    enum State: String, CaseIterable {
        case working, warmup, timed, longest, resting, nextLift, over, overSoon, complete, done, cardioReady, cardioRunning
        /// TASK-027: the clock's ladder (white "SET 3 / 4", yellow, red) and the paused workout; `liftSoon` turns
        /// white 9 s after it starts (the system switch).
        case lifting, runningLate, late, paused, liftSoon
        /// TASK-030: nothing logged yet: the first set's white clock beside LOG, counting down; past zero ("+0:42",
        /// still white); `firstSoon` passes zero 9 s after it starts (the system switch to "+").
        case first, firstOver, firstSoon
        /// b34 (mock-up `b34_superset_dropset_v4`): superset A1 with no rest to A2 (L1), A2 before the round rest
        /// (L2), the round rest (L3), the rest after an exercise's last set with the quiet DROP key (L4c), the drop
        /// card (L5).
        case supersetA1, supersetA2, roundRest, dropOffer, drop
    }

    /// The fixture's set length (the mock-up's 1:34).
    static let setSeconds: TimeInterval = 94

    static func startIfAsked() {
        let args = ProcessInfo.processInfo.arguments
        func value(_ flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        }
        guard let raw = value("-lock-fixture"), let state = State(rawValue: raw) else { return }
        start(state, coach: value("-lock-coach") ?? "mack", language: value("-lock-lang") ?? "en",
              tier: value("-lock-tier") ?? "drill")
    }

    /// Start the activity in `state` (the launch flag above, and the admin panel's lock-screen rows, TASK-019).
    static func start(_ state: State, coach: String, language: String, tier: String) {
        let raw = state.rawValue
        Logger(subsystem: BuildIdentity.bundleID, category: "liveworkout").info("fixture \(raw, privacy: .public) asked")
        let content = make(state, coach: coach, language: language, tier: tier, now: Date())
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            for activity in Activity<BarkbellWorkoutAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            for activity in Activity<BarkbellRestAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            let stale = content.rest.map { $0.deadline > Date() ? $0.deadline : nil } ?? nil
            let log = Logger(subsystem: BuildIdentity.bundleID, category: "liveworkout")
            do {
                let activity = try Activity.request(attributes: BarkbellWorkoutAttributes(workoutID: UUID()),
                                                    content: ActivityContent(state: content, staleDate: stale), pushType: nil)
                WidgetHealthTrace.follow(activity)
                log.info("fixture \(raw, privacy: .public) requested")
            } catch {
                log.error("fixture request failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    static func make(_ state: State, coach: String, language: String, tier: String, now: Date) -> LockState {
        let es = language == "es"
        let kg = es
        var s = LockState(
            phase: .working, coach: coach, language: language, tier: tier, rowID: UUID(),
            exercise: es ? "Sentadilla" : "Back Squat", warmup: false, setIndex: 2, setTotal: 4,
            weight: kg ? "92.5" : "205", unit: kg ? "KG" : "LB", reps: "8", timed: false, canLighter: true,
            canHeavier: true, canFewer: true, last: kg ? "90 × 8" : "195 × 8", nextLift: nil, nextSet: nil, pack: 1,
            rest: nil, undo: kg ? "92.5 × 8" : "205 × 8", undoRowID: UUID(), setsDone: 5, setsPlanned: 12,
            cardio: nil, cards: 0)
        switch state {
        case .working:
            break
        case .warmup:
            s.warmup = true; s.setIndex = 1; s.setTotal = 2; s.weight = kg ? "40" : "95"; s.pack = 0; s.last = nil
        case .timed:
            s.exercise = es ? "Plancha" : "Plank"; s.timed = true; s.weight = ""; s.reps = "45"; s.setIndex = 1
            s.setTotal = 3; s.canLighter = false; s.canHeavier = false; s.last = "40 S"; s.pack = 2
        case .longest:
            s.exercise = es ? "Press de banca inclinado con mancuernas" : "Dumbbell Romanian Deadlift"
            s.weight = kg ? "102.5" : "102.5"; s.reps = "12"; s.setIndex = 4; s.setTotal = 4; s.pack = 2
            s.nextLift = es ? "Curl femoral" : "Leg Curl"
        case .supersetA1, .supersetA2, .drop:
            func word(_ key: String, _ values: String...) -> String { SharedCopy.text(key, .lock, language: language, values: values) }
            s.setTotal = 3; s.last = nil
            if state == .supersetA1 {
                s.superset = "A1"
                s.flowLabel = word("lock.superset.noRestThen")
                s.flowValue = "A2 · " + (es ? "EMPUJE DE CADERA" : "HIP THRUST")
            } else if state == .supersetA2 {
                s.exercise = es ? "Empuje de cadera" : "Hip Thrust"; s.superset = "A2"; s.setTotal = 4
                s.weight = kg ? "85" : "185"; s.reps = "10"
                s.flowLabel = word("lock.superset.thenRest")
                s.flowValue = word("lock.superset.round", "2:00", "2", "4")
            } else {
                s.exercise = es ? "Extensión de pierna" : "Leg Extension"; s.drop = "1"; s.setIndex = 3
                s.weight = kg ? "35" : "80"
                s.flowLabel = word("lock.drop.after", "3")
                s.flowValue = (kg ? "45 × 8" : "100 × 8") + " ✓"
            }
        case .resting, .nextLift, .over, .overSoon, .lifting, .runningLate, .late, .liftSoon, .roundRest, .dropOffer:
            s.phase = .resting
            let left: TimeInterval =
                switch state {
                case .over: -138
                case .overSoon, .liftSoon: 9
                case .lifting: -42
                case .runningLate: -setSeconds - 48
                case .late: -setSeconds - 138
                default: 107
                }
            let deadline = now.addingTimeInterval(left)
            let setEnd = deadline.addingTimeInterval(setSeconds)
            s.rest = .init(start: deadline.addingTimeInterval(-120), deadline: deadline, setEnd: setEnd,
                           lateFrom: tier == "chill" ? nil : setEnd.addingTimeInterval(WorkoutClockPhase.redAfter),
                           overtime: now >= setEnd, nearEnd: false)
            s.setIndex = 3
            if state == .nextLift {
                s.nextLift = "Hip Thrust"; s.pack = 2; s.undo = kg ? "92.5 × 7" : "205 × 7"
            } else if state == .dropOffer {
                s.exercise = es ? "Extensión de pierna" : "Leg Extension"
                s.nextLift = es ? "Empuje de cadera" : "Hip Thrust"; s.pack = 2; s.undo = kg ? "45 × 8" : "100 × 8"
                s.dropOffer = kg ? "35" : "80"; s.dropOfferRowID = UUID()
            } else if state == .roundRest {
                s.restKind = "round"; s.superset = "A1"; s.undo = kg ? "92.5 × 8" : "205 × 8"
                s.nextSet = "A1 · " + (kg ? "92.5 × 8" : "205 × 8")
            } else {
                s.nextSet = kg ? "92.5 × 8" : "205 × 8"
            }
        case .first, .firstOver, .firstSoon:
            let from = now.addingTimeInterval(state == .first ? -42 : state == .firstOver ? -setSeconds - 42 : 9 - setSeconds)
            s.rest = .init(start: from, deadline: from, setEnd: from.addingTimeInterval(setSeconds), lateFrom: nil,
                           overtime: false, nearEnd: false, first: true)
            s.setIndex = 1; s.pack = 0; s.setsDone = 0; s.undo = nil; s.undoRowID = nil
        case .paused:
            s.phase = .paused
        case .complete:
            s.phase = .complete; s.setsDone = 12; s.setsPlanned = 12; s.pack = 3; s.undo = kg ? "60 × 10" : "135 × 10"
            s.rowID = nil
        case .done:
            s.phase = .done; s.cards = 3; s.pack = 3; s.rowID = nil; s.undo = nil; s.undoRowID = nil
        case .cardioReady, .cardioRunning:
            s.phase = .cardio; s.exercise = es ? "Bicicleta" : "Bike"; s.pack = 2; s.rowID = nil
            s.cardio = state == .cardioReady
                ? .init(run: .ready, elapsed: 0, since: nil, goalSeconds: 600)
                : .init(run: .running, elapsed: 120, since: now.addingTimeInterval(-132), goalSeconds: 600)
        }
        return s
    }
}
#endif
