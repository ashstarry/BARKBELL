// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

/// TASK-033 (`docs/15_COACH_CHATTER_PLAN.md` §2.1–2.3): rest chatter and set talk, every rule in its own test.
final class ChatterTests: XCTestCase {
    let squat = Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla", cue: .squat)
    let bench = Exercise(key: "bench_press", group: .push, en: "Bench press", es: "Press de banca", cue: .press)
    let treadmill = Exercise(key: "treadmill", group: .cardio, en: "Treadmill", es: "Cinta", cue: nil)

    /// Greetings, a record, a cry, the finish and the care lines (all voiced), rest chatter with clips of the given
    /// lengths per tier, 16 hype lines per tier and `cues` cue lines per family (Chill, shared with every tier).
    func pack(ambient: [Double] = [6, 7, 8, 9, 10, 11, 12, 13], hype: Int = 16, cues: Int = 5,
              hypeSeconds: Double = 2, cueSeconds: Double = 2) throws -> LinePack {
        let greetings: [Scenario] = [.start, .dawn, .lunch, .rush, .night, .weekday]
        var rows: [[String: Any]] = []
        for tier in Tier.allCases {
            let events: [(Scenario, Int, Double)] = greetings.map { ($0, 3, 2) } +
                [(.record, 30, 3), (.cry, 30, 2), (.finish, 10, 3), (.lowSleep, 6, 3), (.failure, 6, 3), (.shield, 2, 2)]
            for (key, count, seconds) in events {
                rows += (0..<count).map { row("\(tier).\(key.rawValue.lowercased()).\($0)", key, tier, seconds: seconds) }
            }
            for (i, seconds) in ambient.enumerated() {
                var line = row("mack.\(tier).ambient.\(i)", .ambient, tier, seconds: seconds)
                line["register"] = "observer"
                line["cooldown"] = "ambient"
                rows.append(line)
            }
            rows += (0..<hype).map { i -> [String: Any] in
                var line = row("mack.\(tier).hype.\(i)", .hype, tier, seconds: hypeSeconds)
                line["register"] = "warning"
                return line
            }
        }
        for family in CueFamily.allCases {
            for i in 0..<cues {
                var line = row("mack.any.cue.\(family.rawValue).00\(i)", .cue, .chill, seconds: cueSeconds)
                line["tags"] = ["reviewed", "shareDown"]
                line["register"] = "warning"
                rows.append(line)
            }
        }
        return try LinePack.load(data(rows))
    }

    func make(_ pack: LinePack, _ t: Timebox, _ tier: Tier = .chill, talk: CoachSettings.Talk = .normal,
              hasClip: @escaping (String) -> Bool = { _ in true }) -> Director {
        var settings = CoachSettings()
        settings.tier = tier
        settings.talk = talk
        return Director(pack: pack, settings: settings, clock: { t.now }, random: Dice(seed: 7), hasClip: hasClip)
    }

    /// START, then the opener's balloon ends; the clock moves on `after` seconds.
    func start(_ d: inout Director, _ t: Timebox, after: TimeInterval = 60) {
        XCTAssertNotNil(d.handle(.workoutStarted(id: "w")))
        _ = d.handle(.presentationEnded)
        t.seconds += after
    }

    /// Pulses once a second over `seconds` of a set's window (from `t.now`); returns (second, moment) for every line.
    @discardableResult
    func set(_ d: inout Director, _ t: Timebox, id: String, _ exercise: Exercise, ordinal: Int, window: TimeInterval = 60,
             start: Date? = nil, fromTap: Bool = false, seconds: ClosedRange<Int> = 0...59,
             endEach: Bool = true) -> [(Int, CoachMoment)] {
        // `fromTap`: the host knows no start (a rest ended with the next-set key); the director counts from the tap.
        let from: Date? = fromTap ? nil : start ?? t.now
        let base = t.seconds
        var heard: [(Int, CoachMoment)] = []
        for s in seconds {
            t.seconds = base + Double(s)
            let pulse = SetUnderWay(id: id, exercise: exercise, ordinal: ordinal, start: from, window: window)
            if let m = d.handle(.setPulse(pulse)) {
                heard.append((s, m))
                if endEach { _ = d.handle(.presentationEnded) }
            }
        }
        return heard
    }

    // MARK: Set talk: when

    func testSetTalkComesFourSecondsIntoTheSetAsASmallSpokenBalloon() throws {
        let t = Timebox()
        var d = make(try pack(), t)
        start(&d, t)
        let heard = set(&d, t, id: "s1", squat, ordinal: 1)
        XCTAssertEqual(heard.map(\.0), [4], "one line, at the first pulse 4 s in")
        let m = try XCTUnwrap(heard.first?.1)
        XCTAssertEqual(m.line.scenario, .cue, "the first set of an exercise gets a cue")
        XCTAssertEqual(m.line.cueFamily, .squat)
        XCTAssertEqual(m.form, .banterBox, "never the full-screen interrupt")
        XCTAssertNotNil(m.audioStem)
        XCTAssertEqual(m.dismissal, .automatic)
        XCTAssertEqual(d.state.setTalkCount, 1)
        XCTAssertEqual(d.state.voiceCount, 1, "set talk does not spend the events' budget (the opener's clip only)")
    }

    func testNoSetTalkWhileRestingInYellowOrRedOrOnTheForgivingFirstSetPastItsWindow() throws {
        let t = Timebox()
        var d = make(try pack(), t, talk: .chatty)
        start(&d, t)
        // A rest is running: nothing (the window "starts" in the future).
        _ = d.handle(.restStarted(id: "r1", duration: 90, heavy: false))
        let restEnd = t.now.addingTimeInterval(90)
        XCTAssertTrue(set(&d, t, id: "s2", squat, ordinal: 2, start: restEnd, seconds: 0...30).isEmpty)
        // Past the window: the clock is yellow, then red. A window that started 61 s ago and lasts 60 s says nothing.
        t.seconds += 200
        let longAgo = t.now.addingTimeInterval(-61)
        XCTAssertTrue(set(&d, t, id: "s3", squat, ordinal: 1, window: 60, start: longAgo, seconds: 0...200).isEmpty)
    }

    func testChattySaysMoreInTheMiddleNormalDoesNot() throws {
        let t = Timebox()
        var chatty = make(try pack(), t, talk: .chatty)
        start(&chatty, t)
        let heard = set(&chatty, t, id: "s1", squat, ordinal: 1, window: 60)
        XCTAssertEqual(heard.map(\.0), [4, 30], "the middle of a 60 s window")
        XCTAssertEqual(heard.map(\.1.line.scenario), [.cue, .hype])
        // A window under 30 s gets no middle line.
        t.seconds += 120
        XCTAssertEqual(set(&chatty, t, id: "s2", squat, ordinal: 1, window: 29, seconds: 0...28).map(\.0), [4])

        let u = Timebox()
        var normal = make(try pack(), u)
        start(&normal, u)
        XCTAssertEqual(set(&normal, u, id: "s1", squat, ordinal: 1, window: 60).map(\.0), [4])
    }

    func testDensityByCoachTalk() throws {
        func kinds(_ talk: CoachSettings.Talk, _ exercise: Exercise) throws -> [Scenario?] {
            let t = Timebox()
            var d = make(try pack(), t, talk: talk)
            start(&d, t)
            var result: [Scenario?] = []
            for ordinal in 1...6 {
                let heard = set(&d, t, id: "s\(ordinal)", exercise, ordinal: ordinal, window: 60, seconds: 0...10)
                result.append(heard.first?.1.line.scenario)
                t.seconds += 60
            }
            return result
        }
        // Normal: the first set's cue, then every second set, hype and cue in turn.
        XCTAssertEqual(try kinds(.normal, squat), [.cue, .hype, nil, .cue, nil, .hype])
        // Chatty: every set (a cue on the odd ones, hype on the even ones in the first slot).
        XCTAssertEqual(try kinds(.chatty, squat), [.cue, .hype, .cue, .hype, .cue, .hype])
        // Quiet: events only.
        XCTAssertEqual(try kinds(.quiet, squat), [nil, nil, nil, nil, nil, nil])
        // Cardio: hype only.
        XCTAssertEqual(try kinds(.normal, treadmill), [.hype, .hype, nil, .hype, nil, .hype])
    }

    func testCuesFollowTheExercisesFamilyAndReshuffleWhenSpent() throws {
        let t = Timebox()
        var d = make(try pack(cues: 2), t, talk: .chatty)
        start(&d, t)
        var families: [CueFamily?] = [], ids: [String] = []
        for (i, exercise) in [bench, bench, squat, squat, squat, squat].enumerated() {
            // Odd ordinals ask for a cue in Chatty's first slot.
            let heard = set(&d, t, id: "s\(i)", exercise, ordinal: 1, window: 29, seconds: 0...10)
            let m = try XCTUnwrap(heard.first?.1)
            XCTAssertEqual(m.line.scenario, .cue)
            families.append(m.line.cueFamily)
            ids.append(m.line.id)
            t.seconds += 60
        }
        XCTAssertEqual(families, [.press, .press, .squat, .squat, .squat, .squat], "a spent family is shuffled again")
        for (a, b) in zip(ids, ids.dropFirst()) { XCTAssertNotEqual(a, b, "never the same line twice in a row") }
        XCTAssertEqual(Set(ids.prefix(2)).count, 2, "every line of the family before any again")
        // A family with no clip on the device gives way to hype.
        let u = Timebox()
        var missing = make(try pack(), u, talk: .chatty, hasClip: { !$0.contains(".cue.squat.") })
        start(&missing, u)
        XCTAssertEqual(set(&missing, u, id: "s1", squat, ordinal: 1, window: 29, seconds: 0...10).first?.1.line.scenario, .hype)
    }

    func testASetStartedWithTheNextSetKeyCountsFromTheTap() throws {
        let t = Timebox()
        var d = make(try pack(), t)
        start(&d, t)
        _ = d.handle(.restStarted(id: "r1", duration: 90, heavy: false))
        t.seconds += 30
        _ = d.handle(.nextSetStarted)
        let heard = set(&d, t, id: "s1", squat, ordinal: 1, window: 60, fromTap: true, seconds: 0...10)
        XCTAssertEqual(heard.map(\.0), [4])
        // Without a tap or a start there is no window: nothing.
        _ = d.handle(.setLogged(LoggedSet(exercise: squat, kg: 60, reps: 5)))
        _ = d.handle(.presentationEnded)
        t.seconds += 120
        XCTAssertTrue(set(&d, t, id: "s2", squat, ordinal: 2, window: 60, fromTap: true, seconds: 0...10).isEmpty)
    }

    // MARK: Set talk: spacing, limits, voice

    func testSetTalkWaitsTheShortGapAfterAnyClipAndEndsInsideTheWindow() throws {
        // The opener spoke 3 s before the set began: set talk waits for Coach talk's short gap (start to start),
        // Normal 15 s, Chatty 10 s, inside its slot (4–16 s in).
        for (talk, at) in [(CoachSettings.Talk.normal, 12), (.chatty, 7)] {
            let t = Timebox()
            var d = make(try pack(), t, talk: talk)
            start(&d, t, after: 3)
            XCTAssertEqual(set(&d, t, id: "s1", squat, ordinal: 1, window: 60, seconds: 0...20).map(\.0).first, at, "\(talk)")
        }
        // Too late for the slot (the opener 2 s before a 20 s slot's end): not said.
        let w = Timebox()
        var late = make(try pack(), w)
        start(&late, w, after: -2)
        XCTAssertTrue(set(&late, w, id: "s1", squat, ordinal: 1, window: 60, seconds: 0...20).isEmpty)
        XCTAssertTrue(late.state.lastTalkVerdict?.contains("slot passed") ?? false)
        // A clip that would run past the window's end (yellow) is not said: 5 s clips in a 8 s window.
        let u = Timebox()
        var long = make(try pack(hypeSeconds: 5, cueSeconds: 5), u)
        start(&long, u)
        XCTAssertTrue(set(&long, u, id: "s1", squat, ordinal: 1, window: 8, seconds: 0...7).isEmpty)
        // VOICE-003: set talk uses short clips only (`setTalkMax`, 4 s): 5 s clips not even in a long window; 4 s
        // ones in a 12 s window.
        XCTAssertTrue(set(&long, u, id: "s2", squat, ordinal: 1, window: 60, seconds: 0...30).isEmpty)
        let v = Timebox()
        var short = make(try pack(hypeSeconds: 4, cueSeconds: 4), v)
        start(&short, v)
        XCTAssertEqual(set(&short, v, id: "s1", squat, ordinal: 1, window: 12, seconds: 0...11).count, 1)
    }

    func testSetTalkCapsByCoachTalkWhateverTheTier() throws {
        for tier in Tier.allCases {
            for (talk, cap) in [(CoachSettings.Talk.normal, 16), (.chatty, 40), (.quiet, 0)] {
                let t = Timebox()
                var d = make(try pack(hype: 40), t, tier, talk: talk)
                start(&d, t)
                var spoken = 0
                for i in 0..<40 {
                    spoken += set(&d, t, id: "s\(i)", treadmill, ordinal: 2, window: 29, seconds: 0...10).count
                    t.seconds += 30
                }
                XCTAssertEqual(spoken, cap, "\(tier) \(talk)")
                XCTAssertEqual(d.state.setTalkCount, cap)
                XCTAssertEqual(d.state.voiceCount, 1, "only the opener is an event clip")
                // The events still have their voice.
                let record = try XCTUnwrap(d.handle(.setLogged(logged(pr: true))))
                XCTAssertNotNil(record.audioStem, "an event after the set talk ran out still speaks")
            }
        }
    }

    func testSetTalkIsSpokenOrNotSaidAtAll() throws {
        // Voice off (Settings or the per-workout speaker key): nothing, not even words.
        let t = Timebox()
        var d = make(try pack(), t)
        d.settings.textOnly = true
        start(&d, t)
        XCTAssertTrue(set(&d, t, id: "s1", squat, ordinal: 1).isEmpty)
        // Volume zero: the same.
        let u = Timebox()
        var quiet = make(try pack(), u)
        quiet.settings.volume = 0
        start(&quiet, u)
        XCTAssertTrue(set(&quiet, u, id: "s1", squat, ordinal: 1).isEmpty)
        // No clip on the device: the same, and nothing is spent.
        let v = Timebox()
        var missing = make(try pack(), v, hasClip: { !$0.contains(".cue.") && !$0.contains(".hype.") })
        start(&missing, v)
        XCTAssertTrue(set(&missing, v, id: "s1", squat, ordinal: 1).isEmpty)
        XCTAssertEqual(missing.state.setTalkCount, 0)
    }

    // MARK: Events win, nothing queued

    func testEventsWinAndTheChatterIsNeverQueued() throws {
        let t = Timebox()
        var d = make(try pack(), t)
        start(&d, t)
        // A record and a pulse together: the record.
        let pulse = SetUnderWay(id: "s1", exercise: squat, ordinal: 1, start: t.now.addingTimeInterval(-5), window: 60)
        let both = try XCTUnwrap(d.handle([.setPulse(pulse), .setLogged(logged(pr: true))]))
        XCTAssertEqual(both.line.scenario, .record)
        _ = d.handle(.presentationEnded)
        // Set talk just spoke; an event two seconds later still speaks (the host cuts the set talk).
        t.seconds += 120
        _ = d.handle(.nextSetStarted)
        let heard = set(&d, t, id: "s2", squat, ordinal: 1, window: 60, fromTap: true, seconds: 0...4, endEach: false)
        XCTAssertEqual(heard.count, 1)
        t.seconds += 2
        let record = try XCTUnwrap(d.handle(.setLogged(logged(pr: true))))
        XCTAssertNotNil(record.audioStem, "an event never waits for chatter")
        _ = d.handle(.presentationEnded)
        // An input sheet open through the slot: not said, and not said later either.
        t.seconds += 120
        _ = d.handle(.nextSetStarted)
        _ = d.handle(.inputChanged(editing: true))
        XCTAssertTrue(set(&d, t, id: "s3", squat, ordinal: 1, window: 60, fromTap: true, seconds: 0...16).isEmpty)
        XCTAssertNil(d.handle(.inputChanged(editing: false)))
        _ = d.handle(.presentationEnded)
        XCTAssertTrue(set(&d, t, id: "s3", squat, ordinal: 1, window: 60, fromTap: true, seconds: 17...30).isEmpty)
        // TASK-035: the rest-over call (full screen, waits for a tap) gives way to the set talk once its clip is over
        // and the short gap has passed (Normal: 15 s); the call comes at every second rest end.
        t.seconds += 120
        _ = d.handle(.restStarted(id: "r9", duration: 60, heavy: false))
        t.seconds += 60
        var cry = d.handle(.restEnded)
        if cry == nil {
            _ = d.handle(.restStarted(id: "r10", duration: 60, heavy: false))
            t.seconds += 60
            cry = d.handle(.restEnded)
        }
        let shown = try XCTUnwrap(cry)
        XCTAssertEqual(shown.form, .interrupt)
        XCTAssertNotNil(shown.audioStem)
        let end = t.now
        let after = set(&d, t, id: "s4", squat, ordinal: 1, window: 60, start: end, seconds: 0...20, endEach: false)
        XCTAssertEqual(after.map(\.0), [15])
    }

    func testNothingWhilePaused() throws {
        let t = Timebox()
        var d = make(try pack(), t, talk: .chatty)
        start(&d, t)
        _ = d.handle(.pauseChanged(true))
        XCTAssertTrue(set(&d, t, id: "s1", squat, ordinal: 1).isEmpty)
        _ = d.handle(.pauseChanged(false))
        // Paused during a rest: its slot passes in silence.
        _ = d.handle(.restStarted(id: "r1", duration: 120, heavy: false))
        _ = d.handle(.pauseChanged(true))
        t.seconds += 16
        XCTAssertNil(d.handle(.restPulse))
        _ = d.handle(.pauseChanged(false))
        t.seconds += 200
        _ = d.handle(.restStarted(id: "r2", duration: 120, heavy: false))
        t.seconds += 16
        XCTAssertEqual(d.handle(.restPulse)?.line.scenario, .ambient)
    }

    func testCareDaysSayOnlyCareLines() throws {
        // A short night: neither kind (only care lines speak in the workout).
        let t = Timebox()
        var d = make(try pack(), t, talk: .chatty)
        _ = d.handle(.sleepKnown(hours: 4))
        start(&d, t)
        XCTAssertTrue(set(&d, t, id: "s1", squat, ordinal: 1).isEmpty)
        _ = d.handle(.restStarted(id: "r1", duration: 120, heavy: false))
        t.seconds += 16
        XCTAssertNil(d.handle(.restPulse))
        // After a failed set (RPE 10): neither, until the next set is logged.
        let u = Timebox()
        var f = make(try pack(), u, talk: .chatty)
        start(&f, u)
        _ = f.handle(.setFailed)
        _ = f.handle(.presentationEnded)
        u.seconds += 60
        _ = f.handle(.restStarted(id: "r1", duration: 120, heavy: false))
        u.seconds += 16
        XCTAssertNil(f.handle(.restPulse))
        // The Rest Shield up: neither.
        let v = Timebox()
        var s = make(try pack(), v, talk: .chatty)
        start(&s, v)
        _ = s.handle(.shieldChanged(true))
        _ = s.handle(.presentationEnded)
        v.seconds += 60
        XCTAssertTrue(set(&s, v, id: "s1", squat, ordinal: 1).isEmpty)
    }

    func testNoLineTwiceInAWorkout() throws {
        let t = Timebox()
        var d = make(try pack(), t, .drill, talk: .chatty)
        start(&d, t)
        var ids: [String] = [], texts: [String] = []
        for i in 0..<9 {
            for (_, m) in set(&d, t, id: "s\(i)", i % 2 == 0 ? squat : bench, ordinal: i + 1, window: 45, seconds: 0...44) {
                ids.append(m.line.id)
                texts.append(m.text)
            }
            t.seconds += 60
        }
        XCTAssertEqual(ids.count, 18, "two lines per set (Chatty has no cap)")
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(Set(texts).count, texts.count)
    }

    // MARK: Rest chatter

    func testRestChatterIsSpokenInItsSlotWhenItEndsTwelveSecondsBeforeTheRest() throws {
        let t = Timebox()
        var d = make(try pack(ambient: [13, 13, 13]), t, talk: .chatty)
        start(&d, t)
        _ = d.handle(.restStarted(id: "r1", duration: 100, heavy: false))
        let slot = ChatterRules.restSlot.lowerBound
        t.seconds += slot - 1
        XCTAssertNil(d.handle(.restPulse), "before the slot")
        t.seconds += 1
        let m = try XCTUnwrap(d.handle(.restPulse))
        XCTAssertEqual(m.line.scenario, .ambient)
        XCTAssertEqual(m.form, .banterBox)
        XCTAssertNotNil(m.audioStem, "rest chatter is voiced now")
        XCTAssertEqual(d.state.restChatterCount, 1)
        XCTAssertEqual(d.state.voiceCount, 1, "its own count, not the events' budget")
        _ = d.handle(.presentationEnded)
        for _ in 0..<30 {
            t.seconds += 1
            XCTAssertNil(d.handle(.restPulse), "once per rest under 2 minutes")
        }

        // The slot's start in, 25 s are left; a 13 s clip would end 12 s before the end: just fits.
        t.seconds += 200
        _ = d.handle(.restStarted(id: "r2", duration: 25 + slot, heavy: false))
        t.seconds += slot
        XCTAssertNotNil(d.handle(.restPulse)?.audioStem)
        _ = d.handle(.presentationEnded)
        // A second shorter: it would end 11 s before: the words show, nothing is said.
        t.seconds += 200
        _ = d.handle(.restStarted(id: "r3", duration: 24 + slot, heavy: false))
        t.seconds += slot
        let words = try XCTUnwrap(d.handle(.restPulse))
        XCTAssertNil(words.audioStem)
        XCTAssertEqual(d.state.restChatterCount, 2)
        XCTAssertTrue(d.state.lastTalkVerdict?.hasPrefix("rest chatter") ?? false)
    }

    func testShortRestsPickFromTheShorterHalf() throws {
        let t = Timebox()
        var d = make(try pack(ambient: [5, 6, 7, 8, 11, 12, 13, 14]), t, talk: .chatty)
        start(&d, t)
        var heard: [Double] = []
        for i in 0..<4 {
            _ = d.handle(.restStarted(id: "r\(i)", duration: 89, heavy: false))
            t.seconds += 15
            if let m = d.handle(.restPulse), m.audioStem != nil { heard.append(m.line.audioSeconds ?? 0) }
            _ = d.handle(.presentationEnded)
            t.seconds += 200
        }
        XCTAssertEqual(heard.sorted(), [5, 6, 7, 8], "median 9.5 s: only the four shorter lines")
        // A 90 s rest may use any line that fits.
        _ = d.handle(.restStarted(id: "long", duration: 90, heavy: false))
        t.seconds += 15
        XCTAssertGreaterThan(try XCTUnwrap(d.handle(.restPulse)?.line.audioSeconds), 9.5)
    }

    func testRestChatterDensityAndSpacing() throws {
        func turns(_ talk: CoachSettings.Talk) throws -> [Bool] {
            let t = Timebox()
            var d = make(try pack(), t, talk: talk)
            start(&d, t)
            var said: [Bool] = []
            for i in 0..<4 {
                _ = d.handle(.restStarted(id: "r\(i)", duration: 100, heavy: false))
                t.seconds += 16
                said.append(d.handle(.restPulse) != nil)
                _ = d.handle(.presentationEnded)
                t.seconds += 200
            }
            return said
        }
        XCTAssertEqual(try turns(.normal), [true, false, true, false], "every second rest, from the first")
        XCTAssertEqual(try turns(.chatty), [true, true, true, true])
        XCTAssertEqual(try turns(.quiet), [false, false, false, false])

        // TASK-035: a key moment at the log (a record): the rest's line waits for the long gap inside its slot
        // (Chatty 25 s, Normal 35 s), then speaks.
        for (talk, at) in [(CoachSettings.Talk.chatty, 25), (.normal, 35)] {
            let t = Timebox()
            var d = make(try pack(), t, talk: talk)
            start(&d, t)
            XCTAssertNotNil(d.handle(.setLogged(logged(pr: true)))?.audioStem)
            _ = d.handle(.restStarted(id: "r1", duration: 120, heavy: false))
            var first: Int?
            for s in 15...45 where first == nil {
                t.seconds = 60 + Double(s)
                if let m = d.handle(.restPulse) {
                    XCTAssertNotNil(m.audioStem, "\(talk)")
                    first = s
                }
            }
            XCTAssertEqual(first, at, "\(talk)")
        }
        // Set talk 4 s into a set, the set logged at once, the rest's slot from 15 s: a short line before it needs
        // the short gap only (Normal 15 s), and the line comes at once.
        let t = Timebox()
        var d = make(try pack(), t)
        start(&d, t)
        _ = d.handle(.nextSetStarted)
        XCTAssertEqual(set(&d, t, id: "s1", squat, ordinal: 1, fromTap: true, seconds: 0...4).count, 1)
        _ = d.handle(.setLogged(logged()))
        _ = d.handle(.restStarted(id: "r2", duration: 120, heavy: false))
        t.seconds += 15
        XCTAssertNotNil(try XCTUnwrap(d.handle(.restPulse)).audioStem)
    }

    func testRestChatterCapByCoachTalk() throws {
        for (talk, cap) in [(CoachSettings.Talk.normal, 12), (.chatty, 30)] {
            let t = Timebox()
            var d = make(try pack(ambient: Array(repeating: 8, count: 20)), t, talk: talk)
            start(&d, t)
            var spoken = 0, words = 0
            for i in 0..<30 {
                _ = d.handle(.restStarted(id: "r\(i)", duration: 100, heavy: false))
                t.seconds += 16
                if let m = d.handle(.restPulse) { if m.audioStem != nil { spoken += 1 } else { words += 1 } }
                _ = d.handle(.presentationEnded)
                t.seconds += 200
            }
            XCTAssertEqual(spoken, cap, "\(talk)")
            XCTAssertEqual(words, talk == .normal ? 3 : 0, "\(talk): past the cap the words show")
            XCTAssertEqual(d.state.voiceCount, 1)
            XCTAssertNotNil(d.handle(.setLogged(logged(pr: true)))?.audioStem, "the events keep their own voice")
        }
    }

    func testRestChatterWordsWhenTheVoiceIsOff() throws {
        let t = Timebox()
        var d = make(try pack(), t)
        d.settings.textOnly = true
        start(&d, t)
        _ = d.handle(.restStarted(id: "r1", duration: 120, heavy: false))
        t.seconds += 16
        let m = try XCTUnwrap(d.handle(.restPulse))
        XCTAssertNil(m.audioStem)
        XCTAssertEqual(d.state.restChatterCount, 0)
    }

    // MARK: Admin

    func testTheAdminChecksSayWhy() throws {
        let t = Timebox()
        var d = make(try pack(), t, talk: .quiet)
        let idle = d.talkChecks(rest: false)
        XCTAssertFalse(try XCTUnwrap(idle.first { $0.rule == "Coach talk" }).ok)
        XCTAssertFalse(try XCTUnwrap(idle.first { $0.rule == "Workout followed" }).ok)
        d.settings.talk = .normal
        start(&d, t)
        _ = d.handle(.restStarted(id: "r1", duration: 30, heavy: false))
        t.seconds += 16
        let rest = d.talkChecks(rest: true)
        XCTAssertTrue(try XCTUnwrap(rest.first { $0.rule == "Slot" }).ok)
        XCTAssertFalse(try XCTUnwrap(rest.first { $0.rule == "Fits before the rest ends" }).ok, "14 s left")
        XCTAssertEqual(d.chatterLines(.cue).count, 40)
        XCTAssertEqual(d.chatterLines(.hype).count, 16)
        let sample = try XCTUnwrap(d.sample("mack.any.cue.core.001"))
        XCTAssertEqual(sample.audioStem, "audio/mack/en/mack.any.cue.core.001.en")
        XCTAssertEqual(d.state.setTalkCount, 0, "a sample spends nothing")
    }
}
