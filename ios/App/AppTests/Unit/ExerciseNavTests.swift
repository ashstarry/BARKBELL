// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// Device test 2026-11-29 (mock-up b21): which exercise the logger is on, previous / next, and this workout's order.
final class ExerciseNavTests: XCTestCase {
  private let a = UUID(), b = UUID(), c = UUID(), d = UUID()

  // MARK: Previous / next

  func testStepsStopAtTheEnds() {
    let ids = [a, b, c, d]
    XCTAssertEqual(ExerciseOrder.steps(ids, current: a), .init(index: 1, count: 4, previous: nil, next: b))
    XCTAssertEqual(ExerciseOrder.steps(ids, current: b), .init(index: 2, count: 4, previous: a, next: c))
    XCTAssertEqual(ExerciseOrder.steps(ids, current: d), .init(index: 4, count: 4, previous: c, next: nil))
    XCTAssertEqual(ExerciseOrder.steps([a], current: a), .init(index: 1, count: 1, previous: nil, next: nil))
    // An exercise that is not in the workout (never expected) points nowhere.
    XCTAssertEqual(ExerciseOrder.steps(ids, current: UUID()), .init(index: 1, count: 4, previous: nil, next: nil))
  }

  // MARK: The reorder rule

  func testFinishedStayUnfinishedTradePlaces() {
    let ids = [a, b, c, d]
    // a and c are finished: b and d swap the two places left.
    XCTAssertEqual(ExerciseOrder.reordered(ids, finished: [a, c], proposed: [d, b]), [a, d, c, b])
    // A finished or unknown id in the proposal is ignored; an unfinished one left out keeps its turn after the rest.
    XCTAssertEqual(ExerciseOrder.reordered(ids, finished: [a], proposed: [a, UUID(), d]), [a, d, b, c])
    XCTAssertEqual(ExerciseOrder.reordered(ids, finished: [], proposed: [d, d, c]), [d, c, a, b])
    // Dragging above a finished exercise lands in the first unfinished place; the finished one never moves.
    XCTAssertEqual(ExerciseOrder.move(ids, finished: [a], id: d, toSlot: -3), [a, d, b, c])
    XCTAssertEqual(ExerciseOrder.move(ids, finished: [a, c], id: b, toSlot: 1), [a, d, c, b])
    XCTAssertEqual(ExerciseOrder.move(ids, finished: [a, c], id: b, toSlot: 99), [a, d, c, b])
    // A finished exercise cannot be moved at all.
    XCTAssertEqual(ExerciseOrder.move(ids, finished: [a], id: a, toSlot: 2), ids)
  }

  // MARK: The store: the order every reader sees

  @MainActor private func gym() throws -> TrainingStore {
    let db = try BarkbellStore.makeContainer(inMemory: true)
    let date = Date(timeIntervalSince1970: 1_795_622_400)
    let c = try CardStore(container: db, seed: 34, now: { date })
    let t = try TrainingStore(container: db, cards: c, now: { date })
    var setup = try t.existingSetup()
    setup.pactSigned = true
    setup.bodyweightKg = 80
    setup.sex = "female"
    setup.trainingDays = Array(1...7)
    setup.cardioPreference = "none"
    t.chooseVenue("home", in: &setup)
    setup.equipment = []
    setup.machineKinds = []
    try t.completeSetup(setup)
    return t
  }

  /// Logs every open set of the exercise (warm-ups included) as planned.
  @MainActor private func finish(_ entryID: UUID, _ store: TrainingStore) throws {
    while let row = store.active?.entries.first(where: { $0.id == entryID })?.rows
      .first(where: { $0.completedAt == nil && !$0.isFailed })
    {
      guard case .saved = try store.logSet(row.id, kg: row.kg, reps: row.reps, confirmTypo: true) else {
        return XCTFail("the set was not saved")
      }
    }
  }

  @MainActor func testReorderIsTheOrderEveryReaderSees() throws {
    let store = try gym()
    _ = try store.startQuick(minutes: 60)
    let before = try XCTUnwrap(store.active).entries.map(\.id)
    try XCTSkipIf(before.count < 3, "the quick workout needs three exercises for this test")
    let first = before[0]
    // The first exercise is finished; the last is dragged to the top.
    try finish(first, store)
    XCTAssertTrue(ExerciseOrder.finished(try XCTUnwrap(store.active?.entries.first)))
    let last = try XCTUnwrap(before.last)
    try store.reorderExercises([last] + before.dropFirst().dropLast())
    let after = try XCTUnwrap(store.active)
    // The finished exercise kept its place; the dragged one is next; nothing else moved.
    XCTAssertEqual(after.entries.map(\.id), [first, last] + before.dropFirst().dropLast())
    // The lock screen and the watch walk this order: from the finished exercise the next open set is the dragged one's.
    XCTAssertEqual(after.nextSet?.entryID, last)
    XCTAssertEqual(LiveWorkoutProjection.target(after)?.0.id, last)
    // The logger's arrows read it too.
    XCTAssertEqual(ExerciseOrder.steps(after.entries.map(\.id), current: first).next, last)
    // A proposal that tries to move the finished exercise changes nothing for it.
    try store.reorderExercises([first] + before.dropFirst())
    XCTAssertEqual(store.active?.entries.first?.id, first)
    XCTAssertEqual(store.active?.entries.map(\.id), before)
  }

  // MARK: The NEXT UP key at an exercise's end

  private func entry(_ id: UUID, open: Bool) -> TrainingEntryView {
    TrainingEntryView(
      id: id, exerciseID: "3593", note: "",
      rows: [TrainingSetView(id: UUID(), kg: 60, reps: 8, isWarmup: false, isFailed: false,
                             completedAt: open ? nil : Date(), isPR: false, previousKg: nil, previousReps: nil)],
      targetKg: 60, targetReps: 8, previousKg: nil, previousReps: nil, timed: false)
  }

  func testNextExerciseIsTheOneAfterThisWrappingRound() {
    let entries = [entry(a, open: true), entry(b, open: false), entry(c, open: false), entry(d, open: true)]
    // From b (done) the next open one after it is d, not the open a above it.
    XCTAssertEqual(ExerciseOrder.following(entries, after: b)?.id, d)
    // From d it wraps round to a.
    XCTAssertEqual(ExerciseOrder.following(entries, after: d)?.id, a)
    // Never the exercise itself; nil when no other has an open set.
    XCTAssertNil(ExerciseOrder.following([entry(a, open: true), entry(b, open: false)], after: a))
  }

  @MainActor func testNextUpTapEndsTheRestAndSelectsTheNextExercise() throws {
    let store = try gym()
    _ = try store.startQuick(minutes: 60)
    let ids = try XCTUnwrap(store.active).entries.map(\.id)
    try XCTSkipIf(ids.count < 3, "the quick workout needs three exercises for this test")
    // The order changed first: the third exercise now comes second.
    try store.reorderExercises([ids[2], ids[1]] + ids.dropFirst(3))
    try finish(ids[0], store)
    let resting = try XCTUnwrap(store.active)
    XCTAssertNotNil(resting.restDeadline, "the last set of the exercise starts a rest")
    XCTAssertEqual(resting.current?.id, ids[0])
    // The logger names the exercise after this one in the new order.
    let model = LoggerModel.make(
      session: resting, entry: try XCTUnwrap(resting.current), catalogue: { store.catalogue[$0] }, unit: .kg,
      plates: nil, deckIDs: [], liveCards: [], sound: nil, shakes: 0, locale: Locale(identifier: "en_US"))
    XCTAssertTrue(model.exerciseDone)
    guard case .exercise(let next, _) = model.next else { return XCTFail("no next exercise") }
    XCTAssertEqual(next, ids[2])
    // The tap: the rest is over, that exercise is the logger's and its first set is the next one.
    try store.beginExercise(next)
    let after = try XCTUnwrap(store.active)
    XCTAssertNil(after.restDeadline)
    XCTAssertEqual(after.current?.id, ids[2])
    XCTAssertEqual(after.nextSet?.entryID, ids[2])
  }
}
