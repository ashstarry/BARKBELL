// SPDX-License-Identifier: AGPL-3.0-only
// openGym progression.js, progression-copy.js and strength-level.js at e4a68a94.
import Foundation

/// Automatic rules supported by the logger. Availability depends on the logging mode.
public enum ProgressionPolicy: String, Codable, Sendable, CaseIterable {
    case off, linear, greyskull, double, steady, triple, undulating, density, ladder, time
}

/// The kind of work recorded by an exercise slot, used to filter progression rules.
public enum ProgressionMode: String, Sendable, Codable {
    case reps, time, cardio, distance
}

/// An available rule, its localization keys, and its consecutive miss budget where applicable.
public struct ProgressionOption: Sendable {
    /// Policy identifier used by the routine editor.
    public let policy: ProgressionPolicy
    /// Localization keys for the short label and explanatory text.
    public let nameKey, detailKey: String
    /// Number of consecutive misses before this rule deloads, where applicable.
    public let missesBeforeDeload: Int?
}

/// The meaning of a prescription, including the first session with no reference weight.
public enum PrescriptionKind: String, Codable, Sendable {
    case off, first, hold, up, deload, ladder
}

/// A saved profile's unit, workouts, weigh-ins and optional detailed equipment and routine settings.
public struct TrainingHistory: Sendable {
    /// Original flat record, including unrecognized fields retained for compatibility.
    public let record: JSONValue
    /// Unit used by numeric weight fields in this history.
    public var unit: MassUnit { MassUnit(rawValue: record["unit"]?.cvText ?? "") ?? .kg }

    /// Reads an existing profile including historical per-set targets and optional equipment settings.
    public init(record: JSONValue) {
        var fields = record.cvObject
        if fields["bodyweight"] == nil || fields["bodyweight"] == .null { fields["bodyweight"] = [] }
        self.record = .object(fields)
    }

    /// Builds a profile. Workout records preserve all row fields, including omitted fields in older logs.
    public init(
        unit: MassUnit = .kg, workouts: [JSONValue] = [], weighIns: [Mass] = [],
        sex: StrengthSex? = nil, birthYear: Int? = nil, formula: StrengthFormula? = nil,
        defaultPolicy: ProgressionPolicy? = nil
    ) {
        var fields: [String: JSONValue] = [
            "unit": .string(unit.rawValue), "workouts": .array(workouts),
            "bodyweight": .array(weighIns.map { ["w": .number($0.value(in: unit))] }),
        ]
        if let sex { fields["sex"] = .string(sex.rawValue) }
        if let birthYear { fields["birthYear"] = .number(Double(birthYear)) }
        if let formula { fields["oneRmFormula"] = .string(formula.rawValue) }
        if let defaultPolicy { fields["progDefault"] = .string(defaultPolicy.rawValue) }
        self.init(record: .object(fields))
    }
}

/// A routine slot with optional mode-specific settings including custom increments and equipment.
public struct ProgressionTarget: Sendable {
    /// Original flat record, including unrecognized fields retained for compatibility.
    public let record: JSONValue
    private let load: Mass?

    /// Reads a stored target. Existing numeric weights have the profile's unit.
    public init(record: JSONValue) {
        self.record = record
        load = nil
    }

    /// Constructs a reps target. A tagged load is converted to the profile's unit at prescription time.
    public init(
        exerciseID: String, sets: Int, reps: Int, minimumReps: Int? = nil, maximumSets: Int? = nil,
        weight: Mass? = nil, policy: ProgressionPolicy? = nil, perSide: Bool = false
    ) {
        var fields: [String: JSONValue] = [
            "id": .string(exerciseID), "sets": .number(Double(sets)),
            "reps": .number(Double(reps)),
        ]
        if let minimumReps { fields["repsMin"] = .number(Double(minimumReps)) }
        if let maximumSets { fields["setsMax"] = .number(Double(maximumSets)) }
        if let policy { fields["prog"] = .string(policy.rawValue) }
        if perSide { fields["side"] = true }
        record = .object(fields)
        load = weight
    }

    /// The exact target record to stamp on the workout, with its numeric weight in the selected unit.
    public func stored(in unit: MassUnit) -> JSONValue {
        guard let load else { return record }
        var fields = record.cvObject
        fields["weight"] = .number(load.value(in: unit))
        return .object(fields)
    }
}

/// A proposed workout target. Absent metrics leave the corresponding fields in the workout alone.
public struct ProgressionPrescription: Sendable {
    /// Policy identifier used by the routine editor.
    public let policy: ProgressionPolicy
    /// The requested change for the next training session.
    public let kind: PrescriptionKind
    /// External load for work sets when this rule changes the weight.
    public let weight: Mass?
    /// Unit of all saved numeric weights in the prescription.
    public let unit: MassUnit
    /// Original flat record, including unrecognized fields retained for compatibility.
    public let record: JSONValue
    /// Rep target shared across work sets, when prescribed.
    public var repetitions: Double? { record["reps"]?.cvNumber }
    /// Per-set rep targets when the prescription distinguishes individual sets.
    public var repetitionsBySet: [Double]? { record["rowReps"]?.cvArray.map(\.cvNumber) }
    /// Number of working sets prescribed.
    public var sets: Double? { record["sets"]?.cvNumber }
    /// Target duration for a timed hold, in seconds.
    public var holdSeconds: Double? { record["sec"]?.cvNumber }
    /// Prescribed interval between working sets, in seconds.
    public var restSeconds: Double? { record["rest"]?.cvNumber }
    /// Suggested next exercise for a completed ladder.
    public var nextExerciseID: String? { record["next"]?.cvText }
    /// Upstream reason key followed by its interpolation arguments for localization.
    public var reason: [JSONValue] { record.cvRows("why") }

    init(record: JSONValue, unit: MassUnit) throws {
        guard let policy = ProgressionPolicy(rawValue: record["policy"]?.cvText ?? ""),
            let kind = PrescriptionKind(rawValue: record["kind"]?.cvText ?? "")
        else {
            throw CocoaError(.coderReadCorrupt)
        }
        self.record = record
        self.unit = unit
        self.policy = policy
        self.kind = kind
        weight = record["weight"].map { Mass($0.cvNumber, unit: unit) }
    }
}

/// Isolated instance of the original progression and strength-level engine. Own one per caller.
public final class TrainingRules {
    let module: ScriptModule

    /// Loads the engine with the year used for age grading. Additional metadata supports custom
    /// exercises and imports beyond the bundled catalogue. Weight steps override per-lift defaults.
    public init(
        year: Int = Calendar(identifier: .gregorian).component(.year, from: Date()),
        catalogue: ExerciseCatalogue? = nil, additionalExercises: [ExerciseMovement] = [], kilogramStep: Double? = nil,
        poundStep: Double? = nil
    ) throws {
        module = try ScriptModule(resource: "TrainingRules")
        _ = try module.call("configureAssessmentYear", [.number(Double(year))])
        let catalogue = try catalogue ?? ExerciseCatalogue()
        let movements = catalogue.exercises.map(\.movement) + additionalExercises
        let rows: [JSONValue] = movements.map {
            [
                "id": .string($0.id), "n": .string($0.name), "bp": .string($0.bodyPart),
                "eq": .string($0.equipment), "custom": .bool($0.custom),
            ]
        }
        _ = try module.call("registerExercises", [.array(rows)])
        var steps: [String: JSONValue] = [:]
        if let kilogramStep { steps["kg"] = .number(kilogramStep) }
        if let poundStep { steps["lb"] = .number(poundStep) }
        if !steps.isEmpty { _ = try module.call("configureWeightSteps", [.object(steps)]) }
    }

    /// Options for the routine editor in upstream order. Keys can be localized in English or Spanish.
    public func policies(for mode: ProgressionMode) throws -> [ProgressionOption] {
        try module.call("progressionOptions", [.string(mode.rawValue)]).cvArray.map { row in
            guard let policy = row["policy"]?.cvText.flatMap(ProgressionPolicy.init(rawValue:)),
                let name = row["name"]?.cvText, let detail = row["detail"]?.cvText
            else {
                throw CocoaError(.coderReadCorrupt)
            }
            let misses: Int? = if case .number(let n) = row["misses"] { Int(exactly: n) } else { nil }
            return ProgressionOption(policy: policy, nameKey: name, detailKey: detail, missesBeforeDeload: misses)
        }
    }

    /// Derives the next target using the slot, its routine and this profile's actual training history.
    public func prescription(
        for target: ProgressionTarget, history: TrainingHistory,
        routine: JSONValue = [:]
    ) throws -> ProgressionPrescription {
        let result = try module.call(
            "recordedPrescription", [history.record, target.stored(in: history.unit), routine])
        guard let plan = result["plan"], let unit = result["unit"]?.cvText.flatMap(MassUnit.init(rawValue:)) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return try ProgressionPrescription(record: plan, unit: unit)
    }

    /// Applies a target to open rows, respecting logged sets, completed sides and warm-up floors.
    /// The numeric row fields use the prescription's unit, including an exercise-specific pin.
    public func applying(
        _ prescription: ProgressionPrescription, to rows: [JSONValue], step: Mass,
        barFloor: Mass? = nil, assisted: Bool = false
    ) throws -> [JSONValue] {
        let unit = prescription.unit
        let result = try module.call(
            "applyPrescription",
            [
                .array(rows), prescription.record,
                .number(step.value(in: unit)), .number(barFloor?.value(in: unit) ?? 0), .bool(assisted),
            ])
        return result.cvArray
    }

    /// Reapplies a saved prescription to existing rows, including old plans that only contain a kind
    /// and changed fields. Supply ascending rack weights to use a discrete inventory instead of a step.
    public func applying(
        savedPlan: JSONValue?, to rows: [WorkoutSetRecord], in unit: MassUnit,
        step: Mass? = nil, availableWeights: [Mass]? = nil,
        barFloor: Mass? = nil, assisted: Bool = false
    ) throws -> [WorkoutSetRecord] {
        let grid: JSONValue =
            availableWeights.map { weights in
                .array(weights.map { .number($0.value(in: unit)) })
            } ?? .number(step?.value(in: unit) ?? 2.5)
        let raw = try module.call(
            "applyPrescription",
            [
                .array(rows.map { .object($0.fields) }), savedPlan ?? .null, grid,
                .number(barFloor?.value(in: unit) ?? 0), .bool(assisted),
            ])
        return raw.cvArray.map { WorkoutSetRecord($0.cvObject) }
    }

    /// Moves the weight stepper in whole taps on the same grid as the prescription engine.
    public func stepped(_ weight: Mass, by increment: Mass, direction: Int) throws -> Mass {
        let unit = weight.unit
        let result = try module.call(
            "stepWeight",
            [
                .number(weight.value(in: unit)), .number(increment.value(in: unit)),
                .number(Double(direction)),
            ])
        return Mass(result.cvNumber, unit: unit)
    }

    /// Retrieves the policy label and the original reason token and arguments for localization.
    /// Programme and deload-week overrides can also carry additional programme metadata.
    public func guidance(for plan: JSONValue?) throws -> JSONValue? {
        let result = try module.call("progressionGuidance", [plan ?? .null])
        return result == .null ? nil : result
    }

    /// Captures the original plan alongside the prescribed target so future edits can be detected.
    public func planned(_ target: ProgressionTarget, in unit: MassUnit) throws -> JSONValue {
        try module.call("plannedOf", [target.stored(in: unit)])
    }

    /// Checks a persisted plan stamp against today's routine, accepting older stamps with missing fields.
    public func planChanged(_ stamp: JSONValue?, to target: ProgressionTarget, in unit: MassUnit) throws -> Bool {
        try module.call("planChanged", [stamp ?? .null, target.stored(in: unit)]) == .bool(true)
    }

    /// The configured increment for this lift, including the heavier default for lower-body exercises.
    public func increment(for target: ProgressionTarget, in unit: MassUnit) throws -> Mass {
        let value = try module.call("weightIncrement", [target.stored(in: unit), .string(unit.rawValue)])
        return Mass(value.cvNumber, unit: unit)
    }
}
