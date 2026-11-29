// SPDX-License-Identifier: AGPL-3.0-only
// openGym progression, strength-level, speed, incline and typo-check test suites at e4a68a94.
import Foundation
import XCTest

@testable import OpenGymCore

private struct AdvancedVector: Decodable {
    let label, fn: String
    let args: [JSONValue]
    let result: JSONValue
    let decimals: Int?
    func argument(_ index: Int) -> JSONValue {
        guard args.indices.contains(index), args[index]["$undefined"] == nil else { return .null }
        return args[index]
    }
}

private func fixture<T: Decodable>(_ name: String) throws -> T {
    let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Golden"))
    return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}

private func movement(_ value: JSONValue) -> ExerciseMovement? {
    guard case .object = value else { return nil }
    return ExerciseMovement(
        id: value["id"]?.cvText ?? "", name: value["n"]?.cvText ?? "",
        bodyPart: value["bp"]?.cvText ?? "", equipment: value["eq"]?.cvText ?? "",
        custom: value["custom"] == true)
}

final class AdvancedRulesTests: XCTestCase {
    private func rulesGolden(_ name: String) throws {
        let vectors: [AdvancedVector] = try fixture(name)
        let metadata: [JSONValue] = try fixture(name + "-exercise-inputs")
        let rules = try TrainingRules(year: 2026, additionalExercises: metadata.compactMap(movement))
        for (offset, v) in vectors.enumerated() {
            let args = v.args.indices.map(v.argument)
            let result = try rules.module.call(v.fn, args)
            let context = "\(name)[\(offset)] \(v.fn) — \(v.label)"
            XCTAssertEqual(result, v.result, context)
            try checkPublicAPI(rules, vector: v, context: context)
        }
    }

    private func checkPublicAPI(_ rules: TrainingRules, vector v: AdvancedVector, context: String) throws {
        let a = v.argument(0)
        let b = v.argument(1)
        let c = v.argument(2)
        switch v.fn {
        case "progressionOptions":
            let mode = try XCTUnwrap(a.cvText.flatMap(ProgressionMode.init(rawValue:)))
            let options = try rules.policies(for: mode)
            let actual: [JSONValue] = options.map { option in
                [
                    "policy": .string(option.policy.rawValue), "name": .string(option.nameKey),
                    "detail": .string(option.detailKey),
                    "misses": option.missesBeforeDeload.map { .number(Double($0)) } ?? .null,
                ]
            }
            XCTAssertEqual(.array(actual), v.result, context)
        case "strengthRankName":
            let rank = try XCTUnwrap(a.cvText.flatMap(StrengthRank.init(rawValue:)))
            XCTAssertEqual(try rules.nameKey(for: rank), v.result.cvText, context)
        case "nextPrescription":
            let plan = try rules.prescription(
                for: ProgressionTarget(record: b), history: TrainingHistory(record: a), routine: c)
            XCTAssertEqual(plan.record, v.result, context)
            XCTAssertEqual(plan.weight?.value(in: plan.unit), v.result["weight"]?.cvNumber, context)
        case "applyPrescription":
            let rack: [Mass]? = if case .array(let weights) = c { weights.map { .kilograms($0.cvNumber) } } else { nil }
            let step: Mass? = if case .number(let value) = c { .kilograms(value) } else { nil }
            let floor = Mass.kilograms(v.argument(3).cvNumber)
            let updated = try rules.applying(
                savedPlan: b, to: a.cvArray.map { WorkoutSetRecord($0.cvObject) }, in: .kg,
                step: step, availableWeights: rack, barFloor: floor, assisted: v.argument(4) == true)
            XCTAssertEqual(.array(updated.map { .object($0.fields) }), v.result, context)
            if rack == nil, let plan = try? ProgressionPrescription(record: b, unit: .kg) {
                let open = try rules.applying(
                    plan, to: a.cvArray, step: step ?? .kilograms(2.5),
                    barFloor: floor, assisted: v.argument(4) == true)
                XCTAssertEqual(.array(open), v.result, context)
            }
        case "recordedPrescription":
            let plan = try rules.prescription(
                for: ProgressionTarget(record: b), history: TrainingHistory(record: a), routine: c)
            XCTAssertEqual(plan.record, v.result["plan"], context)
            XCTAssertEqual(plan.unit.rawValue, v.result["unit"]?.cvText, context)
        case "weightIncrement", "defaultIncrement":
            let unit = MassUnit(rawValue: b.cvText ?? "") ?? .kg
            let target = ProgressionTarget(record: v.fn == "defaultIncrement" ? ["id": a] : a)
            XCTAssertEqual(try rules.increment(for: target, in: unit).value(in: unit), v.result.cvNumber, context)
        case "plannedOf":
            XCTAssertEqual(try rules.planned(ProgressionTarget(record: a), in: .kg), v.result, context)
        case "planChanged":
            XCTAssertEqual(
                try rules.planChanged(a, to: ProgressionTarget(record: b), in: .kg), v.result == true, context)
        case "stepWeight":
            XCTAssertEqual(
                try rules.stepped(.kilograms(a.cvNumber), by: .kilograms(b.cvNumber), direction: Int(c.cvNumber)),
                .kilograms(v.result.cvNumber), context)
        case "progressionGuidance":
            XCTAssertEqual(try rules.guidance(for: a) ?? .null, v.result, context)
        case "liftOf":
            XCTAssertEqual(try rules.standard(for: a.cvText ?? "")?.rawValue, v.result.cvText, context)
        case "thresholdsFor":
            if let lift = a.cvText.flatMap(StandardLift.init(rawValue:)) {
                let sex = b["sex"]?.cvText.flatMap(StrengthSex.init(rawValue:))
                let age = b["age"].flatMap { $0 == .null ? nil : $0.cvNumber }
                XCTAssertEqual(
                    try rules.thresholds(for: lift, sex: sex, age: age), v.result.cvArray.map(\.cvNumber), context)
            }
        case "strengthLevel":
            let history = TrainingHistory(record: a)
            let formula = c["formula"]?.cvText.flatMap(StrengthFormula.init(rawValue:))
            let value = try rules.strength(for: b.cvText ?? "", history: history, formula: formula)
            XCTAssertEqual(value?.rank.rawValue, v.result["name"]?.cvText, context)
            XCTAssertEqual(value?.estimatedMaximum.value(in: history.unit), v.result["e1rm"]?.cvNumber, context)
            XCTAssertEqual(value?.bodyweight.value(in: history.unit), v.result["bw"]?.cvNumber, context)
            XCTAssertEqual(value?.nextWeight?.value(in: history.unit), v.result["next"]?["weight"]?.cvNumber, context)
            XCTAssertEqual(value?.ratio, v.result["ratio"]?.cvNumber, context)
        case "strengthLevels":
            let values = try rules.strengths(in: TrainingHistory(record: a))
            XCTAssertEqual(values.map(\.exerciseID), v.result.cvArray.compactMap { $0["id"]?.cvText }, context)
        default: break  // Intermediate helpers are covered by the raw comparison and their calling rules.
        }
    }

    func testProgressionCases() throws { try rulesGolden("progression") }
    func testStrengthLevelCases() throws { try rulesGolden("strength-level") }

    func testTypedProgressionFromCompletedWorkout() throws {
        let rules = try TrainingRules(year: 2026)
        let set: JSONValue = ["w": 60, "r": 5, "done": true]
        let target = ProgressionTarget(exerciseID: "0025", sets: 3, reps: 5, weight: .kilograms(60))
        let entry: JSONValue = ["id": "0025", "target": target.stored(in: .kg), "sets": [set, set, set]]
        let history = TrainingHistory(workouts: [["entries": [entry]]])
        let result = try rules.prescription(for: target, history: history)
        XCTAssertEqual(result.kind, .up)
        XCTAssertEqual(result.weight, .kilograms(62.5))
        let updated = try rules.applying(result, to: [set, ["w": 60, "r": 5, "done": false]], step: .kilograms(2.5))
        XCTAssertEqual(updated[0], set)
        XCTAssertEqual(updated[1]["w"], 62.5)
        XCTAssertFalse(try rules.planChanged(rules.planned(target, in: .kg), to: target, in: .kg))
        XCTAssertEqual(try rules.increment(for: target, in: .lb), .pounds(5))
    }

    func testTypedStrengthAssessmentInProfileUnits() throws {
        let rules = try TrainingRules(year: 2026)
        let entry: JSONValue = ["id": "0025", "sets": [["w": 220, "r": 1, "done": true]]]
        let history = TrainingHistory(
            unit: .lb, workouts: [["entries": [entry]]], weighIns: [.pounds(176)], sex: .female)
        let result = try XCTUnwrap(rules.strength(for: "0025", history: history))
        XCTAssertEqual(result.rank, .advanced)
        XCTAssertEqual(result.estimatedMaximum, .pounds(220))
        XCTAssertEqual(result.nextWeight, .pounds(264))
        XCTAssertEqual(try rules.strengths(in: history).map(\.exerciseID), ["0025"])
        XCTAssertNil(try rules.standard(for: "unknown"))
        XCTAssertEqual(try rules.thresholds(for: .bench, sex: .female), [0.25, 0.5, 0.75, 1, 1.5])
    }

    func testSpeedCases() throws {
        let vectors: [AdvancedVector] = try fixture("speed")
        for (index, v) in vectors.enumerated() {
            let first = v.argument(0)
            let unit = SpeedUnit(preference: v.argument(1).cvText)
            let result: JSONValue
            switch v.fn {
            case "speedUnitOf":
                let mass = MassUnit(rawValue: first["unit"]?.cvText ?? "") ?? .kg
                result = .string(SpeedUnit(preference: first["speedUnit"]?.cvText, massUnit: mass).rawValue)
            case "speedLabel": result = .string(SpeedUnit(preference: first.cvText).label)
            case "toSpeed": result = CardioSpeed.display(field: first, in: unit)
            case "fromSpeed": result = CardioSpeed.stored(field: first, from: unit)
            case "fmtSpeed":
                result = .string(CardioSpeed.formatted(first.cvNumber, in: unit, decimals: v.decimals ?? 1))
            default: return XCTFail("Unknown speed function " + v.fn)
            }
            XCTAssertEqual(result, v.result, "\(index) \(v.fn) — \(v.label)")
        }
    }

    func testInclineCases() throws {
        let vectors: [AdvancedVector] = try fixture("incline")
        func row(_ value: JSONValue) -> CardioSettings {
            CardioSettings(incline: value["incline"]?.cvNumber, level: value["level"]?.cvNumber)
        }
        for (index, v) in vectors.enumerated() {
            let first = v.argument(0)
            let numeric = first == .null || first == "" ? nil : first.cvNumber
            let result: JSONValue
            switch v.fn {
            case "clampIncline": result = CardioColumn.clampIncline(numeric).map(JSONValue.number) ?? .null
            case "clampLevel": result = CardioColumn.clampLevel(numeric).map { .number(Double($0)) } ?? .null
            case "inclineFits": result = .bool(CardioColumn.incline.fits(movement(first)))
            case "levelFits": result = .bool(CardioColumn.level.fits(movement(first)))
            case "hasIncline": result = .bool(row(first).carried.incline != nil)
            case "hasLevel": result = .bool(row(first).carried.level != nil)
            case "inclineFrom": result = row(first).carried.incline.map { ["incline": .number($0)] } ?? [:]
            case "levelFrom": result = row(first).carried.level.map { ["level": .number($0)] } ?? [:]
            case "cardioCol":
                let column = CardioColumn.select(for: movement(first), rows: v.argument(1).cvArray.map(row))
                result = column.map { .string($0.rawValue) } ?? .null
            default: return XCTFail("Unknown incline function " + v.fn)
            }
            XCTAssertEqual(result, v.result, "\(index) \(v.fn) — \(v.label)")
        }
    }

    func testTypoCases() throws {
        let vectors: [AdvancedVector] = try fixture("typo-check")
        for (index, v) in vectors.enumerated() {
            let a = v.argument(0)
            let b = v.argument(1)
            let options = v.argument(2)
            let result: JSONValue
            switch v.fn {
            case "bestsFor":
                let best = TypoCheck.bests(for: b.cvText ?? "", in: TrainingHistory(workouts: a.cvArray))
                result = ["w": .number(best.weight.kilograms), "r": .number(best.repetitions)]
            case "lastRowFor":
                result =
                    TypoCheck.previousRow(
                        in: a.cvArray, for: b.cvArray, at: Int(options.cvNumber),
                        side: v.argument(3).cvText.flatMap(WorkoutSide.init(rawValue:))) ?? .null
            case "oddValues":
                let unit = MassUnit(rawValue: options["unit"]?.cvText ?? "") ?? .kg
                let warnings = TypoCheck.warnings(
                    for: LiftNumbers(row: a, unit: unit), best: LiftNumbers(row: b, unit: unit),
                    last: options["last"].map { LiftNumbers(row: $0, unit: unit) },
                    assisted: options["assisted"] == true)
                result = .array(
                    warnings.map { warning in
                        var fields: [String: JSONValue]
                        let low: Bool
                        switch warning {
                        case .weight(let typed, let reference, let isLow):
                            fields = [
                                "f": "w", "typed": .number(typed.value(in: unit)),
                                "ref": .number(reference.value(in: unit)),
                            ]
                            low = isLow
                        case .repetitions(let typed, let reference, let isLow):
                            fields = ["f": "r", "typed": .number(typed), "ref": .number(reference)]
                            low = isLow
                        }
                        if low { fields["low"] = true }
                        return .object(fields)
                    })
            default: return XCTFail("Unknown typo-check function " + v.fn)
            }
            XCTAssertEqual(result, v.result, "\(index) \(v.fn) — \(v.label)")
        }
    }
}
