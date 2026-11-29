// SPDX-License-Identifier: AGPL-3.0-only
// Port of openGym cardio-goals.js, challenges.js, distance.js, history.js and format.js, e4a68a94.
import Foundation

/// Compatibility for historical cardio goals and week totals. Goal distances are stored in kilometres.
public struct CardioGoals {
    private let index: CardioIndex
    /// Loads the historical exercise-kind index.
    public init() throws { index = try CardioIndex() }

    /// Supported goal units for an exercise kind.
    public static func units(kind: String) -> [String] {
        ["any", "stairs", "rope"].contains(kind) ? ["min", "n"] : ["min", "km", "n"]
    }
    /// Classifies an entry by its profile-local custom name or historical catalogue ID.
    public func kind(entry: JSONValue, profile: JSONValue) -> String? {
        if let own = profile.cvRows("customEx").first(where: { $0["id"] == entry["id"] }) {
            let name = ["n", "name", "_name"].compactMap { own[$0]?.cvText }.first { !$0.isEmpty }
            return CardioKind.classify(name: name, equipment: own["eq"]?.cvText)?.rawValue
        }
        return index.kind(entry["id"])
    }
    /// Maps eligible imported sports to a specific kind or to general cardio.
    public static func kind(sport: String) -> String? {
        switch sport {
        case "run", "ride", "swim", "hike", "row", "ski": return sport
        case "football", "racket", "ball", "dance", "fight": return "any"
        default: return nil
        }
    }
    /// Work minutes and kilometres, counting completed work and legacy unit shapes.
    public func entryCardio(_ entry: JSONValue) -> (minutes: Double, km: Double) {
        let cardio = index.isCardio(entry["id"])
        var minutes = 0.0
        var km = 0.0
        for row in entry.cvRows("sets") where row.cvTruthy && !WorkoutModel.isWarmupRow(row) {
            let done =
                WorkoutModel.isSideSet(row)
                ? (row["sides"]?["L"]?.cvFlag("done") == true || row["sides"]?["R"]?.cvFlag("done") == true)
                : row.cvFlag("done")
            guard done else { continue }
            let m = row.cvNum("min")
            let sec = row.cvNum("sec")
            let speed = row.cvNum("speed")
            let dist = row.cvNum("km")
            minutes += m > 0 ? m : cardio && sec > 0 ? sec / 60 : 0
            km += dist > 0 ? dist : speed > 0 && m > 0 ? speed * m / 60 : 0
            if cardio, !(dist > 0), row.cvNum("m") > 0 { km += row.cvNum("m") / 1000 }
        }
        return (minutes, km)
    }

    /// Oldest-first calendar weeks with per-kind minute, distance and session totals.
    public func weeklyTotals(_ profile: JSONValue, weeks: Int = 8, today: String, timeZone: TimeZone = .current)
        -> [JSONValue]
    {
        let cal = cvCalendar(timeZone)
        let first = profile["weekStart"] == 0 ? 1 : 2
        func week(_ day: String) -> Date? {
            guard let date = cvNoon(day, cal), cvISO(date, cal) == day else { return nil }
            let offset = (cal.component(.weekday, from: date) - first + 7) % 7
            return cal.date(byAdding: .day, value: -offset, to: date)
        }
        guard let current = week(today), weeks > 0 else { return [] }
        let keys = (0..<weeks).reversed().compactMap {
            cal.date(byAdding: .day, value: -7 * $0, to: current).map { cvISO($0, cal) }
        }
        var totals = Dictionary(uniqueKeysWithValues: keys.map { ($0, [String: (Double, Double, Int)]()) })
        func add(_ key: String, _ kind: String, _ m: Double, _ km: Double, _ n: Int) {
            let old = totals[key]?[kind] ?? (0, 0, 0)
            totals[key]?[kind] = (old.0 + m, old.1 + km, old.2 + n)
        }
        for w in profile.cvRows("workouts") {
            var date = w["d"]?.cvText.flatMap(week)
            if date == nil, let t = w.cvOptional("start"), t.cvNumber.isFinite,
                t.cvText?.trimmingCharacters(in: .whitespacesAndNewlines) != "", t != true, t != false
            {
                date = week(cvISO(Date(timeIntervalSince1970: t.cvNumber / 1000), cal))
            }
            guard let date else { continue }
            let key = cvISO(date, cal)
            guard totals[key] != nil else { continue }
            var seen = Set<String>()
            for e in w.cvRows("entries") {
                let (m, km) = entryCardio(e)
                if m > 0 || km > 0 {
                    for k in ["any", kind(entry: e, profile: profile)].compactMap({ $0 }) {
                        add(key, k, m, km, seen.insert(k).inserted ? 1 : 0)
                    }
                }
            }
        }
        // This aggregation only reads day, rounded minutes/km and sport from the validated activity.
        for a in profile["activities"]?.cvObject.values ?? [:].values {
            guard let day = a["d"]?.cvText, let d = week(day), let k = Self.kind(sport: a["sport"]?.cvText ?? ""),
                a.cvNum("min").isFinite, cvRound(a.cvNum("min")) >= 1
            else { continue }
            let key = cvISO(d, cal)
            let m = min(1440, cvRound(a.cvNum("min")))
            let rawKm = a.cvNum("km")
            let km = rawKm > 0 && rawKm < 1000 ? cvRound(rawKm * 100) / 100 : 0
            add(key, "any", m, km, 1)
            if k != "any" { add(key, k, m, km, 1) }
        }
        return keys.map { key in
            let by = totals[key]!.mapValues {
                JSONValue.object(["min": .number($0.0), "km": .number($0.1), "n": .number(Double($0.2))])
            }
            return ["week": .string(key), "by": .object(by)]
        }
    }
    /// Reads one goal's accumulated value out of a week's totals.
    public static func value(week: JSONValue, goal: JSONValue) -> Double {
        let n = week["by"]?[goal["kind"]?.cvText ?? ""]?[goal["unit"]?.cvText ?? ""]?.cvNumber ?? 0
        return n.isNaN ? 0 : n
    }
    /// Validates one persisted goal and applies its unit-specific precision.
    public static func read(_ g: JSONValue) -> JSONValue {
        guard let k = g["kind"]?.cvText, k == "any" || CardioKind(rawValue: k) != nil, let u = g["unit"]?.cvText,
            units(kind: k).contains(u)
        else { return .null }
        let n = g.cvNum("v")
        let v = u == "km" ? cvRound(n * 1000) / 1000 : cvRound(n)
        guard v > 0, v <= (u == "km" ? 2000 : u == "min" ? 3000 : 50) else { return .null }
        return ["kind": .string(k), "unit": .string(u), "v": .number(v)]
    }
    private static func clean(_ goals: [JSONValue]) -> [JSONValue] {
        var seen = Set<String>()
        return Array(
            goals.map(read).filter { g in
                guard let kind = g["kind"]?.cvText, let unit = g["unit"]?.cvText else { return false }
                return seen.insert(kind + "|" + unit).inserted
            }.prefix(12))
    }
    private static func anyMin(_ g: JSONValue) -> Bool { g["kind"] == "any" && g["unit"] == "min" }
    /// Restores a goals list, honoring the legacy weekly minute setting.
    public static func goals(_ profile: JSONValue) -> [JSONValue] {
        var out = clean(profile.cvRows("cardioGoals"))
        let n = cvRound(profile.cvNum("cardioGoal"))
        let i = out.firstIndex(where: anyMin)
        if n > 0 && n <= 3000 {
            let legacy: JSONValue = ["kind": "any", "unit": "min", "v": .number(n)]
            if let i { out[i] = legacy } else { out.insert(legacy, at: 0) }
        } else if let i {
            out.remove(at: i)
        }
        return out
    }
    /// Writes the cleaned list and mirrors the general minute target to the old field.
    public static func replacing(in profile: JSONValue, goals: [JSONValue]) -> JSONValue {
        let list = clean(goals)
        return profile.cvWith(["cardioGoals": .array(list), "cardioGoal": list.first(where: anyMin)?["v"] ?? 0])
    }
    /// Resolves the displayed unit, including swim metres and yards.
    public static func shownUnit(goal: JSONValue, profile: JSONValue) -> String {
        guard goal["unit"] == "km" else { return goal["unit"]?.cvText ?? "" }
        let unit = SpeedUnit(preference: profile["speedUnit"]?.cvText, massUnit: profile["unit"] == "lb" ? .lb : .kg)
        return goal["kind"] == "swim" ? (unit == .mph ? "yd" : "m") : (unit == .mph ? "mi" : "km")
    }
    /// Converts canonical goal amounts to display units.
    public static func toShown(_ value: Double, unit: String) -> Double {
        switch unit {
        case "mi": return cvRound(value / 1.609344 * 10) / 10
        case "km": return cvRound(value * 10) / 10
        case "m": return cvRound(value * 1000)
        case "yd": return cvRound(value * 1000 / 0.9144)
        default: return cvRound(value)
        }
    }
    /// Converts display units back to stored amounts.
    public static func fromShown(_ value: Double, unit: String) -> Double {
        switch unit {
        case "mi": return cvRound(value * 1.609344 * 1000) / 1000
        case "m": return value / 1000
        case "yd": return cvRound(value * 0.9144) / 1000
        default: return value
        }
    }
    /// Baseline suggestion for reading or editing an openGym-compatible historical goal.
    public static func suggested(kind: String, unit: String) -> Double {
        switch unit {
        case "min": return kind == "any" ? 150 : 60
        case "n": return 3
        case "m", "yd": return 1000
        case "km": return ["ride": 50, "walk": 15, "ski": 20][kind] ?? 10
        case "mi": return ["run": 6, "ride": 30, "hike": 6, "row": 6, "elliptical": 6, "ski": 12][kind] ?? 10
        default: return 10
        }
    }
}
