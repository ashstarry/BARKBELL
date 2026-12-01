// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import WatchLink
import XCTest

@testable import BARKBELL

/// FIXLIST-002 (App Store Review Guideline 5.1.3 (ii): no personal health information in iCloud). Whatever the app
/// reads from Apple Health or the watch's sensors, and the body weight the user types in, stays on the device: no
/// synced record or journal carries it. "Synced" is exactly what the iCloud stand-in (`CloudRemoteSimulator`) mirrors,
/// which is the gym store (`BarkbellStore.syncedModels`).
@MainActor final class HealthDataOffICloudTests: XCTestCase {
    // MARK: - What counts as a health name

    /// Name fragments that suggest health data (lowercased substring match).
    static let healthWords = [
        "heart", "sleep", "bpm", "hrv", "calori", "kcal", "energy", "weight", "pulse", "vo2", "oxygen", "health",
        "lighter", "rested",
    ]

    /// Synced names that match a health word but are not health data, with the reason. Training loads (`kg` of a
    /// set) never match; a new entry here needs the same scrutiny as the field itself.
    static let allowed: [String: String] = [
        "UserProfile.weightUnit": "the display unit (kg / lb), a preference",
        "CardEngine.WorkoutSet.weightKg": "the load of a logged set (SetEntry.kg), training data",
        "WatchLedger.healthWorkout": "id of the workout record the watch wrote to Apple Health (who owns it); no reading",
        "WatchLink.Summary.averageHeartRate": "cleared by TrainingStore.save before every encode; filled from the device store",
        "CardEngine.WorkoutSummary.sleepHours": "cleared by WorkoutSummary.withoutHealthData before every save; never set",
        "CardEngine.CardioSegment.healthAverageBPM": "cleared by WorkoutSummary.withoutHealthData before every save; never set",
    ]

    static func suggestsHealth(_ name: String) -> Bool {
        let lower = name.lowercased()
        return healthWords.contains { lower.contains($0) }
    }

    // MARK: - Synced records, fully expanded

    /// Every synced row as JSON (the backup's fields of the mirrored tables), with Data payloads (the journals)
    /// decoded into their JSON.
    static func syncedRecords(_ container: ModelContainer) throws -> [String: Any] {
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: BarkbellBackup.export(from: container)) as? [String: Any])
        var result: [String: Any] = [:]
        for table in cloudSimulatorTables { result[table] = expand(all[table] ?? []) }
        return result
    }

    static func expand(_ value: Any) -> Any {
        switch value {
        case let object as [String: Any]: return object.mapValues(expand)
        case let list as [Any]: return list.map(expand)
        case let text as String:
            if text.count >= 4, let data = Data(base64Encoded: text),
                let json = try? JSONSerialization.jsonObject(with: data), json is [String: Any] || json is [Any]
            {
                return expand(json)
            }
            return text
        default: return value
        }
    }

    /// Every key (with its path) and every leaf value of `value`.
    static func walk(_ value: Any, _ path: String, keys: inout [String], leaves: inout [(String, Any)]) {
        switch value {
        case let object as [String: Any]:
            for (key, child) in object {
                keys.append(path + "." + key)
                walk(child, path + "." + key, keys: &keys, leaves: &leaves)
            }
        case let list as [Any]:
            for (index, child) in list.enumerated() { walk(child, path + "[\(index)]", keys: &keys, leaves: &leaves) }
        default: leaves.append((path, value))
        }
    }

    /// Fails on any key that suggests health data (outside the allow-list's plain names), any number in `values`,
    /// any string containing one of `words`.
    static func assertClean(
        _ container: ModelContainer, values: [Double], words: [String] = [], file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        var keys: [String] = [], leaves: [(String, Any)] = []
        walk(try syncedRecords(container), "", keys: &keys, leaves: &leaves)
        XCTAssertGreaterThan(keys.count, 50, "the scan saw the gym", file: file, line: line)
        let allowedKeys = Set(allowed.keys.compactMap { $0.split(separator: ".").last.map(String.init) })
        let flagged = keys.filter { key in
            let last = String(key.split(separator: ".").last ?? "")
            return suggestsHealth(last) && !allowedKeys.contains(last)
        }
        XCTAssertEqual(flagged, [], "health-like keys in synced records", file: file, line: line)
        for (path, leaf) in leaves {
            if let number = leaf as? Double, !(leaf is Bool) {
                for value in values where abs(number - value) < 1e-9 {
                    XCTFail("\(value) found in a synced record at \(path)", file: file, line: line)
                }
            }
            if let text = leaf as? String {
                for word in words where text.localizedCaseInsensitiveContains(word) {
                    XCTFail("\"\(word)\" found in a synced record at \(path): \(text)", file: file, line: line)
                }
            }
        }
        // The allow-listed journal keys may exist in a type, never with a value in a synced record.
        for key in ["averageHeartRate", "sleepHours", "healthAverageBPM"] {
            XCTAssertFalse(keys.contains { $0.hasSuffix("." + key) }, key, file: file, line: line)
        }
    }

    // MARK: - Item 1: body weight

    func testBodyWeightIsNotInTheSyncedStore() throws {
        let gym = try RulesGym()
        gym.clock.date = gym.date(5)
        try gym.store.logBodyWeight(83.37, at: gym.date(3))
        try gym.store.logBodyWeight(83.11, at: gym.date(4))
        let cloud = CloudRemoteSimulator()
        try cloud.push(cloud.device(gym.db))
        let other = try BarkbellStore.makeContainer(inMemory: true)
        try cloud.pull(cloud.device(other))
        XCTAssertEqual(try ModelContext(other).fetchCount(FetchDescriptor<UserProfile>()), 1, "the gym arrived")
        XCTAssertEqual(try ModelContext(other).fetchCount(FetchDescriptor<BodyweightEntry>()), 0, "its weights did not")
        let kept = try ModelContext(gym.db).fetch(FetchDescriptor<BodyweightEntry>()).map(\.kg)
        XCTAssertTrue(Set(kept).isSuperset(of: [83.37, 83.11]), "they stay here: \(kept)")
        try Self.assertClean(gym.db, values: [83.37, 83.11])
        XCTAssertFalse(cloudSimulatorTables.contains("bodyweightEntry"))
    }

    // MARK: - Item 2: heart rate

    func testNoHeartRateInSyncedRecords() throws {
        let gym = try WatchPortTests.gym()
        let session = gym.port.snapshot.session
        let at = WatchPortTests.noon.addingTimeInterval(600)
        // Live vitals while the workout runs: shown, never stored.
        for (bpm, kcal) in [(118.3, 41.7), (121.9, 44.9)] {
            _ = gym.bridge.receive(.vitals(session: session, bpm: bpm, kcal: kcal), now: at)
        }
        XCTAssertEqual(gym.port.snapshot.heartRate, 121.9)
        XCTAssertEqual(gym.port.snapshot.activeEnergyKcal, 44.9)
        // Finished from the watch (preview, then the confirmed finish), then the watch's Health save with its average.
        let device = UUID()
        func send(_ action: Action, _ sequence: UInt64) -> Receipt {
            let s = gym.port.snapshot
            return gym.port.transact(
                Command(device: device, sequence: sequence, session: s.session, revision: s.revision, row: nil,
                        action: action, at: at), now: at)
        }
        XCTAssertEqual(send(.preview(.finish), 1).outcome, .accepted)
        XCTAssertEqual(send(.finish(.finish, confirmed: true), 2).outcome, .accepted)
        XCTAssertNotNil(gym.port.snapshot.summary)
        let workout = UUID()
        XCTAssertEqual(gym.bridge.receive(.saved(session: session, workout: workout, average: 131.7), now: at),
                       [.savedAck(session: session, workout: workout)])
        // Here: the summary shows it, read from the device store.
        XCTAssertEqual(gym.port.snapshot.summary?.averageHeartRate, 131.7)
        XCTAssertEqual(gym.store.watchAverageHeartRate(session), 131.7)
        let kind = HealthObservation.watchAverageHeartRateKind
        XCTAssertEqual(try ModelContext(gym.db).fetch(FetchDescriptor<HealthObservation>(
            predicate: #Predicate { $0.kind == kind })).map(\.workoutID), [session])
        // Every synced model and journal: no heart rate, no energy, under any name.
        try Self.assertClean(gym.db, values: [131.7, 118.3, 121.9, 41.7, 44.9])
        let journal = try XCTUnwrap(ModelContext(gym.db).fetch(FetchDescriptor<ActiveTrainingJournal>(
            predicate: #Predicate { $0.id == session })).first)
        XCTAssertFalse(String(decoding: journal.payload, as: UTF8.self).contains("HeartRate"))
        // Another device: the same finished workout, the watch still owns its Health record, no heart rate, no error.
        let cloud = CloudRemoteSimulator()
        try cloud.push(cloud.device(gym.db))
        let elsewhere = try BarkbellStore.makeContainer(inMemory: true)
        try cloud.pull(cloud.device(elsewhere))
        let other = try WatchPortTests.open(elsewhere, clock: gym.clock)
        other.port.clock = { at }
        XCTAssertEqual(other.port.snapshot.session, session)
        XCTAssertNotNil(other.port.snapshot.summary)
        XCTAssertNil(other.port.snapshot.summary?.averageHeartRate)
        XCTAssertEqual(other.port.snapshot.summary?.logged, gym.port.snapshot.summary?.logged)
        XCTAssertEqual(other.port.healthRecordOwner(for: session), .watch)
        XCTAssertNil(other.store.watchAverageHeartRate(session))
        XCTAssertEqual(try ModelContext(elsewhere).fetchCount(FetchDescriptor<HealthObservation>()), 0)
        // A repeated save with the same average changes nothing; a corrected one replaces the device row.
        let before = gym.port.snapshot
        _ = gym.bridge.receive(.saved(session: session, workout: workout, average: 131.7), now: at)
        XCTAssertEqual(gym.port.snapshot, before)
        _ = gym.bridge.receive(.saved(session: session, workout: workout, average: 133.2), now: at)
        XCTAssertEqual(gym.port.snapshot.summary?.averageHeartRate, 133.2)
        XCTAssertGreaterThan(gym.port.snapshot.revision, before.revision)
        XCTAssertEqual(try ModelContext(gym.db).fetchCount(FetchDescriptor<HealthObservation>(
            predicate: #Predicate { $0.kind == kind })), 1)
        try Self.assertClean(gym.db, values: [133.2, 131.7])
    }

    // MARK: - Item 3: sleep

    func testNoSleepDataInSyncedRecords() throws {
        let gym = try RulesGym(days: Array(1...7))
        defer { gym.store.lowSleep.reset() }
        let coach = CoachSession(clock: { gym.clock.date }, seed: 5, persist: false, automaticDismissal: false)
        try gym.train(on: 2)
        // Day 3: a 263-minute night, the user rests. Day 4: the same night, the user trains 25 % lighter.
        gym.clock.date = gym.date(3, 8)
        gym.store.lowSleep.force(.low(263))
        XCTAssertTrue(try gym.store.chooseLowSleep(.restToday, coach: coach))
        gym.clock.date = gym.date(4, 8)
        gym.store.lowSleep.force(.low(263))
        XCTAssertTrue(try gym.store.chooseLowSleep(.trainLighter, coach: coach))
        try gym.train(on: 4)
        try gym.at(5, 12)
        let ledger = try XCTUnwrap(gym.store.dayLedger())
        XCTAssertEqual(ledger.kind(on: gym.day(3)), .sleepRest, "here: rested after a short night")
        let streak = gym.streak
        XCTAssertGreaterThanOrEqual(streak, 2)
        // Nothing of the sleep (minutes, hours, the choice, the lighter day) is in a synced record; only the
        // reason-free excused day is.
        try Self.assertClean(gym.db, values: [263, 263.0 / 60], words: ["restToday", "trainLighter", "sleep", "lighter"])
        let program = try XCTUnwrap(ModelContext(gym.db).fetch(FetchDescriptor<TrainingProgramJournal>()).first)
        let data = try JSONDecoder().decode(TrainingProgramData.self, from: program.payload)
        XCTAssertEqual(data.excusedDays, [gym.day(3)])
        // Another device (its own, empty sleep diary): the same day is a plain excused day, the streak agrees.
        let cloud = CloudRemoteSimulator()
        try cloud.push(cloud.device(gym.db))
        gym.store.lowSleep.reset()
        let elsewhere = try BarkbellStore.makeContainer(inMemory: true)
        try cloud.pull(cloud.device(elsewhere))
        let other = try RulesGym(days: Array(1...7), db: elsewhere, setUp: false)
        defer { other.store.lowSleep.reset() }
        XCTAssertNil(other.store.lowSleep.choice(on: gym.day(3)), "the reason never left the first device")
        try other.at(5, 12)
        XCTAssertEqual(try XCTUnwrap(other.store.dayLedger()).kind(on: other.day(3)), .sleepRest, "excused, not missed")
        XCTAssertEqual(other.streak, streak)
    }

    // MARK: - Item 4: the guard

    /// Fails when a synced model or a journal stored in one gains a field whose name suggests health data.
    func testSyncedModelsHaveNoHealthAttributes() throws {
        var names: [String] = []
        for entity in Schema(BarkbellStore.syncedModels).entities {
            names += entity.attributes.map { "\(entity.name).\($0.name)" }
            names += entity.relationships.map { "\(entity.name).\($0.name)" }
        }
        XCTAssertGreaterThan(names.count, 80)
        // The Codable values saved inside synced journals (their keys are their property names).
        let journals: [(String, Any)] = [
            ("TrainingProgramData", TrainingProgramData()), ("TrainingRuntime", TrainingRuntime()),
            ("WatchLedger", WatchLedger()), ("WatchIdleLedger", WatchIdleLedger()), ("WatchLink.Summary", WatchLink.Summary()),
            ("CardJournalPayload", CardJournalPayload(seed: 1)),
            ("CardEngine.WorkoutSummary", WorkoutSummary(start: .now, end: .now, timeZone: .current)),
            ("CardEngine.CardioSegment", CardEngine.CardioSegment(minutes: 1)),
            ("CardEngine.WorkoutSet", WorkoutSet(exerciseID: "0025")),
            ("WatchLink.FinishPreview", WatchLink.FinishPreview(counted: 0, planned: 0, cards: 0, voidPack: false)),
        ]
        var seen = Set<String>()
        func fields(_ value: Any, _ type: String) {
            guard seen.insert(type).inserted else { return }
            for child in Mirror(reflecting: value).children {
                guard let label = child.label else { continue }
                let name = label.hasPrefix("_") ? String(label.dropFirst()) : label
                names.append("\(type).\(name)")
                var inner = child.value
                let mirror = Mirror(reflecting: inner)
                if mirror.displayStyle == .optional {
                    guard let some = mirror.children.first?.value else { continue }
                    inner = some
                }
                if Mirror(reflecting: inner).displayStyle == .struct, !(inner is Date), !(inner is UUID),
                    !(inner is TimeZone), !(inner is Data), !(inner is String)
                {
                    fields(inner, String(reflecting: Swift.type(of: inner)).replacingOccurrences(of: "BARKBELL.", with: ""))
                }
            }
        }
        for (type, value) in journals { fields(value, type) }
        XCTAssertTrue(names.contains("TrainingRuntime.watch"))
        XCTAssertTrue(names.contains("WatchLink.Summary.averageHeartRate"), "the scan reaches the watch's summary")
        let flagged = names.filter { Self.suggestsHealth(String($0.split(separator: ".").last ?? "")) && Self.allowed[$0] == nil }
        XCTAssertEqual(flagged, [], "health-like names in synced models or journals; keep the data on the device")
        // No stale exception: every allow-listed name still exists.
        for name in Self.allowed.keys { XCTAssertTrue(names.contains(name), "stale allow-list entry \(name)") }
        // And the device-only side holds what it should.
        let local = Set(BarkbellStore.localModels.map { String(describing: $0) })
        // b29: height and body fat (`BodyMeasurement`) sit beside the body weights in the body store.
        XCTAssertEqual(local, ["HealthObservation", "BodyCalibration", "CoachHistory", "BodyweightEntry", "BodyMeasurement"])
    }

    /// The two journal values that could hold health data are cleared before they are saved.
    func testCardEvidenceIsSavedWithoutHealthData() throws {
        var summary = WorkoutSummary(start: .now, end: .now, timeZone: .current)
        summary.sleepHours = 4.4
        var segment = CardEngine.CardioSegment(minutes: 12)
        segment.healthAverageBPM = 141
        summary.cardio = [segment]
        var journal = CardJournalPayload(seed: 3)
        journal.liveEvidence[UUID()] = summary
        let text = String(decoding: try JSONEncoder().encode(journal.withoutHealthData), as: UTF8.self)
        XCTAssertFalse(text.contains("sleepHours"), text)
        XCTAssertFalse(text.contains("healthAverageBPM"), text)
        XCTAssertTrue(text.contains("\"minutes\":12"), text)
    }
}
