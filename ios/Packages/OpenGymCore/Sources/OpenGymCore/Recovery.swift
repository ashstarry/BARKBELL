// SPDX-License-Identifier: AGPL-3.0-only
// Direct-use adapter for openGym recovery.js at e4a68a94.
import Foundation

/// Computes fatigue and strength retention from historical records, including retired and custom exercises.
/// Create an instance per consumer. Its JavaScriptCore context and exercise index are isolated.
public final class Recovery {
    let script: ScriptModule
    private static let muscleIndex: Result<JSONValue, Error> = Result {
        guard let url = Bundle.module.url(forResource: "RecoveryMuscles", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
    }
    /// Loads the muscle index and any profile-local custom exercise metadata.
    public init(customExercises: [JSONValue] = []) throws {
        script = try ScriptModule(resource: "recovery")
        _ = try script.call("loadRecoveryIndex", [Self.muscleIndex.get(), .array(customExercises)])
    }

    /// Fatigue (0…1) by muscle slug at the given epoch millisecond. Options accept canonical bodyweight and activity stimuli.
    public func fatigue(_ workouts: [JSONValue], now: Double, options: JSONValue = [:]) throws -> [String: Double] {
        try script.call("fatigueOf", [.array(workouts), .number(now), options]).cvObject.mapValues(\.cvNumber)
    }
    /// Retained strength by muscle slug, with a fourteen-day plateau and a 0.5 floor.
    public func strength(_ workouts: [JSONValue], now: Double, options: JSONValue = [:]) throws -> [String: Double] {
        try script.call("strengthOf", [.array(workouts), .number(now), options]).cvObject.mapValues(\.cvNumber)
    }
    /// Ordered slugs whose fatigue exceeds 0.5.
    public func fatiguedMuscles(_ workouts: [JSONValue], now: Double, options: JSONValue = [:]) throws -> [String] {
        try script.call("fatiguedMuscles", [.array(workouts), .number(now), options]).cvArray.compactMap(\.cvText)
    }
    /// Ordered slugs whose retained strength is below full strength.
    public func detrainedMuscles(_ workouts: [JSONValue], now: Double, options: JSONValue = [:]) throws -> [String] {
        try script.call("detrainedMuscles", [.array(workouts), .number(now), options]).cvArray.compactMap(\.cvText)
    }
    /// The look-back capacity anchor in kg, keyed by exercise ID for each workout in input order.
    public func anchors(_ workouts: [JSONValue], options: JSONValue = [:]) throws -> [[String: Mass]] {
        try script.call("anchorsByWorkout", [.array(workouts), options]).cvArray.map { row in
            row.cvObject.mapValues { .kilograms($0.cvNumber) }
        }
    }
    /// Resolves logged effort first, then estimates from unit-tagged recent-best anchors.
    public func resolveEffort(
        row: JSONValue, set: JSONValue?, entry: JSONValue, workout: JSONValue, anchors: [String: Mass],
        options: JSONValue = [:]
    ) throws -> JSONValue {
        let kg = anchors.mapValues { JSONValue.number($0.kilograms) }
        return try script.call("resolveSetRir", [row, set ?? .null, entry, workout, .object(kg), options])
    }
    /// Estimates reps in reserve for a set against a recent best. Omitting the unit honors the row's unit stamp.
    public func estimateEffort(set: JSONValue, anchor: Mass, unit: MassUnit? = nil) throws -> JSONValue {
        try script.call("estimateSetRir", [set, .number(anchor.kilograms), unit.map { .string($0.rawValue) } ?? .null])
    }
    /// Fatigue half-life of a muscle in milliseconds.
    public func halfLife(muscle: String) throws -> Double {
        try script.call("fatigueHalfLifeOf", [.string(muscle)]).cvNumber
    }
    /// Fraction of a stimulus remaining after an age in milliseconds.
    public func decay(age: Double, halfLife: Double) throws -> Double {
        try script.call("halfLifeDecay", [.number(age), .number(halfLife)]).cvNumber
    }
    /// Effective-set weight corresponding to a logged or estimated RIR.
    public func weightForEffort(_ rir: Double?) throws -> Double {
        try script.call("rirWeightFor", [rir.map(JSONValue.number) ?? .null]).cvNumber
    }
}
