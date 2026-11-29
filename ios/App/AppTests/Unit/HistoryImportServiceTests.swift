// SPDX-License-Identifier: AGPL-3.0-only
// Also run app-free in a SwiftPM harness that compiles HistoryImportService.swift against ImportKit (IMPORT-001).
import BarkbellData
import Foundation
import ImportKit
import OpenGymCore
import SwiftData
import XCTest

@testable import BARKBELL

@MainActor final class HistoryImportServiceTests: XCTestCase {
    let strongOld = """
    Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
    2025-03-04 07:12:45,"A",1h,"Bench Press (Barbell)",1,135,5,0,0,,,
    2025-03-06 07:12:45,"B",1h,"Zorblax Press (Barbell)",1,95,3,0,0,,,
    """

    func testPreviewConfirmUndoAndProfileUnit() throws {
        let container = try BarkbellStore.makeContainer(inMemory: true)
        let ctx = ModelContext(container)
        let profile = UserProfile(); profile.weightUnit = "lb"; ctx.insert(profile); try ctx.save()
        let service = HistoryImportService(container: container, catalogue: try ExerciseCatalogue(),
                                           now: { Date(timeIntervalSince1970: 1_795_651_200) }, timeZone: TimeZone(identifier: "UTC")!)
        let preview = try service.preview(data: Data(strongOld.utf8), fileName: "strong.csv")
        XCTAssertEqual(preview.source, .strong)
        XCTAssertTrue(preview.summary.weightUnitAssumed)
        XCTAssertEqual(preview.summary.weightUnit, .lb, "profile unit is the default assumption")
        XCTAssertEqual(preview.newWorkouts, 2)
        XCTAssertEqual(preview.summary.unmatched.map(\.name), ["Zorblax Press (Barbell)"])
        let kg = try service.preview(data: Data(strongOld.utf8), fileName: "strong.csv", assumedUnit: .kg)
        XCTAssertEqual(kg.result.workouts[0].exercises[0].sets[0].weightKg, 135)
        var posted = 0
        let token = NotificationCenter.default.addObserver(forName: .historyImportChanged, object: nil, queue: nil) { _ in posted += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        let batch = try XCTUnwrap(try service.confirm(preview))
        XCTAssertEqual(batch.workoutCount, 2)
        XCTAssertEqual(try service.lastBatch()?.id, batch.id)
        XCTAssertNil(try service.confirm(preview), "confirming twice adds nothing")
        XCTAssertEqual(try service.preview(data: Data(strongOld.utf8), fileName: "again.csv").alreadyImported, 2)
        XCTAssertEqual(try service.undo(batch.id), 2)
        XCTAssertNil(try service.lastBatch())
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<WorkoutSession>()), 0)
        XCTAssertEqual(posted, 2)
        XCTAssertThrowsError(try service.preview(data: Data("a,b\n1,2".utf8), fileName: "x.csv"))
        XCTAssertThrowsError(try service.preview(data: Data(count: HistoryImportService.maxFileBytes + 1), fileName: "big.csv"))
    }

    /// TASK-028 B3: a workout more than 36 months before today is not imported, and the summary counts it.
    func testHistoryOlderThan36MonthsIsLeftOut() throws {
        let container = try BarkbellStore.makeContainer(inMemory: true)
        let ctx = ModelContext(container)
        ctx.insert(UserProfile()); try ctx.save()
        // Today is 26 Nov 2026 (UTC): the window starts 26 Nov 2023.
        let service = HistoryImportService(container: container, catalogue: try ExerciseCatalogue(),
                                           now: { Date(timeIntervalSince1970: 1_795_651_200) }, timeZone: TimeZone(identifier: "UTC")!)
        let file = strongOld + "\n" + """
        2023-11-25 07:12:45,"Too old",1h,"Bench Press (Barbell)",1,135,5,0,0,,,
        2023-11-26 07:12:45,"Just in",1h,"Bench Press (Barbell)",1,135,5,0,0,,,
        """
        let preview = try service.preview(data: Data(file.utf8), fileName: "strong.csv")
        XCTAssertEqual(preview.tooOld, 1)
        XCTAssertEqual(preview.plan.workouts.map(\.name), ["Just in", "A", "B"])
        let batch = try XCTUnwrap(try service.confirm(preview))
        XCTAssertEqual(batch.workoutCount, 3)
    }
}
