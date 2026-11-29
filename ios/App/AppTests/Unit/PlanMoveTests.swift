// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-012 Part D. Plan Mon / Wed / Fri from Mon 2 November; the strip's week is Sun 1 – Sat 7.
final class PlanMoveTests: XCTestCase {
    @MainActor private func routine(_ gym: RulesGym, _ day: Int) throws -> UUID {
        try XCTUnwrap(gym.rows(on: day).first { $0.routine != nil }?.routine?.id)
    }

    @MainActor private func day(_ week: PlanWeek, _ date: Date) throws -> PlanWeekDay {
        try XCTUnwrap(week.days.first { $0.date == date })
    }

    @MainActor func testMoveToFreeDayThisWeekOnly() throws {
        let gym = try RulesGym()
        let wednesday = try routine(gym, 4)
        let week = try gym.store.moveSession(from: gym.day(4), to: gym.day(5))
        XCTAssertNil(try day(week, gym.day(4)).session)
        XCTAssertEqual(try day(week, gym.day(5)).session?.origin, gym.day(4))
        XCTAssertEqual(try day(week, gym.day(5)).session?.routineID, wednesday)
        XCTAssertEqual(gym.store.week.first { $0.date == gym.day(5) }?.routineID, wednesday)
        XCTAssertTrue(gym.store.week.first { $0.date == gym.day(4) }?.exercises.isEmpty ?? false)
        XCTAssertEqual(try gym.rows(on: 4).map(\.status), ["rescheduled"])
        // Wednesday is a rest day this week only: the next week is the template again.
        let next = try gym.store.planWeek(containing: gym.day(9))
        XCTAssertEqual(try day(next, gym.day(11)).session?.origin, gym.day(11))
        XCTAssertNil(try day(next, gym.day(12)).session)
        try gym.at(9, 8)
        XCTAssertFalse(gym.store.week.first { $0.date == gym.day(11) }?.exercises.isEmpty ?? true)
        XCTAssertTrue(gym.store.week.first { $0.date == gym.day(12) }?.exercises.isEmpty ?? false)
    }

    @MainActor func testMoveOntoPlannedDayExchanges() throws {
        let gym = try RulesGym()
        let wednesday = try routine(gym, 4), friday = try routine(gym, 6)
        let week = try gym.store.moveSession(from: gym.day(4), to: gym.day(6))
        XCTAssertEqual(try day(week, gym.day(4)).session?.origin, gym.day(6))
        XCTAssertEqual(try day(week, gym.day(6)).session?.origin, gym.day(4))
        XCTAssertEqual(try day(week, gym.day(4)).session?.routineID, friday)
        XCTAssertEqual(try day(week, gym.day(6)).session?.routineID, wednesday)
        XCTAssertEqual(gym.store.week.first { $0.date == gym.day(4) }?.routineID, friday)
        XCTAssertEqual(gym.store.week.first { $0.date == gym.day(6) }?.routineID, wednesday)
        // Reordering back is the same call.
        let back = try gym.store.moveSession(from: gym.day(4), to: gym.day(6))
        XCTAssertEqual(try day(back, gym.day(4)).session?.origin, gym.day(4))
        XCTAssertEqual(gym.store.week.first { $0.date == gym.day(4) }?.routineID, wednesday)
        XCTAssertEqual(try gym.rows(on: 4).filter { !["rescheduled", "cancelled"].contains($0.status) }.count, 1)
    }

    @MainActor func testCannotMovePastOrDoneOrStarted() throws {
        let gym = try RulesGym()
        try gym.at(4, 10)
        func refusal(_ from: Int, _ to: Int) -> SessionMoveRefusal? {
            do {
                _ = try gym.store.moveSession(from: gym.day(from), to: gym.day(to))
                return nil
            } catch { return error as? SessionMoveRefusal }
        }
        XCTAssertEqual(refusal(2, 5), .inThePast)
        XCTAssertEqual(refusal(4, 9), .notThisWeek)
        XCTAssertEqual(refusal(4, 3), .inThePast)
        try gym.store.startToday()
        XCTAssertEqual(refusal(4, 5), .sessionStarted)
        gym.clock.date.addTimeInterval(40 * 60)
        try gym.store.finish(.completed)
        XCTAssertEqual(refusal(4, 5), .sessionDone)
        XCTAssertEqual(refusal(6, 4), .targetDone)
        XCTAssertNil(refusal(6, 7))
    }

    @MainActor func testCannotMoveOntoShieldDay() throws {
        let gym = try RulesGym()
        try gym.store.raiseShield(days: 3)  // Mon 2 – Wed 4
        XCTAssertThrowsError(try gym.store.moveSession(from: gym.day(6), to: gym.day(3))) {
            XCTAssertEqual($0 as? SessionMoveRefusal, .targetShielded)
        }
        XCTAssertEqual(try gym.store.planWeek(containing: gym.day(2)).days.first { $0.date == gym.day(6) }?.targets,
                       [gym.day(5), gym.day(7)])
    }

    @MainActor func testMovedSessionIsShiftedWhenMissed() throws {
        let gym = try RulesGym()
        try gym.train(on: 2)
        try gym.store.moveSession(from: gym.day(4), to: gym.day(5))
        try gym.at(6, 8)
        let week = try gym.store.planWeek(containing: gym.day(6))
        XCTAssertEqual(try day(week, gym.day(4)).kind, .rest)
        XCTAssertEqual(try day(week, gym.day(5)).kind, .pending)
        XCTAssertEqual(try day(week, gym.day(6)).session?.origin, gym.day(4))
        XCTAssertEqual(try day(week, gym.day(6)).session?.makeUpOf, gym.day(5))
        XCTAssertEqual(try day(week, gym.day(7)).session?.origin, gym.day(6))
        XCTAssertFalse(try day(week, gym.day(6)).canDrag)
    }

    @MainActor func testSetTrainingDaysAppliesNextWeek() throws {
        let gym = try RulesGym()
        try gym.store.setTrainingDays([2, 4, 6])
        let profile = try XCTUnwrap(ModelContext(gym.db).fetch(FetchDescriptor<UserProfile>()).first)
        XCTAssertEqual(profile.trainingDays, [1, 3, 5])
        let this = try gym.store.planWeek(containing: gym.day(2))
        XCTAssertEqual(this.days.compactMap { $0.session?.origin }, [gym.day(2), gym.day(4), gym.day(6)])
        let next = try gym.store.planWeek(containing: gym.day(9))
        XCTAssertEqual(next.days.compactMap { $0.session?.origin }, [gym.day(10), gym.day(12), gym.day(14)])
        try gym.at(9, 8)
        XCTAssertEqual(try ModelContext(gym.db).fetch(FetchDescriptor<UserProfile>()).first?.trainingDays, [2, 4, 6])
        XCTAssertTrue(gym.store.week.first { $0.date == gym.day(9) }?.exercises.isEmpty ?? false)
        XCTAssertFalse(gym.store.week.first { $0.date == gym.day(10) }?.exercises.isEmpty ?? true)
        // The old week is judged by the old days: Mon 2 – Fri 6 had sessions, Tue 3 did not.
        let ledger = try gym.ledger()
        XCTAssertEqual(ledger.kind(on: gym.day(2)), .missed)
        XCTAssertEqual(ledger.kind(on: gym.day(3)), .rest)  // Monday's failed make-up sat here
        XCTAssertTrue(ledger.week(containing: gym.day(2)).sessions.contains(gym.day(6)))
    }

    @MainActor func testSetTrainingDaysRefusesOtherCount() throws {
        let gym = try RulesGym()
        XCTAssertThrowsError(try gym.store.setTrainingDays([1, 3])) {
            XCTAssertEqual($0 as? TrainingDaysRefusal, .differentCount(current: 3))
        }
        XCTAssertThrowsError(try gym.store.setTrainingDays([1, 1, 3])) {
            XCTAssertEqual($0 as? TrainingDaysRefusal, .invalidDays)
        }
    }

    @MainActor func testPlanWeekMatchesLedger() throws {
        let gym = try RulesGym()
        try gym.train(on: 2)
        try gym.at(5, 9)  // Wednesday missed, its session on Thursday (today)
        let ledger = try gym.ledger()
        let week = try gym.store.planWeek(containing: gym.day(5))
        let layout = ledger.week(containing: gym.day(5))
        XCTAssertEqual(week.days.map(\.date), layout.days)
        XCTAssertEqual(week.days.map { $0.session?.origin }, layout.sessions)
        for entry in week.days {
            if entry.date > ledger.today {
                XCTAssertEqual(entry.kind, .upcoming)
            } else {
                XCTAssertEqual(entry.kind, ledger.kind(on: entry.date).map(PlanDayKind.init) ?? .rest)
            }
        }
        XCTAssertEqual(try day(week, gym.day(4)).kind, .pending)
        XCTAssertEqual(try day(week, gym.day(5)).session?.makeUpOf, gym.day(4))
        XCTAssertFalse(try day(week, gym.day(5)).canDrag)
        XCTAssertEqual(try day(week, gym.day(6)).targets, [gym.day(7)])
    }
}
