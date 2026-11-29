// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-026 item 4: adding a library move to a workout of the plan, refusing a duplicate, removing, reordering, undo,
/// and the edit holding through the weekly roll-over without touching a logged workout.
@MainActor final class PlanEditingTests: XCTestCase {
    private func moves(_ gym: RulesGym, _ routine: UUID) throws -> [PlanWorkoutMove] {
        try XCTUnwrap(gym.store.planWorkouts().first { $0.id == routine }).moves
    }

    /// The upcoming days of the store's week that train `routine`.
    private func days(_ gym: RulesGym, _ routine: UUID) -> [TrainingDay] {
        gym.store.week.filter { $0.routineID == routine }
    }

    func testAddRemoveReorderAndUndo() throws {
        let gym = try RulesGym()
        let workouts = try gym.store.planWorkouts()
        XCTAssertFalse(workouts.isEmpty)
        XCTAssertEqual(Set(workouts.flatMap(\.weekdays)), [1, 3, 5], "the rotation's days")
        let workout = try XCTUnwrap(workouts.first)
        let before = workout.moves
        let pick = try XCTUnwrap(gym.store.catalogue.exercises.first {
            $0.movement.category == "strength" && !workout.contains($0.id)
        }).id

        // Add: after the last strength move (this home plan has no cardio slot), for every week.
        let slot = try gym.store.addMove(pick, prescription: PlanPrescription(sets: 4, amount: 12, timed: false), to: workout.id)
        var now = try moves(gym, workout.id)
        XCTAssertEqual(now.map(\.exerciseID), before.map(\.exerciseID) + [pick])
        XCTAssertEqual(now.last?.id, slot)
        XCTAssertEqual(now.last.map { [$0.sets, $0.amount] }, [4, 12])
        XCTAssertFalse(days(gym, workout.id).isEmpty)
        XCTAssertTrue(days(gym, workout.id).allSatisfy { $0.exercises.contains { $0.id == pick } }, "the week's days carry it")

        // A move is never in a workout twice.
        XCTAssertThrowsError(try gym.store.addMove(pick, prescription: PlanPrescription(sets: 3, amount: 8, timed: false),
                                                   to: workout.id)) { XCTAssertEqual($0 as? PlanEditRefusal, .alreadyThere) }
        XCTAssertEqual(try moves(gym, workout.id).count, before.count + 1)

        // Undo of the add = remove the new slot.
        try gym.store.removeMove(slot, from: workout.id)
        XCTAssertEqual(try moves(gym, workout.id).map(\.exerciseID), before.map(\.exerciseID))

        // Remove an original move, then undo puts it back where it was with the same slot and prescription.
        let second = before[1]
        let snapshot = try gym.store.removeMove(second.id, from: workout.id)
        now = try moves(gym, workout.id)
        XCTAssertFalse(now.contains { $0.id == second.id })
        XCTAssertFalse(days(gym, workout.id).contains { $0.exercises.contains { $0.id == second.exerciseID } })
        try gym.store.restoreMove(snapshot)
        XCTAssertEqual(try moves(gym, workout.id), before)

        // Reorder: last first; undo restores the old order.
        var order = before.map(\.id)
        order.insert(order.removeLast(), at: 0)
        let old = try gym.store.reorderMoves(in: workout.id, to: order)
        XCTAssertEqual(old, before.map(\.id))
        XCTAssertEqual(try moves(gym, workout.id).map(\.id), order)
        XCTAssertEqual(days(gym, workout.id).first?.exercises.first?.id, before.last?.exerciseID, "the day follows the order")
        try gym.store.reorderMoves(in: workout.id, to: old)
        XCTAssertEqual(try moves(gym, workout.id), before)
        // An order that drops or invents a slot is refused.
        XCTAssertThrowsError(try gym.store.reorderMoves(in: workout.id, to: Array(order.dropFirst())))
        XCTAssertThrowsError(try gym.store.addMove(pick, prescription: PlanPrescription(sets: 3, amount: 8, timed: false), to: UUID()))
    }

    func testTimedAndCardioMovesPlaceAndUndo() throws {
        let gym = try RulesGym()
        let workout = try XCTUnwrap(gym.store.planWorkouts().first)
        let cardio = try XCTUnwrap(gym.store.catalogue.exercises.first { $0.movement.category == "cardio" }).id
        let prescription = gym.store.suggestedPrescription(for: cardio)
        XCTAssertEqual(prescription, PlanPrescription(sets: 1, amount: 600, timed: true, cardio: true))
        let cardioSlot = try gym.store.addMove(cardio, prescription: prescription, to: workout.id)
        XCTAssertEqual(try moves(gym, workout.id).last?.id, cardioSlot, "cardio goes last")
        XCTAssertEqual(try moves(gym, workout.id).last?.timed, true)
        // A strength move added later goes after the last strength move, before the cardio.
        let lift = try XCTUnwrap(gym.store.catalogue.exercises.first {
            $0.movement.category == "strength" && !workout.contains($0.id)
        }).id
        let liftSlot = try gym.store.addMove(lift, prescription: gym.store.suggestedPrescription(for: lift), to: workout.id)
        let now = try moves(gym, workout.id)
        XCTAssertEqual(now.suffix(2).map(\.id), [liftSlot, cardioSlot])
        // A timed slot stays timed through remove and undo.
        let snapshot = try gym.store.removeMove(cardioSlot, from: workout.id)
        XCTAssertTrue(snapshot.timed)
        try gym.store.restoreMove(snapshot)
        XCTAssertEqual(try moves(gym, workout.id).last.map { [$0.timed ? 1 : 0, $0.amount] }, [1, 600])
        // The plan builder's own line wins when a starter template names the move.
        XCTAssertEqual(gym.store.suggestedPrescription(for: "0025"), PlanPrescription(sets: 4, amount: 8, timed: false))
    }

    func testEditSurvivesRollOverAndLeavesLoggedWorkoutsAlone() throws {
        let gym = try RulesGym()
        // A logged workout first (a quick one on the pact day).
        let logged = try gym.train(on: 2)
        func entries() throws -> [String] {
            let session = try XCTUnwrap(ModelContext(gym.db).fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == logged })
            return (session.entries ?? []).sorted { $0.position < $1.position }.map(\.exerciseID)
        }
        let loggedBefore = try entries()
        let streak = gym.streak

        let workout = try XCTUnwrap(gym.store.planWorkouts().first)
        let first = try XCTUnwrap(workout.moves.first)
        let pick = try XCTUnwrap(gym.store.catalogue.exercises.first {
            $0.movement.category == "strength" && !workout.contains($0.id) && !loggedBefore.contains($0.id)
        }).id
        try gym.store.addMove(pick, prescription: PlanPrescription(sets: 3, amount: 8, timed: false), to: workout.id)
        try gym.store.removeMove(first.id, from: workout.id)
        XCTAssertEqual(try entries(), loggedBefore, "the logged workout keeps its moves")
        XCTAssertEqual(gym.streak, streak)

        // Two weeks on: the roll-over plants new days from the same routine, with the edit.
        try gym.at(16, 7)
        let later = days(gym, workout.id)
        XCTAssertFalse(later.isEmpty, "the workout is on the new week")
        for day in later {
            XCTAssertTrue(day.exercises.contains { $0.id == pick }, "added move kept on \(day.date)")
            XCTAssertFalse(day.exercises.contains { $0.id == first.exerciseID && !workout.moves.dropFirst().contains { $0.exerciseID == first.exerciseID } },
                           "removed move stays out on \(day.date)")
        }
        XCTAssertEqual(try moves(gym, workout.id).map(\.exerciseID).filter { $0 == pick }.count, 1)
        XCTAssertEqual(try entries(), loggedBefore)
    }
}
