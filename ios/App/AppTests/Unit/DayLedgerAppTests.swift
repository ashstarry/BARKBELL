// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-012 Part A, store level (the table itself is `DayLedgerTests` in CardEngine). Plan Mon / Wed / Fri.
final class DayLedgerAppTests: XCTestCase {
    @MainActor func testRefreshDayIsIdempotent() throws {
        let gym = try RulesGym()
        try gym.train(on: 2)
        // Wed 4 missed: Thursday holds Wednesday's session (a row of its own), Wednesday is pending.
        try gym.at(5, 8)
        let first = try BarkbellBackup.export(from: gym.db)
        let streak = gym.streak
        for _ in 0..<4 { try gym.store.refreshDay() }
        XCTAssertEqual(try BarkbellBackup.export(from: gym.db), first)
        XCTAssertEqual(gym.streak, streak)
        XCTAssertEqual(streak, 2)
        // And a week later, after the shift was decided and a new week began.
        try gym.at(12, 9)
        let later = try BarkbellBackup.export(from: gym.db)
        for _ in 0..<4 { try gym.store.refreshDay() }
        XCTAssertEqual(try BarkbellBackup.export(from: gym.db), later)
    }

    @MainActor func testHomeStreakAfterMissedDayWithoutOpeningWorkout() throws {
        let gym = try RulesGym()
        try gym.train(on: 2)
        XCTAssertEqual(gym.streak, 1)
        // Two planned days forward (Wed 4 and its make-up on Thu 5 missed), nothing opened in between.
        try gym.at(6, 8)
        XCTAssertEqual(gym.streak, 0, "the number the home screen reads (StreakState.currentDays)")
        XCTAssertEqual(gym.longest, 2)
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(4)), .missed)
    }

    @MainActor func testWorkoutWithNothingLoggedIsNotAStreakDay() throws {
        let gym = try RulesGym()
        gym.clock.date = gym.date(2, 18)
        try gym.store.startQuick(minutes: 20)
        gym.clock.date.addTimeInterval(60)
        try gym.store.finish(.completed)
        try gym.at(2, 20)
        XCTAssertEqual(gym.streak, 0)
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(2)), .pending)
    }

    @MainActor func testShiftPutsTheSessionOnTheNextDay() throws {
        let gym = try RulesGym()
        try gym.train(on: 2)
        let wednesday = try XCTUnwrap(gym.rows(on: 4).first?.routine?.id)
        try gym.at(5, 8)
        // Thursday is today; the store's week (HOME / PLAN, start) now has Wednesday's routine on it.
        XCTAssertEqual(gym.store.today?.routineID, wednesday)
        XCTAssertFalse(gym.store.today?.exercises.isEmpty ?? true)
        XCTAssertEqual(try gym.rows(on: 4).map(\.status), ["rescheduled"])
        // Train it: Wednesday becomes made up.
        try gym.train(on: 5)
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(4)), .madeUp)
        XCTAssertEqual(gym.streak, 4)
        try gym.at(6, 8)
        XCTAssertEqual(try gym.rows(on: 4).map(\.status), ["madeUp"])
    }

    @MainActor func testUnwellAndSleepRestHoldTheDay() throws {
        let gym = try RulesGym()
        try gym.train(on: 2)
        gym.clock.date = gym.date(4, 18)
        try gym.store.startQuick(minutes: 20)
        gym.clock.date.addTimeInterval(120)
        try gym.store.finish(.unwell)
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(4)), .unwell)
        XCTAssertTrue(gym.store.shieldStatus.offerAfterUnwell)
        try gym.store.dismissShieldOffer()
        XCTAssertFalse(gym.store.shieldStatus.offerAfterUnwell)
        try gym.at(5, 12)
        XCTAssertEqual(gym.streak, 4)
    }
}
