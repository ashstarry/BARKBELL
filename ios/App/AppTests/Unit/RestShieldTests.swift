// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-012 Part C. Plan Mon / Wed / Fri from Mon 2 November.
final class RestShieldTests: XCTestCase {
    @MainActor func testRaiseThreeDaysFreezesStreak() throws {
        let gym = try RulesGym()
        try gym.train(on: 2)
        try gym.at(3, 9)
        let status = try gym.store.raiseShield(days: 3)
        XCTAssertTrue(status.isUp)
        XCTAssertEqual(status.lastDay, gym.day(5))
        XCTAssertEqual(gym.state?.shieldFrom, gym.day(3))
        XCTAssertEqual(gym.calendar.startOfDay(for: try XCTUnwrap(gym.state?.shieldUntil)), gym.day(5))
        // Friday morning: Wednesday was shielded, nothing lost; Friday is still to do.
        try gym.at(6, 8)
        XCTAssertEqual(gym.streak, 1)
        XCTAssertFalse(gym.store.shieldStatus.isUp)
        try gym.train(on: 6)
        XCTAssertEqual(gym.streak, 2)
        // Without the shield the same week breaks.
        let bare = try RulesGym()
        try bare.train(on: 2)
        try bare.at(6, 8)
        XCTAssertEqual(bare.streak, 0)
    }

    @MainActor func testRaiseIsClippedByMonthlyAllowance() throws {
        let gym = try RulesGym()
        XCTAssertEqual(try gym.store.raiseShield(days: 7).daysLeftThisMonth, 3)  // Nov 2–8
        try gym.at(12, 9)
        try gym.store.raiseShield(days: 3)
        try gym.store.lowerShield()  // Nov 12 only
        XCTAssertEqual(gym.store.shieldStatus.daysLeftThisMonth, 2)  // 8 used
        try gym.at(20, 9)
        XCTAssertEqual(gym.store.shieldStatus.raise7.granted, 2)
        XCTAssertEqual(gym.store.shieldStatus.raise3.granted, 2)
        let status = try gym.store.raiseShield(days: 7)
        XCTAssertEqual(status.lastDay, gym.day(21))
        XCTAssertEqual(status.daysLeftThisMonth, 0)
    }

    @MainActor func testRaiseRefusedWhenAllowanceIsSpent() throws {
        let gym = try RulesGym()
        try gym.store.raiseShield(days: 7)  // Nov 2–8
        try gym.at(15, 9)
        try gym.store.raiseShield(days: 3)  // Nov 15–17: 10 used
        try gym.at(25, 9)
        XCTAssertEqual(gym.store.shieldStatus.raise3.refusal, .allowanceSpent)
        XCTAssertEqual(gym.store.shieldStatus.raise7.refusal, .allowanceSpent)
        XCTAssertThrowsError(try gym.store.raiseShield(days: 3)) { error in
            XCTAssertEqual(error as? ShieldRefusal, .allowanceSpent)
        }
        XCTAssertThrowsError(try gym.store.raiseShield(days: 5)) { error in
            XCTAssertEqual(error as? ShieldRefusal, .invalidLength)
        }
        XCTAssertFalse(gym.store.shieldStatus.isUp)
    }

    @MainActor func testLowerReturnsUnusedDays() throws {
        let gym = try RulesGym()
        try gym.store.raiseShield(days: 7)
        try gym.at(3, 15)
        let status = try gym.store.lowerShield()
        XCTAssertFalse(status.isUp)
        XCTAssertEqual(status.daysLeftThisMonth, 8)  // Nov 2 and 3 used
        XCTAssertEqual(status.lastDay, gym.day(3))
        XCTAssertLessThanOrEqual(try XCTUnwrap(gym.state?.shieldUntil), gym.clock.date)
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(3)), .shield)
        try gym.at(4, 20)
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(4)), .pending)
        XCTAssertEqual(try gym.rows(on: 4).map(\.status), ["planned"])
    }

    @MainActor func testShieldAcrossMonthBoundaryCountsPerMonth() throws {
        let gym = try RulesGym()
        try gym.at(28, 9)
        let status = try gym.store.raiseShield(days: 7)  // Nov 28 – Dec 4
        XCTAssertEqual(status.lastDay, gym.day(34))
        XCTAssertEqual(status.daysLeftThisMonth, 7)  // November: 28, 29, 30
        try gym.at(32, 9)  // Wed 2 December
        XCTAssertEqual(gym.store.shieldStatus.daysLeftThisMonth, 6)  // December: 1–4
        XCTAssertTrue(gym.store.shieldStatus.isUp)
    }

    @MainActor func testShieldedSessionsAreNotShifted() throws {
        let gym = try RulesGym()
        try gym.train(on: 2)
        try gym.at(3, 9)
        try gym.store.raiseShield(days: 3)  // Tue 3 – Thu 5
        XCTAssertEqual(try gym.rows(on: 4).map(\.status), ["shielded"])
        try gym.at(5, 9)
        let ledger = try gym.ledger()
        XCTAssertEqual(ledger.kind(on: gym.day(4)), .shield)
        let week = try gym.store.planWeek(containing: gym.day(5))
        XCTAssertNil(week.days.first { $0.date == gym.day(5) }?.session, "no make-up on Thursday")
        XCTAssertEqual(week.days.first { $0.date == gym.day(4) }?.session?.origin, gym.day(4))
        XCTAssertEqual(try gym.rows(on: 4).map(\.status), ["shielded"])
        XCTAssertTrue(try gym.rows(on: 5).isEmpty)
        // When the shield ends the week simply goes on: Friday is Friday's session.
        try gym.at(6, 8)
        XCTAssertEqual(try gym.store.planWeek(containing: gym.day(6)).days.first { $0.isToday }?.session?.origin, gym.day(6))
    }

    @MainActor func testTrainingUnderShieldCounts() throws {
        let gym = try RulesGym()
        try gym.train(on: 2)
        try gym.at(3, 9)
        try gym.store.raiseShield(days: 3)
        try gym.train(on: 4)
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(4)), .trained)
        try gym.train(on: 6)
        XCTAssertEqual(gym.streak, 3)
    }

    @MainActor func testRemindersSilentUnderShield() throws {
        let gym = try RulesGym()
        try gym.store.raiseShield(days: 3)  // Mon 2 – Wed 4
        let until = gym.state?.shieldUntil
        let plan = reminderPlan(
            now: gym.date(2, 8), calendar: gym.calendar, trainingDays: [1, 3, 5], missed: 0, completedToday: false,
            shieldUntil: until, notifications: true, restDays: [], fireMinute: 1080)
        XCTAssertFalse(plan.isEmpty)
        XCTAssertTrue(plan.allSatisfy { $0.at > gym.date(5) })
        XCTAssertEqual(plan.first?.at, gym.date(6, 18))
        // Lowered on Tuesday: Wednesday's reminder comes back.
        try gym.at(3, 9)
        try gym.store.lowerShield()
        let after = reminderPlan(
            now: gym.date(3, 9), calendar: gym.calendar, trainingDays: [1, 3, 5], missed: 0, completedToday: false,
            shieldUntil: gym.state?.shieldUntil, notifications: true, restDays: [], fireMinute: 1080)
        XCTAssertEqual(after.first?.at, gym.date(4, 18))
    }
}
