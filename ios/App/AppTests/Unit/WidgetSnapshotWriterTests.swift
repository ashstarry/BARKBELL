// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import SwiftData
import XCTest
@testable import BARKBELL

/// The app-side writer: store → snapshot, written only when it changed.
@MainActor final class WidgetSnapshotWriterTests: XCTestCase {
    private let cal = Calendar.current
    private func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h, minute: m))!
    }

    func testNoProfileIsAnInvitation() throws {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let s = try WidgetSnapshotWriter.make(context: ModelContext(db), now: at(25, 9), calendar: cal,
                                              defaults: UserDefaults(suiteName: UUID().uuidString)!, pack: nil)
        XCTAssertFalse(s.onboarded)
        XCTAssertEqual(WidgetPlanner(s, calendar: cal).state(at: at(25, 9)).mood, .invite)
    }

    func testSnapshotFromTheStore() throws {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let ctx = ModelContext(db)
        let profile = UserProfile()
        profile.coachID = "roxie"; profile.tier = "savage"; profile.languageCode = "es-MX"; profile.addressMode = "female"
        profile.trainingDays = [1, 3, 5]; profile.pactSignedAt = at(2, 9)
        ctx.insert(profile)
        let routine = Routine(); routine.name = "Lower B"; ctx.insert(routine)
        let upper = Routine(); upper.name = "Upper A"; ctx.insert(upper)
        // Monday 23rd completed at 18:40; Wednesday 25th planned (Upper A); Friday 27th unwell.
        for (day, status, r) in [(23, "completed", routine), (25, "planned", upper), (27, "planned", routine), (30, "planned", routine)] {
            let p = PlannedWorkout(); p.day = cal.startOfDay(for: at(day, 0)); p.status = status; p.routine = r; ctx.insert(p)
        }
        let w = WorkoutSession(); w.startedAt = at(23, 18); w.endedAt = at(23, 18, 40); w.outcome = "completed"; ctx.insert(w)
        let streak = StreakState(); streak.currentDays = 9; streak.lastEvaluatedDay = at(23, 18, 40); ctx.insert(streak)
        try ctx.save()

        let s = try WidgetSnapshotWriter.make(context: ModelContext(db), now: at(25, 9), calendar: cal,
                                              defaults: UserDefaults(suiteName: UUID().uuidString)!, pack: LocalCoachState.pack)
        XCTAssertTrue(s.onboarded)
        XCTAssertEqual([s.coach, s.tier, s.language, s.localeIdentifier], ["roxie", "savage", "es", "es_US"])
        XCTAssertEqual(s.startMinute, 18 * 60, "fewer than three workouts: 17:30 reminder, 18:00 start")
        XCTAssertEqual(s.streak, 9)
        XCTAssertEqual(s.streakThrough, "2026-11-23")
        XCTAssertEqual(s.finishes.count, 1)
        XCTAssertEqual(s.days.count, WidgetSnapshotWriter.pastDays + WidgetSnapshotWriter.futureDays + 1)
        XCTAssertEqual(s.days.first { $0.date == "2026-11-23" }?.kind, .trained)
        XCTAssertEqual(s.days.first { $0.date == "2026-11-25" }?.name, "Tren superior A")
        XCTAssertEqual(s.days.first { $0.date == "2026-11-24" }?.kind, .rest)
        XCTAssertEqual(s.weekly[3], "Tren superior A")
        XCTAssertEqual(s.weekly[5], "Tren inferior B")
        // Delivered widget pools for Roxie · SAVAGE in Spanish, two lines each.
        for pool in ["morning", "afternoon", "evening", "done", "rest", "shield", "unwell", "idle"] {
            XCTAssertEqual(s.lines[pool]?.count, 2, pool)
        }
        XCTAssertFalse(s.lines.values.joined().contains { $0.isEmpty })

        let state = WidgetPlanner(s, calendar: cal).state(at: at(25, 21))
        XCTAssertEqual(state.mood, .furious)
        XCTAssertEqual(state.streak, 10)
        XCTAssertEqual(state.session, "Tren superior A")
    }

    func testWritesOnlyWhenChanged() throws {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let ctx = ModelContext(db)
        ctx.insert(UserProfile()); try ctx.save()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        var reloads = 0
        var clock = at(25, 9)
        let writer = WidgetSnapshotWriter(container: db, defaults: UserDefaults(suiteName: UUID().uuidString)!, calendar: cal,
                                          now: { clock }, url: url, reload: { reloads += 1 }, observe: false)
        XCTAssertNotNil(writer.refresh())
        XCTAssertEqual(reloads, 1)
        XCTAssertNotNil(CoachWidgetSnapshot.read(from: url))
        XCTAssertNil(writer.refresh(), "same contents: no write, no reload")
        clock = at(25, 11)
        XCTAssertNil(writer.refresh(), "a later hour of the same day changes nothing")
        XCTAssertEqual(reloads, 1)
        let profile = try ctx.fetch(FetchDescriptor<UserProfile>()).first!
        profile.coachID = "vera"; try ctx.save()
        XCTAssertEqual(writer.refresh()?.coach, "vera")
        XCTAssertEqual(reloads, 2)
    }
}
