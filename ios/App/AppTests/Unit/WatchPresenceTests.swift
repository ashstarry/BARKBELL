// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest

@testable import BARKBELL

/// WATCH-002 addendum: what the screens may say about the watch.
@MainActor final class WatchPresenceTests: XCTestCase {
    final class Clock {
        var date = Date(timeIntervalSince1970: 1_795_700_000)
    }

    private func presence(_ clock: Clock) -> WatchPresence { WatchPresence(clock: { clock.date }) }

    private func flags(paired: Bool = true, installed: Bool = true, reachable: Bool = true, activated: Bool = true)
        -> WatchPresence.Session
    {
        WatchPresence.Session(
            isSupported: true, isActivated: activated, isPaired: paired, isWatchAppInstalled: installed,
            isReachable: reachable)
    }

    func testNoneWhenUnpaired() {
        let p = presence(Clock())
        XCTAssertEqual(p.state, .none, "before the session reported anything")
        p.update(WatchPresence.Session(isSupported: false))
        XCTAssertEqual(p.state, .none, "a device that cannot pair a watch")
        // An unpaired phone: whatever the session says about the app or reachability, nothing is shown.
        p.update(flags(paired: false, installed: true, reachable: true))
        XCTAssertEqual(p.state, .none)
        XCTAssertFalse(p.isPaired)
        XCTAssertFalse(p.isWatchAppInstalled)
        XCTAssertFalse(p.isReachable)
        XCTAssertTrue(p.isSupported)
        XCTAssertEqual(WatchPresence.fixture(.none).state, .none)
    }

    func testAvailableWhenPairedWithoutApp() {
        let p = presence(Clock())
        p.update(flags(installed: false, reachable: true))
        XCTAssertEqual(p.state, .available)
        XCTAssertTrue(p.isPaired)
        XCTAssertFalse(p.isWatchAppInstalled)
        XCTAssertFalse(p.isReachable, "an app that is not installed cannot be reached")
        // Installed later (read when the app becomes active): the hint goes away.
        p.update(flags(installed: true, reachable: false))
        XCTAssertEqual(p.state, .installed)
        // Removed again: back to the hint.
        p.update(flags(installed: false, reachable: false))
        XCTAssertEqual(p.state, .available)
        XCTAssertEqual(WatchPresence.fixture(.available).state, .available)
    }

    func testInstalledConnectedFollowing() {
        let clock = Clock()
        let p = presence(clock)
        p.update(flags(reachable: false))
        XCTAssertEqual(p.state, .installed)
        p.update(flags(reachable: true))
        XCTAssertEqual(p.state, .connected)
        let workout = UUID()
        p.phone(workout: workout, revision: 4)
        XCTAssertEqual(p.state, .connected, "no word from the wrist about this workout yet")
        p.wrist(session: UUID(), revision: 4)
        XCTAssertEqual(p.state, .connected, "the wrist holds another workout")
        p.wrist(session: workout, revision: 3)
        XCTAssertEqual(p.state, .connected, "the wrist is behind")
        p.wrist(session: workout, revision: 4)
        XCTAssertEqual(p.state, .following)
        XCTAssertTrue(p.isFollowingLiveWorkout)
        // A phone-side change: the previous revision still counts until the next heartbeat, for a short grace.
        clock.date.addTimeInterval(2)
        p.phone(workout: workout, revision: 5)
        XCTAssertEqual(p.state, .following)
        clock.date.addTimeInterval(WatchPresence.changeGrace)
        p.phone(workout: workout, revision: 5)
        XCTAssertEqual(p.state, .connected, "not acknowledged within the grace")
        p.wrist(session: workout, revision: 5)
        XCTAssertEqual(p.state, .following)
        // Silence for longer than the heartbeat window.
        clock.date.addTimeInterval(WatchPresence.heartbeatWindow + 1)
        p.wrist(session: nil, revision: nil)
        XCTAssertEqual(p.state, .connected)
        // The workout ends on the phone.
        p.wrist(session: workout, revision: 5)
        XCTAssertEqual(p.state, .following)
        p.phone(workout: nil, revision: nil)
        XCTAssertEqual(p.state, .connected)
        // Out of reach.
        p.update(flags(reachable: false))
        XCTAssertEqual(p.state, .installed)
        XCTAssertEqual(
            [.installed, .connected, .following].map { WatchPresence.fixture($0).state },
            [.installed, .connected, .following])
    }

    func testFallsBackWhenSessionDeactivates() {
        let p = presence(Clock())
        let workout = UUID()
        p.update(flags())
        p.phone(workout: workout, revision: 1)
        p.wrist(session: workout, revision: 1)
        XCTAssertEqual(p.state, .following)
        // Switching watches: the session goes inactive / deactivated and its flags mean nothing until it is active.
        p.update(flags(activated: false))
        XCTAssertEqual(p.state, .none)
        XCTAssertFalse(p.isFollowingLiveWorkout)
        XCTAssertFalse(p.isReachable)
        // Reactivated with the new watch, which has no app yet.
        p.update(flags(installed: false, reachable: false))
        XCTAssertEqual(p.state, .available)
    }

    func testDerivationTable() {
        typealias Row = (Bool, Bool, Bool, Bool, Bool, WatchPresence.State)
        let rows: [Row] = [
            (false, true, true, true, true, .none), (true, false, true, true, true, .none),
            (true, true, false, true, true, .available), (true, true, true, false, true, .installed),
            (true, true, true, true, false, .connected), (true, true, true, true, true, .following),
        ]
        for r in rows {
            XCTAssertEqual(
                WatchPresence.derive(supported: r.0, paired: r.1, installed: r.2, reachable: r.3, following: r.4), r.5)
        }
    }
}
