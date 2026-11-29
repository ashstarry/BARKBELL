// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import OpenGymCore

/// The app a history file came from.
public enum ImportSource: String, Codable, Sendable, CaseIterable {
    case strong, hevy
}

/// The concrete column layout recognised in the header.
public enum ImportLayout: String, Codable, Sendable {
    /// Strong's older comma export: `Date,Workout Name[,Duration],Exercise Name,Set Order,Weight,Reps,...`.
    /// The weight and distance unit are not written in the file (the user's Strong setting applied).
    case strongOld
    /// Strong's newer export: `Workout #`, `Duration (sec)`, `Weight (kg)` / `Weight (lbs)`, `Distance (meters)`,
    /// usually `;`-separated, with `Rest Timer` and `Note` rows.
    case strongNew
    /// Hevy's `workouts.csv`: `title,start_time,end_time,...,weight_kg|weight_lbs,...,rpe`.
    case hevy
}

/// What the header told us, shown back on the summary screen.
public struct ImportFormat: Equatable, Sendable {
    public var source: ImportSource
    public var layout: ImportLayout
    /// `,` or `;`.
    public var separator: Character
    /// Language the column names are written in ("en" or "es").
    public var headerLanguage: String
    /// The weight unit the file's numbers are in.
    public var weightUnit: MassUnit
    /// True when the file does not say (Strong's older export) and `weightUnit` is the caller's assumption.
    public var weightUnitAssumed: Bool
    /// Distances in the file, converted to metres per this factor.
    public var metresPerDistanceUnit: Double
    /// True when the distance unit was assumed too.
    public var distanceUnitAssumed: Bool
}

/// The kind of a logged set.
public enum ImportSetKind: String, Codable, Sendable {
    case normal, warmup, drop, failure
}

/// One set, in BARKBELL's units: kilograms, seconds, metres.
public struct ImportedSet: Equatable, Sendable {
    public var kind: ImportSetKind
    /// Load in kg, nil when the file had none (bodyweight moves, timed holds, cardio).
    public var weightKg: Double?
    public var reps: Int?
    /// Seconds of a timed set or a cardio interval.
    public var seconds: Int?
    /// Distance in metres (cardio or a loaded carry).
    public var metres: Double?
    public var rpe: Double?
    /// The set's own note, when the file had one.
    public var note: String?
    /// 1-based file line, for diagnostics.
    public var line: Int

    /// A distance or time without reps on a cardio exercise, or without reps and without load: written as cardio.
    public var isCardioShaped: Bool { (reps ?? 0) == 0 && ((metres ?? 0) > 0 || (seconds ?? 0) > 0) }
}

/// How an exercise name was resolved to BARKBELL's catalogue.
public enum ExerciseMatchKind: String, Codable, Sendable {
    /// The name is in the curated Strong/Hevy alias table.
    case alias
    /// The normalised name equals a catalogue name (English or Spanish).
    case exact
    /// A conservative spelling-distance match above the threshold.
    case fuzzy
    /// Kept by its original name.
    case unmatched
}

/// The result of matching one exercise name.
public struct ExerciseMatch: Equatable, Sendable {
    /// Catalogue id, nil when unmatched.
    public var catalogueID: String?
    public var kind: ExerciseMatchKind
    /// 1 for alias and exact matches, the similarity for fuzzy ones, the best rejected similarity when unmatched.
    public var score: Double
}

/// One exercise within a workout.
public struct ImportedExercise: Equatable, Sendable {
    /// The name as the file wrote it (trimmed).
    public var name: String
    public var match: ExerciseMatch
    /// The value written to `ExerciseEntry.exerciseID`: the catalogue id, or the original name when unmatched.
    public var exerciseID: String { match.catalogueID ?? ImportedExerciseID.unmatched(name) }
    /// Hevy superset number; exercises sharing it were done as one superset.
    public var supersetGroup: String?
    /// Exercise notes (Strong `Note` rows, Hevy `exercise_notes`), in file order, without duplicates.
    public var notes: [String]
    public var sets: [ImportedSet]
}

/// One workout.
public struct ImportedWorkout: Equatable, Sendable {
    public var start: Date
    /// End, when the file says (Hevy end_time, Strong duration). Nil when unknown: the app shows no length then.
    public var end: Date?
    public var title: String
    public var notes: String
    public var exercises: [ImportedExercise]
    public var setCount: Int { exercises.reduce(0) { $0 + $1.sets.count } }
}

/// Why a row was not imported.
public enum SkipReason: String, Codable, Sendable, CaseIterable {
    case missingExercise, badDate, futureDate, badNumber, outOfRange, nothingMeasured
}

/// A row that was left out. Bad rows never stop an import.
public struct SkippedRow: Equatable, Sendable {
    public var line: Int
    public var reason: SkipReason
    /// The offending cell or a short excerpt.
    public var detail: String
}

/// One exercise name with how often the file used it, for the summary screen's matched / unmatched lists.
public struct ImportNameCount: Equatable, Sendable {
    public var name: String
    public var match: ExerciseMatch
    public var sets: Int
    public var workouts: Int
}

/// Totals for the summary screen.
public struct ImportSummary: Equatable, Sendable {
    public var workouts: Int
    public var sets: Int
    public var firstWorkout: Date?
    public var lastWorkout: Date?
    /// Matched names, most sets first.
    public var matched: [ImportNameCount]
    /// Names kept as the user's own exercises, most sets first.
    public var unmatched: [ImportNameCount]
    public var skipped: [SkippedRow]
    public var skippedByReason: [SkipReason: Int]
    /// `Rest Timer` rows and other non-set rows that were read and intentionally ignored.
    public var ignoredRows: Int
    public var weightUnit: MassUnit
    public var weightUnitAssumed: Bool
    /// Share of sets whose exercise matched the catalogue, 0...1.
    public var setMatchRate: Double
}

/// The parsed file: a neutral, store-independent description of the history.
public struct ImportResult: Equatable, Sendable {
    public var format: ImportFormat
    public var workouts: [ImportedWorkout]
    public var summary: ImportSummary
}

/// Fatal problems: the file as a whole is not something we can read. Row-level problems are `SkippedRow`s.
public enum ImportError: Error, Equatable, Sendable {
    /// No rows, or only a header.
    case empty
    /// The header is not a Strong or Hevy export. Carries the header cells for diagnostics.
    case unrecognizedHeader([String])
    /// The bytes are not UTF-8 / UTF-16 text.
    case notText
}

/// `ExerciseEntry.exerciseID` values for exercises outside the catalogue.
public enum ImportedExerciseID {
    /// The original name, whitespace-collapsed. Catalogue ids are digits only, so a name never collides; a name made
    /// only of digits is prefixed with "#".
    // DECISION: unmatched exercises keep their name as their id, so screens that fall back to the id show the name.
    public static func unmatched(_ name: String) -> String {
        let clean = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return clean.allSatisfy(\.isNumber) ? "#" + clean : clean
    }
}
