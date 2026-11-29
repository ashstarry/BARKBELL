// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-012 Part G: body-weight entries, the 7-day average and its change.
final class BodyWeightTests: XCTestCase {
    @MainActor func testSevenDayAverageAndChange() throws {
        let gym = try RulesGym()  // onboarding weight 80 kg on Nov 2
        try gym.at(20, 9)
        for (day, kg) in [(14, 81.0), (16, 79.0), (18, 78.0), (19, 78.5), (20, 77.5)] {
            try gym.store.logBodyWeight(kg, at: gym.date(day, 7))
        }
        let trend = try gym.store.bodyWeightTrend()
        // Last 7 days = Nov 14 … 20: 81, 79, 78, 78.5, 77.5.
        XCTAssertEqual(try XCTUnwrap(trend.averageKg), (81 + 79 + 78 + 78.5 + 77.5) / 5, accuracy: 1e-9)
        // The 7 days before (Nov 7 … 13) have no entry: no change.
        XCTAssertNil(trend.changeKg)
        XCTAssertEqual(trend.points.map(\.day), [2, 14, 16, 18, 19, 20].map(gym.day))
        XCTAssertEqual(trend.latestKg, 77.5)
        try gym.store.logBodyWeight(82, at: gym.date(10, 7))
        let withBefore = try gym.store.bodyWeightTrend()
        XCTAssertEqual(try XCTUnwrap(withBefore.changeKg), (81 + 79 + 78 + 78.5 + 77.5) / 5 - 82, accuracy: 1e-9)
        // Older than 30 days leaves the chart.
        try gym.at(40, 9)  // 10 December
        let december = try gym.store.bodyWeightTrend()
        XCTAssertFalse(december.points.contains { $0.day == gym.day(2) })
        XCTAssertNil(december.averageKg)
        XCTAssertEqual(december.latestKg, 77.5)
    }

    @MainActor func testLastEntryOfADayWins() throws {
        let gym = try RulesGym()
        try gym.at(5, 9)
        try gym.store.logBodyWeight(79, at: gym.date(5, 21))
        let early = try gym.store.logBodyWeight(81, at: gym.date(5, 7))
        let trend = try gym.store.bodyWeightTrend()
        XCTAssertEqual(trend.points.last, BodyWeightPoint(day: gym.day(5), kg: 79))
        XCTAssertEqual(trend.averageKg, (80 + 79) / 2)
        XCTAssertEqual(try gym.store.bodyWeightEntries().count, 3)
        try gym.store.deleteBodyWeight(early)
        XCTAssertEqual(try gym.store.bodyWeightEntries().map(\.kg), [79, 80])
        XCTAssertThrowsError(try gym.store.logBodyWeight(0, at: gym.date(5, 9)))
    }

    @MainActor func testOnboardingWeightIsFirstEntry() throws {
        let gym = try RulesGym()
        let trend = try gym.store.bodyWeightTrend()
        XCTAssertEqual(trend.points, [BodyWeightPoint(day: gym.day(2), kg: 80)])
        XCTAssertEqual(trend.averageKg, 80)
        XCTAssertEqual(try gym.store.bodyWeightEntries().map(\.kg), [80])
        // Suggested loads use the latest entry.
        try gym.store.logBodyWeight(92, at: gym.date(2, 9))
        XCTAssertEqual(try gym.store.existingSetup().bodyweightKg, 92)
        // Re-running setup with that weight does not add an entry.
        try gym.store.completeSetup(try gym.store.existingSetup())
        XCTAssertEqual(try gym.store.bodyWeightEntries().map(\.kg), [92, 80])
    }

    /// A V5 store from before TASK-012 (programme journal without any of the new keys, a body weight, a streak and
    /// a planned day) opens, refreshes and reads its weight trend.
    @MainActor func testOldSavesStillLoad() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let calendar = Calendar.current
        let signed = RulesGym.date(2, 7, calendar: calendar)
        do {
            let db = try BarkbellStore.makeContainer(directory: folder)
            let ctx = ModelContext(db)
            let profile = UserProfile()
            profile.pactSignedAt = signed
            profile.trainingDays = [1, 3, 5]
            ctx.insert(profile)
            let routine = Routine()
            routine.name = "Full body"
            ctx.insert(routine)
            let journal = TrainingProgramJournal()
            journal.id = profile.id
            journal.payload = Data(
                #"{"rotation":{"1":"\#(routine.id.uuidString)","3":"\#(routine.id.uuidString)","5":"\#(routine.id.uuidString)"},"timedSlots":[],"remaining":0,"goal":"build","notes":{}}"#
                    .utf8)
            ctx.insert(journal)
            let weight = BodyweightEntry()
            weight.kg = 70
            weight.measuredAt = signed
            ctx.insert(weight)
            let streak = StreakState()
            streak.currentDays = 4
            streak.longestDays = 9
            ctx.insert(streak)
            try ctx.save()
        }
        let reopened = try BarkbellStore.makeContainer(directory: folder)
        let gym = try RulesGym(db: reopened, setUp: false)
        try gym.at(3, 9)
        XCTAssertEqual(try gym.store.bodyWeightTrend().latestKg, 70)
        XCTAssertEqual(gym.longest, 9, "longest never drops")
        XCTAssertEqual(gym.streak, 0)  // Mon 2 planned, nothing trained; Tuesday holds its make-up
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(2)), .pending)
        XCTAssertEqual(gym.store.shieldStatus.daysLeftThisMonth, 10)
        let decoded = try JSONDecoder().decode(
            TrainingProgramData.self,
            from: try XCTUnwrap(ModelContext(reopened).fetch(FetchDescriptor<TrainingProgramJournal>()).first).payload)
        XCTAssertNil(decoded.shields)
        XCTAssertEqual(decoded.rotation.count, 3)
    }
}
