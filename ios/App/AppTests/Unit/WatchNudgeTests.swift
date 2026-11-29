// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

@testable import BARKBELL

/// The logger's "your watch is asleep" paper: only when the watch app is installed and not with the workout.
@MainActor final class WatchNudgeTests: XCTestCase {
    func testDueOnlyForAnInstalledWatchAppThatIsNotRunning() {
        for state in [WatchPresence.State.installed] {
            XCTAssertTrue(WatchNudge.due(state, ignored: 0, shownForThisWorkout: false, mutedToday: false))
            XCTAssertFalse(WatchNudge.due(state, ignored: 0, shownForThisWorkout: true, mutedToday: false), "once per workout")
            XCTAssertFalse(WatchNudge.due(state, ignored: 0, shownForThisWorkout: false, mutedToday: true), "No watch today")
            XCTAssertFalse(WatchNudge.due(state, ignored: WatchNudge.limit, shownForThisWorkout: false, mutedToday: false),
                           "left alone after three")
        }
        // No watch, a watch without our app (the install paper's case), the app up but not heard from yet, joined.
        for state in [WatchPresence.State.none, .available, .connected, .following] {
            XCTAssertFalse(WatchNudge.due(state, ignored: 0, shownForThisWorkout: false, mutedToday: false), "\(state)")
        }
        // Only an app that is up but silent is worth waiting on (it may fall asleep again).
        XCTAssertEqual([WatchPresence.State.none, .available, .installed, .connected, .following].map(WatchNudge.mayStillApply),
                       [false, false, true, true, false])
    }

    func testMemory() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WatchNudgeTests"))
        defaults.removePersistentDomain(forName: "WatchNudgeTests")
        let started = Date(timeIntervalSince1970: 1_800_000_000), now = started.addingTimeInterval(10)
        let installed = WatchPresence.fixture(.installed)
        XCTAssertTrue(WatchNudge.due(started: started, now: now, presence: installed, defaults: defaults))
        WatchNudge.shown(started: started, defaults: defaults)
        XCTAssertFalse(WatchNudge.due(started: started, now: now, presence: installed, defaults: defaults), "this workout has had it")
        let next = started.addingTimeInterval(3 * 86400)
        XCTAssertTrue(WatchNudge.due(started: next, now: next, presence: installed, defaults: defaults))
        WatchNudge.muteToday(now: next, defaults: defaults)
        XCTAssertFalse(WatchNudge.due(started: next, now: next, presence: installed, defaults: defaults))
        // Three shown and never joined: left alone; the watch joining once brings it back.
        var later = next
        for _ in 0..<2 { later = later.addingTimeInterval(2 * 86400); WatchNudge.shown(started: later, defaults: defaults) }
        let after = later.addingTimeInterval(2 * 86400)
        XCTAssertFalse(WatchNudge.due(started: after, now: after, presence: installed, defaults: defaults))
        WatchNudge.joined(defaults: defaults)
        XCTAssertTrue(WatchNudge.due(started: after, now: after, presence: installed, defaults: defaults))
        defaults.removePersistentDomain(forName: "WatchNudgeTests")
    }
}
