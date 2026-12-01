// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

// The journals are JSON blobs written by other modules (CardEngine's `RewardLedger` inside the app's card journal,
// the app's programme and workout journals). The gym merge works on their JSON so this package needs neither, and
// its contract is the persisted format itself, which saves and backups already freeze. The package tests check the
// results by decoding them with the real `RewardLedger` (CardEngine is a test-only dependency).

/// A JSON value with a canonical (sorted, stable) serialization, so the same content always compares equal on
/// every device, whatever order Swift's dictionaries happened to encode in.
enum JSONValue: Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(data: Data) throws {
        self.init(any: try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    init(any: Any) {
        switch any {
        case let value as NSNumber where CFGetTypeID(value) == CFBooleanGetTypeID(): self = .bool(value.boolValue)
        case let value as NSNumber: self = .number(value.doubleValue)
        case let value as String: self = .string(value)
        case let value as [Any]: self = .array(value.map(JSONValue.init(any:)))
        case let value as [String: Any]: self = .object(value.mapValues(JSONValue.init(any:)))
        default: self = .null
        }
    }

    var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let value): return value
        case .number(let value):
            if value.rounded() == value, abs(value) < 9e15 { return Int64(value) }
            return value
        case .string(let value): return value
        case .array(let values): return values.map(\.any)
        case .object(let values): return values.mapValues(\.any)
        }
    }

    /// Sorted keys, stable number spelling.
    var data: Data {
        (try? JSONSerialization.data(withJSONObject: any, options: [.sortedKeys, .fragmentsAllowed])) ?? Data()
    }

    var canonical: String { String(decoding: data, as: UTF8.self) }

    subscript(key: String) -> JSONValue? {
        get { if case .object(let values) = self { return values[key] }; return nil }
        set {
            guard case .object(var values) = self else { return }
            values[key] = newValue
            self = .object(values)
        }
    }

    var double: Double? { if case .number(let value) = self { return value }; return nil }
    var stringValue: String? { if case .string(let value) = self { return value }; return nil }
    var arrayValue: [JSONValue]? { if case .array(let values) = self { return values }; return nil }
}

/// A Swift `Dictionary` as `JSONEncoder` writes it: an object for `String` / `Int` keys, otherwise a flat array of
/// alternating keys and values. Read either; written back in canonical key order, in the form it came in.
struct EncodedMap {
    var entries: [String: (key: JSONValue, value: JSONValue)] = [:]
    var keyed = false

    init() {}

    init(_ value: JSONValue?) {
        switch value {
        case .object(let values)?:
            keyed = true
            for (key, item) in values { entries[key] = (.string(key), item) }
        case .array(let values)?:
            var index = 0
            while index + 1 < values.count {
                entries[Self.name(values[index])] = (values[index], values[index + 1])
                index += 2
            }
        default: break
        }
    }

    static func name(_ key: JSONValue) -> String {
        switch key {
        case .number(let value): return String(format: "n%.6f", value)
        case .string(let value): return "s" + value.uppercased()
        default: return key.canonical
        }
    }

    subscript(key: JSONValue) -> JSONValue? {
        get { entries[Self.name(key)]?.value }
        set {
            if let newValue { entries[Self.name(key)] = (key, newValue) } else { entries.removeValue(forKey: Self.name(key)) }
        }
    }

    var json: JSONValue {
        let sorted = entries.sorted { $0.key < $1.key }
        if keyed {
            var object: [String: JSONValue] = [:]
            for (_, pair) in sorted { object[pair.key.stringValue ?? pair.key.canonical] = pair.value }
            return .object(object)
        }
        return .array(sorted.flatMap { [$0.value.key, $0.value.value] })
    }
}

/// Merge rules for the card engine's `RewardLedger` (its persisted keys: `highestAwarded`, `pending`, `settled`,
/// `months`, `scores`, `sessions`, `golds`, `customSchedule`).
enum RewardLedgerMerge {
    /// A finished workout with a settlement receipt that the ledger lost (two devices settled offline and one
    /// journal won): re-entered like the ledger's own `importHistory`, but its points also count for the week.
    struct Repair: Equatable {
        var workoutID: UUID
        var week: Date
        var points: Double
    }

    /// `base` with everything `others` paid. Settled workouts: union; weekly scores: re-derived as (the larger
    /// pre-ledger remainder of the two) + the points of the union of settled workouts in that week; tiers reached,
    /// months paid, daily session quotas and weekly gold quotas: the larger / the union ("paid in either gym counts as
    /// paid"); live progress (`pending`): union, the base's entry first. `drop`: workouts removed as duplicates.
    static func merge(_ base: JSONValue, _ others: [JSONValue], repairs: [Repair], drop: Set<UUID>,
                      tierPacksByWeek: [Double: Int], goldPacksByWeek: [Double: Int]) -> JSONValue {
        var result = base
        let all = [base] + others
        func maps(_ key: String) -> [EncodedMap] { all.map { EncodedMap($0[key]) } }

        // Settled, and the per-week sum of each ledger's own settled points (to find its pre-ledger remainder).
        var settled = EncodedMap(base["settled"])
        for map in maps("settled").dropFirst() {
            for (name, pair) in map.entries where settled.entries[name] == nil { settled.entries[name] = pair }
        }
        for id in drop { settled[.string(id.uuidString)] = nil }
        for repair in repairs where settled[.string(repair.workoutID.uuidString)] == nil {
            settled[.string(repair.workoutID.uuidString)] = .object([
                "week": .number(repair.week.timeIntervalSinceReferenceDate), "points": .number(repair.points),
            ])
        }
        func weekSums(_ map: EncodedMap) -> [Double: Double] {
            var sums: [Double: Double] = [:]
            for (_, pair) in map.entries {
                guard let week = pair.value["week"]?.double, let points = pair.value["points"]?.double else { continue }
                sums[week, default: 0] += points
            }
            return sums
        }
        var remainder: [Double: Double] = [:]
        for (ledger, own) in zip(all, maps("settled")) {
            let sums = weekSums(own)
            for (_, pair) in EncodedMap(ledger["scores"]).entries {
                guard let week = pair.key.double, let total = pair.value.double else { continue }
                let rest = total - (sums[week] ?? 0)
                if rest > 0.000_1 { remainder[week] = max(remainder[week] ?? 0, rest) }
            }
        }
        var scores = EncodedMap(base["scores"])
        scores.entries = [:]
        let union = weekSums(settled)
        for week in Set(union.keys).union(remainder.keys) {
            scores[.number(week)] = .number((remainder[week] ?? 0) + (union[week] ?? 0))
        }

        func larger(_ key: String, floor: [Double: Int] = [:]) -> JSONValue {
            var merged = EncodedMap(base[key])
            for map in maps(key).dropFirst() {
                for (name, pair) in map.entries {
                    let mine = merged.entries[name]?.value.double ?? -1
                    if (pair.value.double ?? 0) > mine { merged.entries[name] = pair }
                }
            }
            for (week, count) in floor where (merged[.number(week)]?.double ?? 0) < Double(count) {
                merged[.number(week)] = .number(Double(count))
            }
            return merged.json
        }

        var pending = EncodedMap(base["pending"])
        for map in maps("pending").dropFirst() {
            for (name, pair) in map.entries where pending.entries[name] == nil { pending.entries[name] = pair }
        }
        for id in drop { pending[.string(id.uuidString)] = nil }

        var months: [String: JSONValue] = [:]
        for ledger in all { for value in ledger["months"]?.arrayValue ?? [] { months[EncodedMap.name(value)] = value } }

        result["settled"] = settled.json
        result["scores"] = scores.json
        result["highestAwarded"] = larger("highestAwarded", floor: tierPacksByWeek)
        result["sessions"] = larger("sessions")
        result["golds"] = larger("golds", floor: goldPacksByWeek)
        result["pending"] = pending.json
        result["months"] = .array(months.sorted { $0.key < $1.key }.map(\.value))
        return result
    }

    /// The ledger's week key: the Monday of `date`'s week in `calendar`, as a UTC civil date (`RewardLedger.weekStart`).
    static func weekKey(_ date: Date, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        let back = (calendar.component(.weekday, from: day) + 5) % 7
        let monday = calendar.date(byAdding: .day, value: -back, to: day) ?? day
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        return utc.date(from: calendar.dateComponents([.year, .month, .day], from: monday)) ?? monday
    }

    /// Number of settled workouts (the "weight" of a ledger when two journals compete).
    static func settledCount(_ ledger: JSONValue?) -> Int { EncodedMap(ledger?["settled"]).entries.count }

    static func contains(_ ledger: JSONValue?, workout id: UUID) -> Bool {
        EncodedMap(ledger?["settled"])[.string(id.uuidString)] != nil
    }
}

/// Merge rules for the app's card journal (`CardJournalPayload`: `ledger`, `rng`, `presets`, `starterIDs`,
/// `starterDeck`, `locks`, `liveEvidence`).
enum CardJournalMerge {
    static func merge(_ base: JSONValue, _ others: [JSONValue], repairs: [RewardLedgerMerge.Repair], drop: Set<UUID>,
                      tierPacksByWeek: [Double: Int], goldPacksByWeek: [Double: Int]) -> JSONValue {
        var result = base
        result["ledger"] = RewardLedgerMerge.merge(base["ledger"] ?? .object([:]), others.map { $0["ledger"] ?? .object([:]) },
                                                   repairs: repairs, drop: drop, tierPacksByWeek: tierPacksByWeek,
                                                   goldPacksByWeek: goldPacksByWeek)
        func nonEmpty(_ value: JSONValue?) -> Bool {
            switch value {
            case .array(let values)?: return !values.isEmpty
            case .object(let values)?: return !values.isEmpty
            case nil, .null?: return false
            default: return true
            }
        }
        for key in ["presets", "starterDeck"] where !nonEmpty(base[key]) {
            if let donor = others.first(where: { nonEmpty($0[key]) }) { result[key] = donor[key] }
        }
        // Every starter gift ever granted stays granted (the base's order first).
        var starters = base["starterIDs"]?.arrayValue ?? []
        var seen = Set(starters.compactMap { $0.stringValue?.uppercased() })
        for other in others {
            for id in other["starterIDs"]?.arrayValue ?? [] where seen.insert(id.stringValue?.uppercased() ?? "").inserted {
                starters.append(id)
            }
        }
        result["starterIDs"] = .array(starters)
        var locks: [String: JSONValue] = [:]
        for journal in [base] + others {
            for id in journal["locks"]?.arrayValue ?? [] { locks[EncodedMap.name(id)] = id }
        }
        for id in drop { locks.removeValue(forKey: EncodedMap.name(.string(id.uuidString))) }
        result["locks"] = .array(locks.sorted { $0.key < $1.key }.map(\.value))
        var evidence = EncodedMap(base["liveEvidence"])
        for other in others {
            for (name, pair) in EncodedMap(other["liveEvidence"]).entries where evidence.entries[name] == nil {
                evidence.entries[name] = pair
            }
        }
        for id in drop { evidence[.string(id.uuidString)] = nil }
        result["liveEvidence"] = evidence.json
        return result
    }
}

/// Merge rules for the app's programme journal (`TrainingProgramData`): the winner's, plus every Rest Shield the
/// other gym raised (`shields`, ordered by first day) so past shielded days keep counting.
enum ProgramJournalMerge {
    static func merge(_ base: JSONValue, _ others: [JSONValue]) -> JSONValue {
        var periods: [String: JSONValue] = [:]
        var any = base["shields"] != nil
        for journal in [base] + others {
            guard let values = journal["shields"]?.arrayValue else { continue }
            any = true
            for value in values { periods[value.canonical] = value }
        }
        var result = base
        if any {
            result["shields"] = .array(periods.values.sorted {
                ($0["from"]?.double ?? 0, $0.canonical) < ($1["from"]?.double ?? 0, $1.canonical)
            })
        }
        // FIXLIST-002: days the user chose to rest (reason-free excused days) are a union too.
        let excused = ([base] + others).compactMap { $0["excusedDays"]?.arrayValue }
        if !excused.isEmpty {
            let days = Set(excused.flatMap { $0.compactMap(\.double) })
            result["excusedDays"] = .array(days.sorted().map(JSONValue.number))
        }
        // b34: "has used supersets / drop sets" and "saw the superset explainer" are true once either copy says so, and
        // the coach's last drop-set invitation is the later of the two (so two devices never invite twice in a week).
        for key in ["usedSupersets", "usedDropSets", "supersetExplained"]
        where ([base] + others).contains(where: { $0[key] == .bool(true) }) {
            result[key] = .bool(true)
        }
        let invites = ([base] + others).compactMap { $0["dropInviteAt"]?.double }
        if let latest = invites.max() { result["dropInviteAt"] = .number(latest) }
        // TASK-022: a workout deleted in either copy stays deleted (a union of tombstones), and of two edits of the
        // same workout the later one is the one the history keeps.
        let tombstones = ([base] + others).compactMap { $0[deletedWorkoutsKey]?.arrayValue }
        if !tombstones.isEmpty {
            let ids = Set(tombstones.flatMap { $0.compactMap { $0.stringValue?.uppercased() } })
            result[deletedWorkoutsKey] = .array(ids.sorted().map(JSONValue.string))
        }
        let edits = ([base] + others).compactMap { journal -> [String: JSONValue]? in
            if case .object(let values)? = journal[workoutEditsKey] { return values }
            return nil
        }
        if !edits.isEmpty {
            var merged: [String: JSONValue] = [:]
            for map in edits {
                for (key, mark) in map {
                    let id = key.uppercased()
                    guard let mine = merged[id] else { merged[id] = mark; continue }
                    let a = mine["at"]?.double ?? 0, b = mark["at"]?.double ?? 0
                    if b > a || (b == a && mark.canonical > mine.canonical) { merged[id] = mark }
                }
            }
            result[workoutEditsKey] = .object(merged)
        }
        return result
    }

    /// TASK-022: the programme journal's tombstones (`TrainingProgramData.deletedWorkouts`): finished workouts the
    /// user deleted. Their ids as upper-case UUID strings.
    static let deletedWorkoutsKey = "deletedWorkouts"
    /// TASK-022: the programme journal's edit marks (`TrainingProgramData.workoutEdits`): workout id → `at` (when
    /// it was edited, seconds since the reference date) and `signature` (`GymMerge.workoutSignature` after the edit).
    static let workoutEditsKey = "workoutEdits"

    /// Workouts deleted by the user, by the tombstones of `journal`.
    static func deletedWorkouts(_ journal: JSONValue?) -> Set<UUID> {
        Set((journal?[deletedWorkoutsKey]?.arrayValue ?? []).compactMap { $0.stringValue.flatMap(UUID.init(uuidString:)) })
    }

    /// The content signature each edited workout had right after its latest edit, by the marks of `journal`.
    static func editedSignatures(_ journal: JSONValue?) -> [UUID: (at: Double, signature: String)] {
        guard case .object(let values)? = journal?[workoutEditsKey] else { return [:] }
        var result: [UUID: (at: Double, signature: String)] = [:]
        for (key, mark) in values {
            guard let id = UUID(uuidString: key), let signature = mark["signature"]?.stringValue else { continue }
            let at = mark["at"]?.double ?? 0
            if let mine = result[id], mine.at >= at { continue }
            result[id] = (at, signature)
        }
        return result
    }

    /// The finished workout the journal remembers last (`latestFinished`), if any.
    static func latestFinished(_ journal: JSONValue?) -> UUID? {
        journal?["latestFinished"]?.stringValue.flatMap(UUID.init(uuidString:))
    }

    /// Routines the journal's programme points at (`rotation`, `nextRotation`).
    static func routines(_ journal: JSONValue?) -> Set<UUID> {
        var ids = Set<UUID>()
        for key in ["rotation", "nextRotation"] {
            for (_, pair) in EncodedMap(journal?[key]).entries {
                if let id = pair.value.stringValue.flatMap(UUID.init(uuidString:)) { ids.insert(id) }
            }
        }
        return ids
    }
}

/// The workout journal (`TrainingRuntime`): the watch's receipts are only needed while the workout is recent.
enum ActiveJournalPrune {
    /// The journal without `watch.receipts`, or nil when there is nothing to remove.
    static func withoutWatchReceipts(_ journal: JSONValue) -> JSONValue? {
        guard var watch = journal["watch"], case .object(let receipts)? = watch["receipts"], !receipts.isEmpty else {
            return nil
        }
        watch["receipts"] = .object([:])
        var result = journal
        result["watch"] = watch
        return result
    }

    /// FIXLIST-002: the journal without the watch's heart rate (`watch.averageHeartRate`,
    /// `watch.summary.averageHeartRate`) and the value removed (the ledger's own first), or nil when it holds none.
    /// Heart rate is health data: it lives in the device store, never in a synced journal.
    static func withoutHeartRate(_ journal: JSONValue) -> (journal: JSONValue, average: Double?)? {
        guard var watch = journal["watch"] else { return nil }
        let own = watch["averageHeartRate"]
        var summary = watch["summary"]
        let shown = summary?["averageHeartRate"]
        guard own != nil || shown != nil else { return nil }
        watch["averageHeartRate"] = nil
        if shown != nil {
            summary?["averageHeartRate"] = nil
            watch["summary"] = summary
        }
        var result = journal
        result["watch"] = watch
        return (result, own?.double ?? shown?.double)
    }
}
