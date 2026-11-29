// SPDX-License-Identifier: AGPL-3.0-only
// openGym plates.js, bar.js, dumbbells.js, weight-step.js and exercises.js @ e4a68a94
import Foundation

/// The active gym's equipment settings, including older timestamped profile records.
/// Use the exercise's canonical metadata to resolve a load for either a planned or a freestyle set.
public struct LoadingProfile: Sendable {
    /// Display and storage unit for set weights in this profile.
    public let unit: MassUnit
    /// Effective plate inventory, including the default rack when counts are absent.
    public let calculator: PlateCalculator
    /// Unit-specific bars and per-exercise overrides.
    public let bars: BarSettings
    private let settings: JSONValue

    /// Reads the equipment fields of a persisted profile.
    public init(record: JSONValue) {
        let unit = MassUnit(rawValue: record["unit"]?.cvText ?? "") ?? .kg
        self.unit = unit
        settings = record
        let rack = record["plates"]?.cvObject.mapValues(\.cvObject) ?? [:]
        calculator = PlateCalculator(PlateInventory(unit, lists: rack))
        let defaults =
            record["barDefaults"]?.cvObject.mapValues { value in
                value.cvObject.compactMapValues { field -> Double? in
                    if case .number(let n) = field { return n }
                    return nil
                }
            } ?? [:]
        bars = BarSettings(
            unit: unit, defaults: defaults,
            overrides: record["barWeights"]?.cvObject.compactMapValues(\.loadNumber) ?? [:])
    }

    /// The effective loading method, including legacy and timestamped overrides.
    public func kind(for ex: ExerciseMovement, slot: JSONValue = [:]) -> PlateLoading {
        PlateLoading.resolve(
            equipment: ex.equipment, bodyweight: slot["bodyweight"]?.loadBool,
            override: .stored(settings["loadKind"]?[ex.id]))
    }

    /// Resolves the gym's actual drop/rounding grid including stacked weights and combined dumbbell logs.
    public func grid(for ex: ExerciseMovement, slot: JSONValue = [:]) -> LoadGrid {
        let effective = owned(for: ex, slot: slot)
        let heavy = ["upper legs", "lower legs", "back", "hips", "glutes"].contains(ex.bodyPart)
        var step = unit == .kg ? (heavy ? 5.0 : 2.5) : (heavy ? 10.0 : 5.0)
        if let profileStep = settings["wstep"]?[unit.rawValue]?.loadNumber, profileStep > 0, profileStep <= 50 {
            step = profileStep
        }
        if let own = slot["inc"]?.loadNumber, own > 0 { step = own }
        return .forExercise(
            owned: effective?.map { Mass($0, unit: unit) }, plates: calculator, kind: kind(for: ex, slot: slot),
            base: bars.base(for: ex.id, equipment: ex.equipment), increment: Mass(step, unit: unit))
    }

    /// Resolves the bar, weights, policy and equipment in a single call for the workout logger.
    public func warmups(for ex: ExerciseMovement, slot: JSONValue, rows: [JSONValue]) -> [JSONValue]? {
        let setting = WarmupRamp.setting(in: settings)
        return WarmupRamp.block(
            for: ex, slot: slot, rows: rows, setting: setting,
            platesEnabled: settings["modules"]?["plates"] != false, unit: unit,
            grid: grid(for: ex, slot: slot), base: bars.weight(for: ex.id, equipment: ex.equipment))
    }

    private func owned(for ex: ExerciseMovement, slot: JSONValue) -> [Double]? {
        let bw = slot["bodyweight"]?.loadBool ?? ["body weight", "band", "resistance band"].contains(ex.equipment)
        guard !bw else { return nil }
        func clean(_ weights: [Double]) -> [Double] {
            Set(weights.filter { $0.isFinite && $0 > 0 && $0 < 10000 }.map { jsRound($0 * 1000) / 1000 }).sorted()
        }
        let assisted = slot["assisted"]?.loadBool ?? slot["target"]?["assisted"]?.loadBool ?? ex.loadAssisted
        if !assisted, let stack = settings["stackWeights"]?[ex.id] {
            var values = clean(stack.cvRows("weights").compactMap(\.loadNumber))
            let from = MassUnit(rawValue: stack["unit"]?.cvText ?? "") ?? .kg
            if from != unit { values = clean(values.map { jsRound(Mass($0, unit: from).value(in: unit) * 10) / 10 }) }
            if !values.isEmpty { return values }
        }
        guard ex.equipment == "dumbbell" else { return nil }
        let weights = clean(settings["dumbbells"]?[unit.rawValue]?.cvRows("weights").compactMap(\.loadNumber) ?? [])
        guard !weights.isEmpty else { return nil }
        func meaning(_ v: JSONValue?) -> String? {
            guard let m = (v?["mode"] ?? v)?.cvText, ["as", "each", "total"].contains(m) else { return nil }
            return m
        }
        let total = (meaning(slot["dbLoad"]) ?? meaning(settings["dbLoad"]?[ex.id])) == "total"
        let oneArm = slot["side"] == true || ex.name.loadMatches(#"\b(one|single)[- ]?(arm|hand|handed)\b"#)
        return total && !oneArm ? weights.map { jsRound($0 * 2000) / 1000 } : weights
    }
}
