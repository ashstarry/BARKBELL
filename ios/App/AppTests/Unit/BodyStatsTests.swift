// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import OpenGymCore
import SwiftData
import XCTest

@testable import BARKBELL

/// b29 (`docs/02` §5.57): BMI and body fat, strength levels and their visibility rule, the muscle map's states, the
/// effective load of body-weight sets and the records it makes, and height / body fat kept on the device only.
@MainActor final class BodyStatsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_622_400)

    private func gym(sex: String? = "male", bodyweightKg: Double? = 80) throws -> TrainingStore {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let date = now
        let cards = try CardStore(container: db, seed: 34, now: { date })
        let store = try TrainingStore(container: db, cards: cards, now: { date })
        var setup = try store.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = bodyweightKg
        setup.sex = sex
        setup.trainingDays = [1, 3, 5]
        setup.cardioPreference = "none"
        setup.weightUnit = "kg"
        try store.completeSetup(setup)
        return store
    }

    /// A finished workout `daysAgo` before now with `sets` of (kg, reps, assist) on `exerciseID`.
    @discardableResult
    private func workout(_ store: TrainingStore, _ exerciseID: String, daysAgo: Double,
                         _ sets: [(Double, Int, Bool?)]) throws -> WorkoutSession {
        let ctx = ModelContext(store.container)
        let s = WorkoutSession()
        s.startedAt = now.addingTimeInterval(-daysAgo * 86_400)
        s.endedAt = s.startedAt.addingTimeInterval(3600)
        s.outcome = "completed"
        ctx.insert(s)
        let entry = ExerciseEntry(); entry.exerciseID = exerciseID; entry.workout = s; ctx.insert(entry)
        for (i, set) in sets.enumerated() {
            let row = SetEntry()
            row.position = i; row.kg = set.0; row.reps = set.1; row.assistLoad = set.2
            row.completedAt = s.startedAt.addingTimeInterval(Double(i + 1) * 120); row.exercise = entry
            ctx.insert(row)
        }
        try ctx.save()
        return s
    }

    // MARK: BMI and body fat

    func testBMIAndChanges() throws {
        XCTAssertEqual(try XCTUnwrap(BodyStats.bmi(weightKg: 70, heightCm: 175)), 22.857, accuracy: 0.001)
        XCTAssertNil(BodyStats.bmi(weightKg: nil, heightCm: 175))
        XCTAssertNil(BodyStats.bmi(weightKg: 70, heightCm: nil))
        XCTAssertNil(BodyStats.bmi(weightKg: 70, heightCm: 0))
        // The mock-up: 168.4 lb at 5 ft 10 in is 24.2.
        let bmi = try XCTUnwrap(BodyStats.bmi(weightKg: 168.4 * 0.45359237, heightCm: 177.8))
        XCTAssertEqual(TrainingNumber.format(bmi), "24.2")
        // BMI follows the 7-day average and its change, divided by the height squared.
        let trend = BodyWeightTrend(averageKg: 80, changeKg: -1, points: [BodyWeightPoint(day: now, kg: 80)], latestKg: 80)
        let t = try XCTUnwrap(BodyStats.bmiTrend(trend, heightCm: 200))
        XCTAssertEqual(t.value, 20, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(t.change), -0.25, accuracy: 1e-9)
        XCTAssertNil(BodyStats.bmiTrend(trend, heightCm: nil))
        // Changes read the way the weight's does: one decimal, U+2212 minus, ±0.
        XCTAssertEqual(BodyStats.change(24.2, -0.1), "\u{2212}0.1")
        XCTAssertEqual(BodyStats.change(18.2, 0.3), "+0.3")
        XCTAssertEqual(BodyStats.change(18.2, 0.01), "±0")
        XCTAssertNil(BodyStats.change(18.2, nil))
    }

    func testHeightAndBodyFatEntry() throws {
        XCTAssertEqual(try XCTUnwrap(BodyStats.parseHeight("178", unit: "kg")), 178)
        XCTAssertEqual(try XCTUnwrap(BodyStats.parseHeight("5.10", unit: "lb")), 177.8, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(BodyStats.parseHeight("70", unit: "lb")), 177.8, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(BodyStats.parseHeight("6", unit: "lb")), 182.88, accuracy: 0.01)
        XCTAssertNil(BodyStats.parseHeight("17", unit: "kg"), "a slipped key, not a height")
        XCTAssertNil(BodyStats.parseHeight("", unit: "kg"))
        XCTAssertEqual(BodyStats.height(177.8, unit: "lb"), "5 ft 10 in")
        XCTAssertEqual(BodyStats.height(178, unit: "kg"), "178 cm")
        XCTAssertEqual(BodyStats.parseBodyFat("18,2"), 18.2)
        XCTAssertNil(BodyStats.parseBodyFat("90"))
    }

    // MARK: Strength level

    func testStrengthLineVisibilityRule() {
        // The founder's rule: a weigh-in and a sex, both, or no line at all (no default table for display).
        XCTAssertTrue(StrengthLine.visible(hasWeighIn: true, sex: "male"))
        XCTAssertTrue(StrengthLine.visible(hasWeighIn: true, sex: "female"))
        XCTAssertFalse(StrengthLine.visible(hasWeighIn: true, sex: nil))
        XCTAssertFalse(StrengthLine.visible(hasWeighIn: false, sex: "female"))
        XCTAssertFalse(StrengthLine.visible(hasWeighIn: true, sex: "other"))
        XCTAssertNil(StrengthLine.make(nil, hasWeighIn: true, sex: nil))
        // Visible but nothing graded yet: the row with empty ticks and no word.
        XCTAssertEqual(StrengthLine.make(nil, hasWeighIn: true, sex: "male"), StrengthLine(level: nil, word: nil, next: nil))
    }

    func testStrengthLevelMappingAndNextLevel() throws {
        // Bench 100 kg for one rep at 80 kg body weight: ratio 1.25 (every formula agrees on a single).
        let male = try gym(sex: "male")
        try workout(male, "0025", daysAgo: 2, [(100, 1, nil)])
        let m = try XCTUnwrap(male.strengthLine(exerciseID: "0025"))
        XCTAssertEqual(m.level, 2)
        XCTAssertEqual(m.word, "strength.level.intermediate")
        XCTAssertEqual(m.next?.word, "strength.level.advanced")
        XCTAssertEqual(try XCTUnwrap(m.next?.kg), 120, accuracy: 0.01, "advanced at 1.5 × 80 kg")
        XCTAssertEqual(DetailModel.strengthText(m, unit: .kg, locale: Locale(identifier: "en_US"))?.next, "Advanced at 120 kg")
        // The female table: the same lift is advanced, elite at 1.5 × 80.
        let female = try gym(sex: "female")
        try workout(female, "0025", daysAgo: 2, [(100, 1, nil)])
        let f = try XCTUnwrap(female.strengthLine(exerciseID: "0025"))
        XCTAssertEqual(f.level, 3)
        XCTAssertEqual(f.next?.word, "strength.level.elite")
        // The BODY tiles read the same grading per standard lift.
        let tiles = try female.strengthAssessments()
        XCTAssertEqual(tiles.byLift[.bench]?.rank, .advanced)
        XCTAssertNil(tiles.byLift[.squat])
        // No sex given: hidden everywhere.
        let unknown = try gym(sex: nil)
        try workout(unknown, "0025", daysAgo: 2, [(100, 1, nil)])
        XCTAssertNil(try unknown.strengthLine(exerciseID: "0025"))
        XCTAssertTrue(try unknown.strengthAssessments().byLift.isEmpty)
        // An exercise without a standard has no line.
        XCTAssertNil(try male.strengthLine(exerciseID: "0652"))
    }

    // MARK: Muscle map

    func testMuscleStatesRule() {
        let states = MuscleMap.states(
            fatigue: ["chest": 0.8, "quadriceps": 0.1, "biceps": 0.3],
            strength: ["chest": 1, "quadriceps": 0.7, "biceps": 1],
            trained: ["chest", "quadriceps", "biceps"])
        XCTAssertEqual(states["chest"], .recovering)
        XCTAssertEqual(states["quadriceps"], .dusty)
        XCTAssertEqual(states["biceps"], .ready)
        XCTAssertEqual(states["calves"], .never)
        XCTAssertEqual(Set(states.keys), Set(MuscleMap.muscles))
        // A group sits under the state most of its muscles are in; the legend lists at most four groups.
        XCTAssertEqual(MuscleMap.legend(states, .recovering), ["muscle.chest"])
        XCTAssertEqual(MuscleMap.legend(states, .never).count, 4)
    }

    func testMuscleStatesFromTheRecoveryEngine() throws {
        let store = try gym()
        XCTAssertTrue(try store.muscleStates(now: now).values.allSatisfy { $0 == .never }, "nothing trained yet")
        // Bench yesterday, hard; squats 20 days ago.
        try workout(store, "0025", daysAgo: 1, Array(repeating: (100, 5, nil), count: 6))
        try workout(store, "0043", daysAgo: 20, Array(repeating: (120, 5, nil), count: 5))
        let states = try store.muscleStates(now: now)
        XCTAssertEqual(states["chest"], .recovering)
        XCTAssertEqual(states["quadriceps"], .dusty)
        XCTAssertEqual(states["calves"] == .never || states["calves"] == .dusty, true)
        XCTAssertEqual(states["lats"], .never)
    }

    // MARK: Body-weight load

    func testEffectiveLoadAndLabels() throws {
        let catalogue = try ExerciseCatalogue()
        let pullUp = try XCTUnwrap(catalogue["0652"]).movement
        let pushUp = try XCTUnwrap(catalogue["0662"]).movement
        let squat = try XCTUnwrap(catalogue["1197"]).movement
        let assisted = try XCTUnwrap(catalogue["1222"]).movement
        XCTAssertTrue(BodyweightLift.applies(to: pullUp))
        XCTAssertTrue(BodyweightLift.applies(to: assisted))
        XCTAssertFalse(BodyweightLift.applies(to: try XCTUnwrap(catalogue["0025"]).movement))
        XCTAssertFalse(BodyweightLift.assistsByDefault(pullUp))
        XCTAssertTrue(BodyweightLift.assistsByDefault(assisted))
        XCTAssertTrue(BodyweightLift.assists(nil, movement: assisted), "assisted exercises default to minus")
        XCTAssertFalse(BodyweightLift.assists(false, movement: assisted), "the set's own direction wins")
        // Body weight × the movement's share ± the external load.
        XCTAssertEqual(BodyweightLift.effectiveKg(loggedKg: 10, assist: false, bodyKg: 80, movement: pullUp), 90)
        XCTAssertEqual(BodyweightLift.effectiveKg(loggedKg: 20, assist: true, bodyKg: 80, movement: pullUp), 60)
        XCTAssertEqual(BodyweightLift.effectiveKg(loggedKg: 0, assist: false, bodyKg: 80, movement: pushUp), 51.2, accuracy: 1e-9)
        XCTAssertEqual(BodyweightLift.effectiveKg(loggedKg: 25, assist: true, bodyKg: 80, movement: assisted), 55)
        XCTAssertEqual(BodyweightLift.effectiveKg(loggedKg: 10, assist: false, bodyKg: 80, movement: squat), 10,
                       "no share in openGym: the added load alone")
        // No weigh-in: the added load stands, an assisted set counts nothing.
        XCTAssertEqual(BodyweightLift.effectiveKg(loggedKg: 10, assist: false, bodyKg: nil, movement: pullUp), 10)
        XCTAssertEqual(BodyweightLift.effectiveKg(loggedKg: 10, assist: true, bodyKg: nil, movement: pullUp), 0)
        // The cell: BW, BW+10, BW−20 (U+2212), in the user's unit; Spanish writes PC.
        XCTAssertEqual(BodyweightLift.label(kg: 0, assist: false, unit: .lb), "BW")
        XCTAssertEqual(BodyweightLift.label(kg: Mass(10, unit: .lb).kilograms, assist: false, unit: .lb), "BW+10")
        XCTAssertEqual(BodyweightLift.label(kg: Mass(20, unit: .lb).kilograms, assist: true, unit: .lb), "BW\u{2212}20")
        XCTAssertEqual(BodyweightLift.label(kg: Mass(12.5, unit: .lb).kilograms, assist: false, unit: .lb, word: "PC"), "PC+12.5")
    }

    func testBodyweightRecordsUseTheDaysBodyWeight() throws {
        let store = try gym(bodyweightKg: 80)
        // Pull-ups BW+5 kg at 80 kg (85), then BW+5 kg after a weigh-in of 84 kg (89): a record although the logged
        // number did not move. Then an assisted set (BW−20 → 64): no record.
        try store.logBodyWeight(80, at: now.addingTimeInterval(-12 * 86_400))
        let first = try workout(store, "0652", daysAgo: 10, [(5, 8, nil)])
        try store.logBodyWeight(84, at: now.addingTimeInterval(-3 * 86_400))
        try workout(store, "0652", daysAgo: 2, [(5, 8, nil), (20, 8, true)])
        try store.restampRecords(exercises: ["0652"], from: first.startedAt)
        let sessions = try ModelContext(store.container).fetch(FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt)]))
            .filter { $0.endedAt != nil && ($0.entries ?? []).contains { $0.exerciseID == "0652" } }
        let rows = sessions.flatMap { ($0.entries ?? []).flatMap { ($0.sets ?? []).sorted { $0.position < $1.position } } }
        XCTAssertEqual(rows.map(\.isPR), [false, true, false])
        // The 1-rep-max chart reads the same effective loads (Epley over 85 and 89 kg).
        let trend = try store.trend(exerciseID: "0652")
        XCTAssertEqual(trend.count, 2)
        XCTAssertEqual(try XCTUnwrap(trend.last?.kg), 89 * (1 + 8.0 / 30), accuracy: 0.01)
        // A plain BW set (kg 0) counts its body weight too: 84 kg beats nothing → not a record on its own, but it is a lift.
        XCTAssertTrue(BodyRecords.lifted(rows[0]))
    }

    func testLiveLogKeepsTheDirectionAndTheCellSaysBW() throws {
        // A home gym with no equipment: the quick workout is body-weight moves only.
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let date = now
        let cards = try CardStore(container: db, seed: 34, now: { date })
        let store = try TrainingStore(container: db, cards: cards, now: { date })
        var setup = try store.existingSetup()
        setup.pactSigned = true; setup.bodyweightKg = 80; setup.sex = "male"; setup.weightUnit = "lb"
        setup.trainingDays = Array(1...7); setup.cardioPreference = "none"
        store.chooseVenue("home", in: &setup)
        setup.equipment = []; setup.machineKinds = []
        try store.completeSetup(setup)
        _ = try store.startQuick(minutes: 40)
        let entry = try XCTUnwrap(store.active?.entries.first { $0.bodyweight }, "a body-weight move in the workout")
        let row = try XCTUnwrap(entry.rows.first { !$0.isWarmup && $0.completedAt == nil })
        XCTAssertEqual(row.kg, 0)
        // Before: the cell says BW, never "0"; no plate strip.
        let session = try XCTUnwrap(store.active)
        let model = LoggerModel.make(session: session, entry: entry, catalogue: { store.catalogue[$0] }, unit: .lb, plates: nil,
                                     deckIDs: [], liveCards: [], sound: nil, shakes: 0, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(model.rows.first { $0.id == row.id }?.weight, "BW")
        XCTAssertNil(model.platesCaption)
        // Logged as 20 lb of assistance: stored as the size plus the direction, shown as BW−20.
        guard case .saved = try store.logSet(row.id, kg: Mass(20, unit: .lb).kilograms, reps: row.reps, confirmTypo: true, assist: true)
        else { return XCTFail("not saved") }
        let logged = try XCTUnwrap(store.active?.entries.first { $0.id == entry.id }?.rows.first { $0.id == row.id })
        XCTAssertTrue(logged.assist)
        XCTAssertEqual(BodyweightLift.label(kg: logged.kg, assist: logged.assist, unit: .lb), "BW\u{2212}20")
        let stored = try ModelContext(db).fetch(FetchDescriptor<SetEntry>()).first { $0.id == row.id }
        XCTAssertEqual(stored?.assistLoad, true)
        XCTAssertEqual(try XCTUnwrap(stored?.kg), Mass(20, unit: .lb).kilograms, accuracy: 1e-9)
    }

    func testPureRestampWithEffectiveLoads() throws {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let ctx = ModelContext(db)
        func session(_ day: Double, _ kg: Double) -> WorkoutSession {
            let s = WorkoutSession(); s.startedAt = now.addingTimeInterval(day * 86_400); s.endedAt = s.startedAt.addingTimeInterval(60)
            ctx.insert(s)
            let e = ExerciseEntry(); e.exerciseID = "0652"; e.workout = s; ctx.insert(e)
            let r = SetEntry(); r.kg = kg; r.reps = 5; r.completedAt = s.startedAt; r.exercise = e; ctx.insert(r)
            return s
        }
        let sessions = [session(0, 0), session(1, 0)]
        // Two BW sets: the second day's body weight is higher, so the second is a record under effective loads.
        let body: [Date: Double] = [sessions[0].startedAt: 80, sessions[1].startedAt: 82]
        TrainingStore.restampRecords(sessions, exercises: ["0652"], from: .distantPast, lighter: { _ in false },
                                     load: { _, _, start in body[start] })
        XCTAssertEqual(sessions.map { $0.entries?.first?.sets?.first?.isPR }, [false, true])
        // Without the loader (raw kg), BW sets are never records.
        TrainingStore.restampRecords(sessions, exercises: ["0652"], from: .distantPast, lighter: { _ in false })
        XCTAssertEqual(sessions.map { $0.entries?.first?.sets?.first?.isPR }, [false, false])
    }

    // MARK: Height and body fat stay on the device

    func testHeightAndBodyFatStayLocalAndHealthWins() throws {
        let store = try gym()
        XCTAssertTrue(BarkbellStore.bodyModels.contains { $0 == BodyMeasurement.self })
        XCTAssertFalse(BarkbellStore.syncedModels.contains { $0 == BodyMeasurement.self }, "never in the iCloud store")
        XCTAssertTrue(DeviceOnlyState.deviceStoreModelNames.contains("BodyMeasurement"))
        try store.saveMeasurement(BodyMeasurement.heightKind, value: 178)
        try store.saveMeasurement(BodyMeasurement.heightKind, value: 180)
        XCTAssertEqual(try store.height(), BodyMeasureValue(value: 180, fromHealth: false), "the height is kept once")
        let heights = try ModelContext(store.container).fetch(FetchDescriptor<BodyMeasurement>()).filter { $0.kind == BodyMeasurement.heightKind }
        XCTAssertEqual(heights.count, 1)
        // Health's readings win and replace Health's earlier rows in the window; typed ones are kept.
        let a = UUID(), b = UUID(), w = UUID()
        try store.saveMeasurement(BodyMeasurement.bodyFatKind, value: 20)
        try store.storeHealthReadings(BodyHealthRead(
            weights: [BodyReading(id: w, at: now, value: 81)],
            heights: [BodyReading(id: a, at: now, value: 177.8)],
            bodyFat: [BodyReading(id: b, at: now, value: 18.2)], since: now.addingTimeInterval(-86_400 * 365)))
        XCTAssertEqual(try store.height(), BodyMeasureValue(value: 177.8, fromHealth: true))
        XCTAssertEqual(try store.bodyFat(), BodyMeasureValue(value: 18.2, fromHealth: true))
        XCTAssertEqual(try store.bodyWeightEntries().first { $0.id == w }?.fromHealth, true)
        try store.storeHealthReadings(BodyHealthRead(weights: [], heights: [BodyReading(id: a, at: now, value: 177.8)],
                                                     bodyFat: [], since: now.addingTimeInterval(-86_400 * 365)))
        XCTAssertEqual(try store.bodyFat(), BodyMeasureValue(value: 20, fromHealth: false), "a reading gone from Health goes here")
        XCTAssertNil(try store.bodyWeightEntries().first { $0.id == w })
        // A type Health could not read this time (nil) is left as stored.
        try store.storeHealthReadings(BodyHealthRead(weights: nil, heights: nil, bodyFat: nil, since: now))
        XCTAssertEqual(try store.height(), BodyMeasureValue(value: 177.8, fromHealth: true))
    }
}
