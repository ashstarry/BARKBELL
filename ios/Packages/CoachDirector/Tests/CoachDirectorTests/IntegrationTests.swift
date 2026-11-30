// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

final class IntegrationTests: XCTestCase {
    func testWorkedExampleAndInstalledDirectory() throws {
        let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let contract = try String(contentsOf: ios.appendingPathComponent("CONTENT_CONTRACT.md"), encoding: .utf8)
        let example = try XCTUnwrap(contract.components(separatedBy: "~~~json\n").last?.components(separatedBy: "\n~~~").first)
        let pack = try LinePack.load(Data(example.utf8))
        XCTAssertTrue(CoachLint.check(pack).isEmpty, "\(CoachLint.check(pack))")
        let root = ios.appendingPathComponent("Packages/CoachDirector/.build/fixtures").appendingPathComponent(UUID().uuidString)
        let dir = root.appendingPathComponent("line-packs")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(example.utf8).write(to: dir.appendingPathComponent("b.json"))
        try data([row("another")]).write(to: dir.appendingPathComponent("a.json"))
        XCTAssertEqual(try LinePack.load(directory: root).lines.map(\.id), ["another","mack.record.001"])
        try Data(example.utf8).write(to: dir.appendingPathComponent("c.json"))
        XCTAssertThrowsError(try LinePack.load(directory: root)) {
            XCTAssertTrue($0.localizedDescription.contains("c.json: duplicate id mack.record.001"))
        }
    }

    func testSettlementRequiresDurationAndIdleEvidence() throws {
        for tier in Tier.allCases {
            for (minutes,idle,key): (Double?,Bool,Scenario) in [(17.9,false,.shortFinish),(18,true,.finish),(115,true,.finish),
                (116,false,.finish),(116,true,.longFinish),(nil,true,.finish)] {
                var d = director(seed,Timebox(),tier)
                _ = d.handle(.workoutStarted(id: "a"))
                let m = try XCTUnwrap(d.handle(.workoutFinished(effectiveMinutes: minutes, substantialIdle: idle)))
                XCTAssertEqual(m.line.scenario,key)
                XCTAssertEqual(m.form,.banner)
                XCTAssertNil(d.handle(.workoutFinished()))
            }
        }
    }

    func testUnwellSilencesSameDayRemindersAcrossRestore() throws {
        let t = Timebox()
        var d = director(seed,t)
        _ = d.handle(.workoutStarted(id: "a"))
        _ = d.handle(.unwellExit)
        let restored = try JSONDecoder().decode(DirectorState.self, from: JSONEncoder().encode(d.state))
        var other = director(seed,t,state: restored)
        var day = DayStatus(period: .afternoon)
        day.missed = 14
        XCTAssertEqual(other.state.protectedDay,t.now)
        XCTAssertEqual(other.widget(day)?.line.scenario,.widgetUnwell)
        t.seconds += 86400
        XCTAssertEqual(other.reminder(level:.last,days:day.missed)?.line.scenario,.notifyLast)
    }

    func testAdjustingOneRestPreservesOvertimeStagesAndTheWorkoutIdentity() throws {
        let clock = Timebox()
        var director = director(seed,clock,.savage)
        _ = director.handle(.workoutStarted(id: "work"))
        _ = director.handle(.presentationEnded)
        _ = director.handle(.restStarted(id: "same-rest", duration: 60, heavy: true))
        clock.seconds = 90
        XCTAssertEqual(director.handle(.restOvertimeTick)?.line.scenario,.over30)
        _ = director.handle(.presentationEnded)
        _ = director.handle(.restDeadlineChanged(clock.now.addingTimeInterval(30)))
        clock.seconds = 150
        XCTAssertNil(director.handle(.restOvertimeTick))
        clock.seconds = 240
        XCTAssertEqual(director.handle(.restOvertimeTick)?.line.scenario,.over120)
        XCTAssertEqual(director.state.workoutID,"work")
    }

    func testOvertimeEscalatesWhileFullScreenAndNeverReplaysAnExpiredTick() throws {
        let t = Timebox()
        var d = director(seed,t,.savage)
        _ = d.handle(.workoutStarted(id: "a"))
        _ = d.handle(.presentationEnded)
        _ = d.handle(.restStarted(id: "r", duration: 10, heavy: false))
        t.seconds = 40
        XCTAssertEqual(d.handle(.restOvertimeTick)?.line.scenario,.over30)
        t.seconds = 130
        XCTAssertEqual(d.handle(.restOvertimeTick)?.line.scenario,.over120)
        t.seconds = 250
        XCTAssertNil(d.handle([.restOvertimeTick,.setLogged(logged())]))
    }

    func testExerciseFallbackAndSilenceWhenHistoryBlocksEveryRoute() throws {
        var exact = row("exact", .exercise)
        exact["exercise"] = "back_squat"
        var group = row("group", .exercise)
        group["group"] = "squat"
        var wrong = row("wrong", .exercise)
        wrong["exercise"] = "stairs"
        let pack = try LinePack.load(data([row("generic", .exercise), exact, group, wrong]))
        // VOICE-003: one first line per exercise and workout, once the user settled: three workouts the same day
        // walk the routes in order (the history keeps each from repeating).
        let t = Timebox()
        var d = director(pack, t)
        for (n, id) in ["exact","group","generic"].enumerated() {
            _ = d.handle(.workoutStarted(id: "a\(n)"))
            _ = d.handle(.presentationEnded)
            XCTAssertEqual(settledOpener(&d, t, exercise)?.line.id, id)
            _ = d.handle(.presentationEnded)
            XCTAssertNil(settledOpener(&d, t, exercise), "once per workout")
            _ = d.handle(.workoutFinished())
            _ = d.handle(.presentationEnded)
            t.seconds += 600
        }
    }

    func testFutureTimerVoiceReservesBudgetAndCancellationReleasesIt() throws {
        // TASK-035: an event that keeps the spacing (a short set; a record is a key moment and keeps none).
        let rows = [row("alert", .backgroundOver, seconds: 2),row("before", .shortSet, seconds: 3),row("after", .shortSet, seconds: 3)]
        let pack = try LinePack.load(data(rows))
        var short = logged()
        short.targetReps = 10
        short.rir = 4
        let t = Timebox()
        var d = director(pack,t)
        _ = d.handle(.workoutStarted(id: "a"))
        _ = d.handle(.restStarted(id: "r", duration: 20, heavy: false))
        let delivery = t.now.addingTimeInterval(140)
        XCTAssertEqual(d.timerNotification(at: delivery)?.audioStem,"audio/mack/en/alert.en")
        XCTAssertEqual(d.state.voiceCount,0)
        t.seconds = 139
        _ = d.handle(.nextSetStarted)
        XCTAssertNil(d.liveActivity())
        XCTAssertNotNil(d.handle(.setLogged(short))?.audioStem)
        XCTAssertEqual(d.state.voiceCount,1)

        var delivered = director(pack,t)
        _ = delivered.handle(.workoutStarted(id: "b"))
        _ = delivered.handle(.restStarted(id: "r2", duration: 20, heavy: false))
        XCTAssertNotNil(delivered.timerNotification(at: t.now.addingTimeInterval(140))?.audioStem)
        t.seconds += 141
        let m = try XCTUnwrap(delivered.handle(.setLogged(short)))
        XCTAssertNil(m.audioStem, "1 s after the notice's clip")
        XCTAssertEqual(delivered.state.voiceCount,1)
    }

    func testMissingClipIsSilentWithoutSpendingVoiceBudget() throws {
        let t = Timebox()
        let pack = try LinePack.load(data([row("sample", seconds: 2)]))
        var d = Director(pack: pack, clock: { t.now }, random: Dice(seed: 1), hasClip: { _ in false })
        _ = d.handle(.workoutStarted(id: "a"))
        let m = try XCTUnwrap(d.handle(.setLogged(logged(pr: true))))
        XCTAssertNil(m.audioStem)
        XCTAssertFalse(m.duckAudio)
        XCTAssertEqual(d.state.voiceCount,0)
    }

    /// The picker's audition is heard: with no hiring recording on the device it is a start line (then a battle cry)
    /// that has one; the hiring line itself when it can be heard; the hiring words alone when nothing can.
    /// Founder, 2026-11-29: the line heard while picking the coach is not the first workout's opener.
    func testAnAuditionedLineIsNotTheFirstWorkoutsOpener() throws {
        let pack = try LinePack.load(data([row("s1", .start, seconds: 2), row("s2", .start, seconds: 2), row("s3", .start, seconds: 2)]))
        let t = Timebox()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))  // a Tuesday, 14:13: the plain start
        for seed in UInt64(1)...20 {
            var picker = Director(pack: pack, clock: { t.now }, random: Dice(seed: seed))
            let heard = try XCTUnwrap(picker.audition())
            var d = Director(pack: pack, config: DirectorConfig(calendar: calendar), clock: { t.now }, random: Dice(seed: seed))
            d.remember(heard)
            let opener = try XCTUnwrap(d.handle(.workoutStarted(id: "w\(seed)")))
            XCTAssertEqual(opener.line.scenario, .start)
            XCTAssertNotEqual(opener.line.id, heard.line.id, "seed \(seed)")
        }
    }

    func testAuditionSpeaksALineThatHasARecording() throws {
        let rows = [row("h1", .hired, seconds: 2), row("s1", .start, seconds: 2), row("c1", .cry, seconds: 2)]
        let pack = try LinePack.load(data(rows))
        let t = Timebox()
        func audition(_ installed: Set<String>, textOnly: Bool = false) -> CoachMoment? {
            var settings = CoachSettings()
            settings.textOnly = textOnly
            var d = Director(pack: pack, settings: settings, clock: { t.now }, random: Dice(seed: 1), hasClip: { installed.contains($0) })
            return d.audition()
        }
        let all = try XCTUnwrap(audition(["audio/mack/en/h1.en.m4a", "audio/mack/en/s1.en.m4a"]))
        XCTAssertEqual(all.line.id, "h1")
        XCTAssertEqual(all.audioStem, "audio/mack/en/h1.en")
        let starter = try XCTUnwrap(audition(["audio/mack/en/s1.en.m4a", "audio/mack/en/c1.en.m4a"]))
        XCTAssertEqual(starter.line.id, "s1")
        XCTAssertEqual(starter.audioStem, "audio/mack/en/s1.en")
        let cry = try XCTUnwrap(audition(["audio/mack/en/c1.en.m4a"]))
        XCTAssertEqual(cry.line.id, "c1")
        XCTAssertNotNil(cry.audioStem)
        let none = try XCTUnwrap(audition([]))
        XCTAssertEqual(none.line.id, "h1")
        XCTAssertNil(none.audioStem)
        let quiet = try XCTUnwrap(audition(["audio/mack/en/s1.en.m4a"], textOnly: true))
        XCTAssertEqual(quiet.line.id, "h1")
        XCTAssertNil(quiet.audioStem)
    }

    /// TASK-013: a dealt line whose clip is not installed gives way to an installed line of the same scenario and
    /// tier; the voice is spent for the clip that plays; text-only lines and silent moments are untouched.
    func testMissingClipFallsBackToAnInstalledLineOfTheSameScenarioAndTier() throws {
        let rows = (1...6).map { row("r\($0)", .record, seconds: 2) } + [row("t1", .record), row("d1", .record, .drill, seconds: 2)]
        let pack = try LinePack.load(data(rows))
        let installed: Set<String> = ["audio/mack/en/r1.en.m4a"]
        var spokenIDs: [String] = [], dealt: [String] = []
        for round in 0..<12 {
            let t = Timebox()
            var d = Director(pack: pack, clock: { t.now }, random: Dice(seed: UInt64(round)), hasClip: { installed.contains($0) })
            var reference = Director(pack: pack, clock: { t.now }, random: Dice(seed: UInt64(round)))
            _ = d.handle(.workoutStarted(id: "a")); _ = reference.handle(.workoutStarted(id: "a"))
            t.seconds += 120
            let m = try XCTUnwrap(d.handle(.setLogged(logged(pr: true))))
            let r = try XCTUnwrap(reference.handle(.setLogged(logged(pr: true))))
            dealt.append(r.line.id)
            XCTAssertEqual(m.line.scenario, .record)
            XCTAssertEqual(m.line.tier, .chill)
            if r.line.id == "t1" {
                XCTAssertEqual(m.line.id, "t1")           // a text-only line is not "missing" a clip
                XCTAssertNil(m.audioStem)
            } else {
                XCTAssertEqual(m.line.id, "r1")           // the only installed clip speaks instead
                XCTAssertEqual(m.audioStem, "audio/mack/en/r1.en")
                spokenIDs.append(m.line.id)
            }
            XCTAssertEqual(d.state.voiceCount, m.audioStem == nil ? 0 : 1)
        }
        XCTAssertTrue(dealt.contains { $0 != "r1" && $0 != "t1" })
        XCTAssertFalse(spokenIDs.isEmpty)
        // Text-only mode never swaps a line.
        let t = Timebox()
        var settings = CoachSettings()
        settings.textOnly = true
        var quiet = Director(pack: pack, settings: settings, clock: { t.now }, random: Dice(seed: 3), hasClip: { installed.contains($0) })
        var plain = Director(pack: pack, settings: settings, clock: { t.now }, random: Dice(seed: 3))
        _ = quiet.handle(.workoutStarted(id: "a")); _ = plain.handle(.workoutStarted(id: "a"))
        XCTAssertEqual(quiet.handle(.setLogged(logged(pr: true)))?.line.id, plain.handle(.setLogged(logged(pr: true)))?.line.id)
    }

    func testHeldDraftsAndUnsupportedClaimsNeverReachPresentation() throws {
        var held = row("held", .record)
        held["tags"] = ["needsReview"]
        var fake = row("fake", .warmup, en: "New PR", es: "Nuevo PR")
        fake["tags"] = ["claimPR","reviewed"]
        let pack = try LinePack.load(data([held, fake, row("phone", .record, en: "You were scrolling")]))
        var d = director(pack,Timebox())
        _ = d.handle(.workoutStarted(id: "a"))
        XCTAssertNil(d.handle(.setLogged(logged(pr: true))))
        XCTAssertNil(d.handle(.warmupCompleted))
    }

    func testSingletonDoesNotRepeatAcrossSeamAndAcceptsNewContent() {
        var deck = ShuffleDeck(), rng = Dice(seed: 99)
        XCTAssertEqual(deck.deal(weights: ["a":1], eligible: ["a"], using: &rng),"a")
        XCTAssertNil(deck.deal(weights: ["a":1], eligible: ["a"], using: &rng))
        XCTAssertEqual(deck.deal(weights: ["a":1,"b":1], eligible: ["a","b"], using: &rng),"b")
        XCTAssertEqual(deck.deal(weights: ["a":1,"b":1], eligible: ["a","b"], using: &rng),"a")
    }
    func testDeferredOvertimeUsesTheCurrentClockAndCurrentStage() throws {
        let t = Timebox()
        var d = director(seed, t, .drill)
        _ = d.handle(.workoutStarted(id: "a"))
        _ = d.handle(.presentationEnded)
        _ = d.handle(.restStarted(id: "r", duration: 60, heavy: false))
        _ = d.handle(.inputChanged(editing: true))
        t.seconds = 90
        XCTAssertNil(d.handle(.restOvertimeTick))
        t.seconds = 203
        let m = try XCTUnwrap(d.handle(.inputChanged(editing: false)))
        XCTAssertEqual(m.line.scenario,.over120)
        XCTAssertTrue(m.text.contains("2:23"))
        XCTAssertNil(d.handle(.restOvertimeTick))
    }

    func testEqualPriorityIsStableAndExitSurvivesStaleSetStart() throws {
        var d = director(seed, Timebox())
        XCTAssertEqual(d.handle([.coachHired,.coachDeparting])?.line.scenario,.hired)
        _ = d.handle(.workoutStarted(id: "a"))
        XCTAssertEqual(d.handle([.unwellExit,.nextSetStarted])?.line.scenario,.unwell)
    }

}
