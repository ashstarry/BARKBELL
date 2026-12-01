// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SQLite3
import SwiftData
import XCTest
@testable import BarkbellData

/// Store layouts (TASK-018, FIXLIST-002): coach history moves into the device store; body weights end in the body
/// store (never synced, kept in device backups) whichever layout they come from. "Write the previous layout, reopen."
final class StoreLayoutTests: XCTestCase {
    private func writeLayoutOne(at directory: URL, weights: [(UUID, Double)], coach: UUID?) throws {
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("DeviceOnly"), withIntermediateDirectories: true)
        try autoreleasepool {
            let old = try ModelContainer(for: Schema(versionedSchema: BarkbellSchemaV7.self), configurations: [
                ModelConfiguration("Training", schema: Schema(BarkbellSchemaV7.trainingModels),
                                   url: directory.appendingPathComponent("Training.store"), cloudKitDatabase: .none),
                ModelConfiguration("DeviceHealth", schema: Schema(BarkbellSchemaV7.healthModels),
                                   url: directory.appendingPathComponent("DeviceOnly/DeviceHealth.store"), cloudKitDatabase: .none),
            ])
            let context = ModelContext(old)
            for (id, kg) in weights {
                let row = BodyweightEntry(); row.id = id; row.kg = kg; row.measuredAt = Date(timeIntervalSince1970: 1_790_000_000)
                context.insert(row)
            }
            if let coach { let row = CoachHistory(); row.id = coach; row.payload = Data([9]); context.insert(row) }
            let workout = BarkbellSchemaV7.WorkoutSession(); workout.name = "kept"; context.insert(workout)
            let sample = HealthObservation(); sample.kind = "sleep"; context.insert(sample)
            try context.save()
        }
    }

    func testLayoutOneStoreMovesBodyWeightsAndCoachHistoryOnce() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let weightA = UUID(), weightB = UUID(), coach = UUID()
        try writeLayoutOne(at: directory, weights: [(weightA, 80), (weightB, 79.5)], coach: coach)
        do {
            let store = try BarkbellStore.makeContainer(directory: directory)
            let context = ModelContext(store)
            XCTAssertEqual(Set(try context.fetch(FetchDescriptor<BodyweightEntry>()).map(\.id)), [weightA, weightB])
            XCTAssertEqual(try context.fetch(FetchDescriptor<CoachHistory>()).map(\.id), [coach])
            XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutSession>()).map(\.name), ["kept"])
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<HealthObservation>()), 1)
        }
        let training = directory.appendingPathComponent("Training.store")
        let device = directory.appendingPathComponent("DeviceOnly/DeviceHealth.store")
        XCTAssertEqual(try count("ZBODYWEIGHTENTRY", directory.appendingPathComponent("Body.store")), 2)
        XCTAssertEqual(try count("ZBODYWEIGHTENTRY", training), 0, "never in the synced store")
        XCTAssertEqual(try count("ZBODYWEIGHTENTRY", device), 0)
        XCTAssertEqual(try count("ZCOACHHISTORY", device), 1)
        XCTAssertEqual(try count("ZCOACHHISTORY", training), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Training.layout2").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Training.layout3").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Training.layout2-staging.json").path))
        // A second launch moves nothing again.
        let again = try BarkbellStore.makeContainer(directory: directory)
        XCTAssertEqual(try ModelContext(again).fetchCount(FetchDescriptor<BodyweightEntry>()), 2)
        XCTAssertEqual(try ModelContext(again).fetchCount(FetchDescriptor<CoachHistory>()), 1)
    }

    func testInterruptedMoveFinishesFromStagingWithoutDuplicates() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let weight = UUID()
        try writeLayoutOne(at: directory, weights: [(weight, 81)], coach: nil)
        // Step one ran (rows staged and removed from the old store), then the app died before step two.
        let legacy = LegacyLayout(trainingURL: directory.appendingPathComponent("Training.store"),
                                  deviceURL: directory.appendingPathComponent("DeviceOnly/DeviceHealth.store"))
        try legacy.stage()
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.staging.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.marker.path))
        let store = try BarkbellStore.makeContainer(directory: directory)
        XCTAssertEqual(try ModelContext(store).fetch(FetchDescriptor<BodyweightEntry>()).map(\.id), [weight])
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.staging.path))
    }

    func testFreshInstallWritesOnlyTheMarker() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try BarkbellStore.makeContainer(directory: directory)
        let context = ModelContext(store)
        let weight = BodyweightEntry(); weight.kg = 70; context.insert(weight)
        try context.save()
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Training.layout3").path))
        XCTAssertEqual(try count("ZBODYWEIGHTENTRY", directory.appendingPathComponent("Body.store")), 1)
        XCTAssertEqual(try count("ZBODYWEIGHTENTRY", directory.appendingPathComponent("Training.store")), 0)
    }

    // MARK: - FIXLIST-002: body weight and heart rate off the synced store

    /// Layout 2 (TASK-018) as an earlier build wrote it: body weights in the gym store, a workout journal whose watch
    /// block holds the watch's average heart rate, the layout 2 marker.
    private func writeLayoutTwo(at directory: URL, weights: [(UUID, Double)], journal: (UUID, Double)?) throws {
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("DeviceOnly"), withIntermediateDirectories: true)
        try autoreleasepool {
            let old = try ModelContainer(for: Schema(versionedSchema: BarkbellSchemaV7.self), configurations: [
                ModelConfiguration("GymFixture2", schema: Schema(BarkbellSchemaV7.trainingModels.filter { $0 != CoachHistory.self } + [BodyweightEntry.self]),
                                   url: directory.appendingPathComponent("Training.store"), cloudKitDatabase: .none),
                ModelConfiguration("DeviceFixture2", schema: Schema(BarkbellStore.deviceOnlyModels),
                                   url: directory.appendingPathComponent("DeviceOnly/DeviceHealth.store"), cloudKitDatabase: .none),
            ])
            let context = ModelContext(old)
            for (id, kg) in weights {
                let row = BodyweightEntry(); row.id = id; row.kg = kg; row.measuredAt = Date(timeIntervalSince1970: 1_791_000_000)
                context.insert(row)
            }
            if let (id, bpm) = journal {
                let workout = BarkbellSchemaV7.WorkoutSession(); workout.id = id; workout.name = "watched"; context.insert(workout)
                let row = ActiveTrainingJournal(); row.id = id
                row.payload = try JSONSerialization.data(withJSONObject: [
                    "targets": [], "watch": ["revision": 7, "averageHeartRate": bpm, "joined": true,
                                             "summary": ["elapsed": 1800, "averageHeartRate": bpm]],
                ])
                context.insert(row)
            }
            try context.save()
        }
        try Data("2".utf8).write(to: directory.appendingPathComponent("Training.layout2"))
    }

    func testBodyWeightIsNotInTheSyncedStore() throws {
        XCTAssertFalse(BarkbellStore.syncedModels.contains { $0 == BodyweightEntry.self })
        XCTAssertTrue(BarkbellStore.bodyModels.contains { $0 == BodyweightEntry.self })
        XCTAssertTrue(DeviceOnlyState.deviceStoreModelNames.contains("BodyweightEntry"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            let store = try BarkbellStore.makeContainer(directory: directory)
            let context = ModelContext(store)
            for kg in [80.0, 79.4, 79.1] { let row = BodyweightEntry(); row.kg = kg; context.insert(row) }
            context.insert(WorkoutSession())
            try context.save()
            XCTAssertEqual(try ModelContext(store).fetchCount(FetchDescriptor<BodyweightEntry>()), 3)
        }
        XCTAssertEqual(try count("ZBODYWEIGHTENTRY", directory.appendingPathComponent("Body.store")), 3)
        XCTAssertEqual(try count("ZBODYWEIGHTENTRY", directory.appendingPathComponent("Training.store")), 0)
        XCTAssertEqual(try count("ZWORKOUTSESSION", directory.appendingPathComponent("Training.store")), 1)
        // The synced configuration's entities: no body weight.
        let store = try BarkbellStore.makeContainer(directory: directory)
        let gym = try XCTUnwrap(store.configurations.first { $0.name == BarkbellStore.gymConfiguration })
        XCTAssertFalse(gym.schema?.entities.contains { $0.name == "BodyweightEntry" } ?? true)
        let body = try XCTUnwrap(store.configurations.first { $0.name == BarkbellStore.bodyConfiguration })
        XCTAssertEqual(Set(body.schema?.entities.map(\.name) ?? []), ["BodyweightEntry", "BodyMeasurement"])
        XCTAssertEqual(body.cloudKitContainerIdentifier, nil)
    }

    func testBodyWeightSurvivesLayoutMoves() throws {
        let files = FileManager.default
        // Layout 2 → 3: the weights leave the synced store for the body store, once, nothing lost or doubled.
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        let a = UUID(), b = UUID()
        try writeLayoutTwo(at: directory, weights: [(a, 82.5), (b, 82.1)], journal: nil)
        XCTAssertEqual(try count("ZBODYWEIGHTENTRY", directory.appendingPathComponent("Training.store")), 2)
        do {
            let store = try BarkbellStore.makeContainer(directory: directory)
            let rows = try ModelContext(store).fetch(FetchDescriptor<BodyweightEntry>())
            XCTAssertEqual(Set(rows.map(\.id)), [a, b])
            XCTAssertEqual(Set(rows.map(\.kg)), [82.5, 82.1])
            XCTAssertEqual(try ModelContext(store).fetch(FetchDescriptor<WorkoutSession>()).count, 0)
        }
        XCTAssertEqual(try count("ZBODYWEIGHTENTRY", directory.appendingPathComponent("Training.store")), 0)
        XCTAssertEqual(try count("ZBODYWEIGHTENTRY", directory.appendingPathComponent("Body.store")), 2)
        XCTAssertTrue(files.fileExists(atPath: directory.appendingPathComponent("Training.layout3").path))
        XCTAssertFalse(files.fileExists(atPath: directory.appendingPathComponent("Training.layout3-staging.json").path))
        let again = try BarkbellStore.makeContainer(directory: directory)
        XCTAssertEqual(try ModelContext(again).fetchCount(FetchDescriptor<BodyweightEntry>()), 2, "moved once")

        // Interrupted after step one (staged, deleted from the old store): the next launch finishes it.
        let crashed = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: crashed) }
        let c = UUID()
        try writeLayoutTwo(at: crashed, weights: [(c, 77)], journal: nil)
        let three = LayoutThree(trainingURL: crashed.appendingPathComponent("Training.store"),
                                deviceURL: crashed.appendingPathComponent("DeviceOnly/DeviceHealth.store"))
        try three.stage()
        XCTAssertTrue(files.fileExists(atPath: three.staging.path))
        XCTAssertEqual(try count("ZBODYWEIGHTENTRY", crashed.appendingPathComponent("Training.store")), 0)
        let finished = try BarkbellStore.makeContainer(directory: crashed)
        XCTAssertEqual(try ModelContext(finished).fetch(FetchDescriptor<BodyweightEntry>()).map(\.id), [c])
        XCTAssertFalse(files.fileExists(atPath: three.staging.path))

        // Layout 1 → 3 directly (see `testLayoutOneStoreMovesBodyWeightsAndCoachHistoryOnce`), and a layout 3 store
        // that lost its marker reopens unchanged.
        try files.removeItem(at: directory.appendingPathComponent("Training.layout3"))
        let lostMarker = try BarkbellStore.makeContainer(directory: directory)
        XCTAssertEqual(try ModelContext(lostMarker).fetchCount(FetchDescriptor<BodyweightEntry>()), 2)

        // The body store is in the device backup (a device-to-device transfer carries it); the device store is not.
        let body = directory.appendingPathComponent("Body.store")
        XCTAssertNotEqual(try body.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        #if os(macOS)
        XCTAssertLessThan(getxattr(body.path, "com.apple.metadata:com_apple_backup_excludeItem", nil, 0, 0, 0), 0)
        XCTAssertLessThan(getxattr(directory.path, "com.apple.metadata:com_apple_backup_excludeItem", nil, 0, 0, 0), 0)
        #endif
    }

    func testHeartRatesLeaveTheWorkoutJournals() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workout = UUID()
        try writeLayoutTwo(at: directory, weights: [], journal: (workout, 131))
        let store = try BarkbellStore.makeContainer(directory: directory)
        let context = ModelContext(store)
        let journal = try XCTUnwrap(context.fetch(FetchDescriptor<ActiveTrainingJournal>()).first)
        let text = String(decoding: journal.payload, as: UTF8.self)
        XCTAssertFalse(text.contains("averageHeartRate"), text)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: journal.payload) as? [String: Any])
        let watch = try XCTUnwrap(json["watch"] as? [String: Any])
        XCTAssertEqual(watch["revision"] as? Int, 7, "the rest of the watch block stays")
        XCTAssertEqual((watch["summary"] as? [String: Any])?["elapsed"] as? Int, 1800)
        let kind = HealthObservation.watchAverageHeartRateKind
        let kept = try context.fetch(FetchDescriptor<HealthObservation>(predicate: #Predicate { $0.kind == kind }))
        XCTAssertEqual(kept.map(\.workoutID), [workout])
        XCTAssertEqual(kept.first?.value, 131)
        XCTAssertEqual(kept.first?.unit, "bpm")
        XCTAssertEqual(try count("ZHEALTHOBSERVATION", directory.appendingPathComponent("DeviceOnly/DeviceHealth.store")), 1)
        XCTAssertEqual(try count("ZHEALTHOBSERVATION", directory.appendingPathComponent("Training.store")), 0)
        // Once: a second launch changes nothing.
        let again = try BarkbellStore.makeContainer(directory: directory)
        XCTAssertEqual(try ModelContext(again).fetchCount(FetchDescriptor<HealthObservation>()), 1)
    }

    private func count(_ table: String, _ url: URL) throws -> Int {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return -1 }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \(table)", -1, &statement, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return -1 }
        return Int(sqlite3_column_int64(statement, 0))
    }
}
