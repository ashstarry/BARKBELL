// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

/// VOICE-003: an exercise without its own recording opens with its group's recorded line; long lines never run into
/// a timed cue, never over another clip, and leave a breather (`Timing.swift`).
final class LongLineTests: XCTestCase {
    static let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The app's synced line pack of `coach` and an installed-clip check against the synced voice packs and starter
    /// set on disk (as `VoiceLibrary` resolves a stem). Skipped when the content has not been synced.
    func shipped(_ coach: Coach) throws -> (LinePack, (String) -> Bool) {
        let content = Self.ios.appendingPathComponent("App/Resources/Content")
        let packs = Self.ios.appendingPathComponent("App/Resources/VoicePacks")
        let url = content.appendingPathComponent("line-packs/season1-\(coach.rawValue).json")
        guard let raw = try? Data(contentsOf: url) else { throw XCTSkip("no synced pack at \(url.path)") }
        let fm = FileManager.default
        let hasClip: (String) -> Bool = { stem in
            // "audio/<coach>/<lang>/<file>.m4a"
            let parts = stem.split(separator: "/").map(String.init)
            guard parts.count == 4, parts[0] == "audio" else { return false }
            return fm.fileExists(atPath: packs.appendingPathComponent("\(parts[1])-\(parts[2])/\(parts[3])").path)
                || fm.fileExists(atPath: content.appendingPathComponent("starter/\(parts[1])/\(parts[2])/\(parts[3])").path)
        }
        return (try LinePack.load(raw), hasClip)
    }

    func make(_ pack: LinePack, _ t: Timebox, coach: Coach = .mack, tier: Tier = .chill, language: Language = .en,
              address: Address = .neutral, talk: CoachSettings.Talk = .normal, seed: UInt64 = 7,
              state: DirectorState = .init(), hasClip: @escaping (String) -> Bool = { _ in true }) -> Director {
        var settings = CoachSettings()
        settings.coach = coach
        settings.tier = tier
        settings.language = language
        settings.address = address
        settings.talk = talk
        return Director(pack: pack, settings: settings, state: state, clock: { t.now }, random: Dice(seed: seed),
                        hasClip: hasClip)
    }

    // MARK: The group opener stands in for an exercise's own unrecorded lines

    /// The founder's check (REPORT-VOICE-003 checkpoint 2): the back squat's own first lines (04C) have no recording
    /// yet, its group's (`<coach>.<tier>.exercise.squat.<nnn>`, VOICE-003 P0-1) do. Switching to it plays a recorded
    /// squat line, for every coach, tier, language and Spanish address, from the clips actually synced into the app.
    func testAnExerciseWithoutItsOwnRecordingOpensWithItsGroupsRecordedLine() throws {
        let squat = Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla", cue: .squat)
        for coach in Coach.allCases {
            let (pack, hasClip) = try shipped(coach)
            let own = pack.lines.filter { $0.coach == coach && $0.scenario == .exercise && $0.exercise == "back_squat" }
            XCTAssertFalse(own.isEmpty, "\(coach)")
            XCTAssertTrue(own.allSatisfy { $0.audioSeconds == nil }, "\(coach): the back squat's own lines are recorded now; pick another example")
            for tier in Tier.allCases {
                for (language, address) in [(Language.en, Address.neutral), (.es, .neutral), (.es, .male), (.es, .female)] {
                    let t = Timebox()
                    var d = make(pack, t, coach: coach, tier: tier, language: language, address: address, hasClip: hasClip)
                    _ = d.handle(.workoutStarted(id: "w"))
                    _ = d.handle(.presentationEnded)
                    t.seconds = 30
                    let m = try XCTUnwrap(settledOpener(&d, t, squat), "\(coach) \(tier) \(language) \(address)")
                    let label = "\(coach) \(tier) \(language) \(address): \(m.line.id)"
                    XCTAssertEqual(m.line.scenario, .exercise, label)
                    XCTAssertEqual(m.line.group, .squat, label)
                    XCTAssertNil(m.line.exercise, label)
                    let stem = try XCTUnwrap(m.audioStem, label)
                    XCTAssertTrue(hasClip(stem + ".m4a"), label)
                    XCTAssertEqual(m.delay, 0, label)
                }
            }
        }
    }

    /// The bench press has a recorded line of its own for 9 of the 12 coach × tier cells (VOICE-003 P1-1): it comes
    /// first; once the last days have heard it, the recorded push lines follow; never the unrecorded own lines while
    /// one can be heard.
    func testAnExercisesOwnRecordedLineComesBeforeItsGroup() throws {
        let bench = Exercise(key: "bench_press", group: .push, en: "Bench press", es: "Press de banca", cue: .press)
        for coach in Coach.allCases {
            let (pack, hasClip) = try shipped(coach)
            for tier in Tier.allCases {
                let t = Timebox()
                var state = DirectorState()
                var heard: [CoachLine] = []
                for day in 0..<3 {
                    t.seconds = Double(day) * 86_400
                    var d = make(pack, t, coach: coach, tier: tier, state: state, hasClip: hasClip)
                    _ = d.handle(.workoutStarted(id: "w\(day)"))
                    _ = d.handle(.presentationEnded)
                    t.seconds += 30
                    let m = try XCTUnwrap(settledOpener(&d, t, bench))
                    XCTAssertNotNil(m.audioStem, "\(coach) \(tier) day \(day): \(m.line.id)")
                    heard.append(m.line)
                    _ = d.handle(.workoutFinished(effectiveMinutes: 40))
                    state = d.state
                }
                let label = "\(coach) \(tier): \(heard.map(\.id))"
                // P1-1 recorded 9 of the 12 coach × tier cells; a cell without one of its own opens with its group.
                if pack.lines.contains(where: { $0.coach == coach && $0.tier == tier && $0.exercise == "bench_press" && $0.audioSeconds != nil }) {
                    XCTAssertEqual(heard[0].exercise, "bench_press", label)
                }
                XCTAssertTrue(heard.allSatisfy { $0.audioSeconds != nil && ($0.exercise == "bench_press" || $0.group == .push) }, label)
                XCTAssertTrue(heard[1...].allSatisfy { $0.exercise == nil && $0.group == .push }, label)
                XCTAssertEqual(Set(heard.map(\.id)).count, 3, label)
            }
        }
    }

    /// Synthetic: a key moment prefers any line that can be heard (own, then group, then general); with the voice
    /// off, or nothing recorded, the exercise's own words come first as before. A recorded line of the last days
    /// beats words when nothing fresh can be heard.
    func testKeyMomentVoicePreferenceAndWordsWhenNothingCanBeHeard() throws {
        var rows: [[String: Any]] = []
        var own = row("own", .exercise); own["exercise"] = "back_squat"; rows.append(own)
        for i in 1...2 {
            var group = row("group\(i)", .exercise, seconds: 4); group["group"] = "squat"; rows.append(group)
            rows.append(row("general\(i)", .exercise, seconds: 4))
        }
        let pack = try LinePack.load(data(rows))
        let squat = Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla")
        func preview(_ d: inout Director, _ t: Timebox) -> CoachMoment? {
            _ = d.handle(.workoutStarted(id: "w\(t.seconds)"))
            t.seconds += 30
            return settledOpener(&d, t, squat)
        }
        // A workout every 11 hours (all inside the three days' history): the group's two lines, then the general
        // ones, then (everything heard in the last days) a recorded one again rather than the own line's words.
        let t = Timebox()
        var state = DirectorState()
        var heard: [String] = []
        for day in 0..<5 {
            t.seconds = Double(day) * 40_000
            var d = make(pack, t, state: state)
            let m = try XCTUnwrap(preview(&d, t))
            XCTAssertNotNil(m.audioStem, "day \(day): \(m.line.id)")
            heard.append(m.line.id)
            state = d.state
        }
        XCTAssertEqual(Set(heard[0..<2]), ["group1", "group2"], "\(heard)")
        XCTAssertEqual(Set(heard[2..<4]), ["general1", "general2"], "\(heard)")
        XCTAssertNotEqual(heard[4], "own", "\(heard)")
        // Voice off: the exercise's own words, as before.
        let u = Timebox()
        var quiet = make(pack, u)
        quiet.settings.textOnly = true
        let words = try XCTUnwrap(preview(&quiet, u))
        XCTAssertEqual(words.line.id, "own")
        XCTAssertNil(words.audioStem)
        // No clip on the device: the same.
        let v = Timebox()
        var bare = make(pack, v, hasClip: { _ in false })
        XCTAssertEqual(preview(&bare, v)?.line.id, "own")
    }

    // MARK: Fits before the next timed cue

    /// A long line is not started when the rest ends before it would (plus `cueMargin`): a shorter recorded line that
    /// fits is dealt instead; none fits: words only. A key moment and an ordinary event alike.
    func testALongLineGivesWayToAShorterOneThatEndsBeforeTheRestDoes() throws {
        var rows: [[String: Any]] = []
        for (id, seconds) in [("long", 9.0), ("short", 3.0)] {
            var line = row("ex.\(id)", .exercise, seconds: seconds); line["group"] = "squat"; rows.append(line)
            rows.append(row("sw.\(id)", .swapped, seconds: seconds))
        }
        let pack = try LinePack.load(data(rows))
        let squat = Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla")
        for seed in 0..<16 {
            for (left, expected) in [(30.0, nil), (10.0, "short"), (6.0, nil as String?)] {
                for event in [CoachEvent.exercisePreview(squat), .exerciseSwapped(squat)] {
                    let t = Timebox()
                    var d = make(pack, t, seed: UInt64(seed))
                    _ = d.handle(.workoutStarted(id: "w"))
                    _ = d.handle(.restStarted(id: "r", duration: 60, heavy: false))
                    let m: CoachMoment
                    if case .exercisePreview = event {
                        // An exercise's first line: the user arrived `settle` earlier.
                        t.seconds = 60 - left - ChatterRules.settle
                        XCTAssertNil(d.handle(event))
                        t.seconds = 60 - left
                        m = try XCTUnwrap(d.handle([]))
                    } else {
                        t.seconds = 60 - left
                        m = try XCTUnwrap(d.handle(event))
                    }
                    let label = "seed \(seed), \(left) s left, \(event): \(m.line.id)"
                    switch (left, expected) {
                    case (30, _):
                        XCTAssertNotNil(m.audioStem, label)   // either fits
                    case (_, "short"?):
                        XCTAssertTrue(m.line.id.hasSuffix(".short"), label)
                        XCTAssertNotNil(m.audioStem, label)
                    default:
                        XCTAssertNil(m.audioStem, label)       // 3 s + 5 s margin > 6 s: words only
                        XCTAssertNil(d.state.voiceEnds, label)
                    }
                    if let stem = m.audioStem, let ends = d.state.voiceEnds {
                        XCTAssertNotNil(stem)
                        XCTAssertLessThanOrEqual(ends.addingTimeInterval(ChatterRules.cueMargin).timeIntervalSince(t.start), 60.001, label)
                    }
                }
            }
        }
    }

    /// The overtime lines are timed cues too: past the rest, a long line that would run into the yellow line
    /// (30 s after the set's window) gives way to a shorter one; the yellow line itself is never held back by it.
    func testTheOvertimeLinesAreTimedCues() throws {
        var rows: [[String: Any]] = [row("y", .over30, seconds: 3)]
        for (id, seconds) in [("long", 9.0), ("short", 3.0)] {
            var line = row("ex.\(id)", .exercise, seconds: seconds); line["group"] = "squat"; rows.append(line)
        }
        let pack = try LinePack.load(data(rows))
        let squat = Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla")
        for seed in 0..<8 {
            let t = Timebox()
            var d = make(pack, t, seed: UInt64(seed))
            _ = d.handle(.workoutStarted(id: "w"))
            _ = d.handle(.restStarted(id: "r", duration: 60, heavy: false))
            _ = d.handle(.liftingWindow(40))
            t.seconds = 60
            _ = d.handle(.restEnded)
            // Yellow at 60 + 40 + 30 = 130 s; at 118 s only the 3 s line ends 5 s before it.
            t.seconds = 118 - ChatterRules.settle
            XCTAssertNil(d.handle(.exercisePreview(squat)))
            t.seconds = 118
            let m = try XCTUnwrap(d.handle([]))
            XCTAssertEqual(m.line.id, "ex.short", "seed \(seed)")
            XCTAssertNotNil(m.audioStem)
            _ = d.handle(.presentationEnded)
            t.seconds = 130
            let yellow = try XCTUnwrap(d.handle(.restOvertimeTick))
            XCTAssertEqual(yellow.line.scenario, .over30)
            XCTAssertNotNil(yellow.audioStem)
        }
    }

    // MARK: Breather

    /// After a clip, a line that is not urgent waits `breather` past its end; the rest-over call (the cue) does not.
    func testABreatherAfterAClipBeforeTheNextLineThatIsNotUrgent() throws {
        let pack = try LinePack.load(data([row("sw", .swapped, seconds: 9), row("sw2", .swapped, seconds: 9),
                                           row("cry", .cry, seconds: 2)]))
        let squat = Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla")
        let t = Timebox()
        var d = make(pack, t, talk: .chatty)
        _ = d.handle(.workoutStarted(id: "w"))
        _ = d.handle(.restStarted(id: "r", duration: 200, heavy: false))
        t.seconds = 10
        XCTAssertNotNil(d.handle(.exerciseSwapped(squat))?.audioStem)          // 10–19 s
        _ = d.handle(.presentationEnded)
        // The clip ended at 19 s: Chatty's short gap (10 s start to start) has passed, the breather holds to 22 s.
        t.seconds = 21
        XCTAssertFalse(d.longLineSpacingOK(at: t.now, chatter: false))
        XCTAssertFalse(d.shortLineSpacingOK(at: t.now))
        t.seconds = 22
        XCTAssertTrue(d.shortLineSpacingOK(at: t.now))
        XCTAssertEqual(ChatterRules.breather, 3)
        // The rest-over call: a line asked for in the rest ended in time for it, so the call is said.
        let u = Timebox()
        var c = make(pack, u, talk: .chatty)
        _ = c.handle(.workoutStarted(id: "w"))
        _ = c.handle(.restStarted(id: "r", duration: 30, heavy: false))
        u.seconds = 5
        XCTAssertNotNil(c.handle(.exerciseSwapped(squat))?.audioStem)          // 5–14 s, ends 16 s before the rest
        _ = c.handle(.presentationEnded)
        u.seconds = 30
        let call = try XCTUnwrap(c.handle(.restEnded))
        XCTAssertEqual(call.line.scenario, .cry)
        XCTAssertNotNil(call.audioStem)
    }

    // MARK: Reveal lines

    /// The ordinary-pack and duplicate recordings (VOICE-003 P0-3) are heard when the pack is opened soon after the
    /// finish line: queued behind it (never over it) and said `breather` after its end, not held back 45 s.
    func testAPackOpenedSoonAfterTheFinishLineIsSpoken() throws {
        let pack = try LinePack.load(data([row("fin", .finish, seconds: 6), row("p", .pack, seconds: 5),
                                           row("dup", .duplicate, seconds: 5)]))
        for gap in [4.0, 10.0, 20.0] {
            for event in [CoachEvent.packOpened(.ordinary), .packOpened(.duplicate)] {
                let t = Timebox()
                var d = make(pack, t)
                _ = d.handle(.workoutStarted(id: "w"))
                t.seconds = 1800
                XCTAssertNotNil(d.handle(.workoutFinished(effectiveMinutes: 30))?.audioStem)   // 1800–1806 s
                _ = d.handle(.presentationEnded)
                t.seconds += gap
                let m = try XCTUnwrap(d.handle(event))
                XCTAssertNotNil(m.audioStem, "\(event) \(gap) s after the finish line")
                XCTAssertEqual(m.delay, max(0, 1809 - t.seconds), accuracy: 0.001)
            }
        }
    }

    // MARK: The queue and the pack rule (pure)

    /// `VoiceQueue`: timed and care lines first, then key moments, events, chatter (first come within a rank); at most
    /// `queueCapacity` waiting (the lowest ranked goes); nothing starts while a clip plays; the breather after it
    /// (3 s, 1 s for urgent); a stale line is dropped at its turn; the screen shows the line started.
    func testTheVoiceQueue() throws {
        let pack = try LinePack.load(data([row("ev", .warmup, seconds: 4), row("key", .record, seconds: 4),
                                           row("call", .cry, seconds: 2), row("chat", .ambient, seconds: 8)]))
        func moment(_ id: String) -> CoachMoment {
            let line = pack.lines.first { $0.id == id }!
            return CoachMoment(line: line, text: id, form: .banner, priority: line.scenario.priority, audioStem: id,
                               duckAudio: true, dismissal: .automatic, staging: nil, redOvertime: false, voiceVolume: 1,
                               urgent: line.scenario.isUrgent)
        }
        let t0 = Date(timeIntervalSince1970: 0)
        var q = VoiceQueue<Int>()
        XCTAssertTrue(q.add(moment("ev"), 1).isEmpty)
        XCTAssertTrue(q.add(moment("key"), 2).isEmpty)
        let gone = q.add(moment("call"), 3)
        XCTAssertEqual(q.waiting.map(\.moment.line.id), ["call", "key"], "the timed call first, then the key moment")
        XCTAssertEqual(gone.map(\.moment.line.id), ["ev"], "over capacity: the lowest ranked goes")
        // Speaking: nothing starts.
        XCTAssertNil(q.next(at: t0, speaking: true) { _ in true }.start)
        q.finished(at: t0)
        XCTAssertNil(q.next(at: t0.addingTimeInterval(0.5), speaking: false) { _ in true }.start, "the urgent breather")
        let call = q.next(at: t0.addingTimeInterval(1), speaking: false) { _ in true }
        XCTAssertEqual(call.start?.moment.line.id, "call")
        XCTAssertEqual(q.onScreen?.line.id, "call", "the screen shows the line started")
        q.finished(at: t0.addingTimeInterval(3))
        // The key moment went stale meanwhile: dropped at its turn.
        let stale = q.next(at: t0.addingTimeInterval(10), speaking: false) { $0.moment.line.id != "key" }
        XCTAssertNil(stale.start)
        XCTAssertEqual(stale.dropped.map(\.moment.line.id), ["key"])
        // A non-urgent line: 3 s after the last clip.
        q.add(moment("chat"), 4)
        q.finished(at: t0.addingTimeInterval(20))
        XCTAssertNil(q.next(at: t0.addingTimeInterval(22.9), speaking: false) { _ in true }.start)
        XCTAssertEqual(q.next(at: t0.addingTimeInterval(23), speaking: false) { _ in true }.start?.moment.line.id, "chat")
        // The user's stop clears what waits.
        q.add(moment("ev"), 5)
        XCTAssertEqual(q.flush().count, 1)
        XCTAssertTrue(q.waiting.isEmpty)
    }

    /// The pack flow: one line per visit, for its most important moment; a bigger one replaces a line not started.
    func testTheRevealRule() {
        // A single ordinary pack: its line.
        XCTAssertTrue(RevealRule.speaks(.ordinary, said: nil, started: false, pack: 1))
        // Three starter packs tapped fast: the first only.
        XCTAssertFalse(RevealRule.speaks(.ordinary, said: .ordinary, started: false, pack: 2))
        XCTAssertFalse(RevealRule.speaks(.ordinary, said: nil, started: false, pack: 3), "an ordinary pack after the first")
        // A gold pack, then a star-up to ★★★: the star-up takes the slot while the gold line has not started; once a
        // line has started, the rest of the visit is silent.
        XCTAssertTrue(RevealRule.speaks(.gold, said: nil, started: false, pack: 1))
        XCTAssertTrue(RevealRule.speaks(.starThree, said: .gold, started: false, pack: 0))
        XCTAssertFalse(RevealRule.speaks(.starThree, said: .gold, started: true, pack: 0))
        XCTAssertFalse(RevealRule.speaks(.starTwo, said: .gold, started: false, pack: 0), "a smaller moment never")
        // A duplicate-heavy visit: one line.
        XCTAssertTrue(RevealRule.speaks(.duplicate, said: nil, started: false, pack: 1))
        XCTAssertFalse(RevealRule.speaks(.duplicate, said: .duplicate, started: false, pack: 2))
        XCTAssertFalse(RevealRule.speaks(.ordinary, said: .duplicate, started: true, pack: 3))
        XCTAssertTrue(RevealMoment.ordinary < .duplicate && RevealMoment.duplicate < .starTwo && RevealMoment.starTwo < .gold
                      && RevealMoment.gold < .starThree)
    }

    /// A recorded swap line is said; the swapped-in exercise's first line never follows it. The queue drops an
    /// exercise's first line rather than keep it behind another line.
    func testSwapLinesAndTheOpenerGivingWay() throws {
        var group = row("group", .exercise, seconds: 4); group["group"] = "push"
        let pack = try LinePack.load(data([group, row("swap", .swapped, seconds: 3), row("cue", .hype, seconds: 2)]))
        let t = Timebox()
        var d = make(pack, t)
        _ = d.handle(.workoutStarted(id: "w"))
        t.seconds = 20
        let bench = Exercise(key: "bench_press", group: .push, en: "Bench press", es: "Press de banca")
        let swap = try XCTUnwrap(d.handle(.exerciseSwapped(bench)))
        XCTAssertEqual(swap.line.id, "swap")
        XCTAssertNotNil(swap.audioStem)
        XCTAssertNil(d.handle(.exercisePreview(bench)))
        for second in 21...60 {
            t.seconds = Double(second)
            XCTAssertNil(d.handle([]), "no first line after the swap")
        }
        // The queue: a first line never waits behind another, and gives way to one that comes.
        let opener = CoachMoment(line: pack.lines[0], text: "o", form: .banterBox, priority: .preSet, audioStem: "o",
                                 duckAudio: true, dismissal: .automatic, staging: nil, redOvertime: false, voiceVolume: 1)
        let cue = CoachMoment(line: pack.lines[2], text: "c", form: .banterBox, priority: .chatter, audioStem: "c",
                              duckAudio: true, dismissal: .automatic, staging: nil, redOvertime: false, voiceVolume: 1)
        var q = VoiceQueue<Int>()
        q.add(opener, 1)
        XCTAssertEqual(q.add(cue, 2).map(\.moment.text), ["o"])
        XCTAssertEqual(q.add(opener, 3).map(\.moment.text), ["o"])
        XCTAssertEqual(q.waiting.map(\.moment.text), ["c"])
    }

    /// The "next set" tap begins the set: an exercise's first line still waiting is dropped, not said mid-set (the
    /// 60-minute session adapter found it said mid-set when the set began without a set pulse).
    func testTheNextSetTapDropsAWaitingOpener() throws {
        var group = row("group", .exercise, seconds: 4); group["group"] = "squat"
        let pack = try LinePack.load(data([group]))
        let t = Timebox()
        var d = make(pack, t)
        _ = d.handle(.workoutStarted(id: "w"))
        t.seconds = 20
        XCTAssertNil(d.handle(.exercisePreview(exercise)))
        t.seconds = 23
        XCTAssertNil(d.handle(.nextSetStarted))
        XCTAssertFalse(d.openerPending)
        for second in 24...60 {
            t.seconds = Double(second)
            XCTAssertNil(d.handle(.exercisePreview(exercise)))
        }
    }
}
