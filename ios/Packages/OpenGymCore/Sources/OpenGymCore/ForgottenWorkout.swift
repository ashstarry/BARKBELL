// SPDX-License-Identifier: AGPL-3.0-only
// Port of openGym forgotten-workout.js, finish-workout.js and workout-pause.js, e4a68a94.
import Foundation

/// Idle and gym-leave decisions and the device-local 24-hour reopen record. Timestamps use epoch milliseconds.
public enum ForgottenWorkout {
    /// Allowed idle thresholds in minutes. Zero disables idle prompts.
    public static let askChoices = [30, 45, 60, 90, 0]
    /// Allowed grace periods after a prompt or gym exit.
    public static let graceChoices = [2, 5, 10]
    /// Reopen window in milliseconds.
    public static let reopenWindow = 86_400_000.0
    private static let prefsKey = "gym_forgotten_v1", stateKey = "gym_forgotten_state_v1", reopenKey = "gym_reopen_v1"

    private static func positive(_ value: JSONValue?) -> Double {
        guard let n = value?.cvNumber, n > 0, n.isFinite else { return 0 }
        return n
    }
    private static func choice(_ n: JSONValue?, _ choices: [Int], _ fallback: Int) -> Int {
        guard case .number(let v) = n, let i = Int(exactly: v), choices.contains(i) else { return fallback }
        return i
    }
    /// Validated reminder choices for this device.
    public struct Preferences: Codable, Sendable, Equatable {
        /// Inactivity in minutes before asking whether the workout is still running.
        public let askMin: Int
        /// Minutes between the question and auto-finish.
        public let graceMin: Int
        /// An explicit gym-exit preference, or nil to follow the device reminder.
        public let leaveGym: Bool?
        /// Initializes from stored fields, replacing unrecognized choices with upstream defaults.
        public init(_ raw: JSONValue = [:]) {
            askMin = choice(raw["askMin"], askChoices, 45)
            graceMin = choice(raw["graceMin"], graceChoices, 5)
            if case .bool(let flag) = raw["leaveGym"] { leaveGym = flag } else { leaveGym = nil }
        }
        /// Decodes historical settings using the same validation as a device snapshot.
        public init(from decoder: Decoder) throws { self.init(try JSONValue(from: decoder)) }
        /// Encodes the three persisted preference fields, including an unset gym-exit switch.
        public func encode(to encoder: Encoder) throws { try record.encode(to: encoder) }
        var record: JSONValue {
            [
                "askMin": .number(Double(askMin)), "graceMin": .number(Double(graceMin)),
                "leaveGym": leaveGym.map(JSONValue.bool) ?? .null,
            ]
        }
        /// Whether both the geofence and this device's leave preference permit a gym exit prompt.
        public func leaveEnabled(reminderOn: Bool) -> Bool { reminderOn && (leaveGym ?? true) }
        /// Preference fields included in a watch snapshot.
        public func watchSnapshot(reminderOn: Bool) -> JSONValue {
            record.cvWith(["leaveGym": .bool(leaveEnabled(reminderOn: reminderOn))])
        }
    }

    /// Most recent completed set with its owning entry, including a partially completed side set.
    public static func lastSet(_ active: JSONValue) -> JSONValue {
        var newest = 0.0
        var last = JSONValue.null
        for entry in active.cvRows("entries") {
            for row in entry.cvRows("sets") {
                let at = positive(row["at"])
                let sides = row["sides"]
                if at > newest,
                    WorkoutModel.hasCompletedWork(row) || sides?["L"]?.cvFlag("done") == true
                        || sides?["R"]?.cvFlag("done") == true
                {
                    newest = at
                    last = ["at": .number(at), "entry": entry, "set": row]
                }
            }
        }
        return last
    }
    /// Rest after the last set in seconds, using set, exercise and device preferences in order.
    public static func usualRest(last: JSONValue, default seconds: Double = 90) -> Double {
        let e = last["entry"]
        for value in [last["set"]?["rest"], e?["target"]?["restSec"], e?["restSec"]] where positive(value) > 0 {
            return positive(value)
        }
        return e?["target"]?.cvFlag("restOff") == true ? 0 : max(0, seconds)
    }
    /// Most recent set, start, app interaction or answered prompt time.
    public static func idleSince(_ active: JSONValue, activeAt: Double = 0, snoozeAt: Double = 0) -> Double {
        max(
            positive(lastSet(active)["at"]), positive(active["start"]), positive(.number(activeAt)),
            positive(.number(snoozeAt)))
    }

    private struct Run {
        var reached: Double
        let gap: Double
        var lastTick: Double
        var count = 1
        var burst = true
    }
    private static func sessionEnd(_ active: JSONValue) -> Double {
        let now = 9_007_199_254_740_991.0
        let gap = 1_200_000.0
        var pauses = active.cvRows("pauses").compactMap { p -> (Double, Double)? in
            guard case .number(let a) = p["from"], case .number(let b) = p["to"], a > 0, b > a else { return nil }
            return (a, b)
        }
        if case .number(let at) = active["pausedAt"], at > 0, now > at { pauses.append((at, now)) }
        func breakMs(_ a: Double, _ b: Double) -> Double {
            b - a - pauses.reduce(0) { $0 + max(0, min(b, $1.1) - max(a, $1.0)) }
        }
        var ticks = [(Double, Double)]()
        for e in active.cvRows("entries") {
            for row in e.cvRows("sets") where WorkoutModel.hasCompletedWork(row) {
                guard case .number(let at) = row["at"], at.isFinite else { continue }
                let sides = row["sides"]
                let length =
                    WorkoutModel.isSideSet(row)
                    ? (positive(sides?["L"]?["sec"]) + positive(sides?["R"]?["sec"])) * 1000
                    : positive(row["min"]) * 60000 + positive(row["sec"]) * 1000
                ticks.append((at, length))
            }
        }
        var runs = [Run]()
        for (at, len) in ticks.sorted(by: { $0.0 < $1.0 }) {
            let pause = runs.last.map { breakMs($0.reached, at - len) } ?? 0
            if runs.isEmpty || pause > gap {
                runs.append(Run(reached: at + len, gap: pause, lastTick: at))
                continue
            }
            let i = runs.count - 1
            runs[i].burst = runs[i].burst && at - runs[i].lastTick < 20000
            runs[i].count += 1
            runs[i].lastTick = at
            runs[i].reached = max(runs[i].reached, at + len)
        }
        guard var reach = runs.first?.reached else { return now }
        for r in runs.dropFirst() {
            if r.gap > 7_200_000 || (r.count > 1 && r.burst) { break }
            reach = r.reached
        }
        return breakMs(reach, now) > gap ? reach : now
    }

    /// End time saved after a forgotten workout, including performed cardio, holds and usual rest.
    public static func honestEnd(_ active: JSONValue, rest: Double = 90, now: Double) -> Double {
        let last = lastSet(active)
        if last == .null {
            let start = positive(active["start"])
            return min(now, start > 0 ? start : now)
        }
        return min(now, max(sessionEnd(active), last.cvNum("at")) + usualRest(last: last, default: rest) * 1000)
    }

    /// Evaluates inactivity, pause, running rest, snooze and geofence state. Returns state and relevant deadlines.
    public static func decide(
        _ active: JSONValue?, now: Double, preferences: Preferences = .init(), leaveGym: Bool = false,
        leftAt: Double = 0, askedAt: Double = 0, snoozeAt: Double = 0, activeAt: Double = 0, resting: Bool = false,
        rest: Double = 90
    ) -> JSONValue {
        guard let active, active.cvTruthy, !active.cvFlag("editingWorkoutId"), !active.cvFlag("backfill") else {
            return ["state": "none"]
        }
        if resting || positive(active["pausedAt"]) > 0 { return ["state": "active"] }
        let since = idleSince(active, activeAt: activeAt, snoozeAt: snoozeAt)
        let grace = Double(preferences.graceMin) * 60000
        func end(_ reason: String) -> JSONValue {
            ["state": "end", "reason": .string(reason), "endAt": .number(honestEnd(active, rest: rest, now: now))]
        }
        if leaveGym, leftAt.isFinite, leftAt > since {
            let deadline = leftAt + grace
            return now >= deadline ? end("left") : ["state": "left", "reason": "left", "deadline": .number(deadline)]
        }
        guard preferences.askMin > 0 else { return ["state": "active"] }
        let askAt = since + Double(preferences.askMin) * 60000
        if now < askAt { return ["state": "active", "askAt": .number(askAt)] }
        if askedAt < askAt || !askedAt.isFinite {
            return [
                "state": "ask", "reason": "idle", "askAt": .number(askAt), "deadline": .number(now + grace),
                "askNow": true,
            ]
        }
        let deadline = askedAt + grace
        return now >= deadline
            ? end("idle") : ["state": "ask", "reason": "idle", "askAt": .number(askAt), "deadline": .number(deadline)]
    }

    /// Mutable device-local values. The persistence layer stores only this device's snapshot.
    public struct DeviceState: Sendable {
        private let onChange: @Sendable () -> Void
        /// Serializable values for device-local storage.
        public private(set) var values: [String: JSONValue]
        /// Restores device-local keys from persistence. An empty snapshot uses upstream defaults.
        public init(_ values: [String: JSONValue] = [:], onChange: @escaping @Sendable () -> Void = {}) {
            self.values = values
            self.onChange = onChange
        }
        /// Whether this device has its gym reminder enabled.
        public var gymReminderOn: Bool { values["gym_reminder_v1"]?["on"] == true }
        /// Validated reminder preferences.
        public var preferences: Preferences { .init(values[prefsKey] ?? [:]) }
        /// Replaces patched preference fields and returns validated choices.
        @discardableResult public mutating func writePreferences(_ patch: JSONValue) -> Preferences {
            let next = Preferences(preferences.record.cvWith(patch.cvObject))
            values[prefsKey] = next.record
            onChange()
            return next
        }
        /// Returns reminder timestamps for the requested workout, resetting stale IDs.
        public func reminderState(for id: JSONValue?) -> JSONValue {
            let saved = values[stateKey]
            let same = id?.cvTruthy == true && saved?["wid"] == id
            var state: [String: JSONValue] = ["wid": id?.cvTruthy == true ? id! : .null]
            for key in ["askedAt", "snoozeAt", "leftAt", "notifyAt"] {
                state[key] = .number(same ? positive(saved?[key]) : 0)
            }
            return .object(state)
        }
        /// Patches timestamps, or clears the current reminder if no workout is active.
        @discardableResult public mutating func writeReminder(for id: JSONValue?, patch: JSONValue) -> JSONValue {
            guard let id, id.cvTruthy else {
                values[stateKey] = nil
                return .null
            }
            let prior = reminderState(for: id)
            let next = prior.cvWith(patch.cvObject).cvWith(["wid": id])
            values[stateKey] = next
            if prior["leftAt"] != next["leftAt"] { onChange() }
            return next
        }
        /// Stores or clears the last auto-finished workout on this device.
        public mutating func saveReopen(_ record: JSONValue?) { values[reopenKey] = record == .null ? nil : record }
        /// Returns a recoverable workout until the 24-hour deadline.
        public func reopen(now: Double) -> JSONValue {
            guard let r = values[reopenKey], r.cvFlag("wid"), r.cvFlag("active"), positive(r["until"]) > now else {
                return .null
            }
            return r
        }
    }
    /// "Keep going" answers the prompt and restarts the idle clock.
    public static func keepGoing(now: Double) -> JSONValue { ["snoozeAt": .number(now), "askedAt": 0] }
    /// Captures prior workout, weights and targets immediately before auto-finishing.
    public static func reopenRecord(
        profile: JSONValue, active: JSONValue, saved: JSONValue, now: Double, reason: String = "idle"
    ) -> JSONValue {
        var weights = [String: JSONValue]()
        for e in active.cvRows("entries") {
            let key: String
            switch e["id"] {
            case .string(let id): key = id
            case .number(let id):
                if let integer = Int(exactly: id) { key = String(integer) } else { key = String(id) }
            default: continue
            }
            let previous = profile["exWeights"]?[key]
            weights[key] = previous?.cvTruthy == true ? .object(previous!.cvObject) : .null
        }
        var record: [String: JSONValue] = [
            "wid": saved.cvOptional("id") ?? active.cvOptional("id") ?? .null, "reason": .string(reason),
            "at": .number(now), "until": .number(now + reopenWindow), "active": active, "exWeights": .object(weights),
        ]
        record["sessionTargets"] = profile["sessionTargets"]
        return .object(record)
    }
    /// Tests the identity and expiry of a saved workout's undo record.
    public static func canReopen(_ saved: JSONValue, record: JSONValue, now: Double) -> Bool {
        saved.cvTruthy && record.cvOptional("wid") != nil && record["wid"] == saved["id"]
            && positive(record["until"]) > now
    }
    /// Restores a previously validated record, undoing only weights still stamped on that workout's day.
    public static func applyReopen(profile: inout JSONValue, record: JSONValue, now: Double) -> Bool {
        var workouts = profile.cvRows("workouts")
        guard record.cvTruthy, !profile.cvFlag("active"),
            let i = workouts.firstIndex(where: { $0["id"] == record["wid"] })
        else { return false }
        let saved = workouts.remove(at: i)
        var next = profile.cvObject
        next["workouts"] = .array(workouts)
        var weights = next["exWeights"]?.cvObject ?? [:]
        for (id, previous) in record["exWeights"]?.cvObject ?? [:]
        where weights[id]?.cvTruthy == true && weights[id]?["d"] == saved["d"] {
            weights[id] = previous.cvTruthy ? previous : nil
        }
        if next["exWeights"] != nil { next["exWeights"] = .object(weights) }
        if let targets = record["sessionTargets"] { next["sessionTargets"] = targets }
        next["active"] = (record["active"] ?? [:]).cvWith(["reopenedAt": .number(now)])
        profile = .object(next)
        return true
    }
}

extension ForgottenWorkout {
    /// Why an active workout can be finished automatically.
    public enum Reason: String, Sendable { case idle, left }

    /// The next action for the logger or notification scheduler. All dates are absolute.
    public enum Reminder: Equatable, Sendable {
        /// There is no live workout to monitor.
        case inactive
        /// Keep recording, optionally scheduling a future question.
        case active(askAt: Date?)
        /// The user can still confirm training. Set notifyNow when the prompt first becomes due.
        case ask(askAt: Date, deadline: Date, notifyNow: Bool)
        /// The gym-exit grace period is running.
        case leftGym(deadline: Date)
        /// Save with the actual end of performed work plus its usual rest.
        case finish(reason: Reason, endAt: Date)
    }

    /// Evaluates a typed session and clock times using the same decisions as the saved-record reader.
    public static func reminder(
        for session: ActiveExerciseSession?, now: Date, preferences: Preferences = .init(),
        leftGymAt: Date? = nil, askedAt: Date? = nil, snoozedAt: Date? = nil,
        lastInteraction: Date? = nil, resting: Bool = false, restSeconds: Double = 90
    ) -> Reminder {
        func milliseconds(_ date: Date?) -> Double { (date?.timeIntervalSince1970 ?? 0) * 1000 }
        let result = decide(
            session?.record, now: milliseconds(now), preferences: preferences, leaveGym: leftGymAt != nil,
            leftAt: milliseconds(leftGymAt), askedAt: milliseconds(askedAt), snoozeAt: milliseconds(snoozedAt),
            activeAt: milliseconds(lastInteraction), resting: resting, rest: restSeconds)
        func date(_ key: String) -> Date { Date(timeIntervalSince1970: result.cvNum(key) / 1000) }
        switch result["state"] {
        case "active": return .active(askAt: result["askAt"].map { Date(timeIntervalSince1970: $0.cvNumber / 1000) })
        case "ask": return .ask(askAt: date("askAt"), deadline: date("deadline"), notifyNow: result["askNow"] == true)
        case "left": return .leftGym(deadline: date("deadline"))
        case "end": return .finish(reason: result["reason"] == "left" ? .left : .idle, endAt: date("endAt"))
        default: return .inactive
        }
    }
}
