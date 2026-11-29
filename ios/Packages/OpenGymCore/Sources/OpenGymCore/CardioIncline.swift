// SPDX-License-Identifier: AGPL-3.0-only
// openGym incline.js at e4a68a94.
import Foundation

/// Optional measurements on a cardio interval, retained when copying the row.
public struct CardioSettings: Sendable, Equatable {
    /// Recorded incline in percent and machine resistance in levels.
    public var incline, level: Double?

    /// Creates a row with optional grade (percent) and machine resistance.
    public init(incline: Double? = nil, level: Double? = nil) {
        self.incline = incline
        self.level = level
    }

    /// Positive grades and resistance levels travel to the following interval.
    public var carried: Self {
        Self(incline: (incline ?? 0) > 0 ? incline : nil, level: (level ?? 0) > 0 ? level : nil)
    }
}

/// Selects the logger's optional third column from recorded values and exercise metadata.
public enum CardioColumn: String, Sendable, Codable {
    case incline, level

    /// Maximum supported grade on an incline trainer.
    public static let maximumIncline = 40.0
    /// Finest stored incline increment, in percent.
    public static let inclineStep = 0.5
    /// Highest supported machine resistance level.
    public static let maximumLevel = 30

    /// Snaps a finite grade to the nearest half-percent and clamps it to the machine range.
    public static func clampIncline(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return min(maximumIncline, max(0, jsRound(value / inclineStep) * inclineStep))
    }

    /// Snaps resistance to a whole level. A cleared field or rounded zero removes the level.
    public static func clampLevel(_ value: Double?) -> Int? {
        guard let value, value.isFinite else { return nil }
        let n = jsRound(value)
        return n > 0 ? Int(min(Double(maximumLevel), n)) : nil
    }

    private static let hilly =
        #"treadmill|\bwalk|\brun\b|running|\bjog|sprint|stepmill|stair|stepper|elliptical|cross ?trainer|\bhik(e|ing)|incline|trot|march"#
    private static let flat =
        #"bike|bicycl|cycl|row(ing|er)?\b|rope|skat|swim|\bski\b|erg\b|jack|burpee|punch|shuffle|hop|jump|climber|crawl"#
    private static let leveled =
        #"bike|bicycl|cycl|spin|row(ing|er)?\b|\berg\b|elliptical|cross ?trainer|stepper|stepmill|stair ?master|stair climber machine|arc trainer|ski ?erg"#
    private static let noKnob = #"\brope\b|jump|jack|burpee|run|walk|swim|skat"#
    private static let hillyEquipment: Set<String> = ["elliptical machine", "stepmill machine"]
    private static let leveledEquipment: Set<String> = [
        "stationary bike", "elliptical machine", "stepmill machine", "skierg machine", "upper body ergometer",
    ]

    private static func matches(_ pattern: String, _ name: String) -> Bool {
        // ECMAScript word boundaries are ASCII, including for a custom exercise named in Spanish.
        let boundary = "(?:(?<=[A-Za-z0-9_])(?![A-Za-z0-9_])|(?<![A-Za-z0-9_])(?=[A-Za-z0-9_]))"
        return name.range(
            of: pattern.replacingOccurrences(of: #"\b"#, with: boundary),
            options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Whether the exercise offers this measurement before there are logged rows.
    public func fits(_ movement: ExerciseMovement?) -> Bool {
        guard let movement else { return false }
        let equipment = movement.equipment.lowercased()
        switch self {
        case .incline:
            guard !Self.matches(Self.flat, movement.name) else { return false }
            return Self.matches(Self.hilly, movement.name) || Self.hillyEquipment.contains(equipment) || movement.custom
        case .level:
            guard !Self.matches("treadmill|outdoor|aqua", movement.name) else { return false }
            let knownMachine = Self.leveledEquipment.contains(equipment)
            if !knownMachine && Self.matches(Self.noKnob, movement.name) { return false }
            return knownMachine || Self.matches(Self.leveled, movement.name)
        }
    }

    /// Prefers existing resistance, then existing grade, then the machine's supported column.
    public static func select(for movement: ExerciseMovement?, rows: [CardioSettings] = []) -> Self? {
        if rows.contains(where: { ($0.level ?? 0) > 0 }) { return .level }
        if rows.contains(where: { ($0.incline ?? 0) > 0 }) { return .incline }
        if Self.level.fits(movement) { return .level }
        return Self.incline.fits(movement) ? .incline : nil
    }
}
