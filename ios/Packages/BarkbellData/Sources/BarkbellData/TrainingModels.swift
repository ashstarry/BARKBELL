// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftData

/// Reusable prescribed strength routine, with ordered movements and an optional timed finisher.
@Model
public final class Routine {
    public var id: UUID = UUID()
    public var name: String = ""
    public var finisherMinutes: Int = 0
    @Relationship(deleteRule: .cascade, inverse: \RoutineExercise.routine)
    public var exercises: [RoutineExercise]?
    @Relationship(deleteRule: .nullify, inverse: \PlannedWorkout.routine)
    public var plannedDays: [PlannedWorkout]?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// One ordered prescription using an exercise catalogue identifier.
@Model
public final class RoutineExercise {
    public var id: UUID = UUID()
    public var exerciseID: String = ""
    public var position: Int = 0
    public var targetSets: Int = 3
    public var targetReps: Int = 8
    public var targetKg: Double?
    public var routine: Routine?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// Scheduled routine for a local calendar day. Completed history survives routine deletion.
@Model
public final class PlannedWorkout {
    public var id: UUID = UUID()
    public var day: Date = Date()
    public var status: String = "planned"
    public var workoutID: UUID?
    public var routine: Routine?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// A recorded or in-progress workout. The three card numbers and star levels are frozen at start.
@Model
public final class WorkoutSession {
    public var id: UUID = UUID()
    public var name: String = ""
    public var routineID: UUID?
    public var startedAt: Date = Date()
    public var endedAt: Date?
    public var outcome: String = "active"
    public var completionFraction: Double = 0
    public var score: Int = 0
    public var lockedCardNumbers: [Int] = []
    public var lockedCardStars: [Int] = []
    @Relationship(deleteRule: .cascade, inverse: \ExerciseEntry.workout)
    public var entries: [ExerciseEntry]?
    @Relationship(deleteRule: .cascade, inverse: \CardioSegment.workout)
    public var segments: [CardioSegment]?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// Ordered logged movement with session notes and recorded sets.
@Model
public final class ExerciseEntry {
    public var id: UUID = UUID()
    public var exerciseID: String = ""
    public var position: Int = 0
    public var note: String = ""
    @Relationship(deleteRule: .cascade, inverse: \SetEntry.exercise)
    public var sets: [SetEntry]?
    public var workout: WorkoutSession?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// One logged set with metric load, optional perceived exertion and completion time.
@Model
public final class SetEntry {
    public var id: UUID = UUID()
    public var position: Int = 0
    public var kg: Double = 0
    public var reps: Int = 0
    public var rpe: Double?
    public var isWarmup: Bool = false
    public var isFailed: Bool = false
    public var isPR: Bool = false
    public var completedAt: Date?
    /// Filled in from the plan when the user ended the workout (rulebook §5.4), not logged by the user.
    /// Such a row is saved as completed with the plan's numbers. It counts for attendance, completion, packs and
    /// score, but is never a record and never feeds progression or "previous best". Older data reads false.
    public var isFilledFromPlan: Bool = false
    public var exercise: ExerciseEntry?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// A manually logged timed segment. Measurements read from HealthKit use HealthObservation instead.
@Model
public final class CardioSegment {
    public var id: UUID = UUID()
    public var position: Int = 0
    public var exerciseID: String?
    public var kind: String = ""
    public var durationSeconds: Int = 0
    public var distanceMeters: Double?
    public var speedKPH: Double?
    public var inclinePercent: Double?
    public var resistance: Int?
    public var workout: WorkoutSession?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

extension WorkoutSession {
    /// Working (non-warm-up) sets the user logged, including sets logged as failed. Filled sets excluded.
    public var loggedWorkingSets: Int {
        (entries ?? []).flatMap { $0.sets ?? [] }.filter { !$0.isWarmup && $0.completedAt != nil && !$0.isFilledFromPlan }.count
    }
    /// Working sets filled in from the plan when the workout was ended ("by plan").
    public var filledWorkingSets: Int {
        (entries ?? []).flatMap { $0.sets ?? [] }.filter { !$0.isWarmup && $0.completedAt != nil && $0.isFilledFromPlan }.count
    }
}
