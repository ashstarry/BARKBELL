// SPDX-License-Identifier: AGPL-3.0-only
// Port of openGym cardio-kind.test.js at e4a68a94.
import Foundation
import XCTest

@testable import OpenGymCore

final class CardioKindTests: XCTestCase {
    struct Fixture: Decodable {
        let name, equipment, kind: String?
        let kmh, mph: Double
    }

    func testCatalogueAndCustomExercises() throws {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: "cardio-kind", withExtension: "json", subdirectory: "Golden"))
        for row in try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url)) {
            XCTAssertEqual(
                CardioKind.classify(name: row.name, equipment: row.equipment)?.rawValue, row.kind, row.name ?? "")
            XCTAssertEqual(CardioKind.startSpeed(name: row.name, equipment: row.equipment), row.kmh)
            XCTAssertEqual(CardioKind.startSpeed(name: row.name, equipment: row.equipment, unit: "mph"), row.mph)
        }
    }
}
