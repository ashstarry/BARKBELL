// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym frontend/src/lib/active-exercise-swap.js and history.js supersetUnits at e4a68a94.
import Foundation

/// An active-workout occurrence, preserving open-ended target, plan and provenance fields from older backups.
public struct ActiveExerciseEntry: Codable, Equatable, Sendable {
    /// Original persisted keys and values, including extension metadata.
    public var fields: [String: JSONValue]
    /// Stable identifier, including any leading zeroes.
    public var id: String? { string("id") }

    /// Creates an occurrence from its saved field map.
    public init(fields: [String: JSONValue]) { self.fields = fields }

    /// Builds an exercise occurrence from unit-tagged logger rows and its progression target.
    public init(
        exerciseID: String, sets: [WorkoutSetRecord], target: ProgressionTarget? = nil,
        recordingUnit: MassUnit, routineID: String? = nil
    ) {
        fields = ["id": .string(exerciseID), "sets": .array(sets.map { .object($0.fields) })]
        fields["target"] = target?.stored(in: recordingUnit)
        fields["rid"] = routineID.map(JSONValue.string)
    }

    /// Decodes directly from the original workout object.
    public init(from decoder: Decoder) throws { fields = try [String: JSONValue](from: decoder) }

    /// Encodes the same flat field structure used in saved workouts.
    public func encode(to encoder: Encoder) throws { try fields.encode(to: encoder) }

    fileprivate func string(_ key: String) -> String? {
        guard case .string(let value) = fields[key], !value.isEmpty else { return nil }
        return value
    }

    fileprivate var logged: Bool {
        guard case .array(let sets) = fields["sets"] else { return false }
        return sets.contains { row in
            row["done"] == .bool(true) || row["sides"]?["L"]?["done"] == .bool(true) ||
                row["sides"]?["R"]?["done"] == .bool(true)
        }
    }
}

/// Active occurrences and the zero-based workout cursor.
public struct ActiveExerciseSession: Codable, Equatable, Sendable {
    /// Ordered exercise occurrences.
    public var entries: [ActiveExerciseEntry]
    /// Selected zero-based occurrence index.
    public var cur: Int

    /// Other session fields, retained unchanged when saving the updated active workout.
    public var metadata: [String: JSONValue]

    /// Constructs a session with its selected occurrence and optional saved metadata.
    public init(entries: [ActiveExerciseEntry], cur: Int = 0, metadata: [String: JSONValue] = [:]) {
        self.entries = entries
        self.cur = cur
        self.metadata = metadata.filter { $0.key != "entries" && $0.key != "cur" }
    }

    /// Starts a session at a supplied clock time. The identifier is supplied by the app's persistence layer.
    public init(id: String, startedAt: Date, entries: [ActiveExerciseEntry]) {
        self.init(
            entries: entries, metadata: ["id": .string(id), "start": .number(startedAt.timeIntervalSince1970 * 1000)])
    }

    /// Flat session record understood by progression, recovery and forgotten-workout detection.
    public var record: JSONValue {
        var fields = metadata
        fields["entries"] = .array(entries.map { .object($0.fields) })
        fields["cur"] = .number(Double(cur))
        return .object(fields)
    }

    /// Reads the original flat session shape and defaults a missing legacy cursor to the first occurrence.
    public init(from decoder: Decoder) throws {
        var fields = try [String: JSONValue](from: decoder)
        guard case .array(let values) = fields.removeValue(forKey: "entries") else {
            throw CocoaError(.coderReadCorrupt)
        }
        entries = try values.map {
            guard case .object(let entry) = $0 else { throw CocoaError(.coderReadCorrupt) }
            return ActiveExerciseEntry(fields: entry)
        }
        cur = fields.removeValue(forKey: "cur").flatMap { Int(exactly: $0.workoutNumber) } ?? 0
        metadata = fields
    }

    /// Writes the updated cursor and entries along with untouched session metadata.
    public func encode(to encoder: Encoder) throws {
        try record.encode(to: encoder)
    }
}

/// User choice when adding a replacement next to previously logged superset work.
public enum SwapGroupDisposition: String, Codable, Sendable {
    /// Insert the replacement inside the original superset.
    case keep
    /// Place the replacement immediately after the original superset.
    case detach
}

/// Signals a replacement in place, insertion after logged work, or a confirmation prompt.
public enum ActiveSwapResult: Equatable, Sendable {
    /// The unlogged occurrence was replaced in place.
    case replaced(index: Int)
    /// An occurrence was inserted after preserved logged work.
    case inserted(index: Int)
    /// The user must confirm the logged swap and any group disposition.
    case needsConfirmation(grouped: Bool, index: Int)
}

/// Safely edits a single occurrence and restricts replacements to illustrated catalog ids.
public struct ActiveExerciseSwap: Sendable {
    private let roster: Set<String>

    /// Validates explicit and suggested replacements against the production roster and the optional caller allowlist.
    public init(allowedIDs: Set<String>? = nil) throws {
        let shipped = Set(try ExerciseCatalogue().exercises.map(\.id))
        roster = allowedIDs.map(shipped.intersection) ?? shipped
    }

    /// Updates the session only after all required confirmations. Invalid indices and replacement ids return nil.
    public func swap(
        _ active: inout ActiveExerciseSession, index: Int, replacement: ActiveExerciseEntry,
        loggedConfirmed: Bool = false, groupDisposition: SwapGroupDisposition? = nil
    ) -> ActiveSwapResult? {
        guard active.entries.indices.contains(index), let id = replacement.id, roster.contains(id) else { return nil }
        let current = active.entries[index]
        let group = current.string("sg")
        if !current.logged {
            let replacedKeys: Set<String> = ["id", "target", "plan", "planned", "carried", "sets", "sg"]
            var fields = current.fields.filter { !replacedKeys.contains($0.key) }
            fields.merge(replacement.fields) { _, replacement in replacement }
            if let group { fields["sg"] = .string(group) }
            active.entries[index] = ActiveExerciseEntry(fields: fields)
            active.cur = index
            return .replaced(index: index)
        }
        guard loggedConfirmed, group == nil || groupDisposition != nil else {
            return .needsConfirmation(grouped: group != nil, index: index)
        }
        var insertAt = index + 1
        var next = replacement
        if let rid = current.string("rid") { next.fields["rid"] = .string(rid) }
        if let group {
            if groupDisposition == .keep {
                next.fields["sg"] = .string(group)
            } else {
                while insertAt < active.entries.count, active.entries[insertAt].string("sg") == group { insertAt += 1 }
            }
        }
        active.entries.insert(next, at: insertAt)
        active.cur = insertAt
        return .inserted(index: insertAt)
    }
}
