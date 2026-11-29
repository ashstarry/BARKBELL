// SPDX-License-Identifier: AGPL-3.0-only
// Port of openGym vitals.js at e4a68a94.
import Foundation

/// Day-level sleep, resting heart rate, variability and steps from a device health store.
public enum Vitals {
    /// Number of prior days retained in the device's read cache.
    public static let keepDays = 120

    /// Merges overlapping or touching intervals. Endpoints are epoch milliseconds.
    public static func union(_ intervals: [[Double]]) -> [[Double]] {
        var result = [[Double]]()
        for span in intervals.filter({ $0.count >= 2 && $0[1] > $0[0] }).sorted(by: { $0[0] < $1[0] }) {
            if let last = result.last, span[0] <= last[1] {
                result[result.count - 1][1] = max(last[1], span[1])
            } else {
                result.append([span[0], span[1]])
            }
        }
        return result
    }

    /// Subtracts a union of awake intervals from a union of sleep intervals.
    public static func subtract(_ intervals: [[Double]], _ exclusions: [[Double]]) -> [[Double]] {
        intervals.filter { $0.count >= 2 }.flatMap { span in
            exclusions.filter { $0.count >= 2 }.reduce([span]) { segments, cut in
                segments.flatMap { part -> [[Double]] in
                    if cut[1] <= part[0] || cut[0] >= part[1] { return [part] }
                    return [[part[0], cut[0]], [cut[1], part[1]]].filter { $0[1] > $0[0] }
                }
            }
        }
    }

    /// Minutes per local wake-up day from records with start s, end e and sleep stage a.
    public static func sleepByDay(_ sleep: [JSONValue], timeZone: TimeZone = .current) -> [String: Double] {
        let calendar = cvCalendar(timeZone)
        func spans(_ kind: Double) -> [[Double]] {
            union(
                sleep.filter {
                    let a = $0.cvNum("a")
                    return (a.isNaN ? 0 : a) == kind
                }.map { [$0.cvNum("s"), $0.cvNum("e")] })
        }
        func nights(_ intervals: [[Double]]) -> [String: Double] {
            var result = [String: Double]()
            for span in intervals where span[1].isFinite {
                let end = Date(timeIntervalSince1970: span[1] / 1000)
                if calendar.component(.hour, from: end) < 15 {
                    result[cvISO(end, calendar), default: 0] += (span[1] - span[0]) / 60_000
                }
            }
            return result
        }
        let asleep = nights(subtract(spans(0), spans(1)))
        return asleep.merging(nights(spans(2))) { a, b in a > 0 ? a : b }.mapValues { min(960, cvRound($0)) }
    }

    private static func dayBefore(_ day: String, _ n: Int, _ cal: Calendar) -> String {
        guard let noon = cvNoon(day, cal) else { return "" }
        return cvISO(noon.addingTimeInterval(-Double(n) * 86_400), cal)
    }

    /// Merges a partial health-store read, preserving values outside its day range and unread kinds.
    public static func merge(
        _ store: JSONValue, raw: JSONValue, from: String? = nil, today: String, timeZone: TimeZone = .current
    ) -> JSONValue {
        let calendar = cvCalendar(timeZone)
        var days = store["days"]?.cvObject ?? [:]
        func put(_ kind: String, _ day: String, _ value: Double) {
            guard from == nil || day >= from!, day <= today,
                day.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil
            else { return }
            var values = days[day]?.cvObject ?? [:]
            values[kind] = .number(value)
            days[day] = .object(values)
        }
        for (day, minutes) in sleepByDay(raw.cvRows("sleep"), timeZone: timeZone) { put("sleepMin", day, minutes) }
        for (kind, range) in [("rhr", 25.0...140.0), ("hrv", 3.0...300.0)] {
            var byDay = [String: [(Double, Double)]]()
            for row in raw.cvRows(kind) {
                let stamp = row.cvNum("t")
                let value = row.cvNum("v")
                guard stamp > 0, stamp.isFinite, range.contains(value) else { continue }
                byDay[cvISO(Date(timeIntervalSince1970: stamp / 1000), calendar), default: []].append((stamp, value))
            }
            for (day, rows) in byDay {
                let values = rows.sorted { $0.0 < $1.0 }.map { $0.1 }
                let value = kind == "rhr" ? values.last! : values.reduce(0, +) / Double(values.count)
                put(kind, day, cvRound(value))
            }
        }
        for row in raw.cvRows("steps") {
            let n = cvRound(row.cvNum("n"))
            if n > 0, n <= 150_000, let day = row["d"]?.cvText { put("steps", day, n) }
        }
        let keep = dayBefore(today, keepDays, calendar)
        let kind = raw["hrvKind"] == "rmssd" || raw["hrvKind"] == "sdnn" ? raw["hrvKind"] : store["hrvKind"]
        return ["days": .object(days.filter { $0.key >= keep }), "hrvKind": kind ?? .null]
    }

    /// Latest value for each metric in the last week, with its thirty-day baseline when seven readings exist.
    public static func summary(_ store: JSONValue, today: String, timeZone: TimeZone = .current) -> JSONValue {
        let days = store["days"]?.cvObject ?? [:]
        let cal = cvCalendar(timeZone)
        var result = [String: JSONValue]()
        for (name, field) in [("sleep", "sleepMin"), ("rhr", "rhr"), ("hrv", "hrv"), ("steps", "steps")] {
            let keys = days.keys.filter { $0 <= today && (days[$0]?.cvNum(field) ?? 0) > 0 }.sorted()
            guard let day = keys.last, day >= dayBefore(today, 7, cal) else {
                result[name] = .null
                continue
            }
            let base = keys.dropLast().filter { $0 >= dayBefore(day, 30, cal) }.compactMap { days[$0]?.cvNum(field) }
            result[name] = [
                "v": days[day]?[field] ?? .null, "d": .string(day),
                "usual": base.count < 7 ? .null : .number(cvRound(base.reduce(0, +) / Double(base.count))),
            ]
        }
        return .object(result)
    }

    /// Hours slept on the night ending on the given local day, rounded to a tenth.
    public static func sleepHours(_ store: JSONValue, day: String) -> Double? {
        guard let m = store["days"]?[day]?.cvNum("sleepMin"), m > 0 else { return nil }
        return cvRound(m / 60 * 10) / 10
    }
}
