// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

/// VOICE-003 (founder, 2026-11-30): every kind of situation, walked the way the app drives the coach (`Stage`: the
/// director, the host's queue, the screen), on the synced packs with their real clip lengths and the clips actually on
/// disk. Each one checks: nothing cut (but by the user's own stops), never two lines at once, the breathers kept
/// (3 s, 1 s for urgent lines), the screen always on the line being heard, stale lines dropped, the right line
/// eventually heard, no backlog. `VOICE003_TIMELINE` prints a readable timeline of a few of them.
final class ScenarioTests: XCTestCase {
    static let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func stage(_ coach: Coach = .mack, tier: Tier = .chill, language: Language = .en, address: Address = .neutral,
               talk: CoachSettings.Talk = .normal, seed: UInt64 = 5) throws -> Stage {
        let content = Self.ios.appendingPathComponent("App/Resources/Content")
        let packs = Self.ios.appendingPathComponent("App/Resources/VoicePacks")
        guard let raw = try? Data(contentsOf: content.appendingPathComponent("line-packs/season1-\(coach.rawValue).json"))
        else { throw XCTSkip("no synced packs") }
        let fm = FileManager.default
        return Stage(try LinePack.load(raw), coach: coach, tier: tier, language: language, address: address, talk: talk,
                     seed: seed) { stem in
            let parts = stem.split(separator: "/").map(String.init)
            guard parts.count == 4 else { return false }
            return fm.fileExists(atPath: packs.appendingPathComponent("\(parts[1])-\(parts[2])/\(parts[3])").path)
                || fm.fileExists(atPath: content.appendingPathComponent("starter/\(parts[1])/\(parts[2])/\(parts[3])").path)
        }
    }

    let squat = Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla", cue: .squat)
    let bench = Exercise(key: "bench_press", group: .push, en: "Bench press", es: "Press de banca", cue: .press)
    let row = Exercise(key: "cable_row", group: .pull, en: "Cable row", es: "Remo en polea", cue: .row)
    let curl = Exercise(key: "biceps_curl", group: .isolation, en: "Biceps curl", es: "Curl de bíceps", cue: .isolation)
    let tabata = Exercise(key: "tabata", group: .interval, en: "Tabata", es: "Tabata")

    // MARK: helpers (the host's loops)

    /// Set pulses once a second from `from` to `to` (the set's window starts at `start`; nil: the "next set" tap).
    func lift(_ s: Stage, _ id: String, _ move: Exercise, ordinal: Int, start: Double?, window: Double, to: Double) {
        var at = max(s.now, (start ?? s.now))
        while at < to {
            s.at(at)
            s.send(.setPulse(SetUnderWay(id: id, exercise: move, ordinal: ordinal,
                                         start: start.map { s.t.start.addingTimeInterval($0) }, window: window)))
            at += 1
        }
        s.at(to)
    }

    /// Rest pulses once a second to `to`.
    func resting(_ s: Stage, to: Double) {
        var at = s.now + 1
        while at < to {
            s.at(at)
            s.send(.restPulse)
            at += 1
        }
        s.at(to)
    }

    func log(_ s: Stage, _ move: Exercise, done: Int, of total: Int = 12, pr: Bool = false, rest: Double? = 90,
             window: Double = 40, note: String? = nil) {
        var set = LoggedSet(exercise: move, kg: 60, reps: 8)
        set.completedSets = done
        set.plannedSets = total
        set.targetReps = 8
        set.personalRecord = pr
        s.send(.setLogged(set), note: note ?? "user logs set \(done)" + (pr ? " (a record)" : ""))
        if let rest {
            s.send(.restStarted(id: "r\(done)", duration: rest, heavy: false))
            _ = s.d.handle(.liftingWindow(window))
        }
    }

    /// Advances until a clip is on air (or `limit`); returns whether one is.
    @discardableResult
    func untilSpeaking(_ s: Stage, limit: Double, pulse: (() -> Void)? = nil) -> Bool {
        while !s.speaking && s.now < limit {
            s.at(s.now + 0.25)
            pulse?()
        }
        return s.speaking
    }

    func heard(_ s: Stage, _ scenario: Scenario) -> [Stage.Heard] { s.heard.filter { $0.moment.line.scenario == scenario } }

    func timeline(_ title: String, _ s: Stage) {
        print("VOICE003_TIMELINE \(title)\n" + s.log.joined(separator: "\n") + "\nVOICE003_TIMELINE end")
    }

    // MARK: start, warm-up, sets

    /// START's opener; the first exercise's opener (its own lines unrecorded: the squat group's) queued behind it;
    /// the warm-up set logged while the set talk plays; the warm-up line; a record logged while the exercise's
    /// opener still plays (ending the set early); the last sets.
    func testStartWarmUpFirstSetAndLogsWhileALinePlays() throws {
        for (language, address) in [(Language.en, Address.neutral), (.es, .neutral), (.es, .male), (.es, .female)] {
            let s = try stage(language: language, address: address)
            s.send(.workoutStarted(id: "w"), note: "user starts the workout")
            s.at(2)
            s.send(.exercisePreview(squat), note: "the logger shows the back squat")
            // The warm-up set: the set talk comes 4–16 s in; the user logs while it plays.
            lift(s, "s1", squat, ordinal: 1, start: 20, window: 40, to: 26)
            untilSpeaking(s, limit: 36) { self.s1Pulse(s) }
            log(s, squat, done: 1, rest: nil, note: "user logs the warm-up set while the coach talks")
            s.send(.warmupCompleted)
            s.send(.restStarted(id: "r1", duration: 90, heavy: false))
            _ = s.d.handle(.liftingWindow(40))
            resting(s, to: s.now + 90)
            s.send(.restEnded)
            // Set 2: logged after 8 s (ended early) while the line before still plays, a record and the last sets.
            lift(s, "s2", squat, ordinal: 2, start: s.now, window: 40, to: s.now + 8)
            log(s, squat, done: 10, pr: true, rest: 60, note: "user ends the set early: a record, the last sets")
            resting(s, to: s.now + 60)
            s.at(s.now + 20)
            let label = "\(language) \(address)"
            s.assertNatural(label)
            XCTAssertEqual(s.heard.first?.moment.line.scenario.isKeyMoment, true, label)
            let opener = try XCTUnwrap(heard(s, .exercise).first, "\(label): the squat's opener heard")
            XCTAssertEqual(opener.moment.line.group, .squat, label)
            XCTAssertGreaterThanOrEqual(opener.start, s.heard[0].end + ChatterRules.urgentBreather - 0.001, label)
            XCTAssertFalse(heard(s, .record).isEmpty, "\(label): the record is heard")
            if address != .neutral {
                for clip in s.heard where clip.moment.line.text.es.male != nil {
                    XCTAssertTrue(clip.moment.audioStem?.hasSuffix(".\(address.rawValue)") ?? false, "\(label): \(clip.moment.line.id)")
                }
            }
            if language == .en && address == .neutral { timeline("start, warm-up, first sets (Mack, English)", s) }
        }
    }

    private func s1Pulse(_ s: Stage) {
        s.send(.setPulse(SetUnderWay(id: "s1", exercise: squat, ordinal: 1, start: s.t.start.addingTimeInterval(20), window: 40)))
    }

    // MARK: rests

    /// Long rest chatter early in the rest, then the user skips the rest at a quarter, half, nine tenths: the line
    /// playing finishes, the chatter that would have come is not said, the new set's talk waits for the end and its
    /// breather. A rest that ends while nothing plays: the call on time.
    func testRestChatterThenTheUserSkipsTheRest() throws {
        for skip in [0.25, 0.5, 0.9] {
            let s = try stage(.roxie, talk: .chatty)
            s.send(.workoutStarted(id: "w"))
            s.at(10)
            s.send(.exercisePreview(squat))
            lift(s, "s1", squat, ordinal: 1, start: 30, window: 40, to: 68)
            log(s, squat, done: 1)
            let restStart = s.now
            resting(s, to: restStart + 90 * skip)
            let skippedAt = s.now
            let playing = s.speaking
            s.send(.nextSetStarted, note: "user skips the rest (\(Int(skip * 100)) %)" + (playing ? " while the coach talks" : ""))
            lift(s, "s2", squat, ordinal: 2, start: nil, window: 40, to: s.now + 38)
            log(s, squat, done: 2)
            resting(s, to: s.now + 90)
            let restEnd = s.now
            s.send(.restEnded, note: "the rest ends on its own")
            s.at(s.now + 15)
            s.assertNatural("skip \(skip)")
            let chatter = heard(s, .ambient).filter { $0.start < skippedAt }
            XCTAssertFalse(chatter.isEmpty, "skip \(skip): early rest chatter heard")
            XCTAssertTrue(chatter.allSatisfy { $0.start < restStart + 20 }, "skip \(skip): chatter early in the rest")
            XCTAssertTrue(s.dropped.allSatisfy { $0.why != "queue full" }, "skip \(skip): no backlog")
            if let call = heard(s, .cry).last { XCTAssertLessThanOrEqual(call.start - restEnd, ChatterRules.callWait + 0.001) }
            if skip == 0.25 { timeline("rest chatter, the user skips the rest at 25 % (Roxie, Chatty)", s) }
        }
    }

    /// −15 s mid-line (the rest now ends while the line plays): the line finishes; the call waits for it and its
    /// breather if that is within its moment, else it is not said; +15 s: nothing changes but the time.
    func testMinusAndPlusFifteenSecondsMidLine() throws {
        for change in [-15.0, 15.0] {
            let s = try stage(talk: .chatty)
            s.send(.workoutStarted(id: "w"))
            s.at(10)
            lift(s, "s1", squat, ordinal: 1, start: 12, window: 40, to: 50)
            log(s, squat, done: 1, rest: 30)
            let restStart = s.now
            XCTAssertTrue(untilSpeaking(s, limit: restStart + 12) { s.send(.restPulse) }, "\(change): chatter early in the rest")
            let end = restStart + 30 + change
            s.send(.restDeadlineChanged(s.t.start.addingTimeInterval(end)), note: "user taps \(change > 0 ? "+15" : "−15") s mid-line")
            resting(s, to: end)
            s.send(.restEnded)
            s.at(s.now + 15)
            s.assertNatural("\(change)")
            XCTAssertFalse(s.heard.contains { $0.stopped })
        }
    }

    /// The rest ran out and the user does not start: the overtime lines come at 30 s, 2 min and 4 min after the set's
    /// window, on time; a line asked for just before one of them is short enough to end before it (or words only).
    func testOvertimeFiresOnTime() throws {
        let s = try stage(tier: .drill, talk: .chatty)
        s.send(.workoutStarted(id: "w"))
        s.at(10)
        lift(s, "s1", squat, ordinal: 1, start: 12, window: 40, to: 50)
        log(s, squat, done: 1, rest: 30)
        resting(s, to: s.now + 30)
        s.send(.restEnded)
        let lateFrom = s.now + 40
        s.at(lateFrom + 24)
        s.send(.exerciseSwapped(row), note: "user swaps the exercise 6 s before the yellow line")
        var at = s.now
        while at < lateFrom + 250 {
            at += 1
            s.at(at)
            s.send(.restOvertimeTick)
        }
        s.assertNatural("overtime")
        for (stage, offset) in [(Scenario.over30, 30.0), (.over120, 120.0), (.over240, 240.0)] {
            if let line = s.heard.first(where: { $0.moment.line.scenario == stage }) {
                XCTAssertLessThanOrEqual(line.start - (lateFrom + offset), ChatterRules.overtimeWait, "\(stage) late")
            }
        }
        XCTAssertFalse(heard(s, .over30).isEmpty, "the yellow line heard")
    }

    // MARK: switches

    /// Settled on the squat: its first line (the squat group's). Moving on to the bench press a second into it, then
    /// swapping that for a curl: the squat's line finishes; the bench press, only glanced at, says nothing; the swap
    /// has its own words and the curl no first line on top. Tabata opens with the interval group's line.
    func testNextExerciseAndSwapMidOpener() throws {
        let s = try stage(.roxie)
        s.send(.workoutStarted(id: "w"))
        s.at(8)
        s.send(.exercisePreview(squat), note: "the logger shows the back squat")
        XCTAssertTrue(untilSpeaking(s, limit: 40) { _ = self })
        while s.speaking && heard(s, .exercise).isEmpty { s.at(s.now + 0.25) }
        s.at(s.now + 1)
        s.send(.exercisePreview(bench), note: "user moves on to the bench press mid-line")
        s.at(s.now + 1)
        s.send(.exerciseSwapped(curl), note: "and swaps it for a curl")
        s.send(.exercisePreview(curl))
        s.at(s.now + 40)
        s.assertNatural("switch")
        XCTAssertEqual(heard(s, .exercise).map { $0.moment.about?.exercise }, ["back_squat"])
        XCTAssertEqual(heard(s, .exercise).first?.moment.line.group, .squat)
        // The swap's own words would only come after the squat's line and a breather, past their moment (8 s): not
        // said. What matters: never an opener in their place.
        XCTAssertFalse(s.shown.contains { $0.moment.line.scenario == .exercise && $0.moment.about?.exercise != "back_squat" })
        XCTAssertFalse(s.heard.contains { $0.stopped })
        // Tabata: the interval group's recorded opener (no round switch reaches the coach: nothing to collide with).
        let u = try stage(.vera)
        u.send(.workoutStarted(id: "c"))
        u.at(8)
        u.send(.exercisePreview(tabata))
        u.at(40)
        u.assertNatural("tabata")
        XCTAssertEqual(heard(u, .exercise).first?.moment.line.group, .interval)
        timeline("the next exercise and a swap mid-line (Roxie)", s)
    }

    // MARK: care, the locked call

    /// A short night learnt while rest chatter plays; a failed set (RPE 10) logged while set talk plays; the Shield
    /// raised mid-workout: each care line waits for the line playing and its 1 s breather, never cutting it.
    func testCareLinesCollidingWithChatter() throws {
        let s = try stage(talk: .chatty)
        s.send(.workoutStarted(id: "w"))
        s.at(10)
        lift(s, "s1", squat, ordinal: 1, start: 12, window: 40, to: 50)
        log(s, squat, done: 1, rest: 90)
        XCTAssertTrue(untilSpeaking(s, limit: s.now + 30) { s.send(.restPulse) })
        s.send(.sleepKnown(hours: 5), note: "Health reports a short night while the coach talks")
        resting(s, to: s.now + 40)
        s.send(.nextSetStarted)
        lift(s, "s2", squat, ordinal: 2, start: nil, window: 40, to: s.now + 20)
        var failed = LoggedSet(exercise: squat, kg: 60, reps: 8)
        failed.rpe = 10
        s.send(.setLogged(failed), note: "user logs a failed set (RPE 10)")
        s.send(.setFailed)
        s.at(s.now + 20)
        s.send(.shieldChanged(true), note: "the Rest Shield goes up")
        s.at(s.now + 20)
        s.assertNatural("care")
        XCTAssertTrue(s.shown.contains { $0.moment.line.scenario == .lowSleep }, "the short-night line shown")
        XCTAssertTrue(s.shown.contains { $0.moment.line.scenario == .failure }, "the failed-set line shown")
    }

    /// The locked call at the rest's end (the bell, then the call): nothing plays at that moment (the room rule kept
    /// the rest's end clear), so it starts on time.
    func testTheLockedCallStartsOnTime() throws {
        let s = try stage(talk: .chatty)
        s.send(.workoutStarted(id: "w"))
        s.at(10)
        lift(s, "s1", squat, ordinal: 1, start: 12, window: 40, to: 50)
        log(s, squat, done: 1, rest: 45)
        resting(s, to: s.now + 45)
        s.send(.restEndCalled, note: "the screen is locked: the rest-end call")
        s.at(s.now + 10)
        s.assertNatural("locked")
        let call = try XCTUnwrap(heard(s, .cry).last)
        XCTAssertLessThanOrEqual(call.start - (s.now - 10), 0.001, "the call starts at the rest's end")
    }

    // MARK: the user's own stops, words only, the app in the background

    /// Mute and voice off mid-line stop the coach (the user's own stops); the words keep coming, in turn. Ending the
    /// workout mid-line stops it too, and the finish line follows. In the background with the workout session held
    /// the clip simply goes on (the director is not told anything: nothing to model).
    func testTheUsersOwnStopsAndWordsOnly() throws {
        for stop in ["mute", "voice off", "end workout"] {
            let s = try stage()
            s.send(.workoutStarted(id: "w"))
            s.at(1)
            XCTAssertTrue(s.speaking)
            switch stop {
            case "end workout":
                s.userStops("ends the workout mid-line (soft exit)")
                s.send(.workoutFinished(effectiveMinutes: 30), note: "the finish")
                s.at(30)
                XCTAssertFalse(heard(s, .finish).isEmpty, "the finish line heard")
            default:
                s.userStops("\(stop) mid-line")
                s.d.settings.textOnly = true
                s.at(4)
                s.send(.exercisePreview(squat), note: "the logger shows the squat (words only now)")
                s.send(.warmupCompleted)
                s.at(20)
                XCTAssertTrue(s.shown.contains { $0.moment.line.scenario == .exercise && $0.moment.audioStem == nil })
            }
            s.assertNatural(stop)
            XCTAssertEqual(s.heard.filter(\.stopped).count, 1, "\(stop): only the line playing was stopped")
            if stop == "end workout" { timeline("the workout ended mid-line", s) }
        }
    }

    // MARK: finish, results, packs

    /// The finish line, then the packs: one line at most per visit, for its most important moment, never over the
    /// line before; a queued reveal is replaced by a bigger one while it has not started; leaving the flow stops the
    /// coach and clears what waits.
    func testFinishResultsAndPackTalk() throws {
        // The usual single ordinary pack after a workout: its line, after the finish line and a breather.
        do {
            let s = try stage()
            finishWorkout(s)
            s.at(s.now + 2)
            s.reveal(.packOpened(.ordinary), note: "user opens the pack")
            s.at(s.now + 20)
            s.assertNatural("single pack")
            XCTAssertEqual(heard(s, .pack).count, 1)
        }
        // A gold pull, then a star-up to three stars while the gold line has not started: the star-up takes the slot.
        do {
            let s = try stage()
            finishWorkout(s)
            s.at(s.now + 1)
            s.reveal(.packOpened(.legendary), note: "a gold pull while the finish line plays")
            s.at(s.now + 1)
            s.reveal(.cardStarredUpTo(stars: 3), note: "a star-up to ★★★")
            s.at(s.now + 25)
            s.assertNatural("gold + star")
            XCTAssertTrue(heard(s, .gold).isEmpty)
            XCTAssertEqual(heard(s, .star).count, 1)
            XCTAssertTrue(s.dropped.contains { $0.moment.line.scenario == .gold })
            timeline("finish, a gold pull and a ★★★ star-up tapped fast (Mack)", s)
        }
        // A duplicate-heavy visit: one line.
        do {
            let s = try stage()
            finishWorkout(s)
            s.at(s.now + 15)
            for (i, result) in [PackResult.duplicate, .duplicate, .ordinary, .duplicate].enumerated() {
                s.reveal(.packOpened(result), note: "pack \(i + 1)")
                s.at(s.now + 4)
            }
            s.at(s.now + 20)
            s.assertNatural("duplicates")
            XCTAssertEqual(s.heard.filter { $0.moment.line.scenario.isReveal }.count, 1)
        }
        // The three starter packs tapped fast (no workout): one line, at the first pack.
        do {
            let s = try stage()
            for i in 0..<3 {
                s.reveal(.packOpened(.ordinary), note: "starter pack \(i + 1)")
                s.at(s.now + 1.5)
            }
            s.at(s.now + 20)
            s.assertNatural("starter packs")
            XCTAssertEqual(s.heard.filter { $0.moment.line.scenario.isReveal }.count, 1)
        }
        // Leaving during the pack talk: the line stops (soft exit), nothing more is said.
        do {
            let s = try stage()
            finishWorkout(s)
            s.at(s.now + 10)
            s.reveal(.packOpened(.duplicate), note: "a duplicate")
            XCTAssertTrue(untilSpeaking(s, limit: s.now + 10))
            s.at(s.now + 1)
            s.userStops("leaves the packs for Home (soft exit)")
            s.d.leftFlow()
            s.at(s.now + 20)
            s.assertNatural("leave")
            XCTAssertEqual(s.heard.filter(\.stopped).count, 1)
            XCTAssertTrue(s.heard.last?.stopped ?? false, "nothing after leaving")
            timeline("leaving during the pack talk", s)
        }
    }

    // MARK: browsing exercises

    /// Flipping back and forth across four exercises faster than `settle`: nothing is said. Settling on one: its
    /// first line, once, after the user stayed `settle` on it and the coach's random beat since its last line
    /// (6–10 s) passed. Coming back to an exercise already started: silence.
    func testBrowsingSettlingAndComingBack() throws {
        let moves = [squat, bench, row, curl]
        for seed in [UInt64(3), 8, 13] {
            let s = try stage(.mack, seed: seed)
            s.send(.workoutStarted(id: "w"), note: "user starts the workout")
            s.at(12)
            var at = 12.0
            for i in 0..<12 {
                s.send(.exercisePreview(moves[i % 4]), note: "user flips to \(moves[i % 4].en)")
                at += [1.0, 1.5, 2.0, 3.5][i % 4]
                s.at(at)
            }
            XCTAssertTrue(heard(s, .exercise).isEmpty, "seed \(seed): browsing says nothing")
            let arrived = s.now
            s.send(.exercisePreview(row), note: "user settles on the cable row")
            s.at(arrived + 30)
            let opener = try XCTUnwrap(heard(s, .exercise).first, "seed \(seed): one first line")
            XCTAssertEqual(heard(s, .exercise).count, 1)
            XCTAssertEqual(opener.moment.about?.exercise, "cable_row")
            XCTAssertGreaterThanOrEqual(opener.start, arrived + ChatterRules.settle - 0.001)
            let before = s.heard.filter { $0.end <= opener.start }.map(\.end).max() ?? 0
            XCTAssertGreaterThanOrEqual(opener.start - before, ChatterRules.openerBeat.lowerBound - 0.3, "seed \(seed): the beat")
            // A set of it, then away and back: silence; and an exercise already started, too.
            lift(s, "s1", row, ordinal: 1, start: s.now, window: 40, to: s.now + 38)
            log(s, row, done: 1, rest: 90)
            s.send(.exercisePreview(squat), note: "user looks at the squat")
            s.at(s.now + 2)
            s.send(.exercisePreview(row), note: "and comes back to the cable row (started)")
            s.at(s.now + 40)
            s.assertNatural("browse \(seed)")
            XCTAssertEqual(heard(s, .exercise).count, 1, "seed \(seed): coming back says nothing")
            if seed == 3 { timeline("browsing four exercises, then settling (Mack)", s) }
        }
    }

    /// A swap has its own lines (not recorded: their words); the new exercise gets no first line on top. A set that
    /// begins before an exercise's first line could come: that line is dropped, the set's talk has its turn.
    func testASwapIsNeverAnOpenerAndASetTakesTheRoom() throws {
        let s = try stage(.mack)
        s.send(.workoutStarted(id: "w"))
        s.at(15)
        s.send(.exerciseSwapped(bench), note: "user swaps in the bench press")
        s.send(.exercisePreview(bench))
        s.at(60)
        s.assertNatural("swap")
        XCTAssertTrue(heard(s, .exercise).isEmpty, "no first line after a swap")
        XCTAssertTrue(s.shown.contains { $0.moment.line.scenario == .swapped }, "the swap's own words")
        let u = try stage(.mack)
        u.send(.workoutStarted(id: "w"))
        u.at(3)
        u.send(.exercisePreview(squat), note: "the logger shows the squat")
        lift(u, "s1", squat, ordinal: 1, start: 5, window: 40, to: 43)
        u.assertNatural("set first")
        XCTAssertTrue(heard(u, .exercise).isEmpty, "the set began first: no first line")
        XCTAssertFalse(heard(u, .cue).isEmpty && heard(u, .hype).isEmpty, "the set's own talk")
    }

    private func finishWorkout(_ s: Stage) {
        s.send(.workoutStarted(id: "w"))
        s.at(20)
        s.send(.workoutFinished(effectiveMinutes: 40), note: "user finishes the workout")
    }
}
