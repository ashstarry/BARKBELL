// SPDX-License-Identifier: AGPL-3.0-only
// Ports of openGym starter, equipment, machine-kinds, exercise-substitutes and active-exercise-swap tests at e4a68a94.
import Foundation
import XCTest

@testable import OpenGymCore

func plannerCases<T: Decodable>(_ name: String, as: T.Type) throws -> [T] {
    let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Golden"))
    return try JSONDecoder().decode([T].self, from: Data(contentsOf: url))
}

private func asJSON<T: Encodable>(_ value: T) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
}

final class PlannerTests: XCTestCase {
    func testAllIllustratedExercisesInBothLanguages() throws {
        struct Row: Decodable {
            let id, name, bodyPart, equipment, target, esName, esBody, esEquipment, esTarget: String
            let secondary, steps, esSteps, esSecondary: [String]
        }
        let c = try ExerciseCatalogue()
        let rows = try plannerCases("exercise-catalogue", as: Row.self)
        XCTAssertEqual(rows.count, ExerciseCatalogue.rosterSize)
        XCTAssertEqual(rows.count, 215)
        XCTAssertEqual(c.exercises.map(\.id), rows.map(\.id))
        for row in rows {
            let e = try XCTUnwrap(c[row.id])
            let en = e.text(.english)
            let es = e.text(.spanish)
            XCTAssertEqual(
                [en.name, en.bodyPart, en.equipment, en.target], [row.name, row.bodyPart, row.equipment, row.target])
            XCTAssertEqual(en.secondaryMuscles, row.secondary)
            XCTAssertEqual(en.instructions, row.steps)
            XCTAssertEqual(
                [es.name, es.bodyPart, es.equipment, es.target],
                [row.esName, row.esBody, row.esEquipment, row.esTarget])
            XCTAssertEqual(es.secondaryMuscles, row.esSecondary)
            XCTAssertEqual(es.instructions, row.esSteps)
            XCTAssertFalse(es.instructions.isEmpty)
        }
        XCTAssertNil(c["25"])
        XCTAssertNil(c["outside"])
    }

    func testMachineTaxonomy() throws {
        struct Case: Decodable {
            let op: String
            let id, q, summary, removable: String?
            let value: JSONValue?
            let equipment, machines, clean, covered, available: [String]?
            let fields, removed: MachineSelection?
        }
        let kinds = try MachineKinds()
        let c = try ExerciseCatalogue()
        XCTAssertEqual(kinds.kinds.count, 27)
        XCTAssertEqual(kinds.groups.count, 5)
        for k in kinds.kinds {
            XCTAssertTrue(k.count > 0)
            XCTAssertTrue(kinds.groups.contains { $0.id == k.group })
            XCTAssertTrue(kinds.search(k.label.es, language: .spanish).contains { $0.id == k.id })
        }
        for t in try plannerCases("machine-kinds", as: Case.self) {
            switch t.op {
            case "classify":
                let ex = try XCTUnwrap(c[try XCTUnwrap(t.id)]?.movement)
                XCTAssertEqual(kinds.kind(of: ex).map(JSONValue.string), t.value)
            case "search":
                XCTAssertEqual(try asJSON(kinds.search(try XCTUnwrap(t.q)).map(\.id)), t.value)
            case "fields":
                let eq = try XCTUnwrap(t.equipment)
                let m = try XCTUnwrap(t.machines)
                let p = EquipmentProfile(id: "gym", equipment: eq, machines: m)
                XCTAssertEqual(kinds.profileMachines(m), t.clean)
                XCTAssertEqual(kinds.kinds(forEquipment: eq), t.covered)
                XCTAssertEqual(kinds.machines(of: p), t.available)
                XCTAssertEqual(kinds.summary(p), t.summary)
                XCTAssertEqual(kinds.fields(equipment: eq, machines: m), t.fields)
                XCTAssertEqual(kinds.removing("leg-press", from: p), t.removed)
                XCTAssertEqual(kinds.removableKind(try XCTUnwrap(c["2267"]?.movement), in: p), t.removable)
            default: XCTFail(t.op)
            }
        }
    }

    func testEquipmentAndLegacyProfiles() throws {
        struct Probe: Decodable {
            let id, name, equipment: String
            let machineKind: String?
            let needs, kit: [String]
        }
        struct Mask: Decodable {
            let equipment, machines: [String]
            let yes: Bool
        }
        struct Case: Decodable {
            let op: String
            let ex: Probe?
            let masks: [Mask]?
            let needs: [String]?
            let p, active: EquipmentProfile?
            let bench, displayed, inList: BenchKind?
            let enabled, none: Bool?
            let migrated, checklist: [String]?
            let usable: [Bool]?
        }
        let rules = try Equipment()
        let c = try ExerciseCatalogue()
        for t in try plannerCases("equipment", as: Case.self) {
            if t.op == "exercise" || t.op == "historical" {
                let x = try XCTUnwrap(t.ex)
                let ex = ExerciseMovement(
                    id: x.id, name: x.name, equipment: x.equipment, needs: x.needs, kit: x.kit,
                    machineKind: x.machineKind)
                XCTAssertEqual(Equipment.accessories(of: ex), t.needs, x.name)
                if t.op == "historical" {
                    let machineKit = [
                        "leverage machine", "sled machine", "smith machine", "assisted", "dumbbell", "bench",
                        "pull-up bar",
                    ]
                    let kits = [[], ["dumbbell"], ["leverage machine"], machineKit, rules.all]
                    XCTAssertEqual(kits.map { rules.available(ex, equipment: $0) }, t.usable, ex.id)
                    continue
                }
                for m in try XCTUnwrap(t.masks) {
                    XCTAssertEqual(rules.available(ex, equipment: m.equipment, machines: m.machines), m.yes, x.name)
                }
            } else {
                let p = try XCTUnwrap(t.p)
                let bench = try XCTUnwrap(t.bench)
                let settings = EquipmentSettings(
                    filtersEnabled: try XCTUnwrap(t.enabled), profiles: [p], activeID: "g",
                    bench: bench, noDumbbells: try XCTUnwrap(t.none))
                XCTAssertEqual(rules.benchKind(of: settings), t.displayed)
                XCTAssertEqual(rules.activeProfile(settings), t.active)
                XCTAssertEqual(Equipment.profileEquipment(p), t.migrated)
                XCTAssertEqual(Equipment.bench(in: p.equipment), t.inList)
                XCTAssertEqual(Equipment.withBench(p.equipment, bench), t.checklist)
                let probes = try ["0025", "0047", "0289", "0314", "0662", "0585", "2267", "3381"].map {
                    try XCTUnwrap(c[$0]?.movement)
                }
                XCTAssertEqual(probes.map { rules.available($0, settings: settings) }, t.usable)
            }
        }
        XCTAssertEqual(
            Equipment.cleanKit(["  Sandbag  ", "sandbag", "", "Ri\t ngs", "7"]), ["Sandbag", "Ri ngs", "7"])
        XCTAssertEqual(Equipment.cleanKit((0..<40).map(String.init)).count, 24)
        XCTAssertEqual(Equipment.cleanKit([String(repeating: "a", count: 40)]).first?.count, 30)
        let needed = ExerciseMovement(id: "c", equipment: "body weight", kit: ["sANDBAG"])
        let home = EquipmentProfile(id: "g", kit: ["Rings"])
        XCTAssertEqual(Equipment.knownKit(profiles: [home], exercises: [needed]), ["Rings", "sANDBAG"])
        XCTAssertFalse(rules.available(needed, settings: .init(filtersEnabled: true, profiles: [home], activeID: "g")))
        XCTAssertTrue(Equipment.kitAvailable(profile: ["  Sandbag"], needed: needed.kit))
        XCTAssertEqual(Equipment.newProfile("Home", makeID: { "fixed" }), EquipmentProfile(id: "fixed", name: "Home"))
        XCTAssertTrue(["clubbell", "macebell"].allSatisfy(rules.all.contains))
    }

    func testSubstituteSuggestionsAndAllRosterBoundaries() throws {
        struct Subject: Decodable {
            let target, mainMuscle, category: String
            let secondaryMuscles: [String]
        }
        struct Row: Decodable {
            let id: String
            let subject: Subject?
            let pool: Int
            let suggested, related: [String]
        }
        let c = try ExerciseCatalogue()
        let s = try ExerciseSubstitutes()
        let e = try Equipment()
        let all = c.exercises.map(\.movement)
        let outsider = ExerciseMovement(
            id: "outside", name: "nearest", bodyPart: "chest", target: "pectorals", category: "strength")
        let pools = [
            all, Array(all.reversed()), all.filter { e.available($0, equipment: ["dumbbell"]) },
            ["0025", "0308", "0405", "0289", "0662"].compactMap { c[$0]?.movement },
            ["0662", "0289", "0748", "0576"].compactMap { c[$0]?.movement },
        ]
        for row in try plannerCases("exercise-substitutes", as: Row.self) {
            let ex =
                row.subject.map {
                    ExerciseMovement(
                        id: row.id, target: $0.target, mainMuscle: $0.mainMuscle,
                        category: $0.category, secondaryMuscles: $0.secondaryMuscles)
                } ?? c[row.id]?.movement
            let pool = [outsider] + pools[row.pool]
            XCTAssertEqual(s.suggested(pool, for: ex).map(\.id), row.suggested)
            XCTAssertEqual(s.related(pool, for: ex).map(\.id), row.related)
        }
        XCTAssertTrue(s.suggested(all, for: nil).isEmpty)
        XCTAssertTrue(s.related(all, for: ExerciseMovement(id: "missing")).isEmpty)
        let ids = s.families.values.flatMap { $0 }
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertTrue(ids.allSatisfy { c[$0] != nil })
        var custom = try XCTUnwrap(c["0025"]?.movement)
        custom.custom = true
        XCTAssertTrue(s.suggested(all, for: custom).isEmpty)
    }

    func testSafeOccurrenceSwap() throws {
        struct Row: Decodable {
            let active, expected: ActiveExerciseSession
            let index: Int
            let replacement: ActiveExerciseEntry
            let confirm: Bool
            let disposition: SwapGroupDisposition?
            let result: JSONValue?
        }
        let editor = try ActiveExerciseSwap()
        for row in try plannerCases("active-exercise-swap", as: Row.self) {
            var session = row.active
            let change = editor.swap(
                &session, index: row.index, replacement: row.replacement,
                loggedConfirmed: row.confirm, groupDisposition: row.disposition)
            let mapped: JSONValue?
            switch change {
            case nil: mapped = nil
            case .replaced(let i): mapped = ["inserted": false, "index": .number(Double(i))]
            case .inserted(let i): mapped = ["inserted": true, "index": .number(Double(i))]
            case .needsConfirmation(let group, let i):
                mapped = ["needsConfirmation": true, "grouped": .bool(group), "index": .number(Double(i))]
            }
            XCTAssertEqual(session, row.expected)
            XCTAssertEqual(mapped, row.result)
        }
        var active = ActiveExerciseSession(entries: [.init(fields: ["id": "0025"])])
        let legacy = try JSONDecoder().decode(
            ActiveExerciseSession.self, from: Data(#"{"started":100,"note":"old","entries":[{"id":"0025"}]}"#.utf8))
        XCTAssertEqual(legacy.cur, 0)
        XCTAssertEqual(try asJSON(legacy)["note"], "old")
        let original = active
        XCTAssertNil(
            editor.swap(&active, index: 0, replacement: .init(fields: ["id": "not-in-roster"]), loggedConfirmed: true))
        XCTAssertEqual(active, original)
    }

    func testEveryStarterTemplateAndEquipmentCombination() throws {
        struct Row: Decodable {
            let operation, id: String
            let equipment, machines, taken: [String]?
            let expected, upstream: JSONValue?
        }
        let p = try StarterPlanner()
        let roster = Set(p.catalogue.exercises.map(\.id))
        var differedFromFullCatalogue = false
        for row in try plannerCases("starter", as: Row.self) {
            var serial = 0
            func fresh() -> String {
                defer { serial += 1 }
                return "routine-\(serial)"
            }
            switch row.operation {
            case "plan":
                let plan = try XCTUnwrap(
                    p.buildStarterPlan(row.id, equipment: row.equipment, machines: row.machines ?? [], makeID: fresh))
                let actual = try asJSON(plan)
                XCTAssertEqual(actual, row.expected, "\(row.id), \(String(describing: row.equipment))")
                if actual != row.upstream { differedFromFullCatalogue = true }
                let routineIDs = Set(plan.routines.map(\.id))
                XCTAssertTrue(plan.schedule.allSatisfy { routineIDs.contains($0.routineId) })
                for routine in plan.routines {
                    let ids = routine.ex.map(\.id)
                    XCTAssertEqual(ids.count, Set(ids).count)
                    XCTAssertTrue(Set(ids).isSubset(of: roster))
                    if let kit = row.equipment {
                        for id in ids {
                            XCTAssertTrue(
                                p.equipmentRules.available(
                                    try XCTUnwrap(p.catalogue[id]?.movement), equipment: kit,
                                    machines: row.machines ?? []))
                        }
                    }
                }
            case "programme":
                let programme = try XCTUnwrap(p.buildStarterProgramme(row.id, name: "Example", now: 42, makeID: fresh))
                    .programme
                XCTAssertEqual(try asJSON(programme), row.expected)
            case "substitute":
                let ex = try XCTUnwrap(p.catalogue[row.id]?.movement)
                let result = p.substituteFor(ex, equipment: try XCTUnwrap(row.equipment), taken: Set(row.taken ?? []))
                XCTAssertEqual(result.map { .string($0.id) }, row.expected)
            default: XCTFail(row.operation)
            }
        }
        XCTAssertTrue(differedFromFullCatalogue)
        XCTAssertNil(p.buildStarterPlan("unknown"))
        XCTAssertNil(p.buildStarterProgramme("unknown", name: "Test", now: 0))
        XCTAssertEqual(
            p.templates.map(\.id), ["ppl", "upper-lower", "full-body", "5x5", "home-bw", "dumbbells", "bands", "hotel"])
        let first = try XCTUnwrap(p.buildStarterPlan("ppl"))
        let second = try XCTUnwrap(p.buildStarterPlan("ppl"))
        XCTAssertEqual(first.routines.map(\.name), ["Push Day", "Pull Day", "Leg Day"])
        XCTAssertEqual(first.routines.map(\.emoji), ["barbell", "pullup", "legs"])
        XCTAssertEqual(Set((first.routines + second.routines).map(\.id)).count, 6)
        let week = try XCTUnwrap(p.week(equipment: [], days: [0, 4, 2, 2, 7], templateID: "home-bw"))
        XCTAssertEqual(week.schedule.map(\.day), [2, 4, 0])
        XCTAssertEqual(week.schedule.first?.routineId, week.schedule.last?.routineId)
        XCTAssertTrue(try XCTUnwrap(p.week(equipment: [], days: [])).schedule.isEmpty)
        let fit = p.fitRoutines(
            [
                .init(
                    key: "test", name: "test", emoji: "",
                    entries: [.init(id: "0463", sets: 3, amount: 40, mode: "time")])
            ], equipment: [])
        XCTAssertEqual(fit.routines[0].entries[0].mode, "time")
    }
    func testAllSubstitutionPathsRespectCallerAllowlist() throws {
        let catalog = try ExerciseCatalogue()
        let bench = try XCTUnwrap(catalog["0025"]?.movement)
        let permitted = try XCTUnwrap(catalog["0662"]?.movement)
        let alternatives = ["0289", "0662", "0748", "0576"].compactMap { catalog[$0]?.movement }
        let kit = ["dumbbell", "bench", "adjustable bench"]
        let full = try StarterPlanner()
        let closer = try XCTUnwrap(full.substituteFor(bench, equipment: kit))
        XCTAssertNotEqual(closer.id, permitted.id)
        let original = StarterRoutineTemplate(
            key: "bench", name: "Bench", emoji: "", entries: [.init(id: bench.id, sets: 3, amount: 8)])
        for allow: Set<String> in [[], [permitted.id, "outside"]] {
            let p = try StarterPlanner(allowedIDs: allow)
            let picker = try ExerciseSubstitutes(allowedIDs: allow)
            let activeSwap = try ActiveExerciseSwap(allowedIDs: allow)
            let expected = allow.contains(permitted.id) ? permitted.id : nil
            XCTAssertEqual(p.substituteFor(bench, equipment: kit)?.id, expected)
            XCTAssertEqual(p.fitRoutines([original], equipment: kit).routines.first?.entries.first?.id, expected)
            for built in [
                p.buildStarterPlan("ppl", equipment: kit), p.week(equipment: kit, days: [2, 6], templateID: "ppl"),
            ] {
                let fitted = try XCTUnwrap(built)
                let originalIDs = Set(try XCTUnwrap(full.buildStarterPlan("ppl")).routines.flatMap { $0.ex.map(\.id) })
                for entry in fitted.routines.flatMap(\.ex) where !originalIDs.contains(entry.id) {
                    XCTAssertEqual(entry.id, expected)
                }
                XCTAssertEqual(fitted.routines.flatMap(\.ex).contains { $0.id == permitted.id }, expected != nil)
            }
            XCTAssertEqual(picker.suggested(alternatives, for: bench).map(\.id), expected.map { [$0] } ?? [])
            XCTAssertEqual(picker.related(alternatives, for: bench).map(\.id), expected.map { [$0] } ?? [])
            var session = ActiveExerciseSession(entries: [.init(fields: ["id": "0025"])])
            let initial = session
            XCTAssertNil(activeSwap.swap(&session, index: 0, replacement: .init(fields: ["id": .string(closer.id)])))
            XCTAssertNil(activeSwap.swap(&session, index: 0, replacement: .init(fields: ["id": "outside"])))
            XCTAssertEqual(session, initial)
            XCTAssertEqual(
                activeSwap.swap(&session, index: 0, replacement: .init(fields: ["id": "0662"])),
                expected == nil ? nil : .replaced(index: 0))
        }
    }

    func testSpanishStarterTitlesAndLegacyEquipmentDecode() throws {
        let p = try StarterPlanner()
        XCTAssertEqual(
            p.starterRoutines(language: .spanish).map(\.name), ["Día de empuje", "Día de tirón", "Día de piernas"])
        for template in p.templates {
            let en = try XCTUnwrap(p.buildStarterPlan(template.id)).routines.map(\.name)
            let es = try XCTUnwrap(p.buildStarterPlan(template.id, language: .spanish)).routines.map(\.name)
            if template.id == "5x5" {
                XCTAssertEqual(en, es)
            } else {
                XCTAssertTrue(zip(en, es).allSatisfy { $0.0 != $0.1 })
            }
        }
        XCTAssertEqual(p.starterPlanOptions().map(\.days), [3, 4, 3, 3, 3, 3, 3, 2])
        XCTAssertEqual(p.starterProgrammeOptions().map(\.weeks), [4, 6, 12])
        XCTAssertEqual(p.awayPlans, ["home-bw", "dumbbells", "bands", "hotel"])
        XCTAssertEqual(p.starterPlanDays("hotel"), [2, 4])
        XCTAssertNil(p.starterPlanDays("missing"))
        let legacy = try JSONDecoder().decode(
            EquipmentProfile.self,
            from: Data(#"{"equipment":["roller"],"machines":[42,null,"smith","leg-press"],"kit":[7," Rings "]}"#.utf8))
        XCTAssertEqual(p.equipmentRules.machineKinds.profileMachines(legacy.machines ?? []), ["leg-press", "smith"])
        XCTAssertTrue(Equipment.profileEquipment(legacy).contains("massage ball"))
        XCTAssertEqual(Equipment.cleanKit(legacy.kit ?? []), ["7", "Rings"])
    }

}
