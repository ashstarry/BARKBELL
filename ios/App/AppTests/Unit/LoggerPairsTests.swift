// SPDX-License-Identifier: AGPL-3.0-only
// b34: what the logger says inside a superset and a drop chain (`LoggerPairs`), for the mock-up's states
// (`b34_superset_dropset_v4.html`: S1r–S4r, S2, M2–M5, PL2, PL3c, P3) and the edges around them.
import Foundation
import XCTest

@testable import BARKBELL

final class LoggerPairsTests: XCTestCase {
  private func state(_ s: LoggerPairFixture.State) -> (TrainingSessionView, TrainingEntryView) {
    LoggerPairFixture.session(s)
  }
  private func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

  func testRiskyPairMidSetNamesThePartnerWithItsReset() {
    let (s, e) = state(.S1r)
    XCTAssertEqual(LoggerPairs.line(s, e), .partner(entryID: id(200), tag: "A2", gap: 30))
    // After the rest ran out the set clock says which member and which set.
    XCTAssertEqual(LoggerPairs.setTag(s, e), .member("A1", set: 2, of: 3))
    XCTAssertNil(LoggerPairs.restTag(s, e))
  }

  func testStraightOnToThePartnerIsNoRest() {
    let (s, e) = state(.S2)
    XCTAssertEqual(LoggerPairs.setTag(s, e), .noRest("A2"))
    // A tap on the clock (GO) restarts the set later than the log: then it is an ordinary member set.
    var later = s
    later.setFrom = s.lastLoggedAt?.addingTimeInterval(20)
    XCTAssertEqual(LoggerPairs.setTag(later, e), .member("A2", set: 2, of: 4))
    // Logging A2 ends the round: no partner line.
    XCTAssertNil(LoggerPairs.line(s, e))
  }

  func testResetAndRoundRestTags() {
    let (gap, a2) = state(.S2r)
    XCTAssertEqual(LoggerPairs.restTag(gap, a2), .reset)
    let (round, a1) = state(.S3r)
    XCTAssertEqual(LoggerPairs.restTag(round, a1), .round(2))
    // A calm pair's reset is just a rest.
    var calm = a2
    calm.superset = SupersetBadge(tag: "A2", letter: "A", member: 2, size: 2, group: "g1", risky: false)
    XCTAssertNil(LoggerPairs.restTag(gap, calm))
  }

  func testUnevenRoundsGoOnAlone() {
    let (s, e) = state(.S4r)
    XCTAssertEqual(LoggerPairs.line(s, e), .alone(round: 4, tag: "A2", doneEntryID: id(100)))
  }

  func testWarmUpOfAQuickPairNamesThePartner() {
    let (s, e) = state(.P3)
    XCTAssertEqual(LoggerPairs.line(s, e, gap: 0), .partner(entryID: id(300), tag: "A2", gap: 0))
    // The warm-up's own clock tag stays the ordinary one.
    XCTAssertNil(LoggerPairs.setTag(s, e))
  }

  func testNothingOutsideASuperset() {
    var (s, e) = state(.S1r)
    e.superset = nil
    XCTAssertNil(LoggerPairs.line(s, e))
    XCTAssertNil(LoggerPairs.setTag(s, e))
    // A drop chain running hides the superset line too.
    (s, e) = state(.S1r)
    s.dropRow = id(3)
    XCTAssertNil(LoggerPairs.line(s, e))
  }

  func testDropClockTags() {
    let (spot, e1) = state(.M4)
    XCTAssertEqual(LoggerPairs.setTag(spot, e1), .drop(1, of: 0))
    let (planned, e2) = state(.PL3c)
    XCTAssertEqual(LoggerPairs.setTag(planned, e2), .drop(1, of: 2))
  }

  func testDropStrips() {
    // Planned, before the set: dashed, the weights only, "2 DROPS · NO REST".
    let (pl2, e2) = state(.PL2)
    XCTAssertEqual(LoggerPairs.strip(e2.rows[3], pl2),
                   LoggerPairs.Strip(planned: true, chips: [.waiting(kg: e2.rows[3].drops[0].kg), .waiting(kg: e2.rows[3].drops[1].kg)],
                                     tail: .planned(2), undoable: false, running: false))
    XCTAssertNil(LoggerPairs.strip(e2.rows[2], pl2))
    // Under way: the first open drop is the active chip, the later one waits, the tick logs it.
    let (pl3, e3) = state(.PL3c)
    let running = LoggerPairs.strip(e3.rows[3], pl3)
    XCTAssertEqual(running?.chips.map { if case .active = $0 { "active" } else if case .waiting = $0 { "waiting" } else { "done" } },
                   ["active", "waiting"])
    XCTAssertEqual(running?.tail, .tick)
    XCTAssertEqual(running?.running, true)
    // Both logged: ticked, and the strip's tick (not the set's) takes the latest drop back.
    let (m5, e5) = state(.M5)
    let done = LoggerPairs.strip(e5.rows[3], m5)
    XCTAssertEqual(done?.tail, .ticked)
    XCTAssertEqual(done?.undoable, true)
    XCTAssertFalse(LoggerPairs.rowUndoable(e5.rows[3], m5))
    // Without a logged drop the set's own check is the undo.
    let (m4, e4) = state(.M4)
    XCTAssertTrue(LoggerPairs.rowUndoable(e4.rows[3], m4))
  }
}
