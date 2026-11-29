// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftData

/// The value `WorkoutSession.outcome` carries for a workout brought in from another app's history file.
/// Imported workouts are finished history: they count for history, records and "previous best", and never
/// for card packs, streaks, weekly rank, the monthly reward or Apple Health writes.
public let importedWorkoutOutcome = "imported"

/// One applied history import ("batch"), so the whole import can be undone at once.
///
/// The batch lists its workouts by UUID in `payload` (JSON written and read by ImportKit) rather than through a
/// relationship, so neither `WorkoutSession` nor any frozen schema version changes. CloudKit-safe: every field
/// has a default, there is no uniqueness constraint and no relationship.
@Model public final class ImportBatchRecord {
    public var id: UUID = UUID()
    /// "strong" or "hevy".
    public var source: String = ""
    /// Detected layout, e.g. "strongOld", "strongNew", "hevy".
    public var layout: String = ""
    /// The file name the user picked, for the "undo last import" row.
    public var fileName: String = ""
    public var importedAt: Date = Date()
    public var workoutCount: Int = 0
    public var setCount: Int = 0
    /// Earliest and latest imported workout start.
    public var firstWorkoutAt: Date?
    public var lastWorkoutAt: Date?
    /// ImportKit's versioned JSON: workout IDs, duplicate keys, timed-hold seconds and other per-set extras.
    public var payload: Data = Data()
    public init() {}
}

public extension WorkoutSession {
    /// True for a workout brought in from another app's history file (see `importedWorkoutOutcome`).
    var isImported: Bool { outcome == importedWorkoutOutcome }

    /// How long the workout took, nil while it runs and for an imported workout whose file gave no length (stored
    /// with `endedAt == startedAt`; a workout finished in BARKBELL always ends after it starts). Screens show no
    /// duration for nil instead of "1 MIN".
    var knownDuration: TimeInterval? {
        guard let end = endedAt else { return nil }
        if isImported && end <= startedAt { return nil }
        return end.timeIntervalSince(startedAt)
    }
}
