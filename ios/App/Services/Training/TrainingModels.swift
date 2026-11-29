// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import OpenGymCore

struct TrainingSetup: Codable, Equatable {
    var coachID = "mack", tier = "drill", languageCode = "en-US", addressMode = "neutral",
        venue = "gym"
    var experience = "beginner", cardioPreference = "little", goal = "build", weightUnit = UserProfile.defaultWeightUnit(region: .current)
    var focusAreas: [String] = [], equipment: [String] = [], machineKinds: [String] = []
    var trainingDays = [1, 3, 5], hasCardioEquipment = true, pactSigned = false
    var sex: String?, bodyweightKg: Double?, skippedSteps = 0
}

enum TrainingExit: String { case completed, abandoned, unwell, automatic }
enum TrainingLogResult {
    case typo([TypoWarning])
    case saved
}
enum TrainingError: Error {
    case incompleteSetup, noProfile, missingSession, unknownExercise, missingRow, invalidInput,
        unavailable
}

struct TrainingDay: Identifiable {
    var id: Date { date }
    let date: Date, name: String, exercises: [TrainingMove], cardioMinutes: Int, routineID: UUID?
}
struct TrainingMove: Identifiable, Codable {
    let id: String
    let sets, reps: Int
    let kg: Double
    let timed: Bool
    var baselineKg: Double? = nil
}
struct TrainingSessionView: Identifiable {
    let id: UUID, name: String, startedAt: Date, entries: [TrainingEntryView],
        current: TrainingEntryView?
    let restDeadline: Date?, lastLoggedAt: Date?, forgottenDeadline: Date?
    let progress: Double, lockedPacks: Bool, milestones: [PackReason], deckLocked: Bool
    let cardioMinutes: Int, suggestedCardio: String, cardioStartedAt: Date?, cardioDone: Bool
    let cardioElapsedSeconds: Int, cardioPaused: Bool, score: ScoreBreakdown?
    let cardioSpeedKPH: Double?, cardioIncline: Double?, cardioResistance: Int?,
        cardioGoalSeconds: Int
    var cardsGained: Int = 0
    let cardioContinuesPrevious: Bool
    /// The row `undoLastSet()` would take back right now (latest logged, warm-ups included), or nil.
    var undoableSetID: UUID? = nil
    /// TASK-027: when the current pause began (nil: not paused) and the seconds of the workout's earlier pauses.
    var pausedAt: Date? = nil
    var pausedSeconds: TimeInterval = 0
    /// TASK-027: the set that comes next (the one the white part of the clock times), nil when every set is in.
    var nextSet: TrainingNextSet? = nil
    /// TASK-030: while no set of the workout is logged (and one is open), when the first set's window began, paused
    /// time added back, so the clock is paper white from here for `nextSet.seconds` and then counts "+m:ss" up, never
    /// yellow or red (`WorkoutClockPhase.at(… forgiving: true)`). Nil from the first logged set on.
    var firstSetFrom: Date? = nil
    /// Device report 2026-11-29: after GO (on the phone or the wrist) with no rest running and a set open, when that
    /// set's window began (`TrainingRuntime.setFrom`): the clock is paper white from here for `nextSet.seconds`, then
    /// yellow and red like after a rest (`WorkoutClockPhase.at(now, restEnd: setFrom, …)`). Nil otherwise.
    var setFrom: Date? = nil

    /// Seconds the workout has been running at `now`, paused time left out (the logger's header clock).
    func activeSeconds(at now: Date) -> TimeInterval {
        max(0, now.timeIntervalSince(startedAt) - pausedSeconds - (pausedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0))
    }
}

/// TASK-027: the next open set and how long it should take (`SetLength`).
struct TrainingNextSet: Equatable {
    let entryID: UUID, rowID: UUID
    /// Its place among the exercise's warm-ups or working sets ("SET 3 OF 4").
    let index: Int, total: Int
    let warmup: Bool
    /// The time this set should take, in seconds (60…240).
    let seconds: Int
}

/// TASK-027: one finished pause of a live workout.
struct WorkoutPause: Codable, Equatable {
    var start: Date
    var end: Date
}
struct TrainingEntryView: Identifiable {
    let id: UUID, exerciseID: String, note: String, rows: [TrainingSetView]
    let targetKg: Double, targetReps: Int, previousKg: Double?, previousReps: Int?, timed: Bool
}
struct TrainingSetView: Identifiable {
    let id: UUID, kg: Double, reps: Int, isWarmup: Bool, isFailed: Bool, completedAt: Date?,
        isPR: Bool
    let previousKg: Double?, previousReps: Int?
    /// Filled in from the plan when the workout was ended (never true while the workout is live).
    var isFilledFromPlan: Bool = false
    /// Added by the user during the workout (not part of the plan: "all sets done" never logs it).
    var isAdded: Bool = false
}

/// What ending the live workout right now would do. Computed without side effects by
/// `TrainingStore.finishPreview()`; `finish(.completed)` at the same instant does exactly this.
struct FinishPreview: Equatable {
    /// Working sets in the plan (warm-ups and added sets excluded).
    let planned: Int
    /// Planned working sets the user logged (failed sets included).
    let logged: Int
    /// Open planned working sets that ending now fills from the plan (120 s of session time each).
    let filled: Int
    /// `logged + filled`.
    let counted: Int
    /// Fraction of the plan done after the fill, 0...1 (strength sets plus the optional cardio finisher).
    let completionFraction: Double
    /// Cards the workout pack would hold, 0–3 (0: no workout pack).
    let cards: Int
    /// Cards were shown during the workout but ending now pays no workout pack (ended below 60 %).
    let voidPack: Bool
    /// The workout meets the minimum effort (6 working sets or 10 cardio minutes, filled sets included).
    let valid: Bool
}
struct TrainingTrendPoint: Identifiable { let id: UUID, date: Date, kg: Double }

struct TrainingProgramData: Codable, Equatable {
    var rotation: [Int: UUID] = [:]
    var timedSlots: Set<UUID> = []
    var skippedAt: Date?, remaining = 0, goal = "build"
    var fitSignature: String?, latestFinished: UUID?
    var notes: [String: String] = [:]
    // TASK-012. Every field below is optional so programme journals saved before it still decode.
    /// Weekly training days with the day each set took effect (a new plan: that day; `setTrainingDays`: next week).
    var trainingDaysChanges: [TrainingDaysChange]?
    /// The missed-day shift setting with the day each value took effect.
    var shiftChanges: [ShiftSettingChange]?
    /// Every Rest Shield ever raised (the allowance and past shield days need the history).
    var shields: [ShieldPeriod]?
    /// Sessions the user moved inside their week.
    var moves: [SessionMove]?
    /// Calendar rows this service inserted for a session sitting away from its own day: row id → origin day.
    var placedRows: [UUID: Date]?
    /// The rotation for the weekly days that take effect on `nextRotationFrom` (`setTrainingDays`).
    var nextRotation: [Int: UUID]?, nextRotationFrom: Date?
    /// Last time the plan share sheet was opened (card #040).
    var planSharedAt: Date?
    /// Day of the last unwell exit, and whether its shield offer was dismissed.
    var unwellOfferDay: Date?, shieldOfferDismissed: Bool?
    /// Last ended month already checked for the month reward at `refreshDay` (first day of that month).
    var monthCheckedThrough: Date?
    /// WATCH-002: receipts of watch commands answered while no workout journal existed (no workout today).
    var watchIdle: WatchIdleLedger?
    /// FIXLIST-001: the user's pound plate denominations (heaviest first). Nil = the standard pound rack
    /// (`TrainingStore.defaultPoundPlates`); the kilogram set stays on `UserProfile.plateSizesKg`.
    var plateSizesLb: [Double]?
    /// FIXLIST-002: days the user chose to rest (local day starts, ascending). Reason-free on purpose: the programme
    /// journal syncs, and why the day was excused (a short night, from Apple Health) stays in the device's sleep
    /// diary. Other devices treat these days as excused like this one does.
    var excusedDays: [Date]?
    /// TASK-022: finished workouts the user deleted (upper-case UUID strings). A tombstone the gym merge honours, so an
    /// older copy of the workout (another device, a safety copy) never brings it back (`ProgramJournalMerge`).
    var deletedWorkouts: [String]?
    /// TASK-022: workout id (upper-case UUID string) → its latest edit: when, and the content signature right after
    /// it (`GymMerge.workoutSignature`), so the merge keeps the edited copy over an older one.
    var workoutEdits: [String: WorkoutEditMark]?
}

/// TASK-022: the mark a past workout's edit leaves in the programme journal.
struct WorkoutEditMark: Codable, Equatable {
    var at: Date
    var signature: String
}
struct TrainingRuntime: Codable {
    var cursor: UUID?
    var targets: [UUID: TrainingMove] = [:]
    var history: [String: TrainingPrevious] = [:]
    var restDeadline: Date?, lastLoggedAt: Date?, nextRestOffset: Double?
    var measuredRest: [UUID: Double] = [:]
    var holdSeconds: [UUID: Int]?
    var previousBests: [String: TrainingPrevious]?
    var previousRows: [UUID: TrainingPrevious]?
    var addedRows: Set<UUID> = [], swappedEntries: Set<UUID> = []
    var cardioMinutes = 0, cardioKind = "inclineWalk", cardioStartedAt: Date?, cardioBegan = false
    var cardioSeconds = 0, cardioDone = false, lastActivity: Date?, planID: UUID?
    var cardioSpeedKPH: Double?, cardioIncline: Double?, cardioResistance: Int?,
        cardioGoalSeconds: Int?
    var cardioPersistedSeconds: Int?, continueNextSegment: Bool?, continuousSegments: Set<UUID>?
    var banked: [PackReason] = []
    /// Cardio seconds recorded when each row was logged; the fill subtracts cardio after the last log.
    var cardioAtLog: [UUID: Int]?
    /// Set when the workout ends: whether it counts as a streak day (TASK-010's rule; unwell exits included).
    /// Nil for workouts ended before TASK-012 (the ledger then reads the stored outcome).
    var streakDay: Bool?
    /// A headphone or Bluetooth audio output was seen while the workout ran (card #058).
    var headphonesSeen: Bool?
    /// The workout completed the last session of a week without a missed day (card #039).
    var perfectWeekEnd: Bool?
    /// WATCH-002: the watch's view of this workout (ids, revision, receipts, rest identity…). Optional, so journals
    /// saved before it still decode; written in the same save as every change of the workout.
    var watch: WatchLedger?
    /// TASK-027: the pause key. When the current pause began (nil: not paused).
    var pausedAt: Date?
    /// TASK-027: every finished pause, so the workout's length, Apple Health and the score leave paused time out.
    var pauses: [WorkoutPause]?
    /// TASK-027: the rows the last "all sets done" logged; the undo takes them back together. Cleared by any other
    /// log or undo.
    var batch: [UUID]?
    /// TASK-030: when the first set's window last restarted while nothing was logged (another exercise picked, the
    /// clock tapped, an undo back to nothing); nil: the workout's start.
    var firstSetFrom: Date?
    /// Device report 2026-11-29: when GO began the next set (the clock tapped, the lock screen's GO, the wrist's GO NOW):
    /// that set's window runs from here, white and then yellow and red, exactly as after a rest that ran out. Nil while
    /// a rest runs and from the next log or undo on.
    var setFrom: Date?

    /// Seconds paused between `start` and `end` (finished pauses, and the open one up to `end`).
    func pausedSeconds(from start: Date, to end: Date) -> TimeInterval {
        pauseIntervals(from: start, to: end).reduce(0) { $0 + $1.duration }
    }

    /// The pauses inside `start…end`, clipped to it, in order (the open pause runs to `end`).
    func pauseIntervals(from start: Date, to end: Date) -> [DateInterval] {
        var spans = pauses ?? []
        if let pausedAt { spans.append(WorkoutPause(start: pausedAt, end: end)) }
        return spans.compactMap { span in
            let a = max(start, span.start), b = min(end, span.end)
            return b > a ? DateInterval(start: a, end: b) : nil
        }
    }

    /// Old active journals may still have a reason for each card milestone.
    var currentPackReasons: [PackReason] {
        var result: [PackReason] = []
        for reason in banked {
            let packReason: PackReason = [.quarter, .sixtyPercent, .complete].contains(reason) ? .workout : reason
            if !result.contains(packReason) { result.append(packReason) }
        }
        return result
    }
}
struct TrainingPrevious: Codable { let kg: Double, reps: Int }

// MARK: TASK-012 — what the screens read

/// The Rest Shield as the screens show it (`TrainingStore.shieldStatus`).
struct ShieldStatus: Equatable {
    /// A shield is raised and not lowered (it may still be today's last day).
    var isUp: Bool
    /// The last day under the current shield (start of day); nil when none covers today.
    var lastDay: Date?
    /// Shield days still allowed this calendar month (10 minus days under a shield this month).
    var daysLeftThisMonth: Int
    /// What raising 3 or 7 days would really do now (`granted` days, or a `refusal`).
    var raise3: ShieldGrant
    var raise7: ShieldGrant
    /// After an unwell exit today, while no shield is up and a raise is possible: offer the shield.
    var offerAfterUnwell: Bool

    static let none = ShieldStatus(
        isUp: false, lastDay: nil, daysLeftThisMonth: ShieldRules.monthlyLimit,
        raise3: ShieldGrant(requested: 3, granted: 0, through: nil, refusal: .allowanceSpent),
        raise7: ShieldGrant(requested: 7, granted: 0, through: nil, refusal: .allowanceSpent), offerAfterUnwell: false)
}

/// A day on the Plan strip: the ledger's kind, or `upcoming` for a day after today.
enum PlanDayKind: String, Equatable {
    case trained, unwell, sleepRest, rest, shield, madeUp, pending, missed, upcoming
    init(_ kind: DayKind) { self = PlanDayKind(rawValue: kind.rawValue) ?? .rest }
}

/// The session sitting on a day of the current week.
struct PlanSession: Equatable {
    /// The routine (nil when the calendar has no routine for it).
    let routineID: UUID?
    /// The routine's stored name (localize with `TrainingCopy.plan(_:)`).
    let name: String
    /// The template day it came from.
    let origin: Date
    /// The missed day this session makes up (it must be done on its day), if any.
    let makeUpOf: Date?
}

/// One day of `TrainingStore.planWeek(containing:)`.
struct PlanWeekDay: Identifiable, Equatable {
    var id: Date { date }
    /// Start of the day.
    let date: Date
    let isToday: Bool
    let kind: PlanDayKind
    let session: PlanSession?
    /// The session can be dragged (it has at least one day it may go to).
    var canDrag: Bool { !targets.isEmpty }
    /// The days the session may move to (empty without a session or in another week than today's).
    let targets: [Date]
}

/// Seven days of the training week (Sunday first, as the Plan strip draws it).
struct PlanWeek: Equatable {
    let start: Date
    let days: [PlanWeekDay]
    /// Template days whose session was pushed past the week's end (dropped, not a miss).
    let cancelled: [Date]
}

/// Why `setTrainingDays(_:)` was refused.
enum TrainingDaysRefusal: Error, Equatable {
    /// Changing how many days a week needs a new plan (the setup flow); the plan has `current` days.
    case differentCount(current: Int)
    /// A day outside 1…7 or a repeated day.
    case invalidDays
    case noPlan
}

/// A body-weight day for the chart (the last entry of that day).
struct BodyWeightPoint: Identifiable, Equatable {
    var id: Date { day }
    let day: Date
    let kg: Double
}

/// One stored body-weight entry, for a list with delete.
struct BodyWeightEntryView: Identifiable, Equatable {
    let id: UUID
    let measuredAt: Date
    let kg: Double
}

/// `TrainingStore.bodyWeightTrend()`.
struct BodyWeightTrend: Equatable {
    /// Mean of the daily values in the last 7 days (today included) that have one; nil without any.
    let averageKg: Double?
    /// `averageKg` minus the same mean over the 7 days before; nil without data in either window.
    let changeKg: Double?
    /// Daily values of the last 30 days, oldest first.
    let points: [BodyWeightPoint]
    /// The most recent entry (what suggested loads use).
    let latestKg: Double?
}
