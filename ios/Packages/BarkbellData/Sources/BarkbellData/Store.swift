// SPDX-License-Identifier: AGPL-3.0-only
import CoreData
import Foundation
import SwiftData

/// Initial schema, retained for migration of early databases.
public enum BarkbellSchemaV1: VersionedSchema {
    /// Identifies the first schema on disk.
    public static let versionIdentifier = Schema.Version(1, 0, 0)
    /// All persistent model types understood by the first schema.
    public static var models: [any PersistentModel.Type] {
        BarkbellSchemaV2.commonModels + [CoachHistory.self]
    }

    /// Earlier shuffle history, before the optional persistence timestamp.
    @Model
    public final class CoachHistory {
        public var id: UUID = UUID()
        public var coachID: String = "mack"
        public var languageCode: String = "en-US"
        public var payload: Data = Data()

        /// Creates an unsaved v1 record.
        public init() {}
    }
}

/// Current schema for both training and local health stores.
public enum BarkbellSchemaV2: VersionedSchema {
    /// Identifies the schema that adds the optional coach history timestamp.
    public static let versionIdentifier = Schema.Version(1, 1, 0)
    static let healthModels: [any PersistentModel.Type] = [BodyweightEntry.self, HealthObservation.self, BodyCalibration.self]
    /// The shared training models with the given generation of the workout graph and of the plan graph (routines,
    /// their moves and planned days). Schemas 1–7 store the frozen v7 plan graph (`BarkbellSchemaV7.planModels`).
    static func sharedTrainingModels(
        _ workouts: [any PersistentModel.Type], plan: [any PersistentModel.Type] = BarkbellSchemaV7.planModels
    ) -> [any PersistentModel.Type] {
        [UserProfile.self] + plan + workouts
            + [CardOwnership.self, DeckSlot.self, CardPack.self, WeeklyScore.self, StreakState.self, TradeRecord.self]
    }
    /// Schemas 1–4 store the frozen v4 workout graph.
    static let sharedTrainingModels: [any PersistentModel.Type] = sharedTrainingModels(BarkbellSchemaV4.workoutModels)
    static var commonModels: [any PersistentModel.Type] { sharedTrainingModels + healthModels }
    static var trainingModels: [any PersistentModel.Type] { sharedTrainingModels + [CoachHistory.self] }

    /// All current persisted types.
    public static var models: [any PersistentModel.Type] { trainingModels + healthModels }
}

/// Adds independent card journals while leaving every existing model and historical schema frozen.
public enum BarkbellSchemaV3: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 2, 0)
    static var trainingModels: [any PersistentModel.Type] {
        BarkbellSchemaV2.trainingModels + [CardRewardJournal.self, CardSettlementReceipt.self, CardPackReceipt.self]
    }
    public static var models: [any PersistentModel.Type] { trainingModels + BarkbellSchemaV2.healthModels }
}

/// Adds programme rotation and durable active logger state, retaining the three previous schemas untouched.
public enum BarkbellSchemaV4: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 3, 0)
    static var trainingModels: [any PersistentModel.Type] {
        BarkbellSchemaV3.trainingModels + [TrainingProgramJournal.self, ActiveTrainingJournal.self]
    }
    public static var models: [any PersistentModel.Type] { trainingModels + BarkbellSchemaV2.healthModels }

    /// The workout graph as stored by schemas 1–4 (before `SetEntry.isFilledFromPlan`). Frozen: never edit.
    /// Versions 1–4 shared the live classes, so this copy reproduces their on-disk model exactly.
    static let workoutModels: [any PersistentModel.Type] = [
        WorkoutSession.self, ExerciseEntry.self, SetEntry.self, CardioSegment.self,
    ]

    /// Frozen v4 workout record.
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

        /// Creates an unsaved v4 record.
        public init() {}
    }

    /// Frozen v4 movement record.
    @Model
    public final class ExerciseEntry {
        public var id: UUID = UUID()
        public var exerciseID: String = ""
        public var position: Int = 0
        public var note: String = ""
        @Relationship(deleteRule: .cascade, inverse: \SetEntry.exercise)
        public var sets: [SetEntry]?
        public var workout: WorkoutSession?

        /// Creates an unsaved v4 record.
        public init() {}
    }

    /// Frozen v4 set record, without the "filled from the plan" flag.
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
        public var exercise: ExerciseEntry?

        /// Creates an unsaved v4 record.
        public init() {}
    }

    /// Frozen v4 cardio record.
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

        /// Creates an unsaved v4 record.
        public init() {}
    }
}

/// Adds `SetEntry.isFilledFromPlan` (rulebook §5.4). Every other model is unchanged.
public enum BarkbellSchemaV5: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 4, 0)
    /// The workout graph as stored by schemas 5–6 (with `SetEntry.isFilledFromPlan`, before `SetEntry.assistLoad`).
    /// Frozen: never edit. Versions 5 and 6 shared the live classes, so this copy reproduces their on-disk model exactly.
    static let workoutModels: [any PersistentModel.Type] = [
        WorkoutSession.self, ExerciseEntry.self, SetEntry.self, CardioSegment.self,
    ]

    /// Frozen v5–v6 workout record.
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

        /// Creates an unsaved v5 record.
        public init() {}
    }

    /// Frozen v5–v6 movement record.
    @Model
    public final class ExerciseEntry {
        public var id: UUID = UUID()
        public var exerciseID: String = ""
        public var position: Int = 0
        public var note: String = ""
        @Relationship(deleteRule: .cascade, inverse: \SetEntry.exercise)
        public var sets: [SetEntry]?
        public var workout: WorkoutSession?

        /// Creates an unsaved v5 record.
        public init() {}
    }

    /// Frozen v5–v6 set record, without the body-weight load direction.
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
        public var isFilledFromPlan: Bool = false
        public var exercise: ExerciseEntry?

        /// Creates an unsaved v5 record.
        public init() {}
    }

    /// Frozen v5–v6 cardio record.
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

        /// Creates an unsaved v5 record.
        public init() {}
    }
    static var trainingModels: [any PersistentModel.Type] {
        BarkbellSchemaV2.sharedTrainingModels(workoutModels) + [CoachHistory.self]
            + [CardRewardJournal.self, CardSettlementReceipt.self, CardPackReceipt.self]
            + [TrainingProgramJournal.self, ActiveTrainingJournal.self]
    }
    public static var models: [any PersistentModel.Type] { trainingModels + BarkbellSchemaV2.healthModels }
}

/// Adds history-import batches (Strong / Hevy, IMPORT-001). Every other model is unchanged.
/// V5 and V6 store the frozen v5 workout graph (`BarkbellSchemaV5.workoutModels`).
public enum BarkbellSchemaV6: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 5, 0)
    static var trainingModels: [any PersistentModel.Type] {
        BarkbellSchemaV5.trainingModels + [ImportBatchRecord.self]
    }
    public static var models: [any PersistentModel.Type] { trainingModels + BarkbellSchemaV2.healthModels }
}

/// b29 (`docs/02` §5.57): adds `SetEntry.assistLoad` (optional: older sets read nil, the exercise's own default) to
/// the synced workout graph, and `BodyMeasurement` (height and body fat) to the body store, which never syncs.
/// Every other model is unchanged. V7's workout and plan graphs are frozen below (V8 changed the live classes).
public enum BarkbellSchemaV7: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 6, 0)
    /// The workout graph as stored by schema 7 (with `SetEntry.assistLoad`, before drops and supersets). Frozen.
    static let workoutModels: [any PersistentModel.Type] = [
        WorkoutSession.self, ExerciseEntry.self, SetEntry.self, CardioSegment.self,
    ]
    /// The plan graph as stored by schemas 1–7 (before supersets and finishers on a routine's moves). Frozen.
    static let planModels: [any PersistentModel.Type] = [Routine.self, RoutineExercise.self, PlannedWorkout.self]
    static var trainingModels: [any PersistentModel.Type] {
        BarkbellSchemaV2.sharedTrainingModels(workoutModels) + [CoachHistory.self]
            + [CardRewardJournal.self, CardSettlementReceipt.self, CardPackReceipt.self]
            + [TrainingProgramJournal.self, ActiveTrainingJournal.self] + [ImportBatchRecord.self]
    }
    static var healthModels: [any PersistentModel.Type] { BarkbellSchemaV2.healthModels + [BodyMeasurement.self] }
    public static var models: [any PersistentModel.Type] { trainingModels + healthModels }

    /// Frozen v1–v7 routine.
    @Model
    public final class Routine {
        public var id: UUID = UUID()
        public var name: String = ""
        public var finisherMinutes: Int = 0
        @Relationship(deleteRule: .cascade, inverse: \RoutineExercise.routine)
        public var exercises: [RoutineExercise]?
        @Relationship(deleteRule: .nullify, inverse: \PlannedWorkout.routine)
        public var plannedDays: [PlannedWorkout]?

        /// Creates an unsaved v7 record.
        public init() {}
    }

    /// Frozen v1–v7 routine move, without superset or finisher fields.
    @Model
    public final class RoutineExercise {
        public var id: UUID = UUID()
        public var exerciseID: String = ""
        public var position: Int = 0
        public var targetSets: Int = 3
        public var targetReps: Int = 8
        public var targetKg: Double?
        public var routine: Routine?

        /// Creates an unsaved v7 record.
        public init() {}
    }

    /// Frozen v1–v7 planned day.
    @Model
    public final class PlannedWorkout {
        public var id: UUID = UUID()
        public var day: Date = Date()
        public var status: String = "planned"
        public var workoutID: UUID?
        public var routine: Routine?

        /// Creates an unsaved v7 record.
        public init() {}
    }

    /// Frozen v7 workout record.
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

        /// Creates an unsaved v7 record.
        public init() {}
    }

    /// Frozen v7 movement record, without superset or finisher fields.
    @Model
    public final class ExerciseEntry {
        public var id: UUID = UUID()
        public var exerciseID: String = ""
        public var position: Int = 0
        public var note: String = ""
        @Relationship(deleteRule: .cascade, inverse: \SetEntry.exercise)
        public var sets: [SetEntry]?
        public var workout: WorkoutSession?

        /// Creates an unsaved v7 record.
        public init() {}
    }

    /// Frozen v7 set record, without drops.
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
        public var isFilledFromPlan: Bool = false
        public var assistLoad: Bool?
        public var exercise: ExerciseEntry?

        /// Creates an unsaved v7 record.
        public init() {}
    }

    /// Frozen v7 cardio record.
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

        /// Creates an unsaved v7 record.
        public init() {}
    }
}

/// b34 (`docs/02` §5.57): supersets and drop sets. Adds optional/defaulted fields only (CloudKit-compatible, lightweight):
/// on a routine's move and on a workout's movement the superset group, its name, the rest after each round, the reset
/// between its members and the planned finisher (drops, percent); on a set its drops (weights, reps, done flags).
/// Every other model is unchanged. V8 uses the live workout and plan classes; a later change to them must freeze a V8
/// copy first.
public enum BarkbellSchemaV8: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 7, 0)
    static let workoutModels: [any PersistentModel.Type] = [
        WorkoutSession.self, ExerciseEntry.self, SetEntry.self, CardioSegment.self,
    ]
    static let planModels: [any PersistentModel.Type] = [Routine.self, RoutineExercise.self, PlannedWorkout.self]
    static var trainingModels: [any PersistentModel.Type] {
        BarkbellSchemaV2.sharedTrainingModels(workoutModels, plan: planModels) + [CoachHistory.self]
            + [CardRewardJournal.self, CardSettlementReceipt.self, CardPackReceipt.self]
            + [TrainingProgramJournal.self, ActiveTrainingJournal.self] + [ImportBatchRecord.self]
    }
    static var healthModels: [any PersistentModel.Type] { BarkbellSchemaV7.healthModels }
    public static var models: [any PersistentModel.Type] { trainingModels + healthModels }
}

/// Lightweight migration retains existing data when opening an older store.
public enum BarkbellMigrationPlan: SchemaMigrationPlan {
    /// Ordered version history.
    public static var schemas: [any VersionedSchema.Type] {
        [BarkbellSchemaV1.self, BarkbellSchemaV2.self, BarkbellSchemaV3.self, BarkbellSchemaV4.self, BarkbellSchemaV5.self,
         BarkbellSchemaV6.self, BarkbellSchemaV7.self, BarkbellSchemaV8.self]
    }
    /// Ordered transitions between adjacent versions.
    public static var stages: [MigrationStage] {
        [.lightweight(fromVersion: BarkbellSchemaV1.self, toVersion: BarkbellSchemaV2.self),
         .lightweight(fromVersion: BarkbellSchemaV2.self, toVersion: BarkbellSchemaV3.self),
         .lightweight(fromVersion: BarkbellSchemaV3.self, toVersion: BarkbellSchemaV4.self),
         .lightweight(fromVersion: BarkbellSchemaV4.self, toVersion: BarkbellSchemaV5.self),
         .lightweight(fromVersion: BarkbellSchemaV5.self, toVersion: BarkbellSchemaV6.self),
         .lightweight(fromVersion: BarkbellSchemaV6.self, toVersion: BarkbellSchemaV7.self),
         .lightweight(fromVersion: BarkbellSchemaV7.self, toVersion: BarkbellSchemaV8.self)]
    }
}

/// Factory for device, simulator, preview and test stores.
///
/// Store layout 3 (FIXLIST-002): the **Gym** configuration (file `Training.store`) holds everything that belongs to
/// the gym and is mirrored to the user's private iCloud database when a container identifier is supplied; the
/// **Device** configuration (file `DeviceOnly/DeviceHealth.store`, excluded from device backups) and the **Body**
/// configuration (file `Body.store` beside `Training.store`, kept in device backups) hold what never goes to iCloud
/// (see `DeviceOnlyState`). Layout 1 (until TASK-018) kept body weights in the device store and coach history in the
/// training store; layout 2 (TASK-018) synced body weights with the gym, against App Store Review Guideline 5.1.3
/// (`docs/05` §10.3). `makeContainer` moves such rows once (`LegacyLayout`, `LayoutThree`).
public enum BarkbellStore {
    /// Configuration names of layouts 2 and 3. Layout 1 used "Training" / "DeviceHealth"; new names keep SwiftData
    /// from reusing the old entity-to-store assignment in a process that opened layout 1 for the relocation (the
    /// layout 2 reader uses names of its own for the same reason).
    static let gymConfiguration = "Gym"
    static let deviceConfiguration = "Device"
    static let bodyConfiguration = "Body"

    /// The models stored in the gym store: what syncs to the user's private iCloud database in the configured build.
    /// No health data: nothing read from Apple Health or the watch's sensors, no body data the user types in
    /// (`HealthDataGuardTests` keeps it that way).
    public static var syncedModels: [any PersistentModel.Type] {
        BarkbellSchemaV8.trainingModels.filter { $0 != CoachHistory.self }
    }

    /// The models that stay on this device in every build (sleep and heart-rate samples, the watch's average heart
    /// rate of a workout, sex calibration, the coach's stored line history). Never mirrored, excluded from device
    /// backups, still in the JSON backup.
    public static var deviceOnlyModels: [any PersistentModel.Type] {
        [HealthObservation.self, BodyCalibration.self, CoachHistory.self]
    }

    /// Body data (body weights, FIXLIST-002; height and body fat, b29), typed in or read from Apple Health: never
    /// mirrored, but kept in the device backup so a device-to-device transfer or a restored backup brings it along.
    /// Also in the JSON backup.
    public static var bodyModels: [any PersistentModel.Type] { [BodyweightEntry.self, BodyMeasurement.self] }

    /// Every model that never travels through iCloud: `deviceOnlyModels` and `bodyModels`.
    public static var localModels: [any PersistentModel.Type] { deviceOnlyModels + bodyModels }

    /// Opens a disk-backed local store unless a private CloudKit container identifier is supplied.
    /// In memory, sync is always disabled. The device-only models always use their own local configuration.
    public static func makeContainer(
        inMemory: Bool = false,
        directory: URL? = nil,
        cloudContainerIdentifier: String? = nil
    ) throws -> ModelContainer {
        let schema = Schema(versionedSchema: BarkbellSchemaV8.self)
        // DECISION: private sync is opt-in until the signing team supplies its container identifier.
        let cloud: ModelConfiguration.CloudKitDatabase = cloudContainerIdentifier.map { .private($0) } ?? .none
        let gymSchema = Schema(syncedModels)
        let deviceSchema = Schema(deviceOnlyModels)
        let bodySchema = Schema(bodyModels)
        if inMemory {
            return try ModelContainer(for: schema, migrationPlan: BarkbellMigrationPlan.self, configurations: [
                ModelConfiguration(gymConfiguration, schema: gymSchema, isStoredInMemoryOnly: true, groupContainer: .none,
                                   cloudKitDatabase: .none),
                ModelConfiguration(deviceConfiguration, schema: deviceSchema, isStoredInMemoryOnly: true,
                                   groupContainer: .none, cloudKitDatabase: .none),
                ModelConfiguration(bodyConfiguration, schema: bodySchema, isStoredInMemoryOnly: true,
                                   groupContainer: .none, cloudKitDatabase: .none),
            ])
        }
        if let directory { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        // The file locations of layout 1, unchanged: `<directory or Application Support>/Training.store` and the
        // device store relocated into its backup-excluded folder.
        let trainingURL = directory.map { $0.appendingPathComponent("Training.store") }
            ?? ModelConfiguration("Training", schema: gymSchema, isStoredInMemoryOnly: false, groupContainer: .none,
                                  cloudKitDatabase: .none).url
        let flatDeviceURL = directory.map { $0.appendingPathComponent("DeviceHealth.store") }
            ?? ModelConfiguration("DeviceHealth", schema: deviceSchema, isStoredInMemoryOnly: false, groupContainer: .none,
                                  cloudKitDatabase: .none).url
        let deviceURL = try deviceOnlyStoreURL(previousURL: flatDeviceURL)
        // DECISION: the body store sits beside `Training.store`, outside the backup-excluded folder, so body weights
        // travel with a device backup or a device-to-device transfer (FIXLIST-002 item 1), never with iCloud sync.
        let bodyURL = trainingURL.deletingLastPathComponent().appendingPathComponent("Body.store")
        let legacy = LegacyLayout(trainingURL: trainingURL, deviceURL: deviceURL)
        let three = LayoutThree(trainingURL: trainingURL, deviceURL: deviceURL)
        try legacy.stage()
        try three.stage()
        let container = try ModelContainer(for: schema, migrationPlan: BarkbellMigrationPlan.self, configurations: [
            ModelConfiguration(gymConfiguration, schema: gymSchema, url: trainingURL, cloudKitDatabase: cloud),
            ModelConfiguration(deviceConfiguration, schema: deviceSchema, url: deviceURL, cloudKitDatabase: .none),
            ModelConfiguration(bodyConfiguration, schema: bodySchema, url: bodyURL, cloudKitDatabase: .none),
        ])
        try legacy.finish(into: container)
        try three.finish(into: container)
        return container
    }

    // DECISION: exclude the whole device-health directory so SQLite sidecars inherit the backup exclusion.
    private static func deviceOnlyStoreURL(previousURL: URL) throws -> URL {
        let files = FileManager.default
        var folder = previousURL.deletingLastPathComponent().appendingPathComponent("DeviceOnly", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        let destination = folder.appendingPathComponent(previousURL.lastPathComponent)
        if files.fileExists(atPath: previousURL.path) {
            // Earlier development builds kept the same SQLite store beside Training.store.
            // Core Data coordinates a WAL-safe copy and teardown. An interrupted relocation can retry.
            let coordinator = NSPersistentStoreCoordinator(managedObjectModel: NSManagedObjectModel())
            if !files.fileExists(atPath: destination.path) {
                let staging = folder.appendingPathComponent(UUID().uuidString + ".store")
                defer { try? files.removeItem(at: staging) }
                // Use DELETE journaling for the staged snapshot so one atomic rename can publish it.
                try coordinator.replacePersistentStore(at: staging,
                    destinationOptions: [NSSQLitePragmasOption: ["journal_mode": "DELETE"]],
                    withPersistentStoreFrom: previousURL, sourceOptions: nil, ofType: NSSQLiteStoreType)
                try files.moveItem(at: staging, to: destination)
            }
            try coordinator.destroyPersistentStore(at: previousURL, ofType: NSSQLiteStoreType, options: nil)
            // Some Core Data versions leave an empty marker after destroying a SQLite store.
            if files.fileExists(atPath: previousURL.path) { try files.removeItem(at: previousURL) }
        }
        return destination
    }

    /// Erases all committed records, including the local health store. Intended for an explicit reset.
    public static func reset(_ container: ModelContainer) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        for table in backupTables.reversed() { try table.remove(context, nil) }
        try context.save()
    }
}
