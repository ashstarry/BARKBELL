// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftData

/// Everything BARKBELL keeps that does **not** travel through the user's private iCloud database (TASK-018,
/// `docs/02` §5.42). The single list in code; the report and the tests read it from here.
///
/// Everything else the app stores lives in the gym store (`BarkbellStore.syncedModels`) and syncs in the configured
/// build: profile and settings, plan, history, records, import batches, cards, packs, deck, scores, streak and
/// shield, reason-free excused days, the programme / workout / reward journals. None of it is health data
/// (FIXLIST-002, App Store Review Guideline 5.1.3): nothing read from Apple Health or the watch's sensors and no
/// body data the user types in ever reaches the gym store.
public struct DeviceOnlyState: Sendable, Hashable {
    /// Where the item lives on the device.
    public enum Storage: Sendable, Hashable {
        /// SwiftData models of the device configuration (`BarkbellStore.deviceOnlyModels`): never mirrored,
        /// excluded from device backups.
        case deviceStore(models: [String])
        /// SwiftData models of the body configuration (`BarkbellStore.bodyModels`): never mirrored, kept in device
        /// backups so a device-to-device transfer brings them along.
        case bodyStore(models: [String])
        /// Keys in the app's own `UserDefaults` (never iCloud key-value storage).
        case defaults(keys: [String])
        /// A folder in Application Support, excluded from device backups.
        case folder(name: String)
        /// Rebuilt from the synced data on each device (system notification requests, the alternate icon).
        case system
        /// Held in memory only while the app runs; never persisted.
        case memory
        /// Inside a synced record, but cleared by the gym merge once the condition holds (so it stops travelling).
        case prunedFromSyncedRecord(condition: String)
    }

    public let name: String
    public let storage: Storage
    public let reason: String

    /// The complete list.
    public static let all: [DeviceOnlyState] = [
        .init(name: "Sleep and heart-rate readings, Health activity samples, the watch's average heart rate of a workout",
              storage: .deviceStore(models: ["HealthObservation"]),
              reason: "health data never goes to iCloud (Guideline 5.1.3, docs/05 §10.3); re-read from Apple Health"),
        .init(name: "Body weights (typed in or read from Apple Health)", storage: .bodyStore(models: ["BodyweightEntry"]),
              reason: "body data the user types in counts as health data (docs/05 §10.3); kept in the device backup"),
        .init(name: "Height and body fat (typed in or read from Apple Health; BMI is computed, never stored)",
              storage: .bodyStore(models: ["BodyMeasurement"]),
              reason: "health data never goes to iCloud (Guideline 5.1.3, docs/02 §5.57); kept in the device backup"),
        .init(name: "Sex calibration for the starting-weight estimate",
              storage: .deviceStore(models: ["BodyCalibration"]), reason: "privacy; only used by onboarding on this device"),
        .init(name: "Coach line history (stored model)",
              storage: .deviceStore(models: ["CoachHistory"]), reason: "the coach's shuffle memory is per device"),
        .init(name: "Coach director state (shuffle queues, cool-downs)",
              storage: .folder(name: "DeviceCoach"), reason: "the coach's shuffle memory is per device"),
        .init(name: "Low-sleep diary (minutes asleep, the choice, the \"rested after a short night\" reason)",
              storage: .folder(name: "DeviceSleep"),
              reason: "sleep stays on this iPhone; other devices see only a reason-free excused day"),
        .init(name: "Unfinished onboarding draft", storage: .folder(name: "TrainingSetupDraft"),
              reason: "a half-typed setup is not a gym"),
        .init(name: "Downloaded voice packs", storage: .folder(name: "VoicePacks"),
              reason: "fetched again from the App Store on each device; excluded from backups"),
        .init(name: "Courtesy moments state (TASK-017)", storage: .defaults(keys: ["courtesy.*"]),
              reason: "decided per device (docs/02 §5.42)"),
        .init(name: "Chosen app icon", storage: .system, reason: "a per-device system setting"),
        .init(name: "Notification schedules", storage: .system, reason: "rebuilt from the synced plan on each device"),
        .init(name: "Device preferences (reminder and Health switches, voice volume, balloons, coach talk, rest timer)",
              storage: .defaults(keys: ["healthWriteEnabled", "sleepCheckEnabled", "health.startAsked", "training.voiceVolume.*", "coach.balloons",
                                     "coach.talk", "training.rest.system.v1"]),
              reason: "permissions and sound are per device"),
        .init(name: "Days the LOG coach last remarked on an edited or deleted workout (TASK-022)",
              storage: .defaults(keys: ["log.coach.*"]), reason: "the coach's once-a-day memory is per device"),
        .init(name: "Rest tips shown and the features they speak of seen in use (TASK-036)",
              storage: .defaults(keys: ["tips.*"]), reason: "the tips' once-in-a-lifetime memory is per device"),
        .init(name: "The Apple Watch install suggestion (first launch, papers shown, last day, strip dismissed, seen installed)",
              storage: .defaults(keys: ["watch.install.*"]),
              reason: "the watch is paired with this iPhone; the suggestion's memory is per device (b20)"),
        .init(name: "Live workouts this device started", storage: .defaults(keys: ["cloud.liveWorkouts.v1"]),
              reason: "a workout running on another device is never taken over"),
        .init(name: "Live heart rate and active energy from the watch", storage: .memory,
              reason: "shown while the workout runs; never written anywhere"),
        .init(name: "Watch receipts of a workout finished more than a day ago",
              storage: .prunedFromSyncedRecord(condition: "ActiveTrainingJournal.watch.receipts, workout ended > 24 h ago"),
              reason: "only the watch paired with the device that ran the workout needs them"),
    ]

    /// Names of the SwiftData models that must not be in the synced configuration (device and body stores).
    public static var deviceStoreModelNames: Set<String> {
        Set(all.flatMap { item -> [String] in
            switch item.storage {
            case .deviceStore(let models), .bodyStore(let models): return models
            default: return []
            }
        })
    }

    /// Application Support folders of the list.
    public static var folders: [String] {
        all.compactMap { item in
            if case .folder(let name) = item.storage { return name }
            return nil
        }
    }
}
