// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

/// The device report of 2026-11-28 (START rang the bell and the coach said nothing): saved state that a fresh test
/// install never has, and moments just before START, kept the opener away.
final class QuietCoachTests: XCTestCase {
    /// Every greeting window, the short-night opener, a record line, the finish, a failure and the shield's care line,
    /// each with a clip.
    private func pack() throws -> LinePack {
        let greetings: [Scenario] = [.start, .dawn, .lunch, .rush, .night, .weekday]
        var rows = greetings.flatMap { key in (0..<3).map { row("\(key).\($0)", key, seconds: 2) } }
        rows += (0..<20).map { row("pr.\($0)", .record, seconds: 3) }
        rows += (0..<20).map { row("fin.\($0)", .finish, seconds: 3) }
        rows += (0..<4).map { row("sleep.\($0)", .lowSleep, seconds: 3) }
        rows += (0..<4).map { row("fail.\($0)", .failure, seconds: 3) }
        rows += [row("shield.0", .shield, seconds: 2), row("shield.1", .shield, seconds: 2)]
        return try LinePack.load(data(rows))
    }

    /// A workout started while the Rest Shield is up has its coach: greeting, set lines and their voice, an ordinary
    /// finish. Away from the workout the shield keeps the coach to its care line.
    func testAWorkoutStartedUnderTheShieldHasItsCoach() throws {
        let t = Timebox()
        var d = director(try pack(), t)
        XCTAssertEqual(d.handle(.shieldChanged(true))?.line.scenario, .shield)
        _ = d.handle(.presentationEnded)
        t.seconds = 600
        let hello = try XCTUnwrap(d.handle(.workoutStarted(id: "shielded")), "no greeting under the shield")
        XCTAssertNotNil(hello.audioStem)
        _ = d.handle(.presentationEnded)
        t.seconds += 120
        let record = try XCTUnwrap(d.handle(.setLogged(logged(pr: true))), "no set line under the shield")
        XCTAssertNotNil(record.audioStem)
        t.seconds += 600
        XCTAssertEqual(d.handle(.workoutFinished(effectiveMinutes: 30, substantialIdle: false))?.line.scenario, .finish)
        _ = d.handle(.presentationEnded)
        // The workout is over: the shield quiets the coach again (a pack opened later gets no line).
        XCTAssertNil(d.handle(.packOpened(.ordinary)))
        XCTAssertTrue(d.state.shield)
    }

    /// A short night: START opens with the low-sleep care line, spoken; then only care lines speak (a record is not
    /// mentioned, a failed set is); the finish is the short night's care line.
    func testAShortNightOpensWithCareThenKeepsToCare() throws {
        let t = Timebox()
        var d = director(try pack(), t)
        _ = d.handle(.sleepKnown(hours: 4.5))
        t.seconds = 60
        let hello = try XCTUnwrap(d.handle(.workoutStarted(id: "tired")))
        XCTAssertEqual(hello.line.scenario, .lowSleep)
        XCTAssertNotNil(hello.audioStem)
        _ = d.handle(.presentationEnded)
        t.seconds += 120
        XCTAssertNil(d.handle(.setLogged(logged(pr: true))), "a record is not mentioned on a short night")
        t.seconds += 120
        XCTAssertEqual(d.handle(.setFailed)?.line.scenario, .failure)
        _ = d.handle(.presentationEnded)
        t.seconds += 120
        XCTAssertNil(d.handle(.setLogged(logged())))
        t.seconds += 600
        XCTAssertEqual(d.handle(.workoutFinished(effectiveMinutes: 30, substantialIdle: false))?.line.scenario, .lowSleep)
    }

    /// A workout the coach was never told had ended (its result never opened) no longer silences the next one.
    func testAWorkoutThatEndedUnseenDoesNotSilenceTheNext() throws {
        let t = Timebox()
        var d = director(try pack(), t)
        _ = d.handle(.workoutStarted(id: "old"))
        // Twelve records (TASK-035: key moments, all spoken) and a failed set left behind.
        for i in 0..<12 {
            t.seconds = Double(i) * 60 + 60
            _ = d.handle(.setLogged(logged(pr: true)))
        }
        XCTAssertEqual(d.state.voiceCount, 13, "the opener and every record")
        var failed = logged()
        failed.rpe = 10
        _ = d.handle(.setLogged(failed))
        XCTAssertTrue(d.state.protectedSet)
        // The next day a new workout starts; the old one was never finished in the director.
        t.seconds = 86_400 + 3_600
        let hello = try XCTUnwrap(d.handle(.workoutStarted(id: "new")), "the new workout has no greeting")
        XCTAssertNotNil(hello.audioStem, "the old workout's spent budget silenced the new one")
        XCTAssertEqual(d.state.workoutID, "new")
        XCTAssertEqual(d.state.voiceCount, 1)
        XCTAssertFalse(d.state.protectedSet)
        _ = d.handle(.presentationEnded)
        t.seconds += 120
        XCTAssertNotNil(d.handle(.setLogged(logged(pr: true)))?.audioStem)
        // Sending the start of the running workout again changes nothing.
        XCTAssertNil(d.handle(.workoutStarted(id: "new")))
        XCTAssertEqual(d.state.voiceCount, 2)
    }

    /// The home deals its greeting from the workout's own pool each time it appears (three lines per window here,
    /// three or four in the shipped packs). Once the no-repeat history holds them all, START still opens with a
    /// line, spoken.
    func testAFreshStartAlwaysOpensWithTheCoach() throws {
        let t = Timebox()
        var d = director(try pack(), t)
        var shown = 0
        for visit in 0..<6 {
            t.seconds = Double(visit) * 60
            d.settings.textOnly = true
            if d.handle(.appOpened(idleDays: 0, plannedRest: false)) != nil { shown += 1 }
            d.settings.textOnly = false
            _ = d.handle(.presentationEnded)
        }
        XCTAssertEqual(shown, 3, "the home used up the window's lines")
        t.seconds += 10
        let hello = try XCTUnwrap(d.handle(.workoutStarted(id: "w")), "START opened in silence")
        XCTAssertNotNil(hello.audioStem)
        // Inside the workout the no-repeat rule is whole again: the opener is remembered for this workout.
        XCTAssertTrue(d.state.spokenInSession.contains(hello.line.id))
    }

    /// A clip spent seconds before START (the home's line, the shield's care line) no longer takes the opener's
    /// voice: the 45 s between clips is a rule inside a workout.
    func testStartSpeaksRightAfterAnotherClip() throws {
        let t = Timebox()
        var d = director(try pack(), t)
        XCTAssertNotNil(d.handle(.appOpened(idleDays: 0, plannedRest: false))?.audioStem, "the home's line spent a clip")
        _ = d.handle(.presentationEnded)
        t.seconds = 5
        XCTAssertNotNil(d.handle(.workoutStarted(id: "w"))?.audioStem, "START within 45 s of another clip was silent")
        // TASK-035: a record is a key moment: spoken 10 s after the opener (whose 2 s clip is over).
        _ = d.handle(.presentationEnded)
        t.seconds += 10
        XCTAssertNotNil(d.handle(.setLogged(logged(pr: true)))?.audioStem)
    }

    /// An input sheet left open when the app was closed, and a coach line waved off just before, no longer hold the
    /// next workout's opener back.
    func testLeftoversOfTheLastWorkoutDoNotHoldTheOpener() throws {
        let t = Timebox()
        var d = director(try pack(), t)
        _ = d.handle(.workoutStarted(id: "a"))
        _ = d.handle(.presentationEnded)
        t.seconds = 120
        XCTAssertNotNil(d.handle(.setLogged(logged(pr: true))))
        _ = d.handle(.dismissed)
        _ = d.handle(.inputChanged(editing: true))
        XCTAssertTrue(d.state.editing)
        // The app is closed on the open sheet; the next START comes 30 s later (inside the 90 s silence).
        t.seconds += 30
        let hello = try XCTUnwrap(d.handle(.workoutStarted(id: "b")), "the opener waited for a sheet that is gone")
        XCTAssertNotNil(hello.audioStem)
        XCTAssertFalse(d.state.editing)
    }
}
