// SPDX-License-Identifier: AGPL-3.0-only
// Port of openGym workout-model.test.js at e4a68a94, including its 51 upstream scenarios.
import XCTest

@testable import OpenGymCore

final class WorkoutModelTests: XCTestCase {
    func testUpstreamScenariosAndLegacyRows() throws {
        struct Case: Decodable {
            let name, origin: String
            let args: [JSONValue]
            let expected: JSONValue
        }
        let editor = try WorkoutSetEditor()
        let cases = try plannerCases("workout-model", as: Case.self)
        for t in cases {
            let a = t.args
            let row = a[0]
            let x = a.count > 1 ? a[1] : .null
            let fallback = x.workoutToken
            let actual: JSONValue
            switch t.name {
            case "phaseForSet": actual = .string(WorkoutModel.phaseForSet(row))
            case "isWarmupRow": actual = .bool(WorkoutModel.isWarmupRow(row))
            case "setType": actual = .string(WorkoutModel.setType(row))
            case "isDropSet": actual = .bool(WorkoutModel.setType(row) == "dropset")
            case "isRestPauseSet": actual = .bool(WorkoutModel.setType(row) == "restpause")
            case "isClusterSet": actual = .bool(WorkoutModel.isClusterSet(row))
            case "isFailureSet": actual = .bool(WorkoutModel.isFailureSet(row))
            case "dropsOf": actual = .array(WorkoutModel.dropsOf(row))
            case "clustersOf": actual = .array(WorkoutModel.clustersOf(row))
            case "extraVolumeOf": actual = .number(WorkoutModel.extraVolumeOf(row))
            case "isSideSet": actual = .bool(WorkoutModel.isSideSet(row))
            case "hasCompletedWork": actual = .bool(WorkoutModel.hasCompletedWork(row))
            case "completedVolumeOf": actual = .number(WorkoutModel.completedVolumeOf(row))
            case "syncSideAggregate": actual = WorkoutModel.syncSideAggregate(row)
            case "makeSideSet": actual = WorkoutModel.makeSideSet(row)
            case "modeForSet": actual = .string(WorkoutModel.modeForSet(row, target: x))
            case "modeForEntry":
                actual =
                    WorkoutModel.modeForEntry(row, fallback: fallback.isEmpty ? nil : fallback).map(JSONValue.string)
                    ?? .null
            case "normalizeMode": actual = .string(WorkoutModel.normalizeMode(row, fallback: fallback))
            case "nextDropWeight":
                let grid = a.count > 2 ? a[2] : .null
                let snap: ((Double) -> Double)? = grid["snapExample"] == nil ? nil : { floor($0 / 10) * 10 }
                actual = .number(
                    WorkoutModel.nextDropWeight(
                        row.workoutNumber, percent: x.workoutNumber, grid: grid.workoutNumber, snap: snap))
            case "nextBurstReps": actual = .number(Double(WorkoutModel.nextBurstReps(row.workoutNumber)))
            case "splitClusterReps":
                actual = .array(
                    WorkoutModel.splitClusterReps(row.workoutNumber, size: x.workoutNumber).map { .number(Double($0)) })
            case "splitBurstReps":
                actual = .array(WorkoutModel.splitBurstReps(row.workoutNumber).map { .number(Double($0)) })
            default: actual = try editor.editRow(t.name, a)
            }
            XCTAssertEqual(actual, t.expected, t.name + " / " + t.origin)
        }
        XCTAssertEqual(Set(cases.map(\.origin)).subtracting(["grid"]).count, 51)
    }

    func testPublicEditorPreservesAsymmetricLoadsAndMetadata() throws {
        let editor = try WorkoutSetEditor()
        let initial = WorkoutSetRecord(["w": 25, "r": 12, "source": "import"])
        var row = try editor.apply(.makeSideSet, to: initial)
        row = try editor.apply(.setSideField(.right, field: "w", value: 20), to: row)
        row = try editor.addSideDrop(to: row, percent: 20, snap: { .kilograms(floor($0.kilograms / 5) * 5) })
        let value = JSONValue.object(row.fields)
        XCTAssertEqual(value["source"], "import")
        XCTAssertEqual(WorkoutModel.dropsOf(value["sides"]!["L"]!).first?["w"], 20)
        XCTAssertEqual(WorkoutModel.dropsOf(value["sides"]!["R"]!).first?["w"], 15)
    }
    func testMassUnitsAndMalformedRepCounts() throws {
        XCTAssertEqual(WorkoutModel.nextDropWeight(.pounds(100), percent: 20, grid: .pounds(5)), .pounds(80))
        XCTAssertEqual(
            WorkoutModel.nextDropWeight(.kilograms(100), percent: 20, grid: .pounds(11.023113109)).kilograms, 80,
            accuracy: 0.001)
        let editor = try WorkoutSetEditor()
        let row = try editor.apply(.addDrop(weight: .pounds(10), reps: 4), to: WorkoutSetRecord(), unit: .lb)
        XCTAssertEqual(WorkoutModel.dropsOf(.object(row.fields)).first?["w"], 10)
        for invalid: Double in [.infinity, -.infinity, .nan, Double.greatestFiniteMagnitude] {
            XCTAssertEqual(WorkoutModel.nextBurstReps(invalid), 1)
            XCTAssertTrue(WorkoutModel.splitBurstReps(invalid).isEmpty)
            XCTAssertTrue(WorkoutModel.splitClusterReps(invalid, size: 3).isEmpty)
        }
        XCTAssertEqual(WorkoutModel.splitClusterReps(1_000_000_000, size: 1).count, 1_000_000_000)
    }

}
