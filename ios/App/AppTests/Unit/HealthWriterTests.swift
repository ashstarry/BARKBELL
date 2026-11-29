// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import SwiftData
import XCTest
@testable import BARKBELL

// Decode the task004_cases reference file through Task004Cases.rows.
final class WorkoutMappingTests: XCTestCase {
    struct Segment: Decodable { let kind: String, seconds: Int, meters: Double? }
    struct Expected: Decodable { let write: Bool, activity: String?, indoor: Bool?, distanceMeters: Double?, distanceType: String? }
    struct Row: Decodable { let name,start: String, end: String?, strengthSets: Int, segments: [Segment], expected: Expected }
    @MainActor func testReference() throws {
        let container = try BarkbellStore.makeContainer(inMemory:true)
        let ctx = ModelContext(container)
        for row in try Task004Cases.rows("workoutMapping",Row.self) {
            let s = WorkoutSession(); ctx.insert(s)
            s.startedAt = Task004Cases.date(row.start); s.endedAt = row.end.map(Task004Cases.date)
            let entry = ExerciseEntry(); entry.workout = s; ctx.insert(entry)
            for _ in 0..<row.strengthSets {
                let set = SetEntry(); set.reps = 1; set.completedAt = s.startedAt; set.exercise = entry; ctx.insert(set)
            }
            for (i,part) in row.segments.enumerated() {
                let segment = CardioSegment(); segment.position=i; segment.kind=part.kind; segment.durationSeconds=part.seconds
                segment.distanceMeters=part.meters; segment.workout=s; ctx.insert(segment)
            }
            let actual = workoutMapping(s), want = row.expected
            XCTAssertEqual(actual != nil,want.write,row.name)
            XCTAssertEqual(actual?.activity,want.activity,row.name); XCTAssertEqual(actual?.indoor,want.indoor,row.name)
            XCTAssertEqual(actual?.distanceMeters,want.distanceMeters,row.name); XCTAssertEqual(actual?.distanceType,want.distanceType,row.name)
            if want.write { XCTAssertEqual(actual?.start,s.startedAt); XCTAssertEqual(actual?.end,s.endedAt) }
        }
    }
}
final class HeartRateAverageTests: XCTestCase {
    struct Row: Decodable { let samples: [Double], bpm: Int? }
    func testReference() throws {
        for r in try Task004Cases.rows("averageHeartRate",Row.self) { XCTAssertEqual(averageHeartRate(samples:r.samples),r.bpm) }
    }
}
@MainActor final class HealthWriterTests: XCTestCase {
    final class Fake: WorkoutHealthStore {
        var attempts = 0, reads = 0, fail = false, rates: [Double] = []
        var plans: [UUID:WorkoutWritePlan] = [:], uuids: [UUID:UUID] = [:]
        func contains(sampleID:UUID) async throws -> Bool { uuids.values.contains(sampleID) }
        func savedWorkout(externalID: UUID) async throws -> UUID? { uuids[externalID] }
        func save(_ plan: WorkoutWritePlan,externalID: UUID) async throws -> UUID {
            attempts += 1
            if fail { fail = false; throw CocoaError(.fileWriteUnknown) }
            let uuid = UUID(); plans[externalID]=plan; uuids[externalID]=uuid; return uuid
        }
        func heartRates(from:Date,to:Date) async throws -> [Double] { reads += 1; return rates }
    }
    @MainActor struct Gym {
        let db: ModelContainer, fake: Fake, defaults: UserDefaults, session: WorkoutSession, writer: HealthWriter
        init(age:TimeInterval = 0, enabled:Bool = true) throws {
            let now = Task004Cases.date("2026-11-26T12:00")
            db = try BarkbellStore.makeContainer(inMemory:true)
            fake = Fake(); defaults = try XCTUnwrap(UserDefaults(suiteName:UUID().uuidString)); defaults.set(enabled,forKey:"healthWriteEnabled")
            session = WorkoutSession(); session.startedAt = now.addingTimeInterval(-3240-age); session.endedAt = now.addingTimeInterval(-age)
            let ctx = db.mainContext; ctx.insert(session)
            let entry = ExerciseEntry(); entry.workout=session; ctx.insert(entry)
            let set = SetEntry(); set.reps=8; set.exercise=entry; set.completedAt=session.endedAt; ctx.insert(set); try ctx.save()
            writer=HealthWriter(container:db,store:fake,defaults:defaults,calendar:Task004Cases.calendar,now:{now})
        }
        func records(_ kind:String) throws -> [HealthObservation] {
            let id=session.id
            return try ModelContext(db).fetch(FetchDescriptor<HealthObservation>(predicate:#Predicate{$0.kind == kind && $0.workoutID == id}))
        }
    }
    func testSaveAndReplay() async throws {
        let g=try Gym()
        _ = await g.writer.write(g.session.id); _ = await g.writer.write(g.session.id)
        XCTAssertEqual(g.fake.attempts,1); XCTAssertEqual(g.fake.plans[g.session.id]?.activity,"traditionalStrengthTraining")
        XCTAssertEqual(g.fake.plans[g.session.id]?.indoor,true)
        let rows=try g.records("workoutWrite"); XCTAssertEqual(rows.count,1); XCTAssertEqual(rows.first?.sampleID,g.fake.uuids[g.session.id])
    }
    func testDebugRepairOnlyAfterDeletion() async throws {
        let g = try Gym()
        _ = await g.writer.write(g.session.id)
        let first = try XCTUnwrap(g.fake.uuids[g.session.id])
        _ = await g.writer.write(g.session.id,verifySaved:true)
        XCTAssertEqual(g.fake.attempts,1)
        g.fake.uuids.removeValue(forKey:g.session.id)
        _ = await g.writer.write(g.session.id,verifySaved:true)
        XCTAssertEqual(g.fake.attempts,2)
        let records = try g.records("workoutWrite")
        XCTAssertEqual(records.count,1)
        XCTAssertNotEqual(records.first?.sampleID,first)
        XCTAssertEqual(records.first?.sampleID,g.fake.uuids[g.session.id])
    }
    func testDisabledAndOldSessions() async throws {
        let disabled=try Gym(enabled:false); _ = await disabled.writer.write(disabled.session.id)
        XCTAssertEqual(disabled.fake.attempts,0); XCTAssertTrue(try disabled.records("workoutWrite").isEmpty)
        let old=try Gym(age:8*86400); await old.writer.activate(); XCTAssertEqual(old.fake.attempts,0)
    }
    func testRetryAndBackfill() async throws {
        let g=try Gym(); g.fake.fail=true; g.fake.rates=[142,151]
        _ = await g.writer.write(g.session.id); XCTAssertTrue(try g.records("workoutWrite").isEmpty)
        await g.writer.activate(); XCTAssertEqual(try g.records("workoutWrite").count,1); XCTAssertTrue(try g.records("avgHeartRate").isEmpty)
        g.fake.rates=[142,151,149,160,155]; await g.writer.activate(); await g.writer.activate()
        let rows=try g.records("avgHeartRate"); XCTAssertEqual(rows.count,1); XCTAssertEqual(rows.first?.value,151); XCTAssertEqual(rows.first?.unit,"bpm")
        XCTAssertEqual(g.fake.attempts,2); XCTAssertEqual(g.fake.reads,2)
        let old=try Gym(age:86401); await old.writer.activate(); XCTAssertEqual(old.fake.reads,0)
    }
}
