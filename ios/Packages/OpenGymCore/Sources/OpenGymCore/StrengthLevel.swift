// SPDX-License-Identifier: AGPL-3.0-only
// openGym strength-level.js and onerm.js at e4a68a94.
import Foundation

/// Sex table selected for strength standards. A missing selection uses the male reference table.
public enum StrengthSex: String, Codable, Sendable { case male, female }

/// Formula used to estimate a one-repetition maximum from completed working sets.
public enum StrengthFormula: String, Codable, Sendable {
    case epley, brzycki, lombardi, oconner, mayhew, wathan, lander, weighted
}

/// Strength tier relative to the exercise's adjusted bodyweight thresholds.
public enum StrengthRank: String, Codable, Sendable {
    case beginner, novice, intermediate, advanced, elite
}

/// Lifts with bodyweight-ratio standards, including separate per-dumbbell standards.
public enum StandardLift: String, Codable, Sendable, CaseIterable {
    case squat, bench, deadlift, press, row, frontSquat, incline, rdl, hipThrust, curl, dbBench, dbPress, dbCurl
}

/// A lift's current rank, measured ratio and next threshold in the profile's unit.
public struct StrengthAssessment: Sendable {
    /// Catalogue identifier of the assessed exercise.
    public let exerciseID: String
    /// Reference lift used for the comparison.
    public let lift: StandardLift
    /// Highest tier attained.
    public let rank: StrengthRank
    /// Estimated maximum divided by body weight.
    public let ratio: Double
    /// Estimated one-repetition maximum and body weight used in the comparison.
    public let estimatedMaximum, bodyweight: Mass
    /// Whether the standards use the load of a single bell.
    public let perDumbbell: Bool
    /// Bodyweight ratios for the five tiers in ascending order.
    public let thresholds: [Double]
    /// Following tier, if one remains.
    public let nextRank: StrengthRank?
    /// Estimated maximum needed to reach the following tier.
    public let nextWeight: Mass?
    /// Age used for the reference-year adjustment, when known.
    public let age: Int?
    /// Sex table selected by the profile, if recorded.
    public let sex: StrengthSex?

    init(_ record: JSONValue, id: String, unit: MassUnit) throws {
        guard let lift = StandardLift(rawValue: record["lift"]?.cvText ?? ""),
            let rank = StrengthRank(rawValue: record["name"]?.cvText ?? "")
        else { throw CocoaError(.coderReadCorrupt) }
        exerciseID = id
        self.lift = lift
        self.rank = rank
        ratio = record.cvNum("ratio")
        estimatedMaximum = Mass(record.cvNum("e1rm"), unit: unit)
        bodyweight = Mass(record.cvNum("bw"), unit: unit)
        perDumbbell = record["perBell"] == true
        thresholds = record.cvRows("thresholds").map(\.cvNumber)
        let next = record["next"]
        nextRank = next?["name"]?.cvText.flatMap(StrengthRank.init(rawValue:))
        nextWeight = next?["weight"].map { Mass($0.cvNumber, unit: unit) }
        if case .number(let years) = record["age"] { age = Int(exactly: years) } else { age = nil }
        sex = record["sex"]?.cvText.flatMap(StrengthSex.init(rawValue:))
    }
}

extension TrainingRules {
    /// Returns the localization key for the tier's lifter-specific name.
    public func nameKey(for rank: StrengthRank) throws -> String {
        let result = try module.call("strengthRankName", [.string(rank.rawValue)])
        guard let key = result.cvText else { throw CocoaError(.coderReadCorrupt) }
        return key
    }

    /// Finds the reference lift for a zero-preserving exercise catalogue ID.
    public func standard(for exerciseID: String) throws -> StandardLift? {
        try module.call("liftOf", [.string(exerciseID)]).cvText.flatMap(StandardLift.init(rawValue:))
    }

    /// The five bodyweight ratios adjusted for sex and age.
    public func thresholds(for lift: StandardLift, sex: StrengthSex? = nil, age: Double? = nil) throws -> [Double] {
        var options: [String: JSONValue] = [:]
        if let sex { options["sex"] = .string(sex.rawValue) }
        if let age { options["age"] = .number(age) }
        return try module.call("thresholdsFor", [.string(lift.rawValue), .object(options)]).cvArray.map(\.cvNumber)
    }

    /// Grades the best eligible working set for this exercise against the latest weigh-in.
    public func strength(for exerciseID: String, history: TrainingHistory, formula: StrengthFormula? = nil) throws
        -> StrengthAssessment?
    {
        var args = [history.record, .string(exerciseID)]
        if let formula { args.append(["formula": .string(formula.rawValue)]) }
        let result = try module.call("strengthLevel", args)
        return result == .null ? nil : try StrengthAssessment(result, id: exerciseID, unit: history.unit)
    }

    /// Lists one result per graded lift in descending tier and ratio order.
    public func strengths(in history: TrainingHistory) throws -> [StrengthAssessment] {
        try module.call("strengthLevels", [history.record]).cvArray.map {
            try StrengthAssessment($0, id: $0["id"]?.cvText ?? "", unit: history.unit)
        }
    }
}
