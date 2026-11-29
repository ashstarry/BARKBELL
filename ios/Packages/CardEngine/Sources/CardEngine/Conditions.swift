// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Select sets by intersecting these fields. Within a list, any listed value matches.
/// Counts default to formal sets; includeWarmups opts into all completed sets.
public struct SetFilter: Decodable, Sendable {
    public var region: Region?
    public var equipment: [Equipment]?
    public var movements: [Movement]?
    public var planned, heavy, superset, dropSet, personalRecord, minimumIncrease, progressionReady: Bool?
    public var minimumReps, maximumReps: Int?
    public var includeWarmups: Bool?

    func matches(_ set: WorkoutSet) -> Bool {
        if set.warmup && includeWarmups != true { return false }
        if let region, set.region != region { return false }
        if let equipment, !equipment.contains(set.equipment) { return false }
        if let movements, set.movements.isDisjoint(with: movements) { return false }
        let flags = [
            (planned, set.planned), (heavy, set.heavy), (superset, set.superset),
            (dropSet, set.dropSet), (personalRecord, set.personalRecord),
            (minimumIncrease, set.minimumIncrease), (progressionReady, set.progressionReady),
        ]
        return flags.allSatisfy { $0.0 == nil || $0.0 == $0.1 }
            && set.reps >= (minimumReps ?? 0) && set.reps <= (maximumReps ?? Int.max)
    }
}

/// One alternative when selecting cardio minutes. HR bounds require measured
/// post-workout HealthKit coverage. Each qualifying minute is counted only once.
public struct SegmentFilter: Decodable, Sendable {
    public var kinds: [CardioKind]?
    public var minimumIncline, minimumBPM, maximumBPM: Double?
    public var uphill, intervals, fast: Bool?

    func matches(_ segment: CardioSegment) -> Bool {
        if let kinds, !kinds.contains(segment.kind) { return false }
        if let minimumIncline, segment.inclinePercent < minimumIncline { return false }
        if uphill == true && segment.inclinePercent <= 0 { return false }
        if let intervals, intervals != segment.intervals { return false }
        if let fast, fast != segment.fast { return false }
        if minimumBPM != nil || maximumBPM != nil {
            guard let bpm = segment.healthAverageBPM,
                bpm >= (minimumBPM ?? 0), bpm <= (maximumBPM ?? .infinity)
            else { return false }
        }
        return true
    }
}

/// Atomic current-session or historical facts. Nil history fails evidence checks.
public enum WorkoutFact: String, Decodable, Sendable {
    case always, full, allPlannedSets, streakDays, punctual, zeroOvertime, firstThreeClean, volumeSteps,
        upperAboveAverage
    case startMinute, endMinute, endWeekday, durationPercent, warmThenTarget, sleepHours
    case firstWorkoutAfterShieldDays, daysSinceShieldBonus, usedSubstitute, outdoorSyncThisWeek
    case strengthCompletedThisWeek, perfectWeekEnd, sharedPlan, traded, posted, note, headphones
}

/// Closed measurement language used by catalogue entries and faction rules.
public enum Metric: Decodable, Sendable {
    case fact(kind: WorkoutFact)
    case sets(matching: SetFilter)
    case distinctExercises(matching: SetFilter)
    case trailingWorkSets(matching: SetFilter)
    case cardioMinutes(anyOf: [SegmentFilter])
    case continuousCardioMinutes(anyOf: [SegmentFilter])

    static var lowerSets: Self { .sets(matching: SetFilter(region: .lower)) }
    static var upperSets: Self { .sets(matching: SetFilter(region: .upper)) }
    static var records: Self { .sets(matching: SetFilter(personalRecord: true)) }
}

/// Inclusive range (or strict lower bound) with optional additional requirements
/// and alternatives. The primary metric supplies the units for scaled effects.
public struct Condition: Decodable, Sendable {
    public let metric: Metric, minimum: Double
    public var maximum: Double?
    public var strictMinimum: Bool?
    public var all, any: [Condition]?

    func check(_ workout: WorkoutSummary) -> ConditionCheck {
        let observed = workout.measure(metric)
        let required = all?.map { $0.check(workout) } ?? []
        let alternatives = any?.map { $0.check(workout) } ?? []
        let inRange =
            observed.map {
                (strictMinimum == true ? $0 > minimum : $0 >= minimum) && $0 <= (maximum ?? .infinity)
            } ?? false
        return ConditionCheck(
            condition: self, observed: observed, withinRange: inRange,
            required: required, alternatives: alternatives)
    }
}

/// Complete predicate trace, including missing evidence and failed compound clauses.
public struct ConditionCheck: Sendable {
    public let condition: Condition, observed: Double?, withinRange: Bool
    public let required, alternatives: [ConditionCheck]
    public var matched: Bool {
        withinRange && required.allSatisfy(\.matched)
            && (alternatives.isEmpty || alternatives.contains(where: \.matched))
    }
}
