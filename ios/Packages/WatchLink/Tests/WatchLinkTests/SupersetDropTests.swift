// SPDX-License-Identifier: AGPL-3.0-only
// b34: supersets and drop sets on the wire — older builds stay safe both ways, and the wrist's own prediction walks a
// superset and its drops the way the phone does (the phone side of the agreement is AppTests'
// `WatchSupersetAgreementTests`).
import XCTest

@testable import WatchLink

final class SupersetWireTests: XCTestCase {
  /// A pair (A1 2 sets, A2 3 sets) and a plain third move; drops offered on all, the phone understands drops.
  private func pair(gap: Int = 0, roundRest: Int = 120) -> WorkoutState {
    var s = fixture(3, rows: 3)
    s.moves[0].rows.removeLast()
    for e in 0..<3 { s.moves[e].drop = DropRule(percent: 20, planned: 0, pounds: false, offers: true) }
    s.moves[0].superset = SupersetTag(tag: "A1", group: "A", member: 1, size: 2, risky: gap > 0, roundRest: roundRest, gap: gap)
    s.moves[1].superset = SupersetTag(tag: "A2", group: "A", member: 2, size: 2, risky: gap > 0, roundRest: roundRest, gap: gap)
    s.canDrop = true
    return s
  }

  private func predict(_ state: WorkoutState, _ steps: [(Action, (WorkoutState) -> Int?)], at: Date = epoch) -> WorkoutState {
    var link = WristLink(device: UUID())
    link.receive(.snapshot(state))
    var t = at
    for (action, row) in steps {
      t = t.addingTimeInterval(30)
      let target = row(link.visible!)
      XCTAssertNotNil(link.enqueue(action, row: target, at: t), "\(action) queued")
    }
    return link.visible!
  }
  private let current: (WorkoutState) -> Int? = { $0.row?.id }
  private func logCurrent(_ s: WorkoutState) -> (Action, (WorkoutState) -> Int?) {
    (.log(weight: 60, amount: 8), current)
  }

  // MARK: wire compatibility

  func testNewFieldsRoundTripAndOlderShapesIgnoreThem() throws {
    var s = pair(gap: 30)
    s.moves[2].rows[0].drops = [DropStep(weight: 47.5, amount: 8, logged: true), DropStep(weight: 37.5, amount: 8, logged: false)]
    s.moves[2].drop?.planned = 2
    s.dropRow = 200
    s.dropOffer = DropOffer(row: 1, weight: 37.5)
    s.restKind = .round
    s.flow = FlowHint(partner: 1, gap: 30, roundRest: nil, round: 0, rounds: 0)
    s.straightOn = true
    let c = Command(device: UUID(), sequence: 4, session: s.session, revision: 1, row: 200, action: .logDrop(weight: 37.5, amount: 8))
    for message in [WireMessage.snapshot(s), .command(c), .command(Command(device: UUID(), sequence: 5, session: s.session, revision: 1, row: 1, action: .addDrop))] {
      XCTAssertEqual(try WireCodec.decode(WireCodec.encode(message)), message)
    }
    // An older watch: its WorkoutState / Move / SetRow had none of the new keys; unknown keys are ignored.
    let bytes = try PropertyListEncoder().encode(s)
    let old = try PropertyListDecoder().decode(LegacyState.self, from: bytes)
    XCTAssertEqual(old.moves.map(\.rows.count), [2, 3, 3])
    XCTAssertEqual(old.moves[2].rows[0].weight, 60)
    // An older phone's snapshot (no b34 keys at all) reads as no supersets, no drops, no drop actions.
    var plain = fixture(2)
    plain.revision = 3
    let legacy = try PropertyListDecoder().decode(WorkoutState.self, from: PropertyListEncoder().encode(plain))
    XCTAssertNil(legacy.canDrop)
    XCTAssertNil(legacy.dropRow)
    XCTAssertNil(legacy.moves[0].superset)
    XCTAssertNil(legacy.moves[0].drop)
    XCTAssertNil(legacy.moves[0].rows[0].drops)
    let legacyMove = try JSONSerialization.data(withJSONObject: [
      "id": 1, "name": "Squat", "unit": "kg", "amountUnit": "reps", "loads": [60.0], "rows": [["id": 3, "weight": 60.0, "amount": 8, "warmup": false, "status": 0, "onTime": false]],
    ])
    let move = try JSONDecoder().decode(Move.self, from: legacyMove)
    XCTAssertNil(move.superset)
    XCTAssertNil(move.rows[0].drops)
    // A later phone's rest kind this build does not know still decodes.
    XCTAssertEqual(try JSONDecoder().decode(RestKind.self, from: Data("\"later\"".utf8)).rawValue, "later")
  }

  func testDropActionsAreNeverQueuedForAPhoneThatCannotDecodeThem() throws {
    var s = pair()
    s.canDrop = nil
    var link = WristLink(device: UUID())
    link.receive(.snapshot(s))
    XCTAssertNil(link.enqueue(.addDrop, row: 0))
    XCTAssertNil(link.enqueue(.logDrop(weight: 40, amount: 8), row: 0))
    XCTAssertTrue(link.pending.isEmpty)
    // An older phone's Action decoder (no drop cases) would refuse the whole message.
    let bytes = try JSONEncoder().encode(Action.logDrop(weight: 40, amount: 8))
    XCTAssertThrowsError(try JSONDecoder().decode(LegacyAction.self, from: bytes))
    XCTAssertNoThrow(try JSONDecoder().decode(LegacyAction.self, from: JSONEncoder().encode(Action.miss)))
    s.canDrop = true
    link.receive(.snapshot(s))
    XCTAssertNotNil(link.enqueue(.addDrop, row: 0))
  }

  // MARK: the order

  func testFlowStepMatchesOpenGym() {
    // A1, A2, A3; A2 spent: from A1 the next is A3, round not over; from A3 back to A1 with a round rest.
    let done = [[true, false], [true, true], [true, false]]
    XCTAssertEqual(WristFlow.step(done, unit: [0, 1, 2], from: 0), .init(unitDone: false, roundDone: false, next: 2))
    XCTAssertEqual(WristFlow.step(done, unit: [0, 1, 2], from: 2), .init(unitDone: false, roundDone: true, next: 0))
    XCTAssertEqual(WristFlow.step([[true], [true]], unit: [0, 1], from: 1), .init(unitDone: true, roundDone: false, next: nil))
    XCTAssertNil(WristFlow.step(done, unit: [0], from: 0))
  }

  func testSupersetAlternatesWithoutRestAndRestsOnceAfterTheRound() {
    let s = pair()
    // A1 → A2 straight on.
    let a = predict(s, [logCurrent(s)])
    XCTAssertEqual(a.currentMove, 1)
    XCTAssertNil(a.restEnd)
    XCTAssertEqual(a.straightOn, true)
    XCTAssertEqual(SetScreen(state: a, teaching: CrownTeaching())?.noRest, true)
    XCTAssertEqual(SetScreen(state: a, teaching: CrownTeaching())?.superset, "A2")
    // A2 closes the round: one rest of the round's length, A1 next.
    let b = predict(s, [logCurrent(s), logCurrent(s)])
    XCTAssertEqual(b.currentMove, 0)
    XCTAssertEqual(b.restKind, .round)
    XCTAssertEqual(b.restLength, 120)
    XCTAssertEqual(b.restEnd, epoch.addingTimeInterval(60 + 120))
    XCTAssertNil(b.straightOn)
    // Round 2, then A1 is spent (2 sets): A2's third set goes alone with the round rest after it, then the plain move.
    let c = predict(s, Array(repeating: logCurrent(s), count: 4))
    XCTAssertEqual(c.currentMove, 1)
    XCTAssertEqual(c.restKind, .round)
    let d = predict(s, Array(repeating: logCurrent(s), count: 5))
    XCTAssertEqual(d.currentMove, 2, "the superset is over: the next move")
    XCTAssertNil(d.restKind)
    XCTAssertEqual(d.restLength, 90)
  }

  func testRiskyPairResetsAndWarmupsGoAlone() {
    var s = pair(gap: 30)
    s.moves[0].rows.insert(
      { var w = SetRow(id: 9, weight: 30, amount: 5); w.warmup = true; return w }(), at: 0)
    // The warm-up: the ordinary rest, A1 stays.
    let a = predict(s, [logCurrent(s)])
    XCTAssertEqual(a.currentMove, 0)
    XCTAssertNil(a.restKind)
    XCTAssertEqual(a.restLength, 90)
    XCTAssertNil(SetScreen(state: s, teaching: CrownTeaching())?.superset, "a warm-up carries no tag")
    // A1's working set: the 0:30 reset, then A2.
    let b = predict(s, [logCurrent(s), logCurrent(s)])
    XCTAssertEqual(b.currentMove, 1)
    XCTAssertEqual(b.restKind, .gap)
    XCTAssertEqual(b.restLength, 30)
  }

  // MARK: drops

  func testDropWeightsLandOnThePhonesGrid() {
    XCTAssertEqual(WristFlow.nextDrop(47.5, percent: 20, pounds: false), 37.5)
    XCTAssertEqual(WristFlow.nextDrop(45, percent: 20, pounds: false), 35)
    // Pounds go through kilograms tidied to the gram, as on the phone: 79.999 on the wire, "80" on the screens.
    XCTAssertEqual(WristFlow.nextDrop(100, percent: 20, pounds: true), 80, accuracy: 0.002)
    XCTAssertEqual(WristFlow.nextDrop(2.5, percent: 20, pounds: false), 0)
    XCTAssertEqual(WristFlow.nextDrop(-10, percent: 0, pounds: false), -7.5, "assisted loads keep their sign")
  }

  func testPlannedDropsFollowTheLastSetWithNoRestThenTheRest() {
    var s = fixture(2, rows: 2)
    s.canDrop = true
    s.moves[0].drop = DropRule(percent: 20, planned: 2, pounds: false, offers: true)
    s.moves[0].rows[1].drops = [DropStep(weight: 47.5, amount: 8, logged: false), DropStep(weight: 37.5, amount: 8, logged: false)]
    // The last set at 62.5 (not 60): the chain is rebuilt from what was lifted.
    let a = predict(s, [logCurrent(s), (.log(weight: 62.5, amount: 8), current)])
    XCTAssertEqual(a.dropRow, 1)
    XCTAssertNil(a.restEnd)
    XCTAssertEqual(a.moves[0].rows[1].drops?.map(\.weight), [50, 40])
    let page = SetScreen(state: a, teaching: CrownTeaching())
    XCTAssertEqual(page?.drop, 0)
    XCTAssertEqual(page?.weight, 50)
    XCTAssertEqual(page?.afterWeight, 62.5)
    XCTAssertEqual(page?.log, .logDrop(weight: 50, amount: 8))
    // Drop 1 at 50 × 7, drop 2 follows (from 50), then the rest and the offer of one more.
    let b = predict(s, [logCurrent(s), (.log(weight: 62.5, amount: 8), current), (.logDrop(weight: 50, amount: 7), { _ in 1 })])
    XCTAssertEqual(b.dropRow, 1)
    XCTAssertEqual(SetScreen(state: b, teaching: CrownTeaching())?.afterWeight, 50)
    let c = predict(
      s,
      [logCurrent(s), (.log(weight: 62.5, amount: 8), current), (.logDrop(weight: 50, amount: 7), { _ in 1 }),
       (.logDrop(weight: 40, amount: 7), { _ in 1 })])
    XCTAssertNil(c.dropRow)
    XCTAssertEqual(c.currentMove, 1)
    XCTAssertEqual(c.restLength, 90)
    XCTAssertEqual(c.dropOffer, DropOffer(row: 1, weight: 32.5))
    XCTAssertEqual(c.lastLoggedRow, 1)
  }

  func testTheOfferAddsADropThatUndoTakesBackFirst() {
    var s = fixture(2, rows: 1)
    s.canDrop = true
    s.canUndo = true
    s.moves[0].drop = DropRule(percent: 20, planned: 0, pounds: false, offers: true)
    let a = predict(s, [logCurrent(s)])
    XCTAssertEqual(a.dropOffer, DropOffer(row: 0, weight: 47.5))
    XCTAssertNotNil(a.restEnd)
    let b = predict(s, [logCurrent(s), (.addDrop, { $0.dropOffer?.row })])
    XCTAssertEqual(b.dropRow, 0)
    XCTAssertNil(b.restEnd)
    XCTAssertNil(b.dropOffer)
    XCTAssertEqual(b.moves[0].rows[0].drops, [DropStep(weight: 47.5, amount: 8, logged: false)])
    let c = predict(s, [logCurrent(s), (.addDrop, { $0.dropOffer?.row }), (.logDrop(weight: 47.5, amount: 6), { _ in 0 })])
    XCTAssertNil(c.dropRow)
    XCTAssertEqual(c.dropOffer, DropOffer(row: 0, weight: 37.5), "one more may follow")
    // Undo during that rest: the drop goes back first, the set stays logged.
    let d = predict(
      s, [logCurrent(s), (.addDrop, { $0.dropOffer?.row }), (.logDrop(weight: 47.5, amount: 6), { _ in 0 }), (.undo, { _ in 0 })])
    XCTAssertEqual(d.moves[0].rows[0].status, .logged)
    XCTAssertEqual(d.moves[0].rows[0].drops?.map(\.logged), [false])
    XCTAssertEqual(d.dropRow, 0)
    // Going elsewhere ends the chain: the on-the-spot drop goes.
    let e = predict(s, [logCurrent(s), (.addDrop, { $0.dropOffer?.row }), (.select(move: 1), { _ in nil })])
    XCTAssertNil(e.dropRow)
    XCTAssertNil(e.moves[0].rows[0].drops)
  }
}

/// The shape an older watch decodes (pre-b34 required fields only).
private struct LegacyState: Decodable {
  struct Row: Decodable { let id: Int, weight: Double, amount: Int, warmup: Bool, status: Int, onTime: Bool }
  struct Move: Decodable { let id: Int, name: String, unit: String, amountUnit: String, loads: [Double], rows: [Row] }
  let session: UUID, revision: UInt64, name: String, running: Bool, coach: String, tier: String, language: String
  let started: Date, moves: [Move], restGeneration: UInt64, restLength: Int, canUndo: Bool, canAdd: Bool
}

/// An older phone's action decoder: the pre-b34 cases only.
private enum LegacyAction: Decodable {
  case startToday
  case log(weight: Double, amount: Int)
  case miss
  case select(move: Int)
  case add(move: Int)
  case undo
  case adjustRest(steps: Int, deadline: Date)
  case begin(stamp: Date, deadline: Date)
  case completeCardio
}
