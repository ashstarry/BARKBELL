// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import ImportKit
import OpenGymCore
import SwiftData
import XCTest

@testable import BARKBELL

/// IMPORT-001 after TASK-012: imported history is visible to records and "previous best", invisible to the day ledger.
final class ImportTrainingTests: XCTestCase {
    /// Hevy rows for November 2026 (local time), one bench set each, plus a plank hold on the first.
    static func hevy(_ days: [Int]) -> String {
        var lines = ["title,start_time,end_time,description,exercise_title,superset_id,exercise_notes,set_index,set_type,weight_kg,reps,distance_km,duration_seconds,rpe"]
        for d in days {
            lines.append("\"Day \(d)\",\"\(d) Nov 2026, 18:00\",\"\(d) Nov 2026, 19:00\",\"\",\"Bench Press (Barbell)\",,\"\",0,\"normal\",\(50 + d),5,,,")
            lines.append("\"Day \(d)\",\"\(d) Nov 2026, 18:00\",\"\(d) Nov 2026, 19:00\",\"\",\"Plank\",,\"\",0,\"normal\",,,,75,")
        }
        return lines.joined(separator: "\n")
    }

    @MainActor func service(_ gym: RulesGym) throws -> HistoryImportService {
        let clock = gym.clock
        return HistoryImportService(container: gym.db, catalogue: try ExerciseCatalogue(), now: { clock.date },
                                    lowSleep: LowSleepDay(defaults: UserDefaults(suiteName: UUID().uuidString)!))
    }

    @MainActor func testImportedWorkoutsAreInvisibleToTheDayLedger() throws {
        // Twin gyms, plan Mon / Wed / Fri: the same native workouts; only `a` also imports Tue 3 and Wed 4
        // (the import posts a refresh both stores observe, each at its own identical clock).
        let a = try RulesGym(), b = try RulesGym()
        for gym in [a, b] { try gym.train(on: 2); try gym.at(5, 8) }
        let preview = try service(a).preview(data: Data(Self.hevy([3, 4]).utf8), fileName: "hevy.csv")
        XCTAssertEqual(preview.newWorkouts, 2)
        XCTAssertNotNil(try service(a).confirm(preview))
        // Friday 6: a native workout that would close a perfect week if the imported Wednesday counted.
        for gym in [a, b] { try gym.train(on: 6) }
        for gym in [a, b] { try gym.at(13, 8) }
        let la = try a.ledger(), lb = try b.ledger()
        for n in 2...13 { XCTAssertEqual(la.kind(on: a.day(n)), lb.kind(on: b.day(n)), "day \(n)") }
        XCTAssertNotEqual(la.kind(on: a.day(4)), .trained)
        XCTAssertNotEqual(la.kind(on: a.day(4)), .madeUp)
        XCTAssertEqual(a.streak, b.streak)
        XCTAssertEqual(a.longest, b.longest)
        XCTAssertEqual(la.missedSinceLastTraining(), lb.missedSinceLastTraining(), "reminders' missed count")
        XCTAssertEqual(
            try TrainingStore.remindersMissedDays(container: a.db, calendar: a.calendar, now: a.clock.date, restToday: { _ in false }),
            try TrainingStore.remindersMissedDays(container: b.db, calendar: b.calendar, now: b.clock.date, restToday: { _ in false }))
        XCTAssertEqual(try a.store.monthProgress(for: a.day(2)), try b.store.monthProgress(for: b.day(2)), "month reward")
        for n in 2...13 { XCTAssertEqual(try a.rows(on: n).map(\.status), try b.rows(on: n).map(\.status), "calendar row \(n)") }
        // Card facts of the Friday workout: no perfect-week close from the imported Wednesday.
        func friday(_ gym: RulesGym) throws -> TrainingRuntime? {
            let ctx = ModelContext(gym.db)
            let start = gym.date(6, 0), end = gym.date(7, 0)
            guard let s = try ctx.fetch(FetchDescriptor<WorkoutSession>()).first(where: { !$0.isImported && $0.startedAt >= start && $0.startedAt < end })
            else { return nil }
            return try gym.store.runtime(ctx, s).1
        }
        XCTAssertEqual(try friday(a)?.perfectWeekEnd ?? false, try friday(b)?.perfectWeekEnd ?? false)
        XCTAssertEqual(try a.packs(.attendance).count, try b.packs(.attendance).count)
        // Still history: the imported workouts are read for records and "previous best".
        let (sessions, _) = try a.store.history(ModelContext(a.db))
        XCTAssertEqual(sessions.filter(\.isImported).count, 2)
    }

    @MainActor func testImportedHoldsReadAsSecondsAndImportRefreshesTheStore() throws {
        let gym = try RulesGym()
        gym.clock.date = gym.date(8, 9)
        let svc = try service(gym)
        try svc.confirm(try svc.preview(data: Data(Self.hevy([3]).utf8), fileName: "hevy.csv"))
        let ctx = ModelContext(gym.db)
        let session = try XCTUnwrap(ctx.fetch(FetchDescriptor<WorkoutSession>()).first(where: \.isImported))
        let plank = try XCTUnwrap(session.entries?.first { $0.exerciseID == "0463" })
        let hold = try XCTUnwrap(plank.sets?.first)
        XCTAssertEqual(hold.reps, 0)
        // The runtime fallback gives the hold its seconds and a timed target ("last time" of a timed move).
        let rt = try gym.store.runtime(ctx, session).1
        XCTAssertEqual(rt.holdSeconds?[hold.id], 75)
        XCTAssertEqual(rt.targets[plank.id]?.timed, true)
        XCTAssertEqual(rt.targets[plank.id]?.reps, 75)
        // The history the progression and "previous best" read carries the seconds.
        let (_, history) = try gym.store.history(ctx)
        let json = String(decoding: try JSONEncoder().encode(history.record), as: UTF8.self)
        XCTAssertTrue(json.contains("\"sec\":75"), json)
        // An imported workout without a length has no known duration; one with a length keeps it.
        XCTAssertEqual(session.knownDuration, 3600)
        // Undo through the service removes it and the store refreshes on the notification.
        let batch = try XCTUnwrap(svc.lastBatch())
        XCTAssertEqual(try svc.undo(batch.id), 1)
        XCTAssertTrue(try gym.store.history(ModelContext(gym.db)).0.filter(\.isImported).isEmpty)
    }
}
