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
            take(d.handle(.exercisePreview(squat)))
            t.seconds = 10
            var set = LoggedSet(exercise: squat, kg: 60, reps: 8)
            set.personalRecord = true
            take(d.handle(.setLogged(set)))
            t.seconds = 13
            var two = LoggedSet(exercise: squat, kg: 60, reps: 8)
            two.completedSets = 4
            two.plannedSets = 6
            take(d.handle(.setLogged(two)))
            // The rest runs out and the next set's time too: yellow (30 s in), then red (2 min).
            _ = d.handle(.restStarted(id: "r1", duration: 10, heavy: false))
            _ = d.handle(.liftingWindow(20))
            t.seconds = 13 + 10 + 20 + 30
            take(d.handle(.restOvertimeTick))
            t.seconds = 13 + 10 + 20 + 120
            take(d.handle(.restOvertimeTick))
            t.seconds += 2.5
            _ = d.handle(.setLogged(LoggedSet(exercise: squat, kg: 60, reps: 8)))
            t.seconds += 1
            take(d.handle(.workoutFinished(effectiveMinutes: 30)))
            XCTAssertEqual(heard, [heard[0], .exercise, .record, .lastTwo, .over30, .over120, .finish], "\(talk)")
            XCTAssertTrue(heard[0].isKeyMoment)
        }
    }

    /// Never two clips at once: a key moment that comes while an event's clip plays waits for it (spoken after it
    /// when the wait is 6 s or less; longer, its words show once that clip is over). A chatter clip is cut instead.
    func testAKeyMomentWaitsForAClipStillPlaying() throws {
        let t = Timebox()
        var d = make(try pack(keySeconds: 5), t, talk: .normal)
        let opener = try XCTUnwrap(d.handle(.workoutStarted(id: "w")))
        XCTAssertNotNil(opener.audioStem)
        XCTAssertEqual(opener.delay, 0)
        t.seconds = 1
        // The logger shows its first exercise a second later: its line follows the opener's clip, 4 s on.
        let first = try XCTUnwrap(d.handle(.exercisePreview(squat)))
        XCTAssertNotNil(first.audioStem)
        XCTAssertEqual(first.delay, 4, accuracy: 0.001)
        XCTAssertEqual(d.state.voiceEnds?.timeIntervalSince(t.start), 10, "it ends 5 s after it starts at 5 s")
        // A record 1 s later would wait 8 s: its words only, shown when the clip before is over.
        t.seconds = 2
        let record = try XCTUnwrap(d.handle(.setLogged(logged(pr: true))))
        XCTAssertNil(record.audioStem)
        XCTAssertEqual(record.delay, 8, accuracy: 0.001)
        XCTAssertTrue(d.state.lastTalkVerdict?.contains("words only") ?? false)

        // A chatter clip playing is cut, not waited for.
        let u = Timebox()
        var c = make(try pack(keySeconds: 2, ambient: [13]), u, talk: .chatty)
        _ = c.handle(.workoutStarted(id: "w"))
        _ = c.handle(.presentationEnded)
        u.seconds = 100
        _ = c.handle(.restStarted(id: "r", duration: 120, heavy: false))
        u.seconds = 115
        XCTAssertNotNil(c.handle(.restPulse)?.audioStem)
        u.seconds = 117
        let preview = try XCTUnwrap(c.handle(.exercisePreview(squat)))
        XCTAssertNotNil(preview.audioStem)
        XCTAssertEqual(preview.delay, 0)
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
    func simulate(_ pack: LinePack, tier: Tier, talk: CoachSettings.Talk, seed: UInt64 = 11)
        -> (clips: [Clip], words: [String: Int]) {
        let t = Timebox()
        var settings = CoachSettings()
        settings.tier = tier
        settings.talk = talk
        var d = Director(pack: pack, settings: settings, clock: { t.now }, random: Dice(seed: seed))
        let moves = [
            Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla", cue: .squat),
            Exercise(key: "bench_press", group: .push, en: "Bench press", es: "Press de banca", cue: .press),
            Exercise(key: "cable_row", group: .pull, en: "Cable row", es: "Remo en polea", cue: .row),
            Exercise(key: "shoulder_press", group: .push, en: "Shoulder press", es: "Press de hombro", cue: .overhead),
            Exercise(key: "biceps_curl", group: .isolation, en: "Biceps curl", es: "Curl de bíceps", cue: .isolation),
        ]
        let window: TimeInterval = 40, rest: TimeInterval = 90
        var clips: [Clip] = [], words: [String: Int] = [:]
        var screenEnds: Double?
        var setStart = 10.0, restStart = 0.0, inRest = false
        func at(_ s: Double) {
            t.seconds = s
            if let end = screenEnds, s >= end { _ = d.handle(.presentationEnded); screenEnds = nil }
        }
        func take(_ m: CoachMoment?) {
            guard let m else { return }
            let start = t.seconds + m.delay
            let kind: String
            switch m.line.scenario {
            case .ambient: kind = inRest && t.seconds - restStart >= rest / 2 - 1 ? "second rest line" : "rest chatter"
            case .hype, .cue: kind = t.seconds - setStart >= window * ChatterRules.midFraction ? "middle hype" : "set talk"
            case .cry: kind = "rest-over call"
            case let s where s.isKeyMoment: kind = "key: \(s == .exercise ? "exercise" : s == .record ? "record" : s == .lastTwo ? "last sets" : [.finish, .shortFinish, .longFinish].contains(s) ? "finish" : s.isOvertimeStage ? "yellow/red" : "opener")"
            case let s where s.priority == .care: kind = "care"
            default: kind = "other events"
            }
            if let seconds = m.line.audioSeconds, m.audioStem != nil {
                clips.append(Clip(scenario: m.line.scenario, kind: kind, start: start, end: start + seconds))
            } else {
                words[kind, default: 0] += 1
            }
            screenEnds = m.dismissal == .automatic ? start + max(6, m.audioStem == nil ? 0 : m.line.audioSeconds ?? 0) : nil
        }
        take(d.handle(.workoutStarted(id: "typical")))
        at(0.5)
        take(d.handle(.exercisePreview(moves[0])))
        var done = 0
        for (e, move) in moves.enumerated() {
            for k in 1...4 {
                let id = "\(move.key).\(k)"
                var s = setStart
                while s < setStart + window - 2 {
                    at(s)
                    take(d.handle(.setPulse(SetUnderWay(id: id, exercise: move, ordinal: k, start: t.start.addingTimeInterval(setStart), window: window))))
                    s += 1
                }
                let logAt = setStart + window - 2
                at(logAt)
                done += 1
                var set = LoggedSet(exercise: move, kg: 60, reps: 8)
                set.completedSets = done
                set.plannedSets = 20
                set.targetReps = 8
                set.personalRecord = k == 4 && (e == 1 || e == 3)
                take(d.handle(.setLogged(set)))
                if done == 20 {
                    at(logAt + 3)
                    take(d.handle(.workoutFinished(effectiveMinutes: 50)))
                    return (clips, words)
                }
                take(d.handle(.restStarted(id: "r\(done)", duration: rest, heavy: false)))
                _ = d.handle(.liftingWindow(window))
                inRest = true
                restStart = logAt
                if k == 4 {
                    at(logAt + 0.5)
                    take(d.handle(.exercisePreview(moves[e + 1])))
                }
                var r = logAt + 15
                while r < logAt + rest {
                    at(r)
                    take(d.handle(.restPulse))
                    r += 1
                }
                at(logAt + rest)
                inRest = false
                setStart = logAt + rest
                take(d.handle(.restEnded))
            }
        }
        return (clips, words)
    }

    /// Never two clips at once: a clip starts only after the one before has ended, except an event over a chatter
    /// clip (the host cuts the chatter).
    func assertNoOverlap(_ clips: [Clip], _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let sorted = clips.sorted { $0.start < $1.start }
        for (a, b) in zip(sorted, sorted.dropFirst()) where b.start < a.end - 0.001 {
            XCTAssertTrue(a.scenario.isChatter && !b.scenario.isChatter,
                          "\(label): \(b.kind) at \(b.start) over \(a.kind) (\(a.start)–\(a.end))", file: file, line: line)
        }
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
                assertNoOverlap(other.clips, "\(talk) \(tier)")
            }
        }
    }

    /// The table per level, on lines with a clip for every key moment (as the packs will have).
    func testTypicalWorkoutPerLevelWithEveryKeyMomentRecorded() throws {
        let p = try pack()
        var totals: [CoachSettings.Talk: Int] = [:]
        for talk in CoachSettings.Talk.allCases {
            let run = simulate(p, tier: .drill, talk: talk)
            assertNoOverlap(run.clips, "\(talk)")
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
                assertNoOverlap(run.clips, "\(tier) \(talk)")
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
}
