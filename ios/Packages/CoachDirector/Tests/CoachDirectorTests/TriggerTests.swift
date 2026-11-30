// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

final class TriggerTests: XCTestCase {
    func testAllForegroundRoutesAtEveryTier() throws {
        let outside: [(CoachEvent, Scenario, Form)] = [
            (.coachHired,.hired,.banner),(.coachDeparting,.departing,.banner),(.coachArriving,.arriving,.banner),
            (.portraitTapped(count: 5),.portrait,.banner),(.appOpened(idleDays: 14, plannedRest: false),.returning,.banner),
            (.appOpened(idleDays: 0, plannedRest: true),.dayOff,.banner),(.shieldChanged(true),.shield,.interrupt),
            (.forgottenWorkoutSaved,.saved,.interrupt),(.streakMilestone(days: 7),.streak,.banner),
            (.packOpened(.ordinary),.pack,.banner),(.packOpened(.duplicate),.duplicate,.banner),
            (.packOpened(.legendary),.gold,.banner),(.cardStarredUp,.star,.banner)]
        let inside: [(CoachEvent, Scenario, Form)] = [
            (.sleepKnown(hours: 5),.lowSleep,.interrupt),(.heavyOutdoorYesterdayBeforeLegDay,.outdoor,.banner),
            (.warmupCompleted,.warmup,.banner),(.exerciseSwapped(exercise),.swapped,.banner),(.exercisePreview(exercise),.exercise,.banterBox),
            (.weightEntryFlagged(high: true),.typoHigh,.banner),(.weightEntryFlagged(high: false),.typoLow,.banner),
            (.abandonAttempt(completion: 0.5, unlockedPacks: 1),.abandon,.interrupt),(.setFailed,.failure,.interrupt),
            (.setLogged(logged(pr: true)),.record,.interrupt),(.workoutFinished(),.finish,.banner),(.unwellExit,.unwell,.interrupt)]
        for tier in Tier.allCases {
            for (event, key, form) in outside + inside {
                let t = Timebox()
                var d = director(seed, t, tier)
                if inside.contains(where: { $0.1 == key }) {
                    _ = d.handle(.workoutStarted(id: "work"))
                    _ = d.handle(.presentationEnded)
                }
                // VOICE-003: an exercise's first line comes once the user settled on it.
                let preview: Bool = { if case .exercisePreview = event { return true } else { return false } }()
                let m = try XCTUnwrap(preview ? settledOpener(&d, t, exercise) : d.handle(event), "\(tier) \(key)")
                XCTAssertEqual(m.line.scenario, key)
                XCTAssertEqual(m.form, form, "\(tier) \(key)")
            }
            for from in Tier.allCases where from != tier {
                var d = director(seed, Timebox(), tier)
                let m = try XCTUnwrap(d.handle(.tierChanged(from: from)))
                XCTAssertEqual(m.form, .banner)
                XCTAssertEqual(m.line.scenario, from.rank > tier.rank ? .tierDown : .tierUp)
            }
        }
    }

    func testSetUndoneIsSilentAndEndsTheRest() throws {
        for tier in Tier.allCases {
            var d = director(seed, Timebox(), tier)
            _ = d.handle(.workoutStarted(id: "work"))
            _ = d.handle(.presentationEnded)
            XCTAssertEqual(d.handle(.setLogged(logged(pr: true)))?.line.scenario, .record)
            _ = d.handle(.restStarted(id: "rest", duration: 90, heavy: false))
            XCTAssertNotNil(d.state.activePriority)
            XCTAssertNil(d.handle(.setUndone), "\(tier)")
            XCTAssertNil(d.state.activePriority)
            XCTAssertNil(d.state.rest)
            XCTAssertNil(d.handle(.restPulse))
        }
    }

    /// FIXLIST-001 item 7: a state-only set (a wrist log while the phone is away) moves the director's state exactly
    /// like a phone log and issues nothing; what it did not say stays available.
    func testStateOnlySetChangesStateButIssuesNoMoment() throws {
        for tier in Tier.allCases {
            let t = Timebox()
            var quiet = director(seed, t, tier)
            var loud = director(seed, t, tier)
            _ = quiet.handle(.workoutStarted(id: "work"))
            _ = loud.handle(.workoutStarted(id: "work"))
            _ = quiet.handle(.presentationEnded)
            _ = loud.handle(.presentationEnded)
            _ = quiet.handle(.restStarted(id: "rest-1", duration: 90, heavy: false))
            _ = loud.handle(.restStarted(id: "rest-1", duration: 90, heavy: false))
            t.seconds = 120
            var wrist = logged(pr: true)
            wrist.completedSets = 6
            wrist.plannedSets = 12
            var phone = wrist
            wrist.stateOnly = true
            phone.stateOnly = false
            let voices = quiet.state.voiceCount
            XCTAssertNil(quiet.handle(.setLogged(wrist)), "\(tier)")
            XCTAssertNotNil(loud.handle(.setLogged(phone)), "\(tier): the same set from the phone speaks")
            // The state moved as for the phone's log: rest over, the set's time, halfway passed, nothing on screen.
            XCTAssertNil(quiet.state.rest)
            XCTAssertEqual(quiet.state.lastSetAt, t.now)
            XCTAssertEqual(quiet.state.lastSetAt, loud.state.lastSetAt)
            XCTAssertTrue(quiet.state.progress.contains(.half))
            XCTAssertEqual(quiet.state.progress, loud.state.progress)
            XCTAssertFalse(quiet.state.lifting)
            XCTAssertNil(quiet.state.activePriority)
            XCTAssertEqual(quiet.state.voiceCount, voices, "no voice spent")
            // No line was spent: the phone's director remembers one more line (its record) than the quiet one.
            XCTAssertLessThan(quiet.state.recent.count, loud.state.recent.count)
            // A failure logged on the wrist (RPE 10) protects the next sets the same way.
            var failure = logged()
            failure.rpe = 10
            failure.stateOnly = true
            XCTAssertNil(quiet.handle(.setLogged(failure)))
            XCTAssertTrue(quiet.state.protectedSet)
        }
    }

    func testGreetingWindowsUseInjectedLocalCalendar() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        for tier in Tier.allCases {
            for (date, key): (String, Scenario) in [("2025-06-04T05:00:00Z",.dawn),("2025-06-04T13:30:00Z",.lunch),
                ("2025-06-04T17:30:00Z",.rush),("2025-06-04T21:30:00Z",.night),("2025-06-02T09:00:00Z",.weekday),
                ("2025-06-04T08:31:00Z",.start)] {
                let t = Timebox()
                t.seconds = ISO8601DateFormatter().date(from: date)!.timeIntervalSince(t.start)
                var d = director(seed, t, tier, config: .init(calendar: calendar))
                let m = try XCTUnwrap(d.handle(.workoutStarted(id: "a")))
                XCTAssertEqual(m.line.scenario, key)
                XCTAssertEqual(m.form, .banner)
            }
            var d = director(seed, Timebox(), tier)
            _ = d.handle(.sleepKnown(hours: 8))
            XCTAssertEqual(d.handle(.workoutStarted(id: "x"))?.line.scenario,.rested)
        }
    }

    func testTelemetryPredicatesProgressAndRestWindow() throws {
        for tier in Tier.allCases {
            let t = Timebox()
            var d = director(seed, t, tier)
            _ = d.handle(.sleepKnown(hours: 7))
            _ = d.handle(.workoutStarted(id: "0"))
            var s = logged()
            s.previousKg = 62
            XCTAssertNil(d.handle(.setLogged(s)))
            s.previousKg = 80
            XCTAssertEqual(d.handle(.setLogged(s))?.line.scenario,.reduced)
            s.previousKg = nil
            s.targetReps = 10
            s.rir = 3
            XCTAssertNil(d.handle(.setLogged(s)))
            s.rir = 4
            XCTAssertEqual(d.handle(.setLogged(s))?.line.scenario,.shortSet)
            s.targetReps = 8
            s.startOffsetSeconds = -15
            XCTAssertNil(d.handle(.setLogged(s)))
            XCTAssertNil(d.handle(.setLogged(s)))
            XCTAssertEqual(d.handle(.setLogged(s))?.line.scenario,.onTime)
            s.completedSets = 5
            s.plannedSets = 10
            XCTAssertEqual(d.handle(.setLogged(s))?.line.scenario,.half)
            XCTAssertNil(d.handle(.setLogged(s)))
            s.completedSets = 8
            XCTAssertEqual(d.handle(.setLogged(s))?.line.scenario,.lastTwo)
            _ = d.handle(.presentationEnded)
            _ = d.handle(.restStarted(id: "rest", duration: 90, heavy: true))
            // VOICE-003: rest chatter early in the rest (`restSlot`).
            let restAt = t.seconds
            t.seconds = restAt + ChatterRules.restSlot.lowerBound - 1
            XCTAssertNil(d.handle(.restPulse))
            t.seconds = restAt + ChatterRules.restSlot.lowerBound
            let m = try XCTUnwrap(d.handle(.restPulse))
            XCTAssertEqual(m.form,.banterBox)
            XCTAssertEqual(m.line.scenario,.ambient)
            XCTAssertNil(m.audioStem)
            XCTAssertNil(d.handle(.restPulse))
            XCTAssertNil(d.handle(.abandonAttempt(completion: 0.6, unlockedPacks: 1)))
            XCTAssertNil(d.handle(.abandonAttempt(completion: 0.5, unlockedPacks: 0)))
        }
    }

    func testOvertimeStagesAndHeavyExtension() throws {
        for tier in Tier.allCases {
            let t = Timebox()
            var d = director(seed, t, tier)
            _ = d.handle(.workoutStarted(id: "work"))
            _ = d.handle(.presentationEnded)
            _ = d.handle(.restStarted(id: "1", duration: 60, heavy: true))
            t.seconds = 89
            XCTAssertNil(d.handle(.restOvertimeTick))
            for (offset, key): (Double, Scenario) in [(30,.over30),(120,.over120),(240,.over240)] {
                t.seconds = 60 + offset
                let m = try XCTUnwrap(d.handle(.restOvertimeTick))
                XCTAssertEqual(m.line.scenario, key)
                XCTAssertTrue(m.text.contains(try XCTUnwrap(CoachTime.render(token: "overtime", value: offset))))
                XCTAssertEqual(m.form, tier == .chill ? .banner : .interrupt)
                XCTAssertEqual(m.redOvertime, tier == .savage)
                XCTAssertEqual(m.staging == nil, tier == .chill)
                XCTAssertEqual(m.dismissal, tier == .chill ? .automatic : .tapOrNextSet)
                if tier == .drill { XCTAssertLessThanOrEqual(m.text.wordCount, 6) }
                _ = d.handle(.presentationEnded)
                XCTAssertNil(d.handle(.restOvertimeTick))
            }
            t.seconds += 300
            XCTAssertNil(d.handle(.restOvertimeTick))
            _ = d.handle(.extraRestRequested)
            let extended = try XCTUnwrap(d.state.rest?.end)
            XCTAssertEqual(extended.timeIntervalSince(t.now),60)
            t.seconds += 120
            _ = d.handle(.extraRestRequested)
            XCTAssertEqual(d.state.rest?.end, extended)
            _ = d.handle(.nextSetStarted)
            XCTAssertNil(d.handle(.restOvertimeTick))
        }
    }

    /// TASK-027: with the time the next set should take known, overtime counts from the end of that time: the gentle
    /// line 30 s after it (yellow), the sharper one at 2 min (red), the interrupt at 4 min, nothing after.
    func testOvertimeStagesCountFromTheEndOfTheLiftingWindow() throws {
        for tier in Tier.allCases {
            let t = Timebox()
            var d = director(seed, t, tier)
            _ = d.handle(.workoutStarted(id: "work"))
            _ = d.handle(.presentationEnded)
            _ = d.handle(.restStarted(id: "1", duration: 60, heavy: false))
            _ = d.handle(.liftingWindow(75))
            t.seconds = 60 + 30
            XCTAssertNil(d.handle(.restOvertimeTick), "30 s after the rest is the set's own time")
            t.seconds = 60 + 75 + 29
            XCTAssertNil(d.handle(.restOvertimeTick))
            for (offset, key): (Double, Scenario) in [(30, .over30), (120, .over120), (240, .over240)] {
                t.seconds = 60 + 75 + offset
                let m = try XCTUnwrap(d.handle(.restOvertimeTick))
                XCTAssertEqual(m.line.scenario, key)
                XCTAssertTrue(m.text.contains(try XCTUnwrap(CoachTime.render(token: "overtime", value: offset))))
                _ = d.handle(.presentationEnded)
            }
            t.seconds += 600
            XCTAssertNil(d.handle(.restOvertimeTick))
            // The overtime notice names the lateness after the set's time too.
            let tn = Timebox()
            var n = director(seed, tn, tier)
            _ = n.handle(.workoutStarted(id: "work"))
            _ = n.handle(.restStarted(id: "2", duration: 60, heavy: false))
            _ = n.handle(.liftingWindow(75))
            if let notice = n.timerNotification(at: tn.now.addingTimeInterval(60 + 75 + 120)) {
                XCTAssertTrue(notice.text.contains(try XCTUnwrap(CoachTime.render(token: "overtime", value: 120)))
                              || !notice.line.text.en.neutral.contains("{overtime}"))
            }
        }
    }

    /// TASK-035: the rest-over call on screen follows Coach talk (Quiet one in three at random, Normal every second
    /// rest end, Chatty every one), whatever the tier; while lifting nothing else but the key moments speaks.
    func testRestCallsByCoachTalkAndNoMidSetSpeech() throws {
        let lines = Tier.allCases.flatMap { tier in (0..<40).map { row("cry.\(tier).\($0)", .cry, tier, seconds: 2) } }
            + Tier.allCases.flatMap { tier in (0..<100).map { row("ex.\(tier).\($0)", .exercise, tier) } }
        let p = try LinePack.load(data(lines))
        for tier in Tier.allCases {
            for talk in CoachSettings.Talk.allCases {
                let t = Timebox()
                var d = director(p,t,tier)
                d.settings.talk = talk
                _ = d.handle(.workoutStarted(id: "a"))
                var cries: [Int] = []
                for i in 0..<90 {
                    _ = d.handle(.restStarted(id: "\(i)", duration: 60, heavy: false))
                    t.seconds += 60
                    if let m = d.handle(.restEnded) {
                        XCTAssertEqual(m.form,.interrupt)
                        XCTAssertNotNil(m.audioStem, "no budget, no spacing")
                        cries.append(i + 1)
                    }
                    XCTAssertNil(d.handle(.restEnded))
                    _ = d.handle(.presentationEnded)
                    // Lifting: a new exercise's first line (a key moment) is said; shown again, it is not; a typo
                    // warning is not.
                    let move = Exercise(key: "move\(i)", group: .squat, en: "Move \(i)", es: "Ejercicio \(i)")
                    XCTAssertEqual(settledOpener(&d, t, move)?.line.scenario, .exercise)
                    _ = d.handle(.presentationEnded)
                    XCTAssertNil(d.handle(.exercisePreview(move)))
                    _ = d.handle(.nextSetStarted)
                    XCTAssertNil(d.handle(.weightEntryFlagged(high: true)))
                    _ = d.handle(.setLogged(logged()))
                }
                switch talk {
                case .quiet: XCTAssertTrue((20...40).contains(cries.count), "\(tier): \(cries.count)")
                case .normal: XCTAssertEqual(cries, Array(stride(from: 2, through: 90, by: 2)), "\(tier)")
                case .chatty: XCTAssertEqual(cries.count, 90, "\(tier)")
                }
            }
        }
    }

    /// TASK-034: with the phone locked the host plays the coach's call in place of the rest-over notice's sound. The
    /// called end always cries aloud (not one time in three), outside the clip budget and the 45 s spacing, for up to
    /// 3 s after the deadline; voice off gives words only, a short night gives nothing, and a plain end is unchanged.
    func testCalledRestEndAlwaysCriesAloudOutsideTheBudget() throws {
        let lines = Tier.allCases.flatMap { tier in (0..<40).map { row("cry.\(tier).\($0)", .cry, tier, seconds: 2) } }
        let p = try LinePack.load(data(lines))
        for tier in Tier.allCases {
            let t = Timebox()
            var d = director(p, t, tier)
            _ = d.handle(.workoutStarted(id: "a"))
            _ = d.handle(.presentationEnded)
            // Many rests, 25 s apart (under any spacing).
            for i in 0..<18 {
                _ = d.handle(.setLogged(logged()))
                _ = d.handle(.restStarted(id: "\(i)", duration: 20, heavy: false))
                t.seconds += 20.4 + Double(i % 3)
                let m = try XCTUnwrap(d.handle(.restEndCalled), "\(tier) rest \(i)")
                XCTAssertEqual(m.line.scenario, .cry)
                XCTAssertNotNil(m.audioStem, "\(tier) rest \(i): always aloud")
                XCTAssertNil(d.handle(.restEndCalled), "once per rest")
                _ = d.handle(.presentationEnded)
                _ = d.handle(.nextSetStarted)
                t.seconds += 5
            }
            XCTAssertEqual(d.state.voiceCount, 0, "\(tier): the calls spend none of the workout's clips")
            // More than 3 s late: silent, as a late timer callback.
            _ = d.handle(.setLogged(logged()))
            _ = d.handle(.restStarted(id: "late", duration: 20, heavy: false))
            t.seconds += 23.5
            XCTAssertNil(d.handle(.restEndCalled))
            // Voice off: the call is words only (the host then leaves the notice's sound alone).
            d.settings.textOnly = true
            _ = d.handle(.setLogged(logged()))
            _ = d.handle(.restStarted(id: "words", duration: 20, heavy: false))
            t.seconds += 20.2
            let words = try XCTUnwrap(d.handle(.restEndCalled))
            XCTAssertNil(words.audioStem)
            _ = d.handle(.presentationEnded)
            d.settings.textOnly = false
            // A short night: care lines only, so no call at all.
            _ = d.handle(.sleepKnown(hours: 5))
            _ = d.handle(.presentationEnded)
            _ = d.handle(.setLogged(logged()))
            _ = d.handle(.restStarted(id: "short", duration: 20, heavy: false))
            t.seconds += 20.2
            XCTAssertNil(d.handle(.restEndCalled))
        }
    }

    /// TASK-034: the called cry sets the spacing for the clips after it, like any clip.
    func testCalledRestEndKeepsTheSpacingAfterIt() throws {
        let lines = (0..<10).map { row("cry.\($0)", .cry, .savage, seconds: 2) }
            + (0..<4).map { row("half.\($0)", .half, .savage, seconds: 2) }
        let p = try LinePack.load(data(lines))
        let t = Timebox()
        var d = director(p, t, .savage)
        _ = d.handle(.workoutStarted(id: "a"))
        _ = d.handle(.presentationEnded)
        _ = d.handle(.setLogged(logged()))
        _ = d.handle(.restStarted(id: "r", duration: 20, heavy: false))
        t.seconds += 20.1
        XCTAssertNotNil(try XCTUnwrap(d.handle(.restEndCalled)).audioStem)
        _ = d.handle(.presentationEnded)
        t.seconds += 10
        var set = logged()
        set.completedSets = 3
        set.plannedSets = 6
        let half = try XCTUnwrap(d.handle(.setLogged(set)))
        XCTAssertEqual(half.line.scenario, .half)
        XCTAssertNil(half.audioStem, "10 s after the call: words only")
    }
}
