// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import SwiftData
import XCTest

final class CloudKitReadinessTests: XCTestCase {
    /// Every model of the store against CloudKit's rules (TASK-018 "Do" 1): attributes optional or defaulted,
    /// relationships optional with inverses and no deny rule, no uniqueness constraints. Includes what was added since
    /// the first check (import batches, the watch link's journal keys — JSON inside the existing journals — and the
    /// set's "filled from the plan" flag).
    func testContainerSchema() throws {
        let container = try BarkbellStore.makeContainer(inMemory:true)
        let entities = container.schema.entities
        var findings = Set<String>()
        for entity in entities {
            func record(_ name: String, _ problem: String) {
                findings.insert("CLOUDKIT \(entity.name).\(name) \(problem)")
            }
            for constraint in entity.uniquenessConstraints {
                record(constraint.joined(separator:"+"),"unique constraint")
            }
            for attribute in entity.attributes where !attribute.isTransient {
                if attribute.isUnique { record(attribute.name,"unique constraint") }
                if !attribute.isOptional && attribute.defaultValue == nil { record(attribute.name,"required without default") }
            }
            for relationship in entity.relationships {
                if relationship.isUnique { record(relationship.name,"unique constraint") }
                if !relationship.isOptional { record(relationship.name,"nonoptional relationship") }
                if relationship.inverseName == nil { record(relationship.name,"no inverse") }
                if relationship.deleteRule == .deny { record(relationship.name,"deny delete rule") }
            }
        }
        for finding in findings.sorted() { print(finding) }
        print("Schema entities walked: \(entities.count), problems: \(findings.count)")
        XCTAssertGreaterThanOrEqual(entities.count, 24)
        XCTAssertEqual(findings.sorted(), [])
        for name in ["ImportBatchRecord", "SetEntry", "ActiveTrainingJournal", "TrainingProgramJournal", "BodyweightEntry"] {
            XCTAssertTrue(entities.contains { $0.name == name }, name)
        }
        XCTAssertTrue(try XCTUnwrap(entities.first { $0.name == "SetEntry" }).attributes.contains { $0.name == "isFilledFromPlan" })
    }

    /// No relationship crosses from the synced gym store into the device store (CloudKit could not mirror it).
    func testNoRelationshipCrossesStores() throws {
        let container = try BarkbellStore.makeContainer(inMemory: true)
        let synced = Set(BarkbellStore.syncedModels.map { String(describing: $0) })
        let device = Set(BarkbellStore.deviceOnlyModels.map { String(describing: $0) })
        XCTAssertTrue(synced.isDisjoint(with: device))
        for entity in container.schema.entities {
            for relationship in entity.relationships {
                let target = relationship.destination
                XCTAssertEqual(synced.contains(entity.name), synced.contains(target), "\(entity.name).\(relationship.name)")
            }
        }
    }
}
