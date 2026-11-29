// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-012 Part F: the card conditions the app never reported (#039, #058, #040's shared-plan half).
final class CardFactsTests: XCTestCase {
    @MainActor private func evidence(_ gym: RulesGym, _ id: UUID) throws -> WorkoutSummary {
        try gym.cards.settle(workoutID: id).score.workout
    }

    @MainActor func testSundayCloserFiresOnLastSessionOfCleanWeek() throws {
        let gym = try RulesGym()
        let monday = try gym.train(on: 2), wednesday = try gym.train(on: 4), friday = try gym.train(on: 6)
        XCTAssertFalse(try evidence(gym, monday).lastPlannedWorkoutOfPerfectWeek)
        XCTAssertFalse(try evidence(gym, wednesday).lastPlannedWorkoutOfPerfectWeek)
        XCTAssertTrue(try evidence(gym, friday).lastPlannedWorkoutOfPerfectWeek)
        // A workout on Saturday (a rest day) does not complete a session.
        XCTAssertFalse(try evidence(gym, try gym.train(on: 7)).lastPlannedWorkoutOfPerfectWeek)
    }

    @MainActor func testSundayCloserSilentAfterAMiss() throws {
        let gym = try RulesGym()
        try gym.train(on: 2)
        // Wednesday missed and its make-up on Thursday too.
        let friday = try gym.train(on: 6)
        XCTAssertEqual(try gym.ledger().kind(on: gym.day(4)), .missed)
        XCTAssertFalse(try evidence(gym, friday).lastPlannedWorkoutOfPerfectWeek)
    }

    @MainActor func testHeadphonesSeenDuringWorkout() throws {
        let gym = try RulesGym()
        gym.clock.date = gym.date(2, 18)
        try gym.store.startQuick(minutes: 20)
        gym.clock.date.addTimeInterval(300)
        gym.route.connected = true
        try gym.store.noteAudioRoute()  // what a route-change notification does
        gym.route.connected = false
        gym.clock.date.addTimeInterval(600)
        let seen = try gym.store.finish(.completed)
        XCTAssertTrue(try evidence(gym, seen).headphonesEnabledThroughout)
        let never = try gym.train(on: 4)
        XCTAssertFalse(try evidence(gym, never).headphonesEnabledThroughout)
        // Seen only at the finish counts as well.
        gym.clock.date = gym.date(6, 18)
        try gym.store.startQuick(minutes: 20)
        gym.clock.date.addTimeInterval(900)
        gym.route.connected = true
        XCTAssertTrue(try evidence(gym, try gym.store.finish(.completed)).headphonesEnabledThroughout)
    }

    @MainActor func testPlanSharedThisMonthResetsNextMonth() throws {
        let gym = try RulesGym()
        XCTAssertFalse(try evidence(gym, try gym.train(on: 18)).sharedPlanThisMonth)
        gym.clock.date = gym.date(20, 9)
        try gym.store.notePlanShared()
        XCTAssertTrue(try evidence(gym, try gym.train(on: 20)).sharedPlanThisMonth)
        XCTAssertFalse(try evidence(gym, try gym.train(on: 32)).sharedPlanThisMonth)  // Wed 2 December
    }
}
