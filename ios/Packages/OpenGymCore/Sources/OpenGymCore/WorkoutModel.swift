// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym frontend/src/lib/workout-model.js at e4a68a94.
import Foundation

/// Native readers used by history, timers and Live Activities. Preserve partial legacy rows.
public enum WorkoutModel {
    /// Persisted provenance marker for manually entered loads.
    public static let weightOriginManual = "manual"
    /// Fields whose manual edit marks a warm-up as user-configured.
    public static let warmupSetupFields = ["w", "r", "sec", "min", "speed", "incline", "level"]

    /// Resolves explicit and legacy warm-up markers, with explicit phase taking priority.
    public static func phaseForSet(_ row: JSONValue, fallback: String = "work") -> String {
        let otherwise = fallback == "warmup" ? "warmup" : "work"
        if let value = row["phase"], value != .null, value != .string("") {
            switch value.workoutToken {
            case "warmup", "warm-up", "warm_up": return "warmup"
            case "work": return "work"
            default: return otherwise
            }
        }
        return row["warmup"] == .bool(true) ? "warmup" : otherwise
    }

    /// Whether the set is a warm-up under either storage format.
    public static func isWarmupRow(_ row: JSONValue) -> Bool { phaseForSet(row) == "warmup" }

    /// Resolves a straight, drop-set or rest-pause row.
    public static func setType(_ row: JSONValue) -> String {
        switch row["type"] {
        case .string("dropset"): return "dropset"
        case .string("restpause"): return "restpause"
        default: return "straight"
        }
    }

    /// A rest-pause row specifically marked as a cluster set.
    public static func isClusterSet(_ row: JSONValue) -> Bool { setType(row) == "restpause" && row["cluster"] == true }

    /// Explicit work-set failure flag. Warm-ups never count as failure.
    public static func isFailureSet(_ row: JSONValue) -> Bool { row["failure"] == true && !isWarmupRow(row) }

    /// Weight drops of a drop-set, in original order.
    public static func dropsOf(_ row: JSONValue) -> [JSONValue] {
        setType(row) == "dropset" ? row["drops"]?.workoutArray ?? [] : []
    }

    /// Burst breakdown of a rest-pause set, in original order.
    public static func clustersOf(_ row: JSONValue) -> [JSONValue] {
        setType(row) == "restpause" ? row["clusters"]?.workoutArray ?? [] : []
    }

    /// Returns true when both limb objects are present.
    public static func isSideSet(_ row: JSONValue) -> Bool {
        row["sides"]?["L"]?.workoutTruthy == true && row["sides"]?["R"]?.workoutTruthy == true
    }

    /// Volume contributed by drops, including independently edited left and right loads.
    public static func extraVolumeOf(_ row: JSONValue) -> Double {
        let sides = isSideSet(row) ? ["L", "R"].compactMap { row["sides"]?[$0] } : [row]
        return sides.flatMap(dropsOf).reduce(0) { $0 + ($1["w"]?.workoutNumber ?? 0) * ($1["r"]?.workoutNumber ?? 0) }
    }

    private static func normalizedSide(_ side: JSONValue) -> JSONValue {
        var fields: [String: JSONValue] = [
            "w": .number(side["w"]?.workoutNumber ?? 0), "r": .number(side["r"]?.workoutNumber ?? 0),
            "done": .bool(side["done"] == true),
        ]
        for key in ["rir", "rpe"] where side[key] != .null { fields[key] = side[key] }
        if side["weightOrigin"] == .string(weightOriginManual) { fields["weightOrigin"] = .string(weightOriginManual) }
        let type = setType(side)
        if type != "straight" { fields["type"] = .string(type) }
        if isClusterSet(side) { fields["cluster"] = true }
        for key in ["drops", "clusters"] where side[key]?.workoutArray != nil { fields[key] = side[key] }
        return .object(fields)
    }

    /// Refreshes parent weight, reps, completion, effort and set type from independent limb results.
    public static func syncSideAggregate(_ row: JSONValue) -> JSONValue {
        guard case .object(var parent) = row else { return [:] }
        guard isSideSet(row), let left = row["sides"]?["L"], let right = row["sides"]?["R"] else { return row }
        let sides = [normalizedSide(left), normalizedSide(right)]
        parent["sides"] = ["L": sides[0], "R": sides[1]]
        parent["r"] = .number(sides.reduce(0) { $0 + ($1["r"]?.workoutNumber ?? 0) })
        parent["w"] = .number(sides.compactMap { $0["w"]?.workoutNumber }.max() ?? 0)
        parent["done"] = .bool(sides.allSatisfy { $0["done"] == true })
        for key in ["rir", "rpe", "drops", "clusters", "type"] { parent.removeValue(forKey: key) }
        if let rir = sides.compactMap({ $0["rir"]?.workoutNumber }).min() {
            parent["rir"] = .number(rir)
        } else if let rpe = sides.compactMap({ $0["rpe"]?.workoutNumber }).max() {
            parent["rpe"] = .number(rpe)
        }
        if let type = sides.map(setType).first(where: { $0 != "straight" }) { parent["type"] = .string(type) }
        return .object(parent)
    }

    /// Splits a straight row into equal left/right targets. Both sides begin unchecked.
    public static func makeSideSet(_ row: JSONValue) -> JSONValue {
        var fields: [String: JSONValue] = [:]
        if case .object(let original) = row { fields = original }
        let reps = floor((row["r"]?.workoutNumber ?? 0) / 2 + 0.5)
        let side: JSONValue = ["w": .number(row["w"]?.workoutNumber ?? 0), "r": .number(reps), "done": false]
        fields["sides"] = ["L": side, "R": side]
        return syncSideAggregate(.object(fields))
    }

    /// Whether at least one side or one straight set was checked off.
    public static func hasCompletedWork(_ row: JSONValue) -> Bool {
        if isSideSet(row) { return ["L", "R"].contains { row["sides"]?[$0]?["done"] == true } }
        return row["done"] == true
    }

    /// Actual completed volume in the stored load unit × reps, including completed unilateral drops.
    public static func completedVolumeOf(_ row: JSONValue) -> Double {
        if isSideSet(row) { return ["L", "R"].compactMap { row["sides"]?[$0] }.map(completedVolumeOf).reduce(0, +) }
        guard row["done"]?.workoutTruthy == true else { return 0 }
        return (row["w"]?.workoutNumber ?? 0) * (row["r"]?.workoutNumber ?? 0) + extraVolumeOf(row)
    }

    private static let modes = ["reps", "time", "cardio", "distance"]

    /// Normalizes the persisted activity mode.
    public static func normalizeMode(_ value: JSONValue, fallback: String = "reps") -> String {
        modes.contains(value.workoutToken) ? value.workoutToken : (modes.contains(fallback) ? fallback : "reps")
    }

    private static func explicitMode(_ row: JSONValue) -> String? {
        if let m = row["mode"]?.workoutToken, modes.contains(m) { return m }
        switch row["unit"]?.workoutToken {
        case "rep", "reps", "repetition", "repetitions": return "reps"
        case "sec", "secs", "second", "seconds": return "time"
        case "min", "mins", "minute", "minutes": return "cardio"
        default: return nil
        }
    }

    private static func inferredMode(_ row: JSONValue) -> String? {
        if let m = explicitMode(row) { return m }
        if row["mode"]?.workoutToken == "amrap" { return "reps" }
        func has(_ key: String) -> Bool { row[key] != nil && row[key] != .null }
        if has("min") || has("speed") { return "cardio" }
        if has("sec") || has("seconds") || has("durationSec") { return "time" }
        if has("m") && !has("r") { return "distance" }
        if has("r") || has("reps") || has("actualReps") { return "reps" }
        return nil
    }

    /// Resolves mode from explicit row, parent target, and legacy result fields.
    public static func modeForSet(_ row: JSONValue, target: JSONValue = [:]) -> String {
        explicitMode(row) ?? inferredMode(target) ?? inferredMode(row) ?? "reps"
    }

    /// Resolves the mode of an entry, returning nil when observed work rows mix modes.
    public static func modeForEntry(_ entry: JSONValue, fallback: String? = nil) -> String? {
        let target = entry["target"]?.workoutTruthy == true ? entry["target"]! : entry
        let sets = entry["sets"]?.workoutArray ?? []
        let work = sets.filter { !isWarmupRow($0) }
        let observed = Set((work.isEmpty ? sets : work).map { modeForSet($0, target: target) })
        guard observed.count < 2 else { return nil }
        return observed.first ?? inferredMode(target) ?? fallback.map { normalizeMode(.string($0)) }
            ?? modeForSet(entry, target: target)
    }

    /// Suggests a drop load in the original unit. Converts the optional grid into that same unit.
    public static func nextDropWeight(
        _ previous: Mass, percent: Double = 20, grid: Mass? = nil,
        snap: ((Mass) -> Mass)? = nil
    ) -> Mass {
        let unit = previous.unit
        let snapping = snap.map { callback in { (value: Double) in callback(Mass(value, unit: unit)).value(in: unit) } }
        let result = nextDropWeight(
            previous.value(in: unit), percent: percent, grid: grid?.value(in: unit), snap: snapping)
        return Mass(result, unit: unit)
    }

    /// Suggests the next drop load, honoring a load grid or an injected plate-snapping function.
    static func nextDropWeight(
        _ previous: Double, percent: Double = 20, grid: Double? = nil,
        snap: ((Double) -> Double)? = nil
    ) -> Double {
        let prev = max(0, previous)
        let p = min(90, max(1, percent == 0 || percent.isNaN ? 20 : percent))
        let raw = prev * (1 - p / 100)
        func tidy(_ x: Double) -> Double { floor(x * 1000 + 0.5) / 1000 }
        if let snap {
            let w = snap(raw)
            if w.isFinite, w >= 0 { return tidy(w) }
        } else if let grid, grid > 0 {
            let w = floor(raw / grid + 0.5) * grid
            return tidy(max(0, prev > 0 && w >= prev ? prev - grid : w))
        }
        return floor(raw * 2 + 0.5) / 2
    }

    /// Suggests roughly half the preceding burst's reps with a minimum of one.
    public static func nextBurstReps(_ reps: Double) -> Int { max(1, repCount(reps / 2)) }

    private static func repCount(_ value: Double) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        return Int(exactly: floor(value + 0.5)) ?? 0
    }

    /// Splits the additional reps into decreasing rest-pause bursts.
    public static func splitBurstReps(_ total: Double) -> [Int] {
        var left = repCount(total)
        var result: [Int] = []
        while left > 0 {
            let burst = min(left, nextBurstReps(Double(left)))
            result.append(burst)
            left -= burst
        }
        return result
    }

    /// Splits cluster reps; a remainder smaller than half a chunk joins the last mini-set.
    public static func splitClusterReps(_ total: Double, size: Double) -> WorkoutClusterReps {
        WorkoutClusterReps(total: repCount(total), size: max(1, repCount(size)))
    }
}

/// A random-access breakdown of a cluster set. Indexing costs constant time even for large imports.
public struct WorkoutClusterReps: RandomAccessCollection, Sendable {
    /// Beginning of the mini-set sequence.
    public let startIndex = 0
    /// Number of mini-sets after folding any small remainder into the last full chunk.
    public let endIndex: Int
    private let size, last: Int

    fileprivate init(total: Int, size: Int) {
        self.size = size
        let chunks = total / size
        let remainder = total % size
        if remainder == 0 {
            endIndex = chunks
            last = size
        } else if chunks > 0 && Double(remainder) < Double(size) / 2 {
            endIndex = chunks
            last = size + remainder
        } else {
            endIndex = chunks + 1
            last = remainder
        }
    }

    /// Reps prescribed in the mini-set at the given collection index.
    public subscript(position: Int) -> Int {
        precondition((startIndex..<endIndex).contains(position))
        return position == endIndex - 1 ? last : size
    }
}

extension JSONValue {
    var workoutToken: String {
        guard case .string(let s) = self else { return "" }
        return s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    var workoutArray: [JSONValue]? {
        if case .array(let rows) = self { return rows }
        return nil
    }
    var workoutNumber: Double {
        switch self {
        case .number(let x): return x
        case .string(let s): return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        case .bool(let b): return b ? 1 : 0
        default: return 0
        }
    }
    var workoutTruthy: Bool {
        switch self {
        case .string(let s): return !s.isEmpty
        case .number(let x): return x != 0 && !x.isNaN
        case .null: return false
        case .bool(let b): return b
        case .array, .object: return true
        }
    }
}
