// SPDX-License-Identifier: AGPL-3.0-only
import Darwin
import Foundation
import SwiftData
import SQLite3
import XCTest
@testable import BarkbellData

final class StoreTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_795_622_400)

    func testCloudCompatibleSchemaAndBackupCoverage() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        let context = ModelContext(store)
        try DemoSeed.populate(in: store, endingAt: now)
        context.insert(HealthObservation())
        context.insert(BodyCalibration())
        context.insert(BodyMeasurement())
        context.insert(TradeRecord())
        context.insert(CoachHistory())
        context.insert(CardRewardJournal())
        context.insert(CardSettlementReceipt())
        context.insert(CardPackReceipt())
        context.insert(TrainingProgramJournal())
        context.insert(ActiveTrainingJournal())
        let batch = ImportBatchRecord(); batch.firstWorkoutAt = now; batch.lastWorkoutAt = now; context.insert(batch)
        try context.save()
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: BarkbellBackup.export(from: store)) as? [String: Any])
        let schema = Schema(versionedSchema: BarkbellSchemaV8.self)
        for entity in schema.entities {
            let table = entity.name.prefix(1).lowercased() + entity.name.dropFirst()
            let rows = try XCTUnwrap(document[table] as? [[String: Any]], entity.name)
            let row = try XCTUnwrap(rows.first, entity.name)
            XCTAssertTrue(entity.uniquenessConstraints.isEmpty, entity.name)
            for attribute in entity.attributes {
                let name = entity.name + "." + attribute.name
                XCTAssertFalse(attribute.isUnique, name)
                XCTAssertTrue(attribute.isOptional || attribute.defaultValue != nil, name)
                XCTAssertNotNil(row[attribute.name], name)
            }
            for link in entity.relationships {
                let name = entity.name + "." + link.name
                XCTAssertTrue(link.isOptional, name)
                XCTAssertNotNil(link.inverseName, name)
                if link.isToOneRelationship {
                    XCTAssertNotNil(row[link.name + "ID"], name)
                }
            }
        }
    }

    func testSeedAndReset() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        XCTAssertTrue(try DemoSeed.populate(in: store, endingAt: now))
        XCTAssertFalse(try DemoSeed.populate(in: store, endingAt: now))
        let context = ModelContext(store)
        let workouts = try context.fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(workouts.count, 12)
        XCTAssertEqual(Set(workouts.compactMap(\.endedAt)).count, 12)
        XCTAssertTrue(workouts.allSatisfy { $0.entries?.count == 2 && $0.segments?.count == 1 })
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SetEntry>()), 96)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BodyweightEntry>()), 8)
        let planned = try context.fetch(FetchDescriptor<PlannedWorkout>()).filter { $0.status == "planned" }.sorted { $0.day < $1.day }
        XCTAssertEqual(planned.count, 3)
        XCTAssertEqual(planned.first?.routine?.name, "Lower Body")
        XCTAssertEqual(Calendar.current.startOfDay(for: now), planned.first?.day)
        let ledger = try context.fetch(FetchDescriptor<WeeklyScore>())
        XCTAssertEqual(ledger.map(\.points).reduce(0, +), workouts.map(\.score).reduce(0, +))
        try BarkbellStore.reset(store)
        for table in backupTables { XCTAssertEqual(try table.count(ModelContext(store)), 0) }
    }

    func testRollingHistoryFeedsCurrentWeekAndSevenDayAverage() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        calendar.firstWeekday = 2
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 8)))
        let today = calendar.startOfDay(for: anchor)
        let store = try BarkbellStore.makeContainer(inMemory: true)
        try DemoSeed.populate(in: store, endingAt: anchor, calendar: calendar)
        let context = ModelContext(store)
        let workouts = try context.fetch(FetchDescriptor<WorkoutSession>())
        let historyStart = try XCTUnwrap(calendar.date(byAdding: .day, value: -28, to: today))
        XCTAssertTrue(workouts.allSatisfy { $0.startedAt >= historyStart && $0.startedAt < today })
        XCTAssertEqual(workouts.count, 12)
        let thisWeek = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: anchor))
        let currentCardio = workouts.filter { thisWeek.contains($0.startedAt) }.flatMap { $0.segments ?? [] }
        XCTAssertEqual(currentCardio.map(\.durationSeconds).reduce(0, +), 600)
        let cutoff = try XCTUnwrap(calendar.date(byAdding: .day, value: -6, to: today))
        let weights = try context.fetch(FetchDescriptor<BodyweightEntry>()).filter { $0.measuredAt >= cutoff && $0.measuredAt < today }
        XCTAssertEqual(weights.count, 2)
        XCTAssertEqual(weights.map(\.kg).reduce(0, +) / 2, 76.2, accuracy: 0.001)
        let totals = Dictionary(grouping: workouts) { calendar.dateInterval(of: .weekOfYear, for: $0.startedAt)!.start }
            .mapValues { $0.map(\.score).reduce(0, +) }
        let scores = try context.fetch(FetchDescriptor<WeeklyScore>())
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: scores.map { ($0.weekStart, $0.points) }), totals)
        let streak = try XCTUnwrap(context.fetch(FetchDescriptor<StreakState>()).first)
        XCTAssertEqual(streak.lastEvaluatedDay, calendar.date(byAdding: .day, value: -1, to: today))
        XCTAssertEqual(streak.currentDays, 28)
        let next = try context.fetch(FetchDescriptor<PlannedWorkout>()).first { $0.day == today }
        XCTAssertEqual(next?.status, "planned")
        XCTAssertEqual(next?.routine?.name, "Lower Body")
    }

    func testBackupRoundTripRebuildsRelationships() throws {
        let original = try BarkbellStore.makeContainer(inMemory: true)
        try DemoSeed.populate(in: original, endingAt: now)
        let context = ModelContext(original)
        let history = CoachHistory()
        history.payload = Data([0, 255, 31])
        history.updatedAt = now
        context.insert(history)
        let sample = HealthObservation()
        sample.kind = "postWorkoutHeartRate"
        sample.unit = "bpm"
        sample.value = 118.5
        sample.sampleID = UUID()
        sample.workoutID = try XCTUnwrap(context.fetch(FetchDescriptor<WorkoutSession>()).first?.id)
        context.insert(sample)
        let calibration = BodyCalibration()
        calibration.sex = "female"
        context.insert(calibration)
        let offer = TradeRecord()
        offer.offerCode = "AB1234"
        offer.offeredCardNumber = 9
        offer.wantedCardNumber = 2
        offer.offeredFoil = true
        context.insert(offer)
        let pack = CardPack()
        pack.state = "pending"
        pack.workoutID = sample.workoutID
        context.insert(pack)
        let set = try XCTUnwrap(context.fetch(FetchDescriptor<SetEntry>()).first)
        set.isFailed = true
        set.kg = 32.75
        try context.save()

        let data = try BarkbellBackup.export(from: original)
        let imported = try BarkbellStore.makeContainer(inMemory: true)
        try BarkbellBackup.restore(data, into: imported)
        let restoredContext = ModelContext(imported)
        let restoredSet = try XCTUnwrap(restoredContext.fetch(FetchDescriptor<SetEntry>()).first { $0.id == set.id })
        XCTAssertTrue(restoredSet.isFailed)
        XCTAssertEqual(restoredSet.exercise?.workout?.id, set.exercise?.workout?.id)
        XCTAssertEqual(try restoredContext.fetch(FetchDescriptor<HealthObservation>()).first?.sampleID, sample.sampleID)
        XCTAssertEqual(try restoredContext.fetch(FetchDescriptor<CoachHistory>()).first?.payload, history.payload)
        XCTAssertEqual(try restoredContext.fetch(FetchDescriptor<TradeRecord>()).first?.offeredFoil, true)
        XCTAssertEqual(try restoredContext.fetch(FetchDescriptor<BodyCalibration>()).first?.sex, "female")
        XCTAssertEqual(try BarkbellBackup.export(from: imported), data)
        restoredSet.kg = 111
        try restoredContext.save()
        try BarkbellBackup.restore(data, into: imported)
        XCTAssertEqual(try BarkbellBackup.export(from: imported), data)
    }

    func testFilledFromPlanFlagSurvivesBackupAndOlderArchivesReadFalse() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        try DemoSeed.populate(in: store, endingAt: now)
        let context = ModelContext(store)
        let set = try XCTUnwrap(context.fetch(FetchDescriptor<SetEntry>()).first { !$0.isWarmup && $0.completedAt != nil })
        XCTAssertFalse(set.isFilledFromPlan)
        let workout = try XCTUnwrap(set.exercise?.workout)
        let logged = workout.loggedWorkingSets
        set.isFilledFromPlan = true
        try context.save()
        XCTAssertEqual(workout.loggedWorkingSets, logged - 1)
        XCTAssertEqual(workout.filledWorkingSets, 1)

        let data = try BarkbellBackup.export(from: store)
        let imported = try BarkbellStore.makeContainer(inMemory: true)
        try BarkbellBackup.restore(data, into: imported)
        XCTAssertEqual(try ModelContext(imported).fetch(FetchDescriptor<SetEntry>()).first { $0.id == set.id }?.isFilledFromPlan, true)

        // An archive written before the flag existed has no key for it.
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var rows = try XCTUnwrap(archive["setEntry"] as? [[String: Any]])
        XCTAssertTrue(rows.contains { $0["isFilledFromPlan"] as? Bool == true })
        for index in rows.indices { rows[index].removeValue(forKey: "isFilledFromPlan") }
        archive["setEntry"] = rows
        let older = try BarkbellStore.makeContainer(inMemory: true)
        try BarkbellBackup.restore(JSONSerialization.data(withJSONObject: archive), into: older)
        let restored = try ModelContext(older).fetch(FetchDescriptor<SetEntry>())
        XCTAssertEqual(restored.count, rows.count)
        XCTAssertTrue(restored.allSatisfy { !$0.isFilledFromPlan })
    }

    func testInvalidImportLeavesExistingRowsIntact() throws {
        let store = try BarkbellStore.makeContainer(inMemory: true)
        try DemoSeed.populate(in: store, endingAt: now)
        let before = try BarkbellBackup.export(from: store)
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: before) as? [String: Any])
        var broken = original
        var sets = try XCTUnwrap(original["setEntry"] as? [[String: Any]])
        sets[0]["exerciseID"] = UUID().uuidString
        sets[0]["kg"] = 999
        broken["setEntry"] = sets
        XCTAssertThrowsError(try BarkbellBackup.restore(JSONSerialization.data(withJSONObject: broken), into: store))
        XCTAssertEqual(try BarkbellBackup.export(from: store), before)
        broken["setEntry"] = sets + [sets[0]]
        XCTAssertThrowsError(try BarkbellBackup.restore(JSONSerialization.data(withJSONObject: broken), into: store))
        broken = original
        broken["formatVersion"] = 99
        XCTAssertThrowsError(try BarkbellBackup.restore(JSONSerialization.data(withJSONObject: broken), into: store))
        XCTAssertEqual(try BarkbellBackup.export(from: store), before)
    }

    func testDiskStoreRoutings() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try BarkbellStore.makeContainer(directory: directory)
        let context = ModelContext(store)
        let measurement = BodyweightEntry()
        measurement.kg = 83.25
        context.insert(measurement)
        context.insert(HealthObservation())
        context.insert(BodyCalibration())
        context.insert(WorkoutSession())
        try context.save()
        let healthDirectory = directory.appendingPathComponent("DeviceOnly", isDirectory: true)
        #if os(macOS)
        // macOS temp directories report a false NSURL result even after Foundation writes
        // the backupd exclusion. Inspect the persistent exclusion attribute independently.
        let attribute = "com.apple.metadata:com_apple_backup_excludeItem"
        let size = getxattr(healthDirectory.path, attribute, nil, 0, 0, 0)
        XCTAssertGreaterThan(size, 0)
        var bytes = [UInt8](repeating: 0, count: max(0, size))
        let read = getxattr(healthDirectory.path, attribute, &bytes, bytes.count, 0, 0)
        XCTAssertEqual(read, size)
        let exclusion = try PropertyListSerialization.propertyList(from: Data(bytes), format: nil)
        XCTAssertEqual(exclusion as? String, "com.apple.backupd")
        #else
        XCTAssertEqual(try healthDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        #endif
        let healthDB = healthDirectory.appendingPathComponent("DeviceHealth.store")
        let trainingDB = directory.appendingPathComponent("Training.store")
        let bodyDB = directory.appendingPathComponent("Body.store")
        // Layout 3 (FIXLIST-002): body weights live in the body store (never synced, in device backups); sleep /
        // heart-rate samples, sex calibration and coach history stay in the device store.
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM ZBODYWEIGHTENTRY", in: bodyDB), 1)
        XCTAssertEqual(try rowCountIfPresent("ZBODYWEIGHTENTRY", in: trainingDB), 0)
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM ZHEALTHOBSERVATION", in: healthDB), 1)
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM ZWORKOUTSESSION", in: trainingDB), 1)
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM ZBODYCALIBRATION", in: healthDB), 1)
        // Core Data may create empty tables for the entire coordinator model in each file.
        // Inspect row placement, including the wrong destination, independently of table presence.
        for table in ["ZHEALTHOBSERVATION", "ZBODYCALIBRATION", "ZCOACHHISTORY"] {
            XCTAssertEqual(try rowCountIfPresent(table, in: trainingDB), 0, table)
            XCTAssertEqual(try rowCountIfPresent(table, in: bodyDB), 0, table)
        }
        XCTAssertEqual(try rowCountIfPresent("ZWORKOUTSESSION", in: bodyDB), 0)
        XCTAssertEqual(try rowCountIfPresent("ZWORKOUTSESSION", in: healthDB), 0)
        XCTAssertEqual(try rowCountIfPresent("ZBODYWEIGHTENTRY", in: healthDB), 0)
    }

    func testMigrationReopensV1Database() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let originalID = UUID()
        try autoreleasepool {
            let oldTraining = Schema(BarkbellSchemaV2.sharedTrainingModels + [BarkbellSchemaV1.CoachHistory.self])
            let oldHealth = Schema(BarkbellSchemaV2.healthModels)
            let old = try ModelContainer(for: Schema(versionedSchema: BarkbellSchemaV1.self), configurations: [
                ModelConfiguration("Training", schema: oldTraining, url: directory.appendingPathComponent("Training.store"), cloudKitDatabase: .none),
                ModelConfiguration("DeviceHealth", schema: oldHealth, url: directory.appendingPathComponent("DeviceHealth.store"), cloudKitDatabase: .none)
            ])
            let context = ModelContext(old)
            let history = BarkbellSchemaV1.CoachHistory()
            history.id = originalID
            history.payload = Data([10, 0, 88])
            history.coachID = "rocco"
            context.insert(history)
            let measurement = BodyweightEntry()
            measurement.kg = 75
            context.insert(measurement)
            try context.save()
        }
        let reopened = try BarkbellStore.makeContainer(directory: directory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("DeviceHealth.store").path))
        let context = ModelContext(reopened)
        let history = try XCTUnwrap(context.fetch(FetchDescriptor<CoachHistory>()).first)
        XCTAssertEqual(history.id, originalID)
        XCTAssertEqual(history.payload, Data([10, 0, 88]))
        XCTAssertEqual(history.coachID, "rocco")
        XCTAssertNil(history.updatedAt)
        history.updatedAt = now
        try context.save()
        XCTAssertEqual(try ModelContext(reopened).fetch(FetchDescriptor<CoachHistory>()).first?.updatedAt, now)
        XCTAssertEqual(try context.fetch(FetchDescriptor<BodyweightEntry>()).first?.kg, 75)
    }

    func testV1JSONWithoutCardTablesAndV2StoreMigration() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let oldID = UUID()
        try autoreleasepool {
            let old = try ModelContainer(for: Schema(versionedSchema: BarkbellSchemaV2.self), configurations: [
                ModelConfiguration("Training", schema: Schema(BarkbellSchemaV2.trainingModels), url: dir.appendingPathComponent("Training.store"), cloudKitDatabase: .none),
                ModelConfiguration("DeviceHealth", schema: Schema(BarkbellSchemaV2.healthModels), url: dir.appendingPathComponent("DeviceHealth.store"), cloudKitDatabase: .none)
            ])
            let context = ModelContext(old)
            let pack = CardPack()
            pack.id = oldID
            pack.state = "available"
            context.insert(pack)
            try context.save()
        }
        let current = try BarkbellStore.makeContainer(directory: dir)
        let context = ModelContext(current)
        XCTAssertEqual(try context.fetch(FetchDescriptor<CardPack>()).first?.id, oldID)
        let roll = CardPackReceipt()
        roll.id = oldID
        roll.sealed = Data([1, 2, 3])
        context.insert(roll)
        try context.save()
        let archive = try BarkbellBackup.export(from: current)
        let restored = try BarkbellStore.makeContainer(inMemory: true)
        try BarkbellBackup.restore(archive, into: restored)
        XCTAssertEqual(try ModelContext(restored).fetch(FetchDescriptor<CardPackReceipt>()).first?.sealed, roll.sealed)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: archive) as? [String: Any])
        legacy["formatVersion"] = 1
        for table in ["cardRewardJournal", "cardSettlementReceipt", "cardPackReceipt"] { legacy.removeValue(forKey: table) }
        try BarkbellBackup.restore(JSONSerialization.data(withJSONObject: legacy), into: restored)
        XCTAssertEqual(try ModelContext(restored).fetchCount(FetchDescriptor<CardPackReceipt>()), 0)
        XCTAssertEqual(try ModelContext(restored).fetch(FetchDescriptor<CardPack>()).first?.state, "available")
    }

    func testV3DatabaseAndFormatTwoBackupKeepActiveWorkoutWithoutTrainingSidecars() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        try autoreleasepool {
            let old = try ModelContainer(for: Schema(versionedSchema: BarkbellSchemaV3.self), configurations: [
                ModelConfiguration("Training", schema: Schema(BarkbellSchemaV3.trainingModels), url: dir.appendingPathComponent("Training.store"), cloudKitDatabase: .none),
                ModelConfiguration("DeviceHealth", schema: Schema(BarkbellSchemaV2.healthModels), url: dir.appendingPathComponent("DeviceHealth.store"), cloudKitDatabase: .none)
            ])
            let ctx = ModelContext(old)
            let workout = BarkbellSchemaV4.WorkoutSession(); workout.id = id; ctx.insert(workout)
            let receipt = CardPackReceipt(); receipt.position = 2; ctx.insert(receipt)
            try ctx.save()
        }
        let migrated = try BarkbellStore.makeContainer(directory: dir)
        let ctx = ModelContext(migrated)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<WorkoutSession>()).first?.id, id)
        let journal = ActiveTrainingJournal(); journal.id = id; journal.payload = Data([4,5]); ctx.insert(journal)
        let program = TrainingProgramJournal(); program.payload = Data([6]); ctx.insert(program); try ctx.save()
        let backup = try BarkbellBackup.export(from:migrated)
        let target = try BarkbellStore.makeContainer(inMemory:true)
        try BarkbellBackup.restore(backup,into:target)
        XCTAssertEqual(try ModelContext(target).fetch(FetchDescriptor<ActiveTrainingJournal>()).first?.payload,Data([4,5]))
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with:backup) as? [String:Any])
        old["formatVersion"] = 2
        old.removeValue(forKey:"activeTrainingJournal"); old.removeValue(forKey:"trainingProgramJournal")
        try BarkbellBackup.restore(JSONSerialization.data(withJSONObject:old),into:target)
        let loaded = ModelContext(target)
        XCTAssertEqual(try loaded.fetch(FetchDescriptor<CardPackReceipt>()).first?.position,2)
        XCTAssertEqual(try loaded.fetch(FetchDescriptor<WorkoutSession>()).first?.id,id)
        XCTAssertEqual(try loaded.fetchCount(FetchDescriptor<ActiveTrainingJournal>()),0)
    }

    func testV4DatabaseGainsFilledFromPlanFlagAsFalse() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let setID = UUID(), done = now
        try autoreleasepool {
            let old = try ModelContainer(for: Schema(versionedSchema: BarkbellSchemaV4.self), configurations: [
                ModelConfiguration("Training", schema: Schema(BarkbellSchemaV4.trainingModels), url: dir.appendingPathComponent("Training.store"), cloudKitDatabase: .none),
                ModelConfiguration("DeviceHealth", schema: Schema(BarkbellSchemaV2.healthModels), url: dir.appendingPathComponent("DeviceHealth.store"), cloudKitDatabase: .none)
            ])
            let ctx = ModelContext(old)
            let workout = BarkbellSchemaV4.WorkoutSession(); ctx.insert(workout)
            let entry = BarkbellSchemaV4.ExerciseEntry(); entry.exerciseID = "0025"; entry.workout = workout; ctx.insert(entry)
            let set = BarkbellSchemaV4.SetEntry(); set.id = setID; set.kg = 42.5; set.reps = 8; set.completedAt = done
            set.exercise = entry; ctx.insert(set)
            try ctx.save()
        }
        let migrated = try BarkbellStore.makeContainer(directory: dir)
        let ctx = ModelContext(migrated)
        let set = try XCTUnwrap(ctx.fetch(FetchDescriptor<SetEntry>()).first)
        XCTAssertEqual(set.id, setID)
        XCTAssertEqual(set.kg, 42.5)
        XCTAssertEqual(set.completedAt, done)
        XCTAssertEqual(set.exercise?.exerciseID, "0025")
        XCTAssertNotNil(set.exercise?.workout)
        XCTAssertFalse(set.isFilledFromPlan)
        set.isFilledFromPlan = true
        try ctx.save()
        XCTAssertEqual(try ModelContext(migrated).fetch(FetchDescriptor<SetEntry>()).first?.isFilledFromPlan, true)
    }

    /// b29: a V6 database (sets without the load direction) opens as V7; every set reads nil (the exercise's own
    /// default), keeps its load, and takes a direction; height and body fat land in the body store, not the gym store.
    func testV6DatabaseGainsAssistLoadAsNilAndBodyMeasurementsStayLocal() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let setID = UUID(), done = now
        try autoreleasepool {
            let old = try ModelContainer(for: Schema(versionedSchema: BarkbellSchemaV6.self), configurations: [
                ModelConfiguration("Training", schema: Schema(BarkbellSchemaV6.trainingModels), url: dir.appendingPathComponent("Training.store"), cloudKitDatabase: .none),
                ModelConfiguration("DeviceHealth", schema: Schema(BarkbellSchemaV2.healthModels), url: dir.appendingPathComponent("DeviceHealth.store"), cloudKitDatabase: .none)
            ])
            let ctx = ModelContext(old)
            let workout = BarkbellSchemaV5.WorkoutSession(); ctx.insert(workout)
            let entry = BarkbellSchemaV5.ExerciseEntry(); entry.exerciseID = "0652"; entry.workout = workout; ctx.insert(entry)
            let set = BarkbellSchemaV5.SetEntry(); set.id = setID; set.kg = 4.5; set.reps = 8; set.completedAt = done
            set.isFilledFromPlan = true; set.exercise = entry; ctx.insert(set)
            try ctx.save()
        }
        let migrated = try BarkbellStore.makeContainer(directory: dir)
        let ctx = ModelContext(migrated)
        let set = try XCTUnwrap(ctx.fetch(FetchDescriptor<SetEntry>()).first)
        XCTAssertEqual(set.id, setID)
        XCTAssertEqual(set.kg, 4.5)
        XCTAssertEqual(set.reps, 8)
        XCTAssertTrue(set.isFilledFromPlan)
        XCTAssertEqual(set.exercise?.exerciseID, "0652")
        XCTAssertNil(set.assistLoad)
        set.assistLoad = true
        let height = BodyMeasurement(); height.kind = BodyMeasurement.heightKind; height.value = 178; ctx.insert(height)
        try ctx.save()
        XCTAssertEqual(try ModelContext(migrated).fetch(FetchDescriptor<SetEntry>()).first?.assistLoad, true)
        // The measurement is in Body.store, never in the synced Training.store.
        XCTAssertEqual(try rowCountIfPresent("ZBODYMEASUREMENT", in: dir.appendingPathComponent("Body.store")), 1)
        XCTAssertEqual(try rowCountIfPresent("ZBODYMEASUREMENT", in: dir.appendingPathComponent("Training.store")), 0)
        // A format-5 backup carries both; an older set row without the key restores as nil.
        let backup = try BarkbellBackup.export(from: migrated)
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: backup) as? [String: Any])
        XCTAssertEqual((document["bodyMeasurement"] as? [[String: Any]])?.first?["value"] as? Double, 178)
        XCTAssertEqual((document["setEntry"] as? [[String: Any]])?.first?["assistLoad"] as? Bool, true)
        var sets = try XCTUnwrap(document["setEntry"] as? [[String: Any]])
        sets[0].removeValue(forKey: "assistLoad")
        document["setEntry"] = sets
        document["formatVersion"] = 4
        document.removeValue(forKey: "bodyMeasurement")
        let target = try BarkbellStore.makeContainer(inMemory: true)
        try BarkbellBackup.restore(JSONSerialization.data(withJSONObject: document), into: target)
        XCTAssertNil(try ModelContext(target).fetch(FetchDescriptor<SetEntry>()).first?.assistLoad)
    }

    /// b34: a V7 store (plan and workout graphs before supersets and drops) opens as V8 with every row kept; the new
    /// fields read "not linked / no finisher / no drops"; they save; a format-6 backup carries them and a format-5
    /// backup without them restores as "none".
    func testV7DatabaseGainsSupersetAndDropFieldsAsNone() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let setID = UUID(), slotID = UUID()
        try autoreleasepool {
            let old = try ModelContainer(for: Schema(versionedSchema: BarkbellSchemaV7.self), configurations: [
                ModelConfiguration("Training", schema: Schema(BarkbellSchemaV7.trainingModels), url: dir.appendingPathComponent("Training.store"), cloudKitDatabase: .none),
                ModelConfiguration("DeviceHealth", schema: Schema(BarkbellSchemaV7.healthModels), url: dir.appendingPathComponent("DeviceHealth.store"), cloudKitDatabase: .none)
            ])
            let ctx = ModelContext(old)
            let routine = BarkbellSchemaV7.Routine(); routine.name = "Lower"; ctx.insert(routine)
            let slot = BarkbellSchemaV7.RoutineExercise(); slot.id = slotID; slot.exerciseID = "0585"; slot.targetReps = 12
            slot.routine = routine; ctx.insert(slot)
            let day = BarkbellSchemaV7.PlannedWorkout(); day.routine = routine; ctx.insert(day)
            let workout = BarkbellSchemaV7.WorkoutSession(); ctx.insert(workout)
            let entry = BarkbellSchemaV7.ExerciseEntry(); entry.exerciseID = "0585"; entry.workout = workout; ctx.insert(entry)
            let set = BarkbellSchemaV7.SetEntry(); set.id = setID; set.kg = 45; set.reps = 8; set.completedAt = now
            set.assistLoad = false; set.exercise = entry; ctx.insert(set)
            try ctx.save()
        }
        let migrated = try BarkbellStore.makeContainer(directory: dir)
        let ctx = ModelContext(migrated)
        let slot = try XCTUnwrap(ctx.fetch(FetchDescriptor<RoutineExercise>()).first)
        XCTAssertEqual(slot.id, slotID)
        XCTAssertEqual(slot.targetReps, 12)
        XCTAssertEqual(slot.routine?.name, "Lower")
        XCTAssertEqual(slot.routine?.plannedDays?.count, 1)
        XCTAssertNil(slot.supersetGroup)
        XCTAssertEqual(slot.supersetRestSeconds, 0)
        XCTAssertEqual(slot.finisherDrops, 0)
        XCTAssertEqual(slot.finisherDropPercent, 20)
        let set = try XCTUnwrap(ctx.fetch(FetchDescriptor<SetEntry>()).first)
        XCTAssertEqual(set.id, setID)
        XCTAssertEqual(set.assistLoad, false)
        XCTAssertEqual(set.dropKg, [])
        XCTAssertNil(set.exercise?.supersetGroup)
        slot.supersetGroup = "sg-0-1"; slot.supersetGapSeconds = 30; slot.finisherDrops = 2
        set.dropKg = [36, 28.5]; set.dropReps = [8, 7]; set.dropDone = [true, false]
        set.exercise?.supersetGroup = "sg-0-1"; set.exercise?.supersetRestSeconds = 120
        try ctx.save()
        let again = ModelContext(migrated)
        XCTAssertEqual(try again.fetch(FetchDescriptor<SetEntry>()).first?.dropKg, [36, 28.5])
        XCTAssertEqual(try again.fetch(FetchDescriptor<SetEntry>()).first?.dropDone, [true, false])
        XCTAssertEqual(try again.fetch(FetchDescriptor<RoutineExercise>()).first?.supersetGapSeconds, 30)
        XCTAssertEqual(try again.fetch(FetchDescriptor<ExerciseEntry>()).first?.supersetRestSeconds, 120)
        let backup = try BarkbellBackup.export(from: migrated)
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: backup) as? [String: Any])
        XCTAssertEqual(document["formatVersion"] as? Int, 6)
        XCTAssertEqual((document["setEntry"] as? [[String: Any]])?.first?["dropReps"] as? [Int], [8, 7])
        let restored = try BarkbellStore.makeContainer(inMemory: true)
        try BarkbellBackup.restore(backup, into: restored)
        XCTAssertEqual(try ModelContext(restored).fetch(FetchDescriptor<SetEntry>()).first?.dropKg, [36, 28.5])
        XCTAssertEqual(try ModelContext(restored).fetch(FetchDescriptor<RoutineExercise>()).first?.finisherDrops, 2)
        XCTAssertEqual(try ModelContext(restored).fetch(FetchDescriptor<ExerciseEntry>()).first?.supersetGroup, "sg-0-1")
        // A format-5 backup (no superset or drop keys) restores as "none".
        for (table, keys) in [("setEntry", ["dropKg", "dropReps", "dropDone"]),
                              ("routineExercise", ["supersetGroup", "supersetName", "supersetRestSeconds", "supersetGapSeconds", "finisherDrops", "finisherDropPercent"]),
                              ("exerciseEntry", ["supersetGroup", "supersetName", "supersetRestSeconds", "supersetGapSeconds", "finisherDrops", "finisherDropPercent"])] {
            var rows = try XCTUnwrap(document[table] as? [[String: Any]])
            for i in rows.indices { for key in keys { rows[i].removeValue(forKey: key) } }
            document[table] = rows
        }
        document["formatVersion"] = 5
        let target = try BarkbellStore.makeContainer(inMemory: true)
        try BarkbellBackup.restore(JSONSerialization.data(withJSONObject: document), into: target)
        XCTAssertEqual(try ModelContext(target).fetch(FetchDescriptor<SetEntry>()).first?.dropKg, [])
        XCTAssertNil(try ModelContext(target).fetch(FetchDescriptor<RoutineExercise>()).first?.supersetGroup)
        XCTAssertEqual(try ModelContext(target).fetch(FetchDescriptor<RoutineExercise>()).first?.finisherDropPercent, 20)
    }

    func testV5DatabaseAndFormatThreeBackupOpenWithImportBatches() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        try autoreleasepool {
            let old = try ModelContainer(for: Schema(versionedSchema: BarkbellSchemaV5.self), configurations: [
                ModelConfiguration("Training", schema: Schema(BarkbellSchemaV5.trainingModels), url: dir.appendingPathComponent("Training.store"), cloudKitDatabase: .none),
                ModelConfiguration("DeviceHealth", schema: Schema(BarkbellSchemaV2.healthModels), url: dir.appendingPathComponent("DeviceHealth.store"), cloudKitDatabase: .none)
            ])
            let ctx = ModelContext(old)
            let workout = BarkbellSchemaV5.WorkoutSession(); workout.id = id; workout.endedAt = now; workout.outcome = "completed"; ctx.insert(workout)
            let entry = BarkbellSchemaV5.ExerciseEntry(); entry.exerciseID = "0025"; entry.workout = workout; ctx.insert(entry)
            let set = BarkbellSchemaV5.SetEntry(); set.kg = 60; set.reps = 5; set.completedAt = now; set.isFilledFromPlan = true; set.exercise = entry; ctx.insert(set)
            let journal = ActiveTrainingJournal(); journal.id = id; journal.payload = Data([1]); ctx.insert(journal)
            try ctx.save()
        }
        let migrated = try BarkbellStore.makeContainer(directory: dir)
        let ctx = ModelContext(migrated)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<WorkoutSession>()).first?.id, id)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<SetEntry>()).first?.isFilledFromPlan, true)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<ActiveTrainingJournal>()).first?.payload, Data([1]))
        let batch = ImportBatchRecord(); batch.source = "strong"; batch.workoutCount = 3; batch.payload = Data([7]); ctx.insert(batch)
        try ctx.save()
        let backup = try BarkbellBackup.export(from: migrated)
        let target = try BarkbellStore.makeContainer(inMemory: true)
        try BarkbellBackup.restore(backup, into: target)
        XCTAssertEqual(try ModelContext(target).fetch(FetchDescriptor<ImportBatchRecord>()).first?.payload, Data([7]))
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: backup) as? [String: Any])
        XCTAssertEqual(old["formatVersion"] as? Int, 6)
        // Format 3 (before import batches) still restores, and so does a format-3 set row without isFilledFromPlan.
        old["formatVersion"] = 3
        old.removeValue(forKey: "importBatchRecord")
        var sets = try XCTUnwrap(old["setEntry"] as? [[String: Any]])
        sets[0].removeValue(forKey: "isFilledFromPlan")
        old["setEntry"] = sets
        try BarkbellBackup.restore(JSONSerialization.data(withJSONObject: old), into: target)
        let loaded = ModelContext(target)
        XCTAssertEqual(try loaded.fetch(FetchDescriptor<WorkoutSession>()).first?.id, id)
        XCTAssertEqual(try loaded.fetchCount(FetchDescriptor<ImportBatchRecord>()), 0)
        XCTAssertEqual(try loaded.fetch(FetchDescriptor<SetEntry>()).first?.isFilledFromPlan, false)
    }

    private func rowCountIfPresent(_ table: String, in url: URL) throws -> Int {
        guard try scalar("SELECT COUNT(*) FROM sqlite_master WHERE name = '\(table)'", in: url) > 0 else { return 0 }
        return try scalar("SELECT COUNT(*) FROM \(table)", in: url)
    }

    func testRestoreReplacementAndExplicitMerge() throws {
        let source = try BarkbellStore.makeContainer(inMemory: true)
        try DemoSeed.populate(in: source, endingAt: now)
        let backup = try BarkbellBackup.export(from: source)
        let target = try BarkbellStore.makeContainer(inMemory: true)
        try DemoSeed.populate(in: target, endingAt: now)
        try BarkbellBackup.restore(backup, into: target, mode: .merge)
        XCTAssertEqual(try ModelContext(target).fetchCount(FetchDescriptor<UserProfile>()), 2)
        try BarkbellBackup.restore(backup, into: target)
        XCTAssertEqual(try BarkbellBackup.export(from: target), backup)
        XCTAssertEqual(try ModelContext(target).fetchCount(FetchDescriptor<DeckSlot>()), 3)
    }

    private func scalar(_ sql: String, in url: URL) throws -> Int {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw TestError.sqlite(url.path) }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw TestError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw TestError.sqlite(sql) }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private enum TestError: Error { case sqlite(String) }
}
