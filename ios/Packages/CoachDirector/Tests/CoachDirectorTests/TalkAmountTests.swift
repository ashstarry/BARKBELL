// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

/// TASK-035 (the owner's table, `docs/15` "话量 v2"): how much the coach says follows Coach talk only; the key moments
/// are always spoken; never two clips at once. The last tests simulate one typical workout per level.
final class TalkAmountTests: XCTestCase {
    let squat = Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla", cue: .squat)

    /// Every key moment with a clip, the rest-over call, rest chatter, set talk and one ordinary event (a short set),
    /// the same lines and lengths for every tier.
    func pack(keySeconds: Double = 3, ambient: [Double] = [6, 7, 8, 9, 10, 11, 12, 13]) throws -> LinePack {
        var rows: [[String: Any]] = []
        for tier in Tier.allCases {
            let keys: [Scenario] = [.start, .dawn, .lunch, .rush, .night, .weekday, .rested, .exercise, .record,
                                    .over30, .over120, .lastTwo, .finish]
            for key in keys { rows += (0..<8).map { row("\(tier).\(key.rawValue.lowercased()).\($0)", key, tier, seconds: keySeconds) } }
            rows += (0..<24).map { row("\(tier).cry.\($0)", .cry, tier, seconds: 2) }
            rows += (0..<8).map { row("\(tier).shortset.\($0)", .shortSet, tier, seconds: 4) }
            rows += (0..<8).map { row("\(tier).half.\($0)", .half, tier, seconds: 4) }
            rows += (0..<4).map { row("\(tier).failure.\($0)", .failure, tier, seconds: 3) }
            for (i, seconds) in ambient.enumerated() {
                var line = row("mack.\(tier).ambient.\(i)", .ambient, tier, seconds: seconds)
                line["register"] = "observer"
                line["cooldown"] = "ambient"
                rows.append(line)
            }
            rows += (0..<16).map { i -> [String: Any] in
                var line = row("mack.\(tier).hype.\(i)", .hype, tier, seconds: 2)
                line["register"] = "warning"
                return line
            }
        }
        for family in CueFamily.allCases {
            for i in 0..<5 {
                var line = row("mack.any.cue.\(family.rawValue).00\(i)", .cue, .chill, seconds: 2)
                line["tags"] = ["reviewed", "shareDown"]
                line["register"] = "warning"
                rows.append(line)
            }
        }
        return try LinePack.load(data(rows))
    }

    func make(_ pack: LinePack, _ t: Timebox, _ tier: Tier = .chill, talk: CoachSettings.Talk) -> Director {
        var settings = CoachSettings()
        settings.tier = tier
        settings.talk = talk
        return Director(pack: pack, settings: settings, clock: { t.now }, random: Dice(seed: 11))
    }

    // MARK: Key moments

    /// At every level, Quiet included: START's opener, an exercise's first line while lifting, a record seconds
    /// after it, the last sets, yellow and red, the finish: all spoken, none refused for a budget or the spacing.
    func testKeyMomentsAreAlwaysSpokenAtEveryLevel() throws {
        for talk in CoachSettings.Talk.allCases {
            let t = Timebox()
            var d = make(try pack(keySeconds: 2), t, talk: talk)
            var heard: [Scenario] = []
            func take(_ m: CoachMoment?, _ file: StaticString = #filePath, _ line: UInt = #line) {
                guard let m else { return XCTFail("\(talk): no moment", file: file, line: line) }
                XCTAssertNotNil(m.audioStem, "\(talk) \(m.line.scenario)", file: file, line: line)
                heard.append(m.line.scenario)
            }
            take(d.handle(.workoutStarted(id: "w")))
            t.seconds = 3
            _ = d.handle(.restStarted(id: "r0", duration: 1, heavy: false))
            t.seconds = 4.5
            _ = d.handle(.restEnded)
            // Lifting: the first line of the next exercise is still said.
            t.seconds = 7
            take(settledOpener(&d, t, squat))
            let base = t.seconds
            t.seconds = base + 3
            var set = LoggedSet(exercise: squat, kg: 60, reps: 8)
            set.personalRecord = true
            take(d.handle(.setLogged(set)))
            t.seconds = base + 6
            var two = LoggedSet(exercise: squat, kg: 60, reps: 8)
            two.completedSets = 4
            two.plannedSets = 6
            take(d.handle(.setLogged(two)))
            // The rest runs out and the next set's time too: yellow (30 s in), then red (2 min).
            _ = d.handle(.restStarted(id: "r1", duration: 10, heavy: false))
            _ = d.handle(.liftingWindow(20))
            t.seconds = base + 6 + 10 + 20 + 30
            take(d.handle(.restOvertimeTick))
            t.seconds = base + 6 + 10 + 20 + 120
            take(d.handle(.restOvertimeTick))
            t.seconds += 2.5
            _ = d.handle(.setLogged(LoggedSet(exercise: squat, kg: 60, reps: 8)))
            t.seconds += 1
            take(d.handle(.workoutFinished(effectiveMinutes: 30)))
            XCTAssertEqual(heard, [heard[0], .exercise, .record, .lastTwo, .over30, .over120, .finish], "\(talk)")
            XCTAssertTrue(heard[0].isKeyMoment)
        }
    }

    /// VOICE-003: never two clips at once and nothing cut: a key moment that comes while a line plays is queued
    /// behind it, `urgentBreather` after its end, and spoken then. A chatter clip playing is waited for as well (it
    /// is never cut); an exercise's first line waits for the user to settle and for its beat after the last line.
    func testAKeyMomentWaitsForAClipStillPlaying() throws {
        let t = Timebox()
        var d = make(try pack(keySeconds: 5), t, talk: .normal)
        let opener = try XCTUnwrap(d.handle(.workoutStarted(id: "w")))
        XCTAssertNotNil(opener.audioStem)
        XCTAssertEqual(opener.delay, 0)
        t.seconds = 1
        // A record a second later: after the opener's clip (4 s on) and the urgent breather (1 s).
        let record = try XCTUnwrap(d.handle(.setLogged(logged(pr: true))))
        XCTAssertNotNil(record.audioStem)
        XCTAssertTrue(record.urgent)
        XCTAssertEqual(record.delay, 4 + ChatterRules.urgentBreather, accuracy: 0.001)
        XCTAssertEqual(d.state.voiceEnds?.timeIntervalSince(t.start), 11, "it ends 5 s after it starts at 6 s")

        // A chatter clip playing is waited for, never cut; the exercise's first line comes its beat after it.
        let u = Timebox()
        var c = make(try pack(keySeconds: 2, ambient: [13]), u, talk: .chatty)
        _ = c.handle(.workoutStarted(id: "w"))
        _ = c.handle(.presentationEnded)
        u.seconds = 100
        _ = c.handle(.restStarted(id: "r", duration: 120, heavy: false))
        XCTAssertNil(c.handle(.exercisePreview(squat)), "arriving says nothing")
        u.seconds = 105
        XCTAssertNotNil(c.handle(.restPulse)?.audioStem)                 // 105–118 s
        var first: Double?
        for second in 106...140 {
            u.seconds = Double(second)
            if let m = c.handle([]), m.line.scenario == .exercise { first = u.seconds; XCTAssertEqual(m.delay, 0); break }
        }
        let at = try XCTUnwrap(first)
        XCTAssertGreaterThanOrEqual(at, 118 + ChatterRules.openerBeat.lowerBound)
        XCTAssertLessThanOrEqual(at, 118 + ChatterRules.openerBeat.upperBound + 1)
    }

    // MARK: The rest

    /// Chatty: in a rest of 2 minutes or more, one more line around its middle, from the shorter half of the lines,
    /// ending 12 s before the rest; not in a shorter rest, not on Normal.
    func testChattySaysASecondShorterLineInLongRests() throws {
        func lines(_ talk: CoachSettings.Talk, rest: TimeInterval) throws -> [(Int, Double)] {
            let t = Timebox()
            var d = make(try pack(), t, talk: talk)
            _ = d.handle(.workoutStarted(id: "w"))
            _ = d.handle(.presentationEnded)
            t.seconds = 100
            _ = d.handle(.restStarted(id: "r1", duration: rest, heavy: false))
            var said: [(Int, Double)] = []
            for s in 15..<Int(rest) {
                t.seconds = 100 + Double(s)
                if let m = d.handle(.restPulse), let stem = m.audioStem {
                    XCTAssertFalse(stem.isEmpty)
                    said.append((s, m.line.audioSeconds ?? 0))
                    _ = d.handle(.presentationEnded)
                }
            }
            return said
        }
        let long = try lines(.chatty, rest: 120)
        XCTAssertEqual(long.map(\.0), [15, 60])
        XCTAssertLessThanOrEqual(long[1].1, 9.5, "the shorter half (median 9.5 s)")
        XCTAssertLessThanOrEqual(60 + long[1].1, 120 - ChatterRules.restMargin)
        XCTAssertEqual(try lines(.chatty, rest: 119).count, 1)
        // After a key moment at the log (a record), the first line waits 25 s; the second still comes, 25 s after it.
        let t = Timebox()
        var d = make(try pack(), t, talk: .chatty)
        _ = d.handle(.workoutStarted(id: "w"))
        _ = d.handle(.presentationEnded)
        t.seconds = 100
        XCTAssertNotNil(d.handle(.setLogged(logged(pr: true)))?.audioStem)
        _ = d.handle(.restStarted(id: "r1", duration: 120, heavy: false))
        var at: [Int] = []
        for s in 15..<120 {
            t.seconds = 100 + Double(s)
            if let m = d.handle(.restPulse), m.audioStem != nil { at.append(s); _ = d.handle(.presentationEnded) }
        }
        XCTAssertEqual(at, [25, 60])
        XCTAssertEqual(try lines(.normal, rest: 180).count, 1)
        XCTAssertEqual(try lines(.quiet, rest: 180).count, 0)
    }

    // MARK: Quiet

    /// Quiet: the key moments and the rest-over call (one in three) only; the other events show their words.
    func testQuietSpeaksOnlyKeyMomentsAndTheCall() throws {
        let t = Timebox()
        var d = make(try pack(), t, talk: .quiet)
        _ = d.handle(.workoutStarted(id: "w"))
        t.seconds = 100
        var short = logged()
        short.targetReps = 10
        short.rir = 4
        let m = try XCTUnwrap(d.handle(.setLogged(short)))
        XCTAssertEqual(m.line.scenario, .shortSet)
        XCTAssertNil(m.audioStem)
        XCTAssertEqual(ChatterRules.careGap, 45)
        // A care line keeps its own rule: spoken.
        t.seconds = 200
        XCTAssertNotNil(d.handle(.setFailed)?.audioStem)
    }

    // MARK: A typical workout

    struct Clip { let scenario: Scenario; let kind: String; let start: Double; let end: Double }

    /// One typical workout: 5 exercises × 4 sets, 40 s sets, 90 s rests, records on the last set of the 2nd and 4th
    /// exercises. The host's side as the app does it: a rest pulse every second from 15 s, a set pulse every second
    /// of the set, balloons leave after `max(6, clip)`, full-screen lines stay until replaced or the next log.
    static let typicalMoves = [
        Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla", cue: .squat),
        Exercise(key: "bench_press", group: .push, en: "Bench press", es: "Press de banca", cue: .press),
        Exercise(key: "cable_row", group: .pull, en: "Cable row", es: "Remo en polea", cue: .row),
        Exercise(key: "shoulder_press", group: .push, en: "Shoulder press", es: "Press de hombro", cue: .overhead),
        Exercise(key: "biceps_curl", group: .isolation, en: "Biceps curl", es: "Curl de bíceps", cue: .isolation),
    ]

    /// One simulated workout as the app runs it (`Stage`: the director, the host's queue, the screen).
    struct Run {
        var clips: [Clip]
        var words: [String: Int]
        let stage: Stage
        /// Every rest: when it began, when it ended (its time, or the user's "next set" tap), its planned end.
        var rests: [(start: Double, end: Double, planned: Double)]
    }

    /// VOICE-003: `rest` is every rest's length, `previewAt` how far into the last set's rest the logger shows the next
    /// exercise, `firstPreviewAt` when it shows the first one after START. A user who skips rests taps "next set"
    /// at `restSkip` of each rest (nil: waits for the bell); one who ends sets early logs at `setEnd` of the window.
    func simulate(_ pack: LinePack, tier: Tier, talk: CoachSettings.Talk, seed: UInt64 = 11, coach: Coach = .mack,
                  language: Language = .en, rest: TimeInterval = 90, previewAt: Double = 0.5, firstPreviewAt: Double = 0.5,
                  moves: [Exercise] = TalkAmountTests.typicalMoves, restSkip: Double? = nil, setEnd: Double = 1,
                  firstSetAt: Double = 40) -> Run {
        let stage = Stage(pack, coach: coach, tier: tier, language: language, talk: talk, seed: seed)
        let t = stage.t
        let window: TimeInterval = 40
        var rests: [(start: Double, end: Double, planned: Double)] = []
        var sets: [(start: Double, end: Double)] = []
        func finish() -> Run {
            var clips: [Clip] = [], words: [String: Int] = [:]
            func kind(_ m: CoachMoment, at: Double) -> String {
                switch m.line.scenario {
                case .ambient:
                    let r = rests.last { at >= $0.start - 0.01 }
                    return r.map { at >= $0.start + ($0.planned - $0.start) / 2 - 1 } ?? false ? "second rest line" : "rest chatter"
                case .hype, .cue:
                    let s = sets.last { at >= $0.start - 0.01 }
                    return s.map { at - $0.start >= window * ChatterRules.midFraction } ?? false ? "middle hype" : "set talk"
                case .cry: return "rest-over call"
                case let s where s.isKeyMoment:
                    return "key: \(s == .exercise ? "exercise" : s == .record ? "record" : s == .lastTwo ? "last sets" : [.finish, .shortFinish, .longFinish].contains(s) ? "finish" : s.isOvertimeStage ? "yellow/red" : "opener")"
                case let s where s.priority == .care: return "care"
                default: return "other events"
                }
            }
            for shown in stage.shown {
                if let clip = stage.heard.first(where: { $0.start == shown.at && $0.moment.line.id == shown.moment.line.id }) {
                    clips.append(Clip(scenario: clip.moment.line.scenario, kind: kind(clip.moment, at: clip.start), start: clip.start, end: clip.end))
                } else {
                    words[kind(shown.moment, at: shown.at), default: 0] += 1
                }
            }
            return Run(clips: clips, words: words, stage: stage, rests: rests)
        }
        stage.send(.workoutStarted(id: "typical"))
        stage.at(firstPreviewAt)
        stage.send(.exercisePreview(moves[0]))
        var setStart = firstSetAt, tapped = false
        var done = 0
        for (e, move) in moves.enumerated() {
            for k in 1...4 {
                let id = "\(move.key).\(k)"
                let logAt = setStart + max(4, (window - 2) * setEnd)
                var s = setStart
                while s < logAt {
                    stage.at(s)
                    stage.send(.setPulse(SetUnderWay(id: id, exercise: move, ordinal: k,
                                                     start: tapped ? nil : t.start.addingTimeInterval(setStart), window: window)))
                    s += 1
                }
                stage.at(logAt)
                sets.append((setStart, logAt))
                done += 1
                var set = LoggedSet(exercise: move, kg: 60, reps: 8)
                set.completedSets = done
                set.plannedSets = 20
                set.targetReps = 8
                set.personalRecord = k == 4 && (e == 1 || e == 3)
                stage.send(.setLogged(set))
                if done == 20 {
                    stage.at(logAt + 3)
                    stage.send(.workoutFinished(effectiveMinutes: 50))
                    stage.at(logAt + 30)
                    return finish()
                }
                stage.send(.restStarted(id: "r\(done)", duration: rest, heavy: false))
                _ = stage.d.handle(.liftingWindow(window))
                let restEnd = logAt + rest * (restSkip ?? 1)
                var previewing = k == 4
                func preview() {
                    previewing = false
                    stage.at(min(logAt + previewAt, restEnd - 0.25))
                    stage.send(.exercisePreview(moves[e + 1]))
                }
                var r = logAt + 1
                while r < restEnd {
                    if previewing && r >= logAt + previewAt { preview() }
                    stage.at(r)
                    stage.send(.restPulse)
                    r += 1
                }
                if previewing { preview() }
                stage.at(restEnd)
                rests.append((logAt, restEnd, logAt + rest))
                if restSkip != nil {
                    stage.send(.nextSetStarted)
                    tapped = true
                } else {
                    stage.send(.restEnded)
                    tapped = false
                }
                setStart = restEnd
            }
        }
        return finish()
    }

    func counts(_ clips: [Clip]) -> [String: Int] { Dictionary(grouping: clips, by: \.kind).mapValues(\.count) }

    /// The tier decides the tone, never the amount: the same lines give the same counts at every tier.
    func testTheAmountDoesNotDependOnTheTier() throws {
        let p = try pack()
        for talk in CoachSettings.Talk.allCases {
            let base = counts(simulate(p, tier: .chill, talk: talk).clips)
            for tier in [Tier.drill, .savage] {
                let other = simulate(p, tier: tier, talk: talk)
                XCTAssertEqual(counts(other.clips).filter { $0.key != "rest-over call" }, base.filter { $0.key != "rest-over call" }, "\(talk) \(tier)")
                other.stage.assertNatural("\(talk) \(tier)")
            }
        }
    }

    /// The table per level, on lines with a clip for every key moment (as the packs will have).
    func testTypicalWorkoutPerLevelWithEveryKeyMomentRecorded() throws {
        let p = try pack()
        var totals: [CoachSettings.Talk: Int] = [:]
        for talk in CoachSettings.Talk.allCases {
            let run = simulate(p, tier: .drill, talk: talk)
            run.stage.assertNatural("\(talk)")
            let c = counts(run.clips)
            totals[talk] = run.clips.count
            print("TALK_SIM synthetic \(talk.rawValue): spoken \(run.clips.count) \(c.sorted { $0.key < $1.key }) words-only \(run.words.sorted { $0.key < $1.key })")
            XCTAssertEqual(c["key: opener"], 1)
            XCTAssertEqual(c["key: exercise"], 5, "\(talk): every exercise's first line")
            XCTAssertEqual(c["key: record"], 2)
            XCTAssertEqual(c["key: last sets"], 1)
            XCTAssertEqual(c["key: finish"], 1)
            switch talk {
            case .quiet:
                XCTAssertNil(c["rest chatter"]); XCTAssertNil(c["set talk"]); XCTAssertNil(c["other events"])
            case .normal:
                XCTAssertEqual(c["rest-over call"], 9, "every second of 19 rest ends")
                XCTAssertEqual(c["rest chatter"], 10, "every second of 19 rests")
                XCTAssertEqual(c["set talk"], 15, "sets 1, 2 and 4 of each exercise")
                XCTAssertNil(c["middle hype"])
            case .chatty:
                XCTAssertEqual(c["rest-over call"], 19)
                XCTAssertEqual(c["rest chatter"], 19)
                XCTAssertEqual(c["set talk"], 20)
                XCTAssertEqual(c["middle hype"], 20)
            }
        }
        XCTAssertLessThan(totals[.quiet]!, totals[.normal]!)
        XCTAssertLessThan(totals[.normal]!, totals[.chatty]!)
    }

    /// The same workout with Mack's shipped pack (its real clips and lengths; no recordings yet for an exercise's
    /// first line or for yellow): the counts for the report.
    func testTypicalWorkoutPerLevelWithTheShippedPack() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Resources/Content/line-packs/season1-mack.json")
        guard let raw = try? Data(contentsOf: url) else { throw XCTSkip("no shipped pack at \(url.path)") }
        let p = try LinePack.load(raw)
        for tier in Tier.allCases {
            for talk in CoachSettings.Talk.allCases {
                let run = simulate(p, tier: tier, talk: talk)
                run.stage.assertNatural("\(tier) \(talk)")
                let minutes = (run.clips.map(\.end).max() ?? 0) / 60
                // Quiet's call is one rest end in three at random: the mean over 20 seeds as well.
                var total = 0
                for seed in 0..<(talk == .quiet ? 20 : 1) {
                    total += talk == .quiet ? simulate(p, tier: tier, talk: talk, seed: UInt64(100 + seed)).clips.count : run.clips.count
                }
                let mean = Double(total) / Double(talk == .quiet ? 20 : 1)
                print("TALK_SIM mack \(tier.rawValue) \(talk.rawValue): spoken \(run.clips.count) (mean \(mean)) in \(Int(minutes)) min "
                      + "\(counts(run.clips).sorted { $0.key < $1.key }) words-only \(run.words.sorted { $0.key < $1.key })")
            }
        }
    }

    // MARK: VOICE-003: long lines

    /// The four shipped packs with their real clip lengths (the longest 13.9 s), every tier and Coach talk, in both
    /// languages, with 90 s and tight 45 s rests where the logger shows the next exercise early or late in the rest
    /// (a core move among them: Roxie's core lines are the longest), and with users who skip rests (at a quarter, half,
    /// nine tenths) or end sets early: nothing cut, never two lines at once, every breather kept, the screen always on
    /// the line being heard, the queue never deeper than its capacity; nothing that is not a timed cue runs into the
    /// end of a rest the user waited out (rest chatter 12 s before it, the rest `cueMargin`); set talk short.
    func testLongLinesNeverRunIntoAnotherClipOrTheRestsEnd() throws {
        let content = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("App/Resources/Content/line-packs")
        let moves = [
            Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla", cue: .squat),
            Exercise(key: "core", group: .isolation, en: "Plank", es: "Plancha", cue: .core),
            Exercise(key: "bench_press", group: .push, en: "Bench press", es: "Press de banca", cue: .press),
            Exercise(key: "deadlift", group: .hinge, en: "Deadlift", es: "Peso muerto", cue: .hinge),
            Exercise(key: "lat_pulldown", group: .pull, en: "Lat pulldown", es: "Jalón al pecho", cue: .pulldown),
        ]
        struct Setting { let rest: Double; let preview: Double; let skip: Double?; let setEnd: Double }
        // The logger shows an exercise 6–10 s after the line before (`CoachSession.beat`): the first 6 s after START.
        let settings = [Setting(rest: 90, preview: 10, skip: nil, setEnd: 1), Setting(rest: 45, preview: 10, skip: nil, setEnd: 1),
                        Setting(rest: 45, preview: 22, skip: nil, setEnd: 1), Setting(rest: 45, preview: 33, skip: nil, setEnd: 1),
                        Setting(rest: 90, preview: 10, skip: 0.25, setEnd: 1), Setting(rest: 90, preview: 10, skip: 0.5, setEnd: 0.5),
                        Setting(rest: 90, preview: 10, skip: 0.9, setEnd: 1), Setting(rest: 60, preview: 6, skip: 0.5, setEnd: 0.3)]
        var longest = 0.0, runs = 0, spoken = 0, dropped = 0, deepest = 0
        var openers: [String: Int] = [:]
        for coach in Coach.allCases {
            guard let raw = try? Data(contentsOf: content.appendingPathComponent("season1-\(coach.rawValue).json")) else {
                throw XCTSkip("no synced packs")
            }
            let p = try LinePack.load(raw)
            for language in Language.allCases {
                for tier in Tier.allCases {
                    for talk in CoachSettings.Talk.allCases {
                        for set in settings {
                            let run = simulate(p, tier: tier, talk: talk, coach: coach, language: language, rest: set.rest,
                                               previewAt: set.preview, firstPreviewAt: 6, moves: moves, restSkip: set.skip,
                                               setEnd: set.setEnd)
                            runs += 1
                            let label = "\(coach) \(language) \(tier) \(talk) rest \(Int(set.rest)) preview \(set.preview) skip \(set.skip ?? 1) set \(set.setEnd)"
                            run.stage.assertNatural(label)
                            spoken += run.clips.count
                            dropped += run.stage.dropped.count
                            deepest = max(deepest, run.stage.deepest)
                            let heardOpeners = run.clips.filter { $0.kind == "key: exercise" }.count
                            openers["rest \(Int(set.rest)) at \(Int(set.preview)) s" + (set.skip.map { ", skip at \($0)" } ?? ""), default: 0] += heardOpeners
                            // With 15 s or more of a rest waited out, every first line is heard.
                            // An exercise's first line gives way to anything else (VOICE-003): with a long rest waited out and
                            // no rest chatter (Quiet), each one is heard; never more than one per exercise.
                            XCTAssertLessThanOrEqual(heardOpeners, 5, label)
                            if set.skip == nil && set.rest == 90 && talk == .quiet {
                                XCTAssertEqual(heardOpeners, 5, "\(label): every exercise's first line spoken")
                            }
                            longest = max(longest, run.clips.map { $0.end - $0.start }.max() ?? 0)
                            for clip in run.clips {
                                if clip.scenario.isSetTalk {
                                    XCTAssertLessThanOrEqual(clip.end - clip.start, ChatterRules.setTalkMax + 0.001, "\(label): long set talk")
                                }
                                // Rests the user waited out: the countdown and the bell stay clear.
                                guard set.skip == nil, let r = run.rests.first(where: { clip.start >= $0.start && clip.start < $0.end }),
                                      !clip.scenario.isTimedCue, clip.scenario.priority != .care else { continue }
                                // A line said at the log is chosen before the rest is known: held to the last rest's room.
                                if [.record, .lastTwo, .half, .onTime, .shortSet, .reduced].contains(clip.scenario) { continue }
                                let margin = clip.scenario == .ambient ? ChatterRules.restMargin : ChatterRules.cueMargin
                                XCTAssertLessThanOrEqual(clip.end + margin, r.end + 0.001,
                                                         "\(label): \(clip.kind) \(clip.start)–\(clip.end) runs into the rest's end at \(r.end)")
                            }
                        }
                    }
                }
            }
        }
        print("VOICE003_SIM \(runs) workouts, \(spoken) lines heard, \(dropped) dropped as stale or past their moment, deepest queue \(deepest), longest clip \(String(format: "%.2f", longest)) s; exercise first lines heard (5 a workout): \(openers.sorted { $0.key < $1.key })")
        XCTAssertGreaterThan(longest, 8.5)
        XCTAssertGreaterThanOrEqual(runs, 360)
    }
}
