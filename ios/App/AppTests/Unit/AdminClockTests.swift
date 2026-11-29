// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-019: the admin clock. One offset moves every calendar reader; a jump runs the day change; real time returns.
@MainActor final class AdminClockTests: XCTestCase {
    private var saved: UserDefaults?

    override func setUp() async throws {
        saved = AppClock.storage
        AppClock.storage = UserDefaults(suiteName: "admin.clock.tests." + UUID().uuidString)
        AppClock.offset = 0
    }

    override func tearDown() async throws {
        AppClock.offset = 0
        AppClock.storage = saved
    }

    /// A gym set up today (every day a training day), on the app clock (the stores' default).
    static func gym() throws -> (ModelContainer, CardStore, TrainingStore) {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let cards = try CardStore(container: db, seed: 19)
        let training = try TrainingStore(container: db, cards: cards)
        var setup = try training.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.sex = "female"
        setup.trainingDays = Array(1...7)
        setup.cardioPreference = "none"
        training.chooseVenue("gym", in: &setup)
        try training.completeSetup(setup)
        return (db, cards, training)
    }

    func testOffsetMovesEveryClockReader() throws {
        let (db, cards, training) = try Self.gym()
        let actions = AdminActions(container: db, cards: cards, training: training, announceDayChange: false)
        let weekBefore = try training.planWeek(containing: AppClock.now()).days.first?.date
        actions.jump(by: 9 * 86_400)
        let shift = 9 * 86_400.0
        XCTAssertEqual(AppClock.offset, shift)
        XCTAssertEqual(AppClock.now().timeIntervalSince(Date()), shift, accuracy: 2)
        XCTAssertEqual(training.now().timeIntervalSince(Date()), shift, accuracy: 2)
        XCTAssertEqual(cards.now().timeIntervalSince(Date()), shift, accuracy: 2)
        XCTAssertEqual(AppClock.real(AppClock.now()).timeIntervalSince(Date()), 0, accuracy: 2)
        // The widget extension reads the same offset from the App Group.
        AppClock.reload()
        XCTAssertEqual(AppClock.storage?.double(forKey: AppClock.offsetKey), shift)
        XCTAssertEqual(AppClock.offset, shift)
        // A second week: the plan week follows the clock.
        let weekAfter = try training.planWeek(containing: AppClock.now()).days.first?.date
        XCTAssertNotEqual(weekBefore, weekAfter)
        // Every service default clock goes through AppClock; only the real-time readers keep Date.init
        // (rest and coach timing, the watch link's wire times).
        let app = Self.ios.appendingPathComponent("App")
        let realTime: Set<String> = ["CoachSession.swift", "WatchPresence.swift", "TrainingWatchPort.swift"]
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            guard !url.path.contains("/AppTests/"), !url.path.contains("/ShellTests/"),
                  !realTime.contains(url.lastPathComponent) else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.contains("-> Date = Date.init") || text.contains("clock:Date.init") { offenders.append(url.lastPathComponent) }
        }
        XCTAssertEqual(offenders, [])
    }

    func testDayChangeRunsAfterAJump() throws {
        let (db, cards, training) = try Self.gym()
        let actions = AdminActions(container: db, cards: cards, training: training)
        _ = try actions.startToday()
        _ = try actions.finish(.complete)
        func streak() throws -> Int { try ModelContext(db).fetch(FetchDescriptor<StreakState>()).first?.currentDays ?? 0 }
        XCTAssertEqual(try streak(), 1)
        // Eight days later with nothing trained: the day ledger runs (here and on the posted day change) and a
        // missed training day ends the streak. (Eight, not two: two days on from a Saturday is a Monday with only
        // a rest day in between, so nothing has been missed yet and the test failed on Saturdays.)
        actions.jump(by: 8 * 86_400)
        XCTAssertEqual(try streak(), 0)
        let evaluated = try ModelContext(db).fetch(FetchDescriptor<StreakState>()).first?.lastEvaluatedDay
        if let evaluated {
            XCTAssertTrue(Calendar.current.isDate(evaluated, inSameDayAs: AppClock.now())
                          || evaluated > Date().addingTimeInterval(86_400))
        }
        // The planned day the app now calls today is eight days after the real one.
        let today = try XCTUnwrap(training.today?.date)
        XCTAssertEqual(Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: today).day, 8)
    }

    func testRealTimeRestored() throws {
        let (db, cards, training) = try Self.gym()
        let actions = AdminActions(container: db, cards: cards, training: training, announceDayChange: false)
        _ = try actions.startToday()
        try actions.logNextSet()
        let deadline = try XCTUnwrap(training.active?.restDeadline)
        let realEnd = AppClock.real(deadline)
        // A jump keeps a running rest on real time: its real end does not move.
        actions.jump(by: 3600)
        let moved = try XCTUnwrap(training.active?.restDeadline)
        XCTAssertEqual(AppClock.real(moved).timeIntervalSince(realEnd), 0, accuracy: 2)
        actions.realTime()
        XCTAssertEqual(AppClock.offset, 0)
        XCTAssertNil(AppClock.storage?.object(forKey: AppClock.offsetKey))
        XCTAssertEqual(AppClock.now().timeIntervalSince(Date()), 0, accuracy: 1)
        XCTAssertEqual(training.now().timeIntervalSince(Date()), 0, accuracy: 1)
        let back = try XCTUnwrap(training.active?.restDeadline)
        XCTAssertEqual(back.timeIntervalSince(realEnd), 0, accuracy: 2)
    }

    static let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
}
