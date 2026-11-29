// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

@testable import WatchLink

/// Device report 2026-11-29: the phone's white / yellow / red set clock on the wrist, also after GO NOW.
final class SetClockTests: XCTestCase {
  /// One row logged, the rest over at `epoch`, the next set's window 75 s long.
  private func resting(tier: Tier = .drill) -> WorkoutState {
    var s = fixture(2)
    s.tier = tier
    s.moves[0].rows[0].status = .logged
    s.lastLoggedRow = 0
    s.restEnd = epoch
    s.setEnd = epoch.addingTimeInterval(75)
    return s
  }

  func testTheLadder() {
    let s = resting()
    XCTAssertNil(SetClock.at(epoch.addingTimeInterval(-1), state: s), "no set clock while the rest runs")
    XCTAssertEqual(SetClock.at(epoch, state: s), SetClock(look: .window, seconds: 75, over: false))
    XCTAssertEqual(
      SetClock.at(epoch.addingTimeInterval(74.2), state: s), SetClock(look: .window, seconds: 1, over: false))
    XCTAssertEqual(
      SetClock.at(epoch.addingTimeInterval(75), state: s), SetClock(look: .runningLate, seconds: 0, over: true))
    XCTAssertEqual(
      SetClock.at(epoch.addingTimeInterval(75 + 119), state: s),
      SetClock(look: .runningLate, seconds: 119, over: true))
    XCTAssertEqual(
      SetClock.at(epoch.addingTimeInterval(75 + 120), state: s), SetClock(look: .late, seconds: 120, over: true))
    XCTAssertEqual(
      SetClock.at(epoch.addingTimeInterval(75 + 600), state: resting(tier: .chill))?.look, .runningLate,
      "CHILL never turns red")
  }

  func testNoClockWithoutAWindowOrWhilePaused() {
    var s = resting()
    s.setEnd = nil
    XCTAssertNil(SetClock.at(epoch, state: s), "an older phone sends no window")
    s = resting()
    s.paused = true
    XCTAssertNil(SetClock.at(epoch, state: s))
  }

  func testTheFirstSetIsForgiving() {
    var s = fixture(2)
    s.setEnd = epoch.addingTimeInterval(60)
    XCTAssertEqual(SetClock.at(epoch, state: s), SetClock(look: .window, seconds: 60, over: false))
    XCTAssertEqual(
      SetClock.at(epoch.addingTimeInterval(60 + 300), state: s), SetClock(look: .window, seconds: 300, over: true))
  }

  /// GO NOW during the rest: the window starts at the tap, as long as the phone said; after the phone's answer its
  /// own window stands.
  func testGoNowStartsTheWindowAtTheTap() {
    var w = WristLink(device: UUID())
    var s = resting()
    s.restEnd = epoch.addingTimeInterval(60)
    s.setEnd = epoch.addingTimeInterval(135)
    w.receive(.snapshot(s))
    let tap = epoch.addingTimeInterval(20)
    let go = w.enqueue(.begin(stamp: tap, deadline: s.restEnd!), row: 1, at: tap)!
    XCTAssertNil(w.visible?.restEnd)
    XCTAssertEqual(w.visible?.setEnd, tap.addingTimeInterval(75))
    XCTAssertEqual(
      SetClock.at(tap.addingTimeInterval(10), state: w.visible!), SetClock(look: .window, seconds: 65, over: false))
    guard case .set = ScreenProjection.main(w.visible!, now: tap, dimmed: false, teaching: CrownTeaching()) else {
      return XCTFail("GO NOW shows the set page")
    }
    var confirmed = s
    confirmed.revision += 1
    confirmed.restEnd = nil
    confirmed.setEnd = tap.addingTimeInterval(76)
    w.receive(.receipt(Receipt(go, .accepted, revision: confirmed.revision)))
    w.receive(.snapshot(confirmed))
    XCTAssertEqual(w.visible?.setEnd, tap.addingTimeInterval(76), "the phone's window stands")
  }

  /// A log the phone has not answered yet clears the old window: the next one's length is the phone's to say.
  func testALoggedSetDropsTheOldWindow() {
    var w = WristLink(device: UUID())
    var s = resting()
    s.restEnd = nil
    w.receive(.snapshot(s))
    _ = w.enqueue(.log(weight: 60, amount: 8), row: 1, at: epoch.addingTimeInterval(30))
    XCTAssertNotNil(w.visible?.restEnd)
    XCTAssertNil(w.visible?.setEnd)
  }
}
