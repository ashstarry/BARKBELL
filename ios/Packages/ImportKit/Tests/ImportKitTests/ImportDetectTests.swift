// SPDX-License-Identifier: AGPL-3.0-only
import ImportKit
import OpenGymCore
import XCTest

final class ImportDetectTests: XCTestCase {
    let importer = Fixture.importer

    func testDetectsStrongOld() throws {
        let format = try importer.detect(Fixture.strongOld, assumedWeightUnit: .lb)
        XCTAssertEqual(format.source, .strong)
        XCTAssertEqual(format.layout, .strongOld)
        XCTAssertEqual(format.separator, ",")
        XCTAssertEqual(format.headerLanguage, "en")
        // The older export does not state its unit: the caller's assumption is used and flagged.
        XCTAssertEqual(format.weightUnit, .lb)
        XCTAssertTrue(format.weightUnitAssumed)
        XCTAssertTrue(format.distanceUnitAssumed)
        XCTAssertEqual(format.metresPerDistanceUnit, 1609.344)
        // 2019 layout without a Duration column, and the 2016 layout naming columns by unit.
        let noDuration = "Date,Workout Name,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE\n2019-10-14 13:32:50,A,Squat (Barbell),1,85,5,0,0,,,"
        XCTAssertEqual(try importer.detect(noDuration).layout, .strongOld)
        let unitColumns = "Date,Workout Name,Exercise Name,Set Order,lb,Reps,mi,Seconds,Notes\n2016-05-01 10:00:00,Basic,Bench Press (Barbell),0,65,10,0,0,"
        let legacy = try importer.detect(unitColumns, assumedWeightUnit: .kg)
        XCTAssertEqual(legacy.layout, .strongOld)
        XCTAssertEqual(legacy.weightUnit, .lb)
        XCTAssertFalse(legacy.weightUnitAssumed)
        // Spanish column names (unverified guess) are recognised too.
        let spanish = try importer.detect(Fixture.strongSpanish)
        XCTAssertEqual(spanish.source, .strong)
        XCTAssertEqual(spanish.headerLanguage, "es")
    }

    func testDetectsStrongNew() throws {
        let format = try importer.detect(Fixture.strongNew, assumedWeightUnit: .lb)
        XCTAssertEqual(format.source, .strong)
        XCTAssertEqual(format.layout, .strongNew)
        XCTAssertEqual(format.separator, ";")
        XCTAssertEqual(format.weightUnit, .kg)
        XCTAssertFalse(format.weightUnitAssumed)
        XCTAssertEqual(format.metresPerDistanceUnit, 1)
        let pounds = try importer.detect(Fixture.strongNewLb)
        XCTAssertEqual(pounds.layout, .strongNew)
        XCTAssertEqual(pounds.weightUnit, .lb)
        // The same layout saved with commas still reads as the newer one.
        let commas = Fixture.strongNewLb.replacingOccurrences(of: ";", with: ",").replacingOccurrences(of: "185,5", with: "185.5")
        XCTAssertEqual(try importer.detect(commas).layout, .strongNew)
    }

    func testDetectsHevy() throws {
        let kg = try importer.detect(Fixture.hevyKg, assumedWeightUnit: .lb)
        XCTAssertEqual(kg.source, .hevy)
        XCTAssertEqual(kg.layout, .hevy)
        XCTAssertEqual(kg.weightUnit, .kg)
        XCTAssertFalse(kg.weightUnitAssumed)
        XCTAssertEqual(kg.metresPerDistanceUnit, 1000)
        let lb = try importer.detect(Fixture.hevyLb)
        XCTAssertEqual(lb.weightUnit, .lb)
        XCTAssertEqual(lb.metresPerDistanceUnit, 1609.344)
        // BOM and CRLF do not hide the header.
        let windows = "\u{FEFF}" + Fixture.hevyLb.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(try importer.detect(windows).source, .hevy)
        XCTAssertEqual(try importer.parse(text: windows, options: Fixture.options()).summary.sets, 3)
        let bytes = Data([0xEF, 0xBB, 0xBF]) + Data(Fixture.hevyLb.utf8)
        XCTAssertEqual(try importer.parse(bytes, options: Fixture.options()).format.source, .hevy)
    }

    func testRejectsUnknownCsv() {
        func error(_ text: String) -> ImportError? {
            do { _ = try importer.parse(text: text, options: Fixture.options()); return nil } catch { return error as? ImportError }
        }
        XCTAssertEqual(error("Name,Age,City\nAlice,30,Bern"), .unrecognizedHeader(["Name", "Age", "City"]))
        // FitNotes is a different app with its own layout.
        if case .unrecognizedHeader = error("Date,Exercise,Category,Weight (kg),Reps\n2024-01-01,Squat,Legs,100,5") {} else { XCTFail("FitNotes") }
        XCTAssertEqual(error(""), .empty)
        XCTAssertEqual(error("Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE\n"), .empty)
        XCTAssertThrowsError(try HistoryImporter.text(from: Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x81])))
    }
}
