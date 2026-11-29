// SPDX-License-Identifier: AGPL-3.0-only
import WatchLinkLab
import XCTest

@testable import WatchLink

final class JournalBoundsTests: XCTestCase {
  /// The wrist journal is rewritten on every message: what it keeps per answered command must not pile up.
  func testAnsweredCommandsDoNotAccumulate() {
    let port = FakeTrainingPort(
      snapshot: fixture(2, rows: 4), today: WidgetState(updated: epoch), supportsUndo: true)
    var wrist = WristLink(device: UUID())
    wrist.receive(.snapshot(port.snapshot))
    let bridge = PhoneBridge(port: port)
    var last: UInt64 = 0
    for step in 0..<400 {
      let now = epoch.addingTimeInterval(Double(step))
      // Selecting back and forth is always accepted and never ends the workout.
      guard let command = wrist.enqueue(.select(move: step % 2), row: nil, at: now) else {
        return XCTFail("No snapshot to act on")
      }
      last = command.sequence
      for reply in bridge.receive(.command(command), now: now) { wrist.receive(reply) }
    }
    XCTAssertTrue(wrist.pending.isEmpty)
    XCTAssertLessThanOrEqual(wrist.decisions.count, 64)
    XCTAssertEqual(wrist.decisions[last], .accepted, "The newest outcome is the one the screens read")
    XCTAssertLessThan(try JSONEncoder().encode(wrist).count, 40_000)
  }
}
