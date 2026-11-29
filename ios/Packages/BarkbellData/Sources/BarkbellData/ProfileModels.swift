// SPDX-License-Identifier: AGPL-3.0-only
// Equipment identifiers follow openGym equipment.js and machine-kinds.js at e4a68a94.
import Foundation
import SwiftData

/// Coach, language, equipment, training and game preferences for this installation.
@Model
public final class UserProfile {
    public var id: UUID = UUID()
    public var coachID: String = "mack"
    public var tier: String = "chill"
    public var languageCode: String = "en-US"
    public var addressMode: String = "neutral"
    public var weightUnit: String = "kg"
    public var distanceUnit: String = "km"
    public var pactSignedAt: Date?
    public var venue: String = "gym"
    public var experience: String = "beginner"
    public var focusAreas: [String] = []
    /// Catalogue equipment values and accessories, including "adjustable bench".
    public var equipment: [String] = ["barbell", "dumbbell", "kettlebell", "cable", "band", "bench", "adjustable bench", "pull-up bar", "leverage machine", "sled machine", "smith machine", "assisted"]
    /// Catalogue machine-kind IDs. An empty list uses the broad equipment values.
    public var machineKinds: [String] = []
    public var hasCardioEquipment: Bool = true
    public var usedCardioKinds: [String] = []
    /// ISO weekdays, Monday = 1 through Sunday = 7.
    public var trainingDays: [Int] = [1, 3, 5]
    /// "none", "little", "medium" or "lot" (0, 20, 40 or 60 minutes after training).
    public var cardioPreference: String = "none"
    public var restSeconds: Int = 90
    public var barKg: Double = 20
    public var plateSizesKg: [Double] = [20, 15, 10, 5, 2.5, 1.25]
    public var rescheduleMissed: Bool = true
    public var voiceEnabled: Bool = true
    public var wishCardNumber: Int?
    public var wishPacksOpened: Int = 0

    /// Creates an unsaved record with schema defaults and a stable backup ID.
    public init() {
        weightUnit = Self.defaultWeightUnit(region: .current)
        distanceUnit = Self.distance(forWeightUnit: weightUnit)
    }

    public static func defaultWeightUnit(region: Locale) -> String {
        ["US", "LR", "MM"].contains(region.region?.identifier ?? "") ? "lb" : "kg"
    }

    public static func distance(forWeightUnit unit: String) -> String { unit == "lb" ? "mi" : "km" }
    public static func speed(forWeightUnit unit: String) -> String { unit == "lb" ? "mph" : "km/h" }
    public func setUnits(_ unit: String) {
        weightUnit = unit
        distanceUnit = Self.distance(forWeightUnit: unit)
    }
}
