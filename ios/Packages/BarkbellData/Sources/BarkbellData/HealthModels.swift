// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftData

/// Device-only bodyweight measurement, including manual calibration weight, typed in (`source` "manual") or read from
/// Apple Health (`source` "health", `id` = the Health sample's UUID; b29). Lives in the body store
/// (`BarkbellStore.bodyModels`): never synced, kept in device backups (FIXLIST-002).
@Model
public final class BodyweightEntry {
    public var id: UUID = UUID()
    public var measuredAt: Date = Date()
    public var kg: Double = 0
    public var source: String = "manual"

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// Device-only height or body-fat measurement (b29, `docs/02` §5.57): typed in on the weight sheet, or read from
/// Apple Health (then `source` is "health" and `id` is the Health sample's UUID). Lives in the body store
/// (`BarkbellStore.bodyModels`) beside the body weights: never synced, kept in device backups. BMI is never stored;
/// the app computes it from the weight and the height.
@Model
public final class BodyMeasurement {
    public var id: UUID = UUID()
    /// `heightKind` (centimetres) or `bodyFatKind` (percent, 0–100).
    public var kind: String = ""
    public var value: Double = 0
    public var measuredAt: Date = Date()
    /// "manual" or "health".
    public var source: String = "manual"

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}

    public static let heightKind = "height"
    public static let bodyFatKind = "bodyFat"
}

/// Device-only sample for sleep, heart rate or HealthKit activity. Unit accompanies every value.
///
/// Kinds in use: `workoutWrite` (the Health workout saved for a session, `sampleID`), `avgHeartRate` (the phone's
/// average from Health), `watchAverageHeartRate` (the watch's average for a session it saved, FIXLIST-002).
@Model
public final class HealthObservation {
    public var id: UUID = UUID()
    public var sampleID: UUID?
    public var workoutID: UUID?
    public var kind: String = ""
    public var value: Double = 0
    public var unit: String = ""
    public var startedAt: Date = Date()
    public var endedAt: Date?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

/// Device-only optional sex used by the starting-weight estimator.
@Model
public final class BodyCalibration {
    public var id: UUID = UUID()
    public var sex: String?

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {}
}

extension HealthObservation {
    /// The watch's average heart rate of the workout `workoutID` (bpm), as the watch reported it with its Health save.
    /// Device-only: the summary the watch shows reads it from here; another device simply has none.
    public static let watchAverageHeartRateKind = "watchAverageHeartRate"
}
