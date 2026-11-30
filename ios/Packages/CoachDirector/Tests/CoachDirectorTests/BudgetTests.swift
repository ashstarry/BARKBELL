// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

final class BudgetTests: XCTestCase {
    /// TASK-035: a key moment (here a record) is never refused for a budget or the spacing, at any tier or level:
    /// 61 records, pairs 44 s apart, all spoken.
    func testKeyMomentsTakeNoBudgetAndKeepNoSpacing() throws {
        let rows = Tier.allCases.flatMap { tier in (0..<61).map { row("pr.\(tier).\($0)", .record, tier, seconds: 4) } }
        let pack = try LinePack.load(data(rows))
        for tier in Tier.allCases {
            for talk in CoachSettings.Talk.allCases {
                let t = Timebox()
                var d = director(pack,t,tier)
                d.settings.talk = talk
                _ = d.handle(.workoutStarted(id: "hour"))
                var voiceAt: [Int] = [], ids = Set<String>()
                let times = (0..<30).flatMap { [$0*120,$0*120+44] } + [3600]
                for sec in times {
                    t.seconds = Double(sec)
                    let m = try XCTUnwrap(d.handle(.setLogged(logged(pr: true))))
                    if m.audioStem != nil { voiceAt.append(sec) }
                    XCTAssertEqual(m.duckAudio, m.audioStem != nil)
                    XCTAssertEqual(m.delay, 0)
                    XCTAssertTrue(ids.insert(m.line.id).inserted)
                }
                XCTAssertEqual(ids.count,61)
                XCTAssertEqual(voiceAt, times, "\(tier) \(talk)")
                XCTAssertEqual(d.state.voiceCount, 61)
            }
        }
    }

    /// TASK-035: the other events of a workout keep Coach talk's long-line spacing (Normal 35 s, Chatty 25 s,
    /// start to start); on Quiet they show their words only. Voice off and volume 0 give words only.
    func testOtherEventsKeepTheLevelsSpacingMuteVolumeAndMeasuredDurations() throws {
        let pack = try LinePack.load(data((1...12).map { row("short\($0)", .shortSet, seconds: 8) }))
        func short() -> LoggedSet {
            var set = logged()
            set.targetReps = 10
            set.rir = 4
            return set
        }
        for (talk, gap) in [(CoachSettings.Talk.normal, 35.0), (.chatty, 25.0)] {
            let t = Timebox()
            var d = director(pack,t)
            d.settings.talk = talk
            _ = d.handle(.workoutStarted(id: "a"))
            XCTAssertNotNil(d.handle(.setLogged(short()))?.audioStem)
            t.seconds = gap - 0.001
            XCTAssertNil(try XCTUnwrap(d.handle(.setLogged(short()))).audioStem, "\(talk)")
            t.seconds = gap
            XCTAssertNotNil(d.handle(.setLogged(short()))?.audioStem, "\(talk)")
            t.seconds = gap * 3
            d.settings.textOnly = true
            XCTAssertNil(d.handle(.setLogged(short()))?.audioStem)
            d.settings.textOnly = false
            d.settings.volume = 0
            XCTAssertNil(d.handle(.setLogged(short()))?.audioStem)
        }
        let t = Timebox()
        var quiet = director(pack,t)
        quiet.settings.talk = .quiet
        _ = quiet.handle(.workoutStarted(id: "q"))
        for i in 0..<4 {
            t.seconds = Double(i) * 300
            let m = try XCTUnwrap(quiet.handle(.setLogged(short())))
            XCTAssertNil(m.audioStem, "Quiet: words only")
        }
        let long = try LinePack.load(data([row("long", seconds: 8.01)]))
        var other = director(long,t)
        _ = other.handle(.workoutStarted(id: "long"))
        let m = try XCTUnwrap(other.handle(.setLogged(logged(pr: true))))
        XCTAssertNotNil(m.audioStem)
        XCTAssertTrue(m.duckAudio)
    }

    func testSafetyOutranksPRProgressCryAndChatter() throws {
        let t = Timebox()
        var d = director(seed,t)
        _ = d.handle(.workoutStarted(id: "a"))
        var set = logged(pr: true)
        set.rpe = 10
        set.completedSets = 5
        set.plannedSets = 10
        XCTAssertEqual(d.handle([.exercisePreview(exercise),.setLogged(set)])?.line.scenario,.failure)
        XCTAssertNil(d.handle(.exerciseSwapped(exercise)))
        _ = d.handle(.setLogged(logged()))
        XCTAssertEqual(d.handle([.exercisePreview(exercise),.setLogged(logged(pr: true))])?.line.scenario,.record)
        XCTAssertEqual(d.handle(.sleepKnown(hours: 4))?.line.scenario,.lowSleep)
        _ = d.handle(.presentationEnded)
        XCTAssertNil(d.handle(.setLogged(logged(pr: true))))
        XCTAssertNil(d.handle(.abandonAttempt(completion: 0.25, unlockedPacks: 1)))
        let exit = try XCTUnwrap(d.handle([.cardStarredUp,.unwellExit]))
        XCTAssertEqual(exit.line.register,.care)
        XCTAssertEqual(exit.line.scenario,.unwell)
        XCTAssertNil(d.state.workoutID)
        XCTAssertNil(d.handle(.setLogged(logged(pr: true))))
    }

    func testDismissalDeferralAndSingleActiveMoment() throws {
        let t = Timebox()
        var d = director(seed,t)
        _ = d.handle(.workoutStarted(id: "a"))
        XCTAssertNil(d.handle(.warmupCompleted))
        _ = d.handle(.dismissed)
        t.seconds = 89.99
        XCTAssertNil(d.handle(.setLogged(logged(pr: true))))
        t.seconds = 90
        _ = d.handle(.inputChanged(editing: true))
        XCTAssertNil(d.handle(.setLogged(logged(pr: true))))
        XCTAssertEqual(d.handle(.inputChanged(editing: false))?.line.scenario,.record)
        _ = d.handle(.presentationEnded)
        _ = d.handle(.inputChanged(editing: true))
        XCTAssertNil(d.handle(.exercisePreview(exercise)))
        _ = d.handle(.nextSetStarted)
        XCTAssertNil(d.handle(.inputChanged(editing: false)))
        _ = d.handle(.setLogged(logged()))
        // VOICE-003: an exercise already started gets no first line.
        XCTAssertNil(d.handle(.exercisePreview(exercise)))
        _ = d.handle(.dismissed)
        XCTAssertEqual(d.handle(.unwellExit)?.line.scenario,.unwell)
    }
}
