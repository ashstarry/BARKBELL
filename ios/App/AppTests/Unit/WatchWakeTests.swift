// SPDX-License-Identifier: AGPL-3.0-only
import WatchLink
import XCTest

@testable import BARKBELL

/// The phone repeats the watch wake until the watch has joined the workout (a locked watch refuses the first one).
final class WatchWakeTests: XCTestCase {
    func testEightAttemptsOverFiveMinutesThenStop() {
        var total = 0.0, attempts = 0
        while let pause = WatchWake.pause(after: attempts) { total += pause; attempts += 1 }
        XCTAssertEqual(WatchWake.pause(after: 0), 5)
        XCTAssertEqual(attempts + 1, 8, "the first wake and one after each pause")
        XCTAssertEqual(total, 300)
    }

    func testOnlyTheLiveWorkoutProvesTheWatchJoined() {
        let session = UUID(), now = Date()
        XCTAssertFalse(WatchWake.proves(.requestSnapshot, session: session))
        XCTAssertFalse(WatchWake.proves(.idleHeartbeat(sent: now, session: session, revision: 1, planUpdated: nil), session: session))
        XCTAssertFalse(WatchWake.proves(.heartbeat(sent: now, session: UUID(), revision: 1), session: session))
        XCTAssertTrue(WatchWake.proves(.heartbeat(sent: now, session: session, revision: 1), session: session))
        XCTAssertTrue(WatchWake.proves(.vitals(session: session, bpm: 120, kcal: nil), session: session))
        XCTAssertTrue(WatchWake.proves(.restArmed(session: session, generation: 1, deadline: now), session: session))
    }
}
