// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftData

// Backup keys are stable across Swift property renames. Parent IDs rebuild both ends of each inverse.

extension UserProfile: BackupModel {
    static let backupFields: [BackupField<UserProfile>] = [
        .init("id", \.id),
        .init("coachID", \.coachID),
        .init("tier", \.tier),
        .init("languageCode", \.languageCode),
        .init("addressMode", \.addressMode),
        .init("weightUnit", \.weightUnit),
        .init("distanceUnit", \.distanceUnit),
        .init("pactSignedAt", \.pactSignedAt),
        .init("venue", \.venue),
        .init("experience", \.experience),
        .init("focusAreas", \.focusAreas),
        .init("equipment", \.equipment),
        .init("machineKinds", \.machineKinds),
        .init("hasCardioEquipment", \.hasCardioEquipment),
        .init("usedCardioKinds", \.usedCardioKinds),
        .init("trainingDays", \.trainingDays),
        .init("cardioPreference", \.cardioPreference),
        .init("restSeconds", \.restSeconds),
        .init("barKg", \.barKg),
        .init("plateSizesKg", \.plateSizesKg),
        .init("rescheduleMissed", \.rescheduleMissed),
        .init("voiceEnabled", \.voiceEnabled),
        .init("wishCardNumber", \.wishCardNumber),
        .init("wishPacksOpened", \.wishPacksOpened),
    ]
}

extension Routine: BackupModel {
    static let backupFields: [BackupField<Routine>] = [
        .init("id", \.id),
        .init("name", \.name),
        .init("finisherMinutes", \.finisherMinutes),
    ]
}

extension RoutineExercise: BackupModel {
    static let backupFields: [BackupField<RoutineExercise>] = [
        .init("id", \.id),
        .init("exerciseID", \.exerciseID),
        .init("position", \.position),
        .init("targetSets", \.targetSets),
        .init("targetReps", \.targetReps),
        .init("targetKg", \.targetKg),
        .init("supersetGroup", \.supersetGroup, missing: nil),
        .init("supersetName", \.supersetName, missing: nil),
        .init("supersetRestSeconds", \.supersetRestSeconds, missing: 0),
        .init("supersetGapSeconds", \.supersetGapSeconds, missing: 0),
        .init("finisherDrops", \.finisherDrops, missing: 0),
        .init("finisherDropPercent", \.finisherDropPercent, missing: 20),
    ]
    static let backupLinks: [BackupLink<RoutineExercise>] = [
        .init("routineID", \.routine),
    ]
}

extension PlannedWorkout: BackupModel {
    static let backupFields: [BackupField<PlannedWorkout>] = [
        .init("id", \.id),
        .init("day", \.day),
        .init("status", \.status),
        .init("workoutID", \.workoutID),
    ]
    static let backupLinks: [BackupLink<PlannedWorkout>] = [
        .init("routineID", \.routine),
    ]
}

extension WorkoutSession: BackupModel {
    static let backupFields: [BackupField<WorkoutSession>] = [
        .init("id", \.id),
        .init("name", \.name),
        .init("routineID", \.routineID),
        .init("startedAt", \.startedAt),
        .init("endedAt", \.endedAt),
        .init("outcome", \.outcome),
        .init("completionFraction", \.completionFraction),
        .init("score", \.score),
        .init("lockedCardNumbers", \.lockedCardNumbers),
        .init("lockedCardStars", \.lockedCardStars),
    ]
}

extension ExerciseEntry: BackupModel {
    static let backupFields: [BackupField<ExerciseEntry>] = [
        .init("id", \.id),
        .init("exerciseID", \.exerciseID),
        .init("position", \.position),
        .init("note", \.note),
        .init("supersetGroup", \.supersetGroup, missing: nil),
        .init("supersetName", \.supersetName, missing: nil),
        .init("supersetRestSeconds", \.supersetRestSeconds, missing: 0),
        .init("supersetGapSeconds", \.supersetGapSeconds, missing: 0),
        .init("finisherDrops", \.finisherDrops, missing: 0),
        .init("finisherDropPercent", \.finisherDropPercent, missing: 20),
    ]
    static let backupLinks: [BackupLink<ExerciseEntry>] = [
        .init("workoutID", \.workout),
    ]
}

extension SetEntry: BackupModel {
    static let backupFields: [BackupField<SetEntry>] = [
        .init("id", \.id),
        .init("position", \.position),
        .init("kg", \.kg),
        .init("reps", \.reps),
        .init("rpe", \.rpe),
        .init("isWarmup", \.isWarmup),
        .init("isFailed", \.isFailed),
        .init("isPR", \.isPR),
        .init("completedAt", \.completedAt),
        .init("isFilledFromPlan", \.isFilledFromPlan, missing: false),
        .init("assistLoad", \.assistLoad, missing: nil),
        .init("dropKg", \.dropKg, missing: []),
        .init("dropReps", \.dropReps, missing: []),
        .init("dropDone", \.dropDone, missing: []),
    ]
    static let backupLinks: [BackupLink<SetEntry>] = [
        .init("exerciseID", \.exercise),
    ]
}

extension CardioSegment: BackupModel {
    static let backupFields: [BackupField<CardioSegment>] = [
        .init("id", \.id),
        .init("position", \.position),
        .init("exerciseID", \.exerciseID),
        .init("kind", \.kind),
        .init("durationSeconds", \.durationSeconds),
        .init("distanceMeters", \.distanceMeters),
        .init("speedKPH", \.speedKPH),
        .init("inclinePercent", \.inclinePercent),
        .init("resistance", \.resistance),
    ]
    static let backupLinks: [BackupLink<CardioSegment>] = [
        .init("workoutID", \.workout),
    ]
}

extension BodyweightEntry: BackupModel {
    static let backupFields: [BackupField<BodyweightEntry>] = [
        .init("id", \.id),
        .init("measuredAt", \.measuredAt),
        .init("kg", \.kg),
        .init("source", \.source),
    ]
}

extension BodyMeasurement: BackupModel {
    static let backupFields: [BackupField<BodyMeasurement>] = [
        .init("id", \.id),
        .init("kind", \.kind),
        .init("value", \.value),
        .init("measuredAt", \.measuredAt),
        .init("source", \.source),
    ]
}

extension HealthObservation: BackupModel {
    static let backupFields: [BackupField<HealthObservation>] = [
        .init("id", \.id),
        .init("sampleID", \.sampleID),
        .init("workoutID", \.workoutID),
        .init("kind", \.kind),
        .init("value", \.value),
        .init("unit", \.unit),
        .init("startedAt", \.startedAt),
        .init("endedAt", \.endedAt),
    ]
}

extension BodyCalibration: BackupModel {
    static let backupFields: [BackupField<BodyCalibration>] = [
        .init("id", \.id),
        .init("sex", \.sex),
    ]
}

extension CardOwnership: BackupModel {
    static let backupFields: [BackupField<CardOwnership>] = [
        .init("id", \.id),
        .init("cardNumber", \.cardNumber),
        .init("copies", \.copies),
        .init("foilCopies", \.foilCopies),
        .init("hasEverOwnedFoil", \.hasEverOwnedFoil),
    ]
}

extension DeckSlot: BackupModel {
    static let backupFields: [BackupField<DeckSlot>] = [
        .init("id", \.id),
        .init("position", \.position),
        .init("cardNumber", \.cardNumber),
    ]
}

extension CardPack: BackupModel {
    static let backupFields: [BackupField<CardPack>] = [
        .init("id", \.id),
        .init("kind", \.kind),
        .init("state", \.state),
        .init("source", \.source),
        .init("workoutID", \.workoutID),
        .init("eligibleTraits", \.eligibleTraits),
        .init("earnedAt", \.earnedAt),
        .init("openedAt", \.openedAt),
    ]
}

extension WeeklyScore: BackupModel {
    static let backupFields: [BackupField<WeeklyScore>] = [
        .init("id", \.id),
        .init("weekStart", \.weekStart),
        .init("points", \.points),
        .init("rewardClaimed", \.rewardClaimed),
    ]
}

extension StreakState: BackupModel {
    static let backupFields: [BackupField<StreakState>] = [
        .init("id", \.id),
        .init("currentDays", \.currentDays),
        .init("longestDays", \.longestDays),
        .init("lastEvaluatedDay", \.lastEvaluatedDay),
        .init("shieldFrom", \.shieldFrom),
        .init("shieldUntil", \.shieldUntil),
    ]
}

extension CoachHistory: BackupModel {
    static let backupFields: [BackupField<CoachHistory>] = [
        .init("id", \.id),
        .init("coachID", \.coachID),
        .init("languageCode", \.languageCode),
        .init("payload", \.payload),
        .init("updatedAt", \.updatedAt),
    ]
}

extension TradeRecord: BackupModel {
    static let backupFields: [BackupField<TradeRecord>] = [
        .init("id", \.id),
        .init("offerCode", \.offerCode),
        .init("offeredCardNumber", \.offeredCardNumber),
        .init("wantedCardNumber", \.wantedCardNumber),
        .init("offeredFoil", \.offeredFoil),
        .init("wantedFoil", \.wantedFoil),
        .init("role", \.role),
        .init("state", \.state),
        .init("createdAt", \.createdAt),
        .init("expiresAt", \.expiresAt),
        .init("inventoryAppliedAt", \.inventoryAppliedAt),
    ]
}

extension CardRewardJournal: BackupModel {
    static let backupFields: [BackupField<CardRewardJournal>] = [.init("id", \.id), .init("payload", \.payload)]
}

extension CardSettlementReceipt: BackupModel {
    static let backupFields: [BackupField<CardSettlementReceipt>] = [.init("id", \.id), .init("payload", \.payload)]
}

extension CardPackReceipt: BackupModel {
    static let backupFields: [BackupField<CardPackReceipt>] = [
        .init("id", \.id), .init("position", \.position), .init("sealed", \.sealed), .init("opened", \.opened)
    ]
}

let legacyBackupTables: [BackupTable] = [
    .init("userProfile", UserProfile.self),
    .init("routine", Routine.self),
    .init("routineExercise", RoutineExercise.self),
    .init("plannedWorkout", PlannedWorkout.self),
    .init("workoutSession", WorkoutSession.self),
    .init("exerciseEntry", ExerciseEntry.self),
    .init("setEntry", SetEntry.self),
    .init("cardioSegment", CardioSegment.self),
    .init("bodyweightEntry", BodyweightEntry.self),
    .init("healthObservation", HealthObservation.self),
    .init("bodyCalibration", BodyCalibration.self),
    .init("cardOwnership", CardOwnership.self),
    .init("deckSlot", DeckSlot.self),
    .init("cardPack", CardPack.self),
    .init("weeklyScore", WeeklyScore.self),
    .init("streakState", StreakState.self),
    .init("coachHistory", CoachHistory.self),
    .init("tradeRecord", TradeRecord.self),
]


let cardBackupTables: [BackupTable] = legacyBackupTables + [
    .init("cardRewardJournal", CardRewardJournal.self),
    .init("cardSettlementReceipt", CardSettlementReceipt.self),
    .init("cardPackReceipt", CardPackReceipt.self)
]


extension TrainingProgramJournal: BackupModel {
    static let backupFields: [BackupField<TrainingProgramJournal>] = [.init("id", \.id), .init("payload", \.payload)]
}

extension ActiveTrainingJournal: BackupModel {
    static let backupFields: [BackupField<ActiveTrainingJournal>] = [.init("id", \.id), .init("payload", \.payload)]
}

let journalBackupTables: [BackupTable] = cardBackupTables + [
    .init("trainingProgramJournal", TrainingProgramJournal.self), .init("activeTrainingJournal", ActiveTrainingJournal.self)
]

extension ImportBatchRecord: BackupModel {
    static let backupFields: [BackupField<ImportBatchRecord>] = [
        .init("id", \.id),
        .init("source", \.source),
        .init("layout", \.layout),
        .init("fileName", \.fileName),
        .init("importedAt", \.importedAt),
        .init("workoutCount", \.workoutCount),
        .init("setCount", \.setCount),
        .init("firstWorkoutAt", \.firstWorkoutAt),
        .init("lastWorkoutAt", \.lastWorkoutAt),
        .init("payload", \.payload),
    ]
}

/// Format 4 adds history-import batches.
let importBackupTables: [BackupTable] = journalBackupTables + [.init("importBatchRecord", ImportBatchRecord.self)]

/// Format 5 (b29) adds height and body-fat measurements (and `SetEntry.assistLoad`, read as nil when missing).
/// Format 6 (b34) has the same tables; it adds superset and finisher fields to routine moves and workout movements and
/// drops to sets (all read as "none" when missing, so every older format still restores).
let backupTables: [BackupTable] = importBackupTables + [.init("bodyMeasurement", BodyMeasurement.self)]
