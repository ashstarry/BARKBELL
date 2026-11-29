// SPDX-License-Identifier: AGPL-3.0-only
// openGym frontend/src/lib/plates.js, dumbbells.js @ e4a68a94
import Foundation

/// How an exercise takes plates.
public enum PlateLoading: String, Codable, Sendable {
    /// Matching plates on the two ends of a bar.
    case pairs
    /// Both plates from each pair can be placed on one stack.
    case single
    /// Equipment loaded by another mechanism.
    case none

    /// Resolves the equipment default and the user's per-exercise choice.
    public static func resolve(equipment: String, bodyweight: Bool? = nil, override: Self? = nil) -> Self {
        if let override { return override }
        if BarSettings.types.contains(equipment) { return .pairs }
        if ["band", "resistance band"].contains(equipment) { return .none }
        if ["weighted", "sled machine"].contains(equipment) || (bodyweight ?? (equipment == "body weight")) {
            return .single
        }
        return .none
    }

    /// Reads both the original plain string and the timestamped setting.
    public static func stored(_ value: JSONValue?) -> Self? {
        guard case .string(let kind) = value?["kind"] ?? value else { return nil }
        return Self(rawValue: kind)
    }

    /// A timestamped choice. Pass nil to restore the equipment default.
    public static func setting(_ kind: Self?, timestamp: Double) -> JSONValue {
        ["kind": kind.map { .string($0.rawValue) } ?? .null, "_ts": .number(timestamp)]
    }
}

/// A profile's inventory editor. Denominations stay in their marked unit.
public struct PlateInventory: Sendable {
    /// Markings used by this inventory.
    public let unit: MassUnit
    /// Legacy-compatible inventory entries, including their sync timestamps.
    public private(set) var lists: [String: [String: JSONValue]]
    /// Reads an existing profile, or supplies the standard rack.
    public init(_ unit: MassUnit, lists: [String: [String: JSONValue]] = [:]) {
        self.unit = unit
        self.lists = lists
    }
    private var standard: [Double] {
        unit == .kg ? [25, 20, 15, 10, 5, 2.5, 2, 1.5, 1.25, 1, 0.5] : [45, 35, 25, 15, 10, 5, 2.5, 1.25, 1, 0.5]
    }
    private var own: [String: JSONValue] {
        (lists[unit.rawValue] ?? [:]).filter { (Double($0.key) ?? 0) > 0 }
    }
    /// True even when the owner has explicitly set all counts to zero.
    public var isCustom: Bool { !own.isEmpty }
    /// All denominations shown in the editor.
    public var sizes: [Mass] {
        Set(standard + own.keys.compactMap(Double.init)).sorted(by: >).map { Mass($0, unit: unit) }
    }
    /// Whether a denomination can be added by the editor.
    public static func accepts(_ weight: Mass) -> Bool {
        let n = weight.value(in: weight.unit)
        return n > 0 && n < 100 && abs(n * 4 - jsRound(n * 4)) < 1e-9
    }
    /// Number of usable pairs of each denomination in profile units.
    public var pairs: [Double: Int] {
        if isCustom {
            var result = [Double: Int]()
            for (key, value) in own {
                guard let size = Double(key), let n = value.loadNumber, n >= 1, n < Double(Int.max) else { continue }
                result[size] = Int(n)
            }
            return result
        }
        let uncommon: Set<Double> = unit == .kg ? [2, 1.5, 1, 0.5] : [15, 1.25, 1, 0.5]
        return Dictionary(uniqueKeysWithValues: standard.filter { !uncommon.contains($0) }.map { ($0, 6) })
    }
    private var editable: [String: JSONValue] {
        isCustom ? own : Dictionary(uniqueKeysWithValues: pairs.map { (sizeKey($0.key), .number(Double($0.value))) })
    }
    private func sizeKey(_ x: Double) -> String {
        String(x).replacingOccurrences(of: #"\.0$"#, with: "", options: .regularExpression)
    }
    /// Changes a count, copying in the standard rack on the first edit.
    public mutating func setPairs(_ count: Double, of weight: Mass, timestamp: Double) {
        var list = editable
        list[sizeKey(weight.value(in: unit))] = .number(max(0, jsRound(count)))
        list["_ts"] = .number(timestamp)
        lists[unit.rawValue] = list
    }
    /// Removes a custom size or zeroes a standard size.
    public mutating func remove(_ weight: Mass, timestamp: Double) {
        let w = weight.value(in: unit)
        var list = editable
        if standard.contains(w) { list[sizeKey(w)] = 0 } else { list = list.filter { Double($0.key) != w } }
        if list.isEmpty { list[sizeKey(standard[0])] = 0 }
        list["_ts"] = .number(timestamp)
        lists[unit.rawValue] = list
    }
    /// Restores the standard inventory for the active unit.
    public mutating func reset(timestamp: Double) { lists[unit.rawValue] = ["_ts": .number(timestamp)] }
}

/// Actual plates available for a set. A stack is always returned in loading order, heaviest first.
public struct PlateCalculator: Sendable {
    /// One side of a bar, or the whole stack on a sled.
    public struct Stack: Equatable, Sendable {
        /// Ordered weights to put on.
        public let plates: [Mass]
        /// Requested weight that cannot be loaded.
        public let missing: Mass
    }
    /// The complete plate line for a logged set.
    public struct Row: Equatable, Sendable {
        /// Paired or single-post loading.
        public let kind: PlateLoading
        /// True at or below the base.
        public let barOnly: Bool
        /// Base weight if the logged total falls below it.
        public let underBar: Mass?
        /// Requested load per stack.
        public let perSide: Mass
        /// Plates and shortfall.
        public let stack: Stack
        /// Whether the same load line can serve both rows.
        public func sameLoad(as other: Self?) -> Bool {
            guard let other else { return false }
            return barOnly == other.barOnly && (underBar == nil) == (other.underBar == nil) && stack == other.stack
        }
    }
    /// Inventory for this calculation.
    public let inventory: PlateInventory
    /// Uses one unit-specific rack for all calculations.
    public init(_ inventory: PlateInventory) { self.inventory = inventory }

    /// Finds the best load at or below a target, using one plate from each pair.
    public func stack(for weight: Mass) -> Stack { stack(weight, multiplier: 1) }

    private func stack(_ weight: Mass, multiplier: Int) -> Stack {
        let requested = max(0, weight.value(in: inventory.unit))
        let target = (requested * 4).rounded(.down)
        let stock = inventory.pairs.sorted { $0.key > $1.key }
        var result = [Mass]()
        func answer(_ loaded: Double) -> Stack {
            Stack(plates: result, missing: Mass(requested - loaded / 4, unit: inventory.unit))
        }
        guard target > 0 else { return answer(0) }
        var loaded = 0.0
        for (weight, count) in stock {
            let tick = jsRound(weight * 4)
            let cap = Double(count) * Double(multiplier)
            let use = tick == 0 ? cap : min(cap, ((target - loaded) / tick).rounded(.down))
            guard use > 0 else { continue }
            result.append(contentsOf: repeatElement(Mass(weight, unit: inventory.unit), count: Int(use)))
            loaded += use * tick
        }
        let capacity = stock.reduce(0.0) { $0 + jsRound($1.key * 4) * Double($1.value) * Double(multiplier) }
        if loaded == target || target >= capacity { return answer(loaded) }

        // Search only when greedy misses. Suffix costs give the fewest plates at a
        // reachable total. During reconstruction take heavier plates first on ties.
        let goal = Int(target)
        let impossible = Int.max / 2
        var costs = Array(repeating: Array(repeating: impossible, count: goal + 1), count: stock.count + 1)
        costs[stock.count][0] = 0
        for i in stock.indices.reversed() {
            let ticks = jsRound(stock[i].key * 4)
            costs[i] = costs[i + 1]
            guard ticks > 0, ticks <= target else { continue }
            let tick = Int(ticks)
            // Only the part of the count that fits can influence the search.
            let cap = min(stock[i].value, goal / tick) * multiplier
            for sum in 0...goal where costs[i + 1][sum] < impossible {
                let limit = min(cap, (goal - sum) / tick)
                if limit == 0 { continue }
                for k in 1...limit {
                    let s = sum + k * tick
                    costs[i][s] = min(costs[i][s], costs[i + 1][sum] + k)
                }
            }
        }
        var sum = goal
        while costs[0][sum] == impossible { sum -= 1 }
        let best = sum
        result.removeAll(keepingCapacity: true)
        for (i, item) in stock.enumerated() {
            let ticks = jsRound(item.key * 4)
            guard ticks > 0, ticks <= Double(sum) else { continue }
            let tick = Int(ticks)
            let fit = sum / tick
            let limit = min(min(item.value, fit) * multiplier, fit)
            for k in stride(from: limit, through: 0, by: -1) {
                if costs[i + 1][sum - k * tick] + k == costs[i][sum] {
                    result.append(contentsOf: repeatElement(Mass(item.key, unit: inventory.unit), count: k))
                    sum -= k * tick
                    break
                }
            }
        }
        return answer(Double(best))
    }

    /// Loads the recorded total after subtracting the bar or sled.
    public func row(kind: PlateLoading, total: Mass, base: Mass) -> Row? {
        let unit = inventory.unit
        let w = total.value(in: unit)
        let b = max(0, base.value(in: unit))
        guard kind != .none, w > 0 else { return nil }
        let per = Mass(max(0, jsRound((w - b) / (kind == .pairs ? 2 : 1) * 100) / 100), unit: unit)
        return Row(
            kind: kind, barOnly: w <= b, underBar: w < b ? Mass(b, unit: unit) : nil,
            perSide: per, stack: stack(per, multiplier: kind == .single ? 2 : 1))
    }

    /// Effective load on a counted rack for a drop set. A requested load below the empty bar returns the bar.
    public func dropLoad(_ target: Mass, kind: PlateLoading, base: Mass) -> Mass {
        let unit = inventory.unit
        let b = base.value(in: inventory.unit)
        if target.value(in: unit) <= b { return b > 0 ? Mass(b, unit: unit) : target }
        guard let row = row(kind: kind, total: target, base: base) else { return target }
        let onStack = max(0, row.perSide.value(in: unit) - row.stack.missing.value(in: unit))
        return Mass(b + (kind == .pairs ? 2 : 1) * onStack, unit: unit)
    }

    /// Plates to remove and add, retaining the common portion of the two stacks.
    public func delta(from previous: [Mass], to next: [Mass]) -> (strip: [Mass], add: [Mass]) {
        func excess(_ a: [Mass], _ b: [Mass]) -> [Mass] {
            var counts = b.reduce(into: [Double: Int]()) { $0[$1.value(in: inventory.unit), default: 0] += 1 }
            return a.map { $0.value(in: inventory.unit) }.sorted(by: >).compactMap { w in
                if counts[w, default: 0] > 0 {
                    counts[w, default: 0] -= 1
                    return nil
                }
                return Mass(w, unit: inventory.unit)
            }
        }
        return (excess(previous, next), excess(next, previous))
    }
}
extension JSONValue {
    // Number coercion on legacy row fields used by the loading modules.
    var loadNumber: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : Double(s)
        case .bool(let b): return b ? 1 : 0
        case .null: return 0
        default: return nil
        }
    }
}
