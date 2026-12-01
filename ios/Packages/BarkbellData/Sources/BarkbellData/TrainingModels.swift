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
    /// b34 (`docs/02` §5.57, schema V8): the superset this move belongs to. Moves next to each other that carry the same
    /// group id form one superset (openGym `sg`); nil: not linked. Optional, so older rows read "not linked".
    public var supersetGroup: String?
    /// The superset's name (openGym `sgName`); not shown in this version.
    public var supersetName: String?
    /// The rest after each round of the superset in seconds (openGym `sgRest`); 0: the longer of the members' rests.
    public var supersetRestSeconds: Int = 0
    /// The reset between the superset's members in seconds (a pair flagged risky keeps 0:30 by default); 0: none.
    public var supersetGapSeconds: Int = 0
    /// The planned finisher: drops after the last working set (openGym intensifier `dropset`, `on: 'last'`); 0: none.
    public var finisherDrops: Int = 0
    /// Each planned drop is this many percent lighter than the weight before it (openGym `pct`, default 20).
    public var finisherDropPercent: Int = 20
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
    /// b34 (`docs/02` §5.57, schema V8): the superset this movement belongs to (copied from the plan when the workout starts). Moves next to each other that carry the same
    /// group id form one superset (openGym `sg`); nil: not linked. Optional, so older rows read "not linked".
    public var supersetGroup: String?
    /// The superset's name (openGym `sgName`); not shown in this version.
    public var supersetName: String?
    /// The rest after each round of the superset in seconds (openGym `sgRest`); 0: the longer of the members' rests.
    public var supersetRestSeconds: Int = 0
    /// The reset between the superset's members in seconds (a pair flagged risky keeps 0:30 by default); 0: none.
    public var supersetGapSeconds: Int = 0
    /// The planned finisher: drops after the last working set (openGym intensifier `dropset`, `on: 'last'`); 0: none.
    public var finisherDrops: Int = 0
    /// Each planned drop is this many percent lighter than the weight before it (openGym `pct`, default 20).
    public var finisherDropPercent: Int = 20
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
    /// Body-weight moves only (b29, `docs/02` §5.57): which way `kg` goes. `true`: assistance taken off the body
    /// ("BW−20", a band or the assisted machine's counterweight); `false`: load added on top ("BW+10"); nil: the
    /// exercise's own default (assisted exercises take weight off, every other one adds). `kg` stays the external
    /// load's size (≥ 0), as openGym logs it. Optional, so older sets and CloudKit records read nil (schema V7).
    public var assistLoad: Bool?
    /// b34 (schema V8): the weight drops hung on this set, oldest first (openGym `drops`, a drop set: the main set
    /// followed by lighter sets with no rest). The set's own `kg` / `reps` stay the main set; drops never change it.
    /// Kilograms; `dropReps` and `dropDone` run in step. A planned drop waits with `dropDone` false.
    public var dropKg: [Double] = []
    public var dropReps: [Int] = []
    public var dropDone: [Bool] = []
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
