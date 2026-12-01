// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Tags may overlap (e.g. a pull-up is a pull and a back exercise).
public enum Movement: String, Codable, Sendable {
    case squat, hipThrust, deadlift, benchOrChestPress, backRowPulldownPullup, splitSquatOrLunge
    case shoulderPressOrLateralRaise, curlOrPushdown, pullupDipPushup, pulling, facePullOrReverseFly, calfRaise
}

/// Primary body region for faction and day conditions.
public enum Region: String, Codable, Sendable { case upper, lower, core, other }

/// Primary loading mechanism.
public enum Equipment: String, Codable, Sendable { case barbell, dumbbell, cable, fixedMachine, bodyweight, other }

/// One completed set, in log order. Rest offset belongs to the start of this set;
/// nil means no measured rest, negative means the set began before expiry.
public struct WorkoutSet: Codable, Sendable {
    public var exerciseID: String
    public var region: Region = .other
    public var equipment: Equipment = .other
    public var movements: Set<Movement> = []
    public var weightKg: Double = 0
    public var reps = 0
    public var rpe: Double?
    public var warmup = false, planned = true, heavy = false, dropSet = false, superset = false
    public var metPlannedTarget = false
    public var matchedPrevious = false, personalRecord = false, progressionReady = false, minimumIncrease = false
    /// b34: kilograms × reps of the drops logged after this set (openGym `extraVolumeOf`); volume only — the set's
    /// own weight and reps stay what records and progression read. Optional so older stored sets decode.
    public var extraVolumeKg: Double?
    public var restOffsetSeconds: Double?
    /// Actual interval between adjacent log entries, including warmups. Nil for unavailable timing.
    public var secondsSincePreviousLog: Double?

    /// Create a completed set with no inferred exercise or history flags.
    public init(exerciseID: String) { self.exerciseID = exerciseID }
}

/// Cardio equipment on a timed segment.
public enum CardioKind: String, Codable, Sendable { case treadmill, stairs, rower, airBike, rope, other }

/// A continuous block of timed exercise. Supply a segment per incline/HR change.
public struct CardioSegment: Codable, Sendable {
    public var minutes: Double
    public var kind: CardioKind = .other
    public var inclinePercent: Double = 0
    public var intervals = false, fast = false, continuousWithPrevious = false
    /// Post-workout HealthKit average for this segment, nil for missing coverage.
    public var healthAverageBPM: Double?
    /// Create a segment of elapsed exercise.
    public init(minutes: Double) { self.minutes = minutes }
}

/// How a workout entered the log.
public enum WorkoutSource: String, Codable, Sendable { case tracked, manualOutdoor, healthImport }

/// Chronological workout facts and personal history supplied by the app.
/// All durations use minutes unless the property specifies seconds or hours.
public struct WorkoutSummary: Codable, Sendable {
    public var start: Date, end: Date, timeZone: TimeZone
    public var sets: [WorkoutSet] = [], cardio: [CardioSegment] = []
    public var completionFraction: Double = 0, streakDays = 0, unwellExit = false
    /// Set when all strength sets are done even if an optional cardio finisher remains.
    public var allPlannedSetsCompleted: Bool?
    public var source: WorkoutSource = .tracked
    public var averageVolumeKg: Double?, averageUpperVolumeKg: Double?, sleepHours: Double?
    public var firstWorkoutAfterShieldDays: Int?, daysSinceShieldBonus: Int?
    public var plannedMinutes: Double?
    public var usedSubstitute = false, outdoorSyncThisWeek = false, strengthCompletedThisWeek = false
    public var lastPlannedWorkoutOfPerfectWeek = false, sharedPlanThisMonth = false
    public var tradedThisMonth = false, postedThisMonth = false, planContainsNote = false,
        headphonesEnabledThroughout = false
    /// Each rapid planned set's share of the plan (e.g. 1/20). For mixed plans
    /// the app can supply an exact filtered fraction from its weighted progress model.
    public var plannedSetFraction: Double = 0
    public var filteredPackCompletion: Double?

    /// Capture local calendar context at workout time for replay after travel.
    public init(start: Date, end: Date, timeZone: TimeZone) {
        self.start = start
        self.end = end
        self.timeZone = timeZone
    }

    var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = timeZone
        return result
    }
    // DECISION: Unqualified per-set triggers count formal sets. #051 explicitly
    // counts all sets on a lower-body day, including warmups.
    var work: [WorkoutSet] { sets.filter { !$0.warmup } }
    var full: Bool { completionFraction >= 1 }
    var minutes: Double { cardio.reduce(0) { $0 + max(0, $1.minutes) } }
    /// Minimum effort for a scored workout.
    public var eligible: Bool { source == .tracked && (work.count >= 6 || minutes >= 10) }

    /// Pack-only progress excludes adjacent logs under twenty seconds.
    public var packProgress: Double {
        if let filteredPackCompletion { return max(0, min(completionFraction, filteredPackCompletion, 1)) }
        let rapid = sets.filter { $0.planned && ($0.secondsSincePreviousLog ?? 20) < 20 }.count
        guard rapid > 0 else { return max(0, min(1, completionFraction)) }
        // DECISION: For a set-only plan the completed planned count gives the weight
        // of each set. A mixed plan supplies its own filtered progress.
        let completed = sets.filter(\.planned).count
        let weight = plannedSetFraction > 0 ? plannedSetFraction : completionFraction / Double(completed)
        return max(0, min(1, completionFraction - Double(rapid) * weight))
    }
}
