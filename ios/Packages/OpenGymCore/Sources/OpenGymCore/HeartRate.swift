// SPDX-License-Identifier: AGPL-3.0-only
// Port of openGym heart-rate.js at e4a68a94.
import Foundation

/// Retrospective heart-rate attribution for a finished workout. All timestamps are epoch milliseconds.
public struct HeartRate {
    private let index: CardioIndex
    /// Loads the legacy exercise-mode index for workouts recorded before explicit modes.
    public init() throws { index = try CardioIndex() }

    /// A plausible mean and peak, both in whole bpm.
    public struct Reading: Codable, Equatable, Sendable {
        /// Mean beats per minute.
        public let avg: Int
        /// Highest observed beats per minute.
        public let max: Int
    }
    /// Work and rest observations attributed to one set.
    public struct SetReading: Codable, Equatable, Sendable {
        /// Heart rate while performing the set.
        public let hr: Reading?
        /// Heart rate during the rest following this set.
        public let restHr: Reading?
    }
    /// Aggregate and per-set readings. Set keys are zero-based "entry:set" indices.
    public struct Summary: Codable, Equatable, Sendable {
        /// Session-wide reading when at least two samples are available.
        public let session: Reading?
        /// Number of valid samples inside the workout.
        public let n: Int
        /// Observations keyed by entry and set index.
        public let sets: [String: SetReading]
    }

    /// Validates and rounds a stored pair of mean and peak bpm.
    public static func sanitize(_ value: JSONValue) -> Reading? {
        reading(avg: value.cvNum("avg"), peak: value.cvNum("max"))
    }
    private static func reading(avg: Double, peak: Double) -> Reading? {
        let avg = cvRound(avg)
        let max = cvRound(peak)
        guard (25...250).contains(avg), (avg...250).contains(max) else { return nil }
        return Reading(avg: Int(avg), max: Int(max))
    }

    /// Appends a compact mean/peak label only for a valid reading.
    public static func label(_ set: JSONValue) -> String {
        guard let r = sanitize(set["hr"] ?? .null) else { return "" }
        return " ♥ \(r.avg)/\(r.max)"
    }

    /// Accepts historical timestamp/bpm pairs and named sample records, ordered oldest first.
    public static func cleanSamples(_ samples: JSONValue) -> [[Double]] {
        samples.cvArray.compactMap { x in
            let pair = x.cvArray
            let t = pair.first?.cvNumber ?? x.cvNum("t")
            let bpm = cvRound(pair.dropFirst().first?.cvNumber ?? x.cvNum("bpm"))
            guard t.isFinite, t > 0, (25...250).contains(bpm) else { return nil }
            return [t, bpm]
        }.sorted { $0[0] < $1[0] }
    }

    private struct Window {
        let key: String
        let tick, length: Double
        var from: Double = 0
    }
    private func ticks(_ workout: JSONValue) -> [Window] {
        var result = [Window]()
        for (ei, e) in workout.cvRows("entries").enumerated() {
            let cfg = e["target"] ?? .null
            let explicit = cfg["mode"]?.cvText ?? ""
            let mode =
                ["reps", "time", "cardio", "distance"].contains(explicit)
                ? explicit
                : ((cfg["min"] ?? .null) != .null || (cfg["speed"] ?? .null) != .null || index.isCardio(e["id"])
                    ? "cardio" : "reps")
            func length(_ row: JSONValue) -> Double {
                switch mode {
                case "cardio": return (row["min"]?.cvNumber ?? 0) * 60_000
                case "time": return (row["sec"]?.cvNumber ?? 0) * 1000
                default: return min(120_000, max(15_000, cvRound(row["r"]?.cvNumber ?? 0) * 3000))
                }
            }
            for (si, set) in e.cvRows("sets").enumerated() {
                let sides = set["sides"]
                let rows = WorkoutModel.isSideSet(set) ? [sides!["L"]!, sides!["R"]!] : [set]
                var tick = -Double.infinity
                var len = 0.0
                for row in rows where row["done"] == true {
                    let at = row.cvNum("at")
                    let stamp = at.isFinite && at > 0 ? at : set.cvNum("at")
                    if stamp.isFinite { tick = max(tick, stamp) }
                    len += length(row)
                    for drop in WorkoutModel.dropsOf(row) where drop.cvNum("r") > 0 { len += length(drop) }
                }
                if tick.isFinite && len > 0 { result.append(Window(key: "\(ei):\(si)", tick: tick, length: len)) }
            }
        }
        return result.sorted { $0.tick < $1.tick }
    }

    /// Computes session and set readings from health samples, requiring dense sampling for set attribution.
    public func summarize(_ workout: JSONValue, samples: JSONValue) -> Summary {
        let start = workout.cvNum("start")
        let end = workout.cvNum("end")
        guard start > 0, end > start else { return Summary(session: nil, n: 0, sets: [:]) }
        let all = Self.cleanSamples(samples).filter { $0[0] >= start && $0[0] <= end + 300_000 }
        func stats(_ a: Double, _ b: Double, open: Bool) -> (Int, Reading?) {
            let values = all.filter { (open ? $0[0] > a : $0[0] >= a) && $0[0] <= b }.map { $0[1] }
            guard let peak = values.max() else { return (0, nil) }
            return (values.count, Self.reading(avg: values.reduce(0, +) / Double(values.count), peak: peak))
        }
        let (n, session) = stats(start, end, open: false)
        guard n >= 2 else { return Summary(session: nil, n: n, sets: [:]) }
        let gaps = zip(all.dropFirst(), all).map { $0[0] - $1[0] }.sorted()
        guard gaps[gaps.count / 2] <= 20_000 else { return Summary(session: session, n: n, sets: [:]) }
        var prev = start
        var windows = ticks(workout).filter { $0.tick >= start - 60_000 && $0.tick <= end + 60_000 }
        for i in windows.indices {
            windows[i].from = max(prev, windows[i].tick - windows[i].length)
            prev = max(prev, windows[i].tick)
        }
        var sets = [String: SetReading]()
        for (i, x) in windows.enumerated() {
            let restEnd = i + 1 < windows.count ? windows[i + 1].from : min(x.tick + 300_000, max(end, x.tick))
            let hr = x.tick - x.from >= 5000 ? stats(x.from, x.tick, open: true).1 : nil
            let rest = restEnd - x.tick >= 10_000 ? stats(x.tick, restEnd, open: true).1 : nil
            if hr != nil || rest != nil { sets[x.key] = SetReading(hr: hr, restHr: rest) }
        }
        return Summary(session: session, n: n, sets: sets)
    }
}
