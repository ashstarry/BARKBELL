// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-012 Part E. Plan Mon / Wed / Fri signed on Mon 9 November: ten planned days (9 … 30), the last on Mon 30.
final class MonthRewardTests: XCTestCase {
    private let planned = [9, 11, 13, 16, 18, 20, 23, 25, 27, 30]

    private func attendance(_ result: CardWorkoutResult) -> [CardPackPreview] {
        result.packs.filter { $0.reason == .attendance }
    }

    @MainActor func testPaidWithLastPlannedWorkout() throws {
        let gym = try RulesGym(pactDay: 9)
        for day in planned.dropLast() {
            let id = try gym.train(on: day)
            XCTAssertTrue(attendance(try gym.cards.settle(workoutID: id)).isEmpty, "day \(day)")
        }
        let last = try gym.train(on: 30)
        let paid = attendance(try gym.cards.settle(workoutID: last))
        XCTAssertEqual(paid.map(\.type), [.gold])
        XCTAssertEqual(paid.first?.workoutID, last)
        // Not again at the first refresh after the month.
        try gym.at(31, 8)
        XCTAssertEqual(try gym.packs(.attendance).count, 1)
    }

    @MainActor func testPaidAtFirstRefreshAfterMonthEnd() throws {
        let gym = try RulesGym(pactDay: 9)
        for day in planned.dropLast() {
            let id = try gym.train(on: day)
            XCTAssertTrue(attendance(try gym.cards.settle(workoutID: id)).isEmpty, "day \(day)")
        }
        // The last planned day is excused by the shield (Sun 29 – Tue 1 December).
        try gym.at(29, 9)
        try gym.store.raiseShield(days: 3)
        try gym.at(30, 20)
        XCTAssertTrue(try gym.packs(.attendance).isEmpty, "not before the month is over")
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(30)), .shield)
        try gym.at(31, 8)
        let packs = try gym.packs(.attendance)
        XCTAssertEqual(packs.count, 1)
        XCTAssertEqual(packs.first?.kind, PackType.gold.rawValue)
        XCTAssertNil(packs.first?.workoutID)
        XCTAssertTrue(gym.cards.waitingPacks.contains { $0.reason == .attendance })
        try gym.at(31, 9)
        try gym.at(32, 9)
        XCTAssertEqual(try gym.packs(.attendance).count, 1)
    }

    @MainActor func testNotPaidWithAMissedDay() throws {
        let gym = try RulesGym(pactDay: 9)
        for day in planned where day != 18 {
            XCTAssertTrue(attendance(try gym.cards.settle(workoutID: try gym.train(on: day))).isEmpty, "day \(day)")
        }
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(18)), .missed)
        try gym.at(31, 8)
        XCTAssertTrue(try gym.packs(.attendance).isEmpty)
    }

    @MainActor func testNotPaidUnderEightTrainedDays() throws {
        let gym = try RulesGym(pactDay: 16)  // 16, 18, 20, 23, 25, 27, 30: seven days
        for day in planned where day >= 16 {
            XCTAssertTrue(attendance(try gym.cards.settle(workoutID: try gym.train(on: day))).isEmpty, "day \(day)")
        }
        let progress = try XCTUnwrap(gym.store.monthProgress(for: gym.day(30)))
        XCTAssertEqual(progress.trainedDays, 7)
        XCTAssertFalse(progress.hasMissedDay)
        XCTAssertFalse(progress.isPerfect)
        try gym.at(31, 8)
        XCTAssertTrue(try gym.packs(.attendance).isEmpty)
    }

    @MainActor func testPaidOnlyOnceAcrossRestore() throws {
        let gym = try RulesGym(pactDay: 9)
        for day in planned { try gym.train(on: day) }
        XCTAssertEqual(try gym.packs(.attendance).count, 1)
        let backup = try BarkbellBackup.export(from: gym.db)
        let restored = try BarkbellStore.makeContainer(inMemory: true)
        try BarkbellBackup.restore(backup, into: restored)
        let again = try RulesGym(pactDay: 9, db: restored, setUp: false)
        try again.at(31, 8)
        try again.at(32, 8)
        XCTAssertEqual(try again.packs(.attendance).count, 1)
        try gym.at(31, 8)
        XCTAssertEqual(try gym.packs(.attendance).count, 1)
    }

    @MainActor func testMonthProgressRowsMatchLedger() throws {
        let gym = try RulesGym(pactDay: 2)
        for day in [2, 4, 6, 9, 13, 16, 18] { try gym.train(on: day) }
        try gym.at(20, 12)  // Wed 11 and its make-up on Thu 12 missed; Fri 20 still to do
        let ledger = try gym.ledger()
        let progress = try XCTUnwrap(gym.store.monthProgress(for: gym.day(20)))
        XCTAssertEqual(progress, ledger.monthProgress(containing: gym.day(20)))
        XCTAssertEqual(progress.rows.map(\.days), [1...7, 8...14, 15...21, 22...30])
        XCTAssertEqual(progress.rows.map(\.state), [.clean, .broken, .upcoming, .upcoming])
        for row in progress.rows {
            let kinds = row.days.compactMap { ledger.kind(on: gym.day($0)) }
            let over = row.days.allSatisfy { gym.day($0) < ledger.today }
            let expected: MonthProgress.RowState =
                kinds.contains(.missed) ? .broken : over ? .clean : .upcoming
            XCTAssertEqual(row.state, expected, "\(row.days)")
        }
        XCTAssertEqual(progress.trainedDays, (1...30).filter { ledger.kind(on: gym.day($0))?.startsRun == true }.count)
        XCTAssertEqual(progress.trainedDays, 7)
        XCTAssertTrue(progress.hasMissedDay)
    }
}
