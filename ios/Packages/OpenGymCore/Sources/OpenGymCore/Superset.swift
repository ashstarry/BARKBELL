// SPDX-License-Identifier: AGPL-3.0-only
// Port of openGym frontend/src/lib/supersetFlow.js, superset-meta.js, history.js (supersetUnits, pairAdjacent,
// unpairSuperset, cleanupSg and the drop-set branch of applyIntensifierPlan) and backoff.js at e4a68a94.
// Golden records: ios/tools/golden/superset.mjs (the original JavaScript under Node is the oracle).
import Foundation

/// The superset flow of a live workout (openGym `supersetFlow.js`). Entries are described by their rows' done flags
/// (`entries[i][k]`: row `k` of entry `i` is done); a "unit" is a superset group as entry indices (a plain exercise
/// is a unit of one).
public enum SupersetFlow {
    /// An entry has work left when any of its rows is not done (openGym `hasWork`).
    public static func hasWork(_ entries: [[Bool]], _ index: Int) -> Bool {
        entries.indices.contains(index) && entries[index].contains(false)
    }

    /// Where the flow goes after a set of `from` (a member of `unit`) was completed (openGym `supersetFlowStep`).
    public struct Step: Equatable, Sendable {
        /// Every member of the superset is finished: rest as after an exercise, then the next unit.
        public var unitDone: Bool
        /// No later member (in display order) has work left: the round is over, rest once.
        public var roundDone: Bool
        /// The member to do next (spent members skipped, across the wrap), nil when the unit is done.
        public var nextIndex: Int?
        public init(unitDone: Bool, roundDone: Bool, nextIndex: Int?) {
            self.unitDone = unitDone
            self.roundDone = roundDone
            self.nextIndex = nextIndex
        }
    }

    /// openGym `supersetFlowStep`: nil for a unit of one or when `from` is not in the unit.
    public static func step(_ entries: [[Bool]], unit: [Int], from: Int) -> Step? {
        guard unit.count > 1, let pos = unit.firstIndex(of: from) else { return nil }
        if !unit.contains(where: { hasWork(entries, $0) }) { return Step(unitDone: true, roundDone: false, nextIndex: nil) }
        let wrapped = Array(unit[(pos + 1)...]) + Array(unit[...pos])
        let next = wrapped.first { hasWork(entries, $0) }
        let roundDone = !unit[(pos + 1)...].contains { hasWork(entries, $0) }
        return Step(unitDone: false, roundDone: roundDone, nextIndex: next)
    }

    /// openGym `stepUnitIndex`: the unit Prev (`direction` −1) or Next (+1) lands on, or −1 at either end.
    public static func stepUnitIndex(_ entries: [[Bool]], units: [[Int]], from: Int, direction: Int, skipDone: Bool) -> Int {
        let n = from + direction
        guard n >= 0, n < units.count else { return -1 }
        guard skipDone else { return n }
        var i = n
        while i >= 0 && i < units.count {
            if units[i].contains(where: { hasWork(entries, $0) }) { return i }
            i += direction
        }
        return n
    }

    /// openGym `nextUnfinishedUnit`: the first unit with work after the one holding `from`, wrapping once.
    public static func nextUnfinishedUnit(_ entries: [[Bool]], units: [[Int]], from: Int) -> [Int]? {
        guard !units.isEmpty else { return nil }
        let ordered: [[Int]]
        if let current = units.firstIndex(where: { $0.contains(from) }) {
            ordered = Array(units[(current + 1)...]) + Array(units[..<current])
        } else {
            ordered = units
        }
        return ordered.first { $0.contains { hasWork(entries, $0) } }
    }

    /// openGym `insertionIndexAfterCurrentUnit`: where a move added during the workout goes (after the whole unit).
    public static func insertionIndexAfterCurrentUnit(_ units: [[Int]], current: Int, entryCount: Int) -> Int {
        let length = max(0, entryCount)
        guard let unit = units.first(where: { $0.contains(current) }), let last = unit.max() else { return length }
        return min(length, last + 1)
    }

    /// openGym `restAfterSet`: a rest follows every completed set except the very last one of the session.
    public static func restAfterSet(unitDone: Bool, lastUnit: Bool) -> Bool { !unitDone || !lastUnit }

    /// The rest fields of one member's target (openGym `restSec`, `restOff`, `sgRest`).
    public struct RestTarget: Equatable, Sendable {
        public var restSeconds: Double?
        public var restOff: Bool
        public var supersetRest: Double?
        public init(restSeconds: Double? = nil, restOff: Bool = false, supersetRest: Double? = nil) {
            self.restSeconds = restSeconds
            self.restOff = restOff
            self.supersetRest = supersetRest
        }
    }

    /// openGym `ownExerciseRest`: the exercise's own rest, 0 for "no timer", nil when the default applies.
    public static func ownExerciseRest(_ target: RestTarget?) -> Int? {
        let v = jsRound(target?.restSeconds ?? 0)
        if v > 0 { return v }
        return target?.restOff == true ? 0 : nil
    }

    /// openGym `restSecFor`: the rest after a completed set of `unit`. A superset with a rest of its own rests exactly
    /// that after each round; otherwise the longest rest any member asked for, members without one taking the default.
    public static func restSeconds(_ targets: [RestTarget?], unit: [Int], defaultSeconds: Int) -> Int {
        let fallback = defaultSeconds > 0 ? defaultSeconds : 0
        guard !unit.isEmpty else { return fallback }
        if unit.count > 1 {
            let rest = SupersetGroups.meta(unit.map { targets.indices.contains($0) ? targets[$0] : nil }.map {
                SupersetGroups.Item(group: nil, name: nil, rest: $0?.supersetRest)
            }, unit: Array(0..<unit.count)).rest
            if rest > 0 { return rest }
        }
        return unit.reduce(0) { longest, index in
            let own = ownExerciseRest(targets.indices.contains(index) ? targets[index] : nil)
            return max(longest, own ?? fallback)
        }
    }

    /// JavaScript `Math.round` (halves toward +∞).
    static func jsRound(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(floor(value + 0.5))
    }
}

/// Superset groups on an ordered list of moves (openGym `history.js` and `superset-meta.js`): adjacent moves sharing
/// a group id (`sg`) form one superset; the group's name and rest ride on every member.
public enum SupersetGroups {
    /// openGym `SG_NAME_MAX`.
    public static let nameLimit = 40

    /// One move of the list: its group id (`sg`), name (`sgName`) and rest between rounds (`sgRest`, seconds).
    public struct Item: Equatable, Sendable {
        public var group: String?
        public var name: String?
        public var rest: Double?
        public init(group: String?, name: String? = nil, rest: Double? = nil) {
            self.group = group
            self.name = name
            self.rest = rest
        }
    }

    /// openGym `supersetUnits`: consecutive moves sharing a group id, as index lists.
    public static func units(_ groups: [String?]) -> [[Int]] {
        var units: [[Int]] = []
        for (i, group) in groups.enumerated() {
            if i > 0, let group, !group.isEmpty, groups[i - 1] == group { units[units.count - 1].append(i) } else { units.append([i]) }
        }
        return units
    }

    private static func contiguous(_ items: [Item], _ index: Int) -> [Int] {
        guard let group = items[index].group, !group.isEmpty else { return [index] }
        var first = index, last = index
        while first > 0 && items[first - 1].group == group { first -= 1 }
        while last + 1 < items.count && items[last + 1].group == group { last += 1 }
        return Array(first...last)
    }

    private static func fresh(_ items: [Item], _ a: Int, _ b: Int) -> String {
        let base = "sg-\(min(a, b))-\(max(a, b))"
        var group = base, n = 2
        while items.contains(where: { $0.group == group }) {
            group = base + "-" + String(n)
            n += 1
        }
        return group
    }

    /// Why a pairing was refused (openGym throws a `RangeError`).
    public enum PairingError: Error, Equatable { case invalidIndex, notAdjacent }

    /// openGym `pairAdjacent`: links two adjacent moves; groups on either side merge into one. An explicit id wins,
    /// then an existing one (the left move's first), else a fresh deterministic id.
    public static func pairAdjacent(_ items: [Item], _ first: Int, _ second: Int, group: String? = nil) throws -> [Item] {
        guard items.indices.contains(first), items.indices.contains(second) else { throw PairingError.invalidIndex }
        guard abs(first - second) == 1 else { throw PairingError.notAdjacent }
        var next = items
        let left = min(first, second), right = max(first, second)
        let id = group.flatMap { $0.isEmpty ? nil : $0 } ?? nonEmpty(next[left].group) ?? nonEmpty(next[right].group)
            ?? fresh(next, left, right)
        for i in Set(contiguous(next, left) + contiguous(next, right)) { next[i].group = id }
        return next
    }

    /// openGym `unpairSuperset`: takes one move out of its superset; ids left without an adjacent partner go.
    public static func unpair(_ items: [Item], _ index: Int) throws -> [Item] {
        guard items.indices.contains(index) else { throw PairingError.invalidIndex }
        var next = items
        next[index].group = nil
        for i in next.indices {
            guard let g = next[i].group else { continue }
            let partner = (i > 0 && next[i - 1].group == g) || (i + 1 < next.count && next[i + 1].group == g)
            if !partner { next[i].group = nil }
        }
        return next
    }

    /// openGym `cleanupSg`: after a reorder, unlink or removal, ids without an adjacent partner go, and the name and
    /// rest follow their members in and out of the group (`syncSupersetMeta`).
    public static func cleanup(_ items: [Item]) -> [Item] {
        var next = items
        for i in next.indices {
            guard let g = next[i].group else { continue }
            let partner = (i > 0 && next[i - 1].group == g) || (i + 1 < next.count && next[i + 1].group == g)
            if !partner { next[i].group = nil }
        }
        return syncMeta(next)
    }

    /// openGym `supersetMeta`: the first member with a value speaks for the group.
    public static func meta(_ items: [Item], unit: [Int]) -> (name: String, rest: Int) {
        var name = "", rest = 0
        for index in unit where items.indices.contains(index) {
            let item = items[index]
            if name.isEmpty, let n = item.name, !trimmed(n).isEmpty { name = String(trimmed(n).prefix(nameLimit)) }
            if rest == 0, let r = item.rest, r > 0 { rest = SupersetFlow.jsRound(r) }
        }
        return (name, rest)
    }

    /// openGym `setSupersetMeta`: writes name and rest onto every member of `group`; empty clears.
    public static func setMeta(_ items: [Item], group: String, name: String, rest: Double) -> [Item] {
        let clean = String(trimmed(name).prefix(nameLimit))
        let seconds = rest > 0 ? SupersetFlow.jsRound(rest) : 0
        var next = items
        for i in next.indices where !group.isEmpty && next[i].group == group {
            next[i].name = clean.isEmpty ? nil : clean
            next[i].rest = seconds > 0 ? Double(seconds) : nil
        }
        return next
    }

    /// openGym `syncSupersetMeta`: a member that joined takes the group's name and rest; one that left drops them.
    public static func syncMeta(_ items: [Item]) -> [Item] {
        var next = items
        var groups: [(String, String, Double)] = []
        for i in next.indices {
            guard let g = nonEmpty(next[i].group) else {
                next[i].name = nil
                next[i].rest = nil
                continue
            }
            var entry = groups.first { $0.0 == g } ?? (g, "", 0)
            if entry.1.isEmpty, let n = next[i].name, !n.isEmpty { entry.1 = n }
            if entry.2 == 0, let r = next[i].rest, r > 0 { entry.2 = r }
            if let k = groups.firstIndex(where: { $0.0 == g }) { groups[k] = entry } else { groups.append(entry) }
        }
        for (g, name, rest) in groups { next = setMeta(next, group: g, name: name, rest: rest) }
        return next
    }

    private static func nonEmpty(_ s: String?) -> String? { s.flatMap { $0.isEmpty ? nil : $0 } }
    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Planned drop sets and back-off sets (openGym `history.js` `applyIntensifierPlan` drop-set branch, `backoff.js`).
public enum DropPlan {
    /// One drop: a weight and reps.
    public struct Drop: Equatable, Sendable {
        public var weight: Double
        public var reps: Int
        public init(weight: Double, reps: Int) {
            self.weight = weight
            self.reps = reps
        }
    }

    /// The chain of `count` drops below a main set of `weight` × `reps`: each `percent` lighter than the one before,
    /// on the weight grid (`WorkoutModel.nextDropWeight`), each at the main set's reps (openGym `withDrops`).
    public static func chain(from weight: Double, reps: Int, count: Int, percent: Double?, grid: Double?) -> [Drop] {
        let n = max(1, count)
        var w = weight, out: [Drop] = []
        for _ in 0..<n {
            w = WorkoutModel.nextDropWeight(w, percent: percent ?? 20, grid: grid)
            out.append(Drop(weight: w, reps: reps))
        }
        return out
    }

    /// Which work rows a planned drop set stamps: the last work row only (`on: 'last'`) or every work row.
    public static func stampedRows(warmups: [Bool], lastOnly: Bool) -> [Int] {
        let work = warmups.indices.filter { !warmups[$0] }
        guard let last = work.last else { return [] }
        return lastOnly ? [last] : work
    }

    /// openGym `isBackoff`: a plan asks for back-off sets (off unless switched on; never with a pyramid or rest-pause).
    public static func isBackoff(backoff: Bool, mode: String?, pyramid: Bool, intensifier: String?) -> Bool {
        let m = (mode?.isEmpty ?? true) ? "reps" : mode ?? "reps"
        return backoff && m == "reps" && !pyramid && intensifier != "restpause"
    }

    /// openGym `backoffAt`: work set `k` below a top set, one `step` lighter each, on the step's grid when the top
    /// set is; never below one step nor above the top set.
    public static func backoffAt(_ top: Double, _ k: Int, step: Double) -> Double {
        guard top > 0, step > 0, k > 0 else { return top }
        let raw = top - Double(k) * step
        let onGrid = abs(top - floor(top / step + 0.5) * step) <= 0.1
        func round1(_ v: Double) -> Double { floor(v * 10 + 0.5) / 10 }
        let v = onGrid ? round1(floor(raw / step + 0.5) * step) : round1(raw)
        return max(min(top, step), v)
    }

    /// openGym `backoffWeights`: the planned weights for `n` work sets.
    public static func backoffWeights(_ top: Double, _ n: Int, step: Double) -> [Double] {
        (0..<max(0, n)).map { backoffAt(top, $0, step: step) }
    }
}
