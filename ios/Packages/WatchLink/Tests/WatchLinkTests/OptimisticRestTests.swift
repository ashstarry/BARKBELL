// SPDX-License-Identifier: AGPL-3.0-only
import WatchLinkLab
import XCTest

@testable import WatchLink

final class OptimisticRestTests: XCTestCase {
  private func pair(_ rows: Int = 4, rest: Int = 73) -> (WristLink, FakeTrainingPort) {
    var s = fixture(1, rows: rows)
    s.moves[0].rest = rest
    let p = FakeTrainingPort(snapshot: s, today: WidgetState(updated: epoch), supportsUndo: true)
    var w = WristLink(device: UUID())
    w.receive(.snapshot(p.snapshot))
    return (w, p)
  }
  func testRestStartsWithoutThePhone() {
    var (w, _) = pair()
    _ = w.enqueue(.log(weight: 60, amount: 7), row: 0, at: epoch)
    let s = w.visible!
    guard
      case .rest(let deadline, let left, let total, _, _, _) = ScreenProjection.main(
        s, now: epoch, dimmed: false, teaching: CrownTeaching())
    else { return XCTFail("No rest") }
    XCTAssertEqual(left, 73)
    XCTAssertEqual(total, 73)
    XCTAssertEqual(ControlsScreen(s, now: epoch).undoRow, 0)
    XCTAssertEqual(ControlsScreen(s, now: epoch).addTarget, 0)
    XCTAssertEqual(RestPhase.at(deadline, deadline: deadline), .go(seconds: 15))
    var signal = RestSignal()
    XCTAssertTrue(signal.due(s, now: deadline))
    XCTAssertFalse(signal.due(s, now: deadline))
  }
  func testNoRestAfterTheLastRow() {
    var (w, _) = pair(1)
    _ = w.enqueue(.log(weight: 60, amount: 7), row: 0, at: epoch)
    XCTAssertNil(w.visible?.row)
    XCTAssertNil(w.visible?.restEnd)
  }
  func testSnapshotReplacesPrediction() {
    var (w, p) = pair()
    let c = w.enqueue(.log(weight: 60, amount: 7), row: 0, at: epoch)!
    let end = w.visible!.restEnd!
    var alarm = RestSignal()
    XCTAssertTrue(alarm.due(w.visible!, now: end))
    let ack = p.transact(c, now: epoch.addingTimeInterval(2))
    p.edit { $0.restEnd = end.addingTimeInterval(7) }
    w.receive(.receipt(ack))
    w.receive(.snapshot(p.snapshot))
    XCTAssertEqual(w.visible?.restEnd, end.addingTimeInterval(7))
    XCTAssertFalse(alarm.due(w.visible!, now: end.addingTimeInterval(7)))
  }
  func testRestOverOnceAcrossHandOver() {
    for seed in 0..<2000 {
      var random = Seed(bits: UInt64(seed))
      var alarm = RestSignal()
      var (w, p) = pair()
      let c = w.enqueue(.log(weight: 60, amount: 7), row: 0, at: epoch)!
      let deadline = w.visible!.restEnd!
      let early = random.take(2) == 0
      var count = alarm.due(w.visible!, now: early ? deadline : epoch) ? 1 : 0
      let ack = p.transact(c, now: epoch.addingTimeInterval(Double(random.take(90))))
      if random.take(2) == 0 {
        w.receive(.receipt(ack))
        w.receive(.snapshot(p.snapshot))
      } else {
        w.receive(.snapshot(p.snapshot))
        w.receive(.receipt(ack))
      }
      count += alarm.due(w.visible!, now: deadline) ? 1 : 0
      XCTAssertEqual(count, 1)
      p.edit { $0.restEnd = deadline.addingTimeInterval(20) }
      w.receive(.snapshot(p.snapshot))
      let undo = w.enqueue(.undo, row: 0, at: deadline)!
      w.receive(.receipt(p.transact(undo, now: deadline)))
      w.receive(.snapshot(p.snapshot))
      let next = w.enqueue(.log(weight: 60, amount: 8), row: 0, at: deadline)!
      let second = w.visible!.restEnd!
      if random.take(2) == 0 { count += alarm.due(w.visible!, now: second) ? 1 : 0 }
      w.receive(.receipt(p.transact(next, now: deadline)))
      w.receive(.snapshot(p.snapshot))
      count += alarm.due(w.visible!, now: second) ? 1 : 0
      XCTAssertEqual(count, 2, "seed \\(seed)")
    }
  }
  func testUndoWhilePending() {
    var (w, _) = pair()
    _ = w.enqueue(.log(weight: 62.5, amount: 7), row: 0, at: epoch)
    _ = w.enqueue(.undo, row: 0, at: epoch)
    XCTAssertEqual(w.visible?.row?.weight, 62.5)
    XCTAssertEqual(w.visible?.row?.amount, 7)
    XCTAssertNil(w.visible?.restEnd)
  }
  func testAddWhilePending() {
    var (w, p) = pair(1)
    let logged = w.enqueue(.log(weight: 60, amount: 7), row: 0, at: epoch)!
    let added = w.enqueue(.add(move: 0), row: nil, at: epoch)!
    let row = SetScreen(state: w.visible!, teaching: CrownTeaching())!
    XCTAssertTrue(row.provisional)
    XCTAssertNil(w.enqueue(row.log, row: row.rowID, at: epoch))
    _ = p.transact(logged, now: epoch)
    _ = p.transact(added, now: epoch)
    w.receive(.snapshot(p.snapshot))
    XCTAssertEqual(w.visible?.moves[0].rows.count, 2)
    XCTAssertFalse(SetScreen(state: w.visible!, teaching: CrownTeaching())!.provisional)
  }
}
