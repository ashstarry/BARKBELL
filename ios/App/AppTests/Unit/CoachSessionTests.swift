// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import OpenGymCore
import XCTest
@testable import BARKBELL

final class CoachSessionTests: XCTestCase {
    @MainActor func testSixtyMinutesInTheRealSessionAdapter() throws {
        let production = try XCTUnwrap(LocalCoachState.pack)
        // 3,608 before TASK-033, plus its 352 chatter lines (192 hype, 160 cues).
        XCTAssertEqual(production.lines.count, 3960)
        for coach in Coach.allCases {
            for tier in Tier.allCases {
                let rows = production.lines.filter { $0.coach == coach && $0.tier == tier }
                XCTAssertTrue(rows.contains { $0.scenario == .lowSleep && $0.text.en.neutral.contains("{sleep}") })
                XCTAssertTrue(rows.contains { $0.scenario == .lowSleepRest })
                XCTAssertTrue(rows.contains { $0.scenario == .lowSleepPush })
            }
        }
        for coach in Coach.allCases {
            for tier in Tier.allCases {
                for language in Language.allCases {
                    try exerciseHour(coach, tier, language, voice: true)
                }
                try exerciseHour(coach, tier, .en, voice: false)
            }
        }
    }

    @MainActor private func exerciseHour(_ coach: Coach, _ tier: Tier, _ language: Language, voice: Bool) throws {
        let start = Date(timeIntervalSince1970: 1_795_610_000)
        var seconds: TimeInterval = 0
        // TASK-013: a silent player and a manager that never downloads; voice comes from the built-in starter set
        // (and any pack already on this simulator), with the fallback to starter lines.
        let voices = VoicePackManager(index: nil, library: .shared, source: LocalVoicePackSource(roots: []), enabled: false)
        let session = CoachSession(clock: { start.addingTimeInterval(seconds) }, seed: 1_001,
                                   persist: false, automaticDismissal: false, audio: CoachAudio(muted: true), voices: voices)
        let profile = UserProfile()
        profile.voiceEnabled = voice
        profile.coachID = coach.rawValue
        profile.tier = tier.rawValue
        profile.languageCode = language.rawValue
        session.configure(profile)
        let catalogue = try ExerciseCatalogue()
        let squat = CoachSession.exercise(try XCTUnwrap(catalogue["3593"]))
        let press = CoachSession.exercise(try XCTUnwrap(catalogue["0025"]))
        var seen: Set<String> = [], scripts: Set<String> = [], forms: [String: Int] = [:]
        // TASK-035: never two clips at once (an event may cut a chatter clip).
        var prior: (end: Double, chatter: Bool)?
        var midSetAttempts = 0, sounded = 0
        func record(_ moment: CoachMoment?, file: StaticString = #filePath, line: UInt = #line) {
            guard let moment else { return }
            XCTAssertTrue(seen.insert(moment.line.id).inserted, file: file, line: line)
            XCTAssertTrue(scripts.insert(moment.text).inserted, file: file, line: line)
            forms[moment.form.rawValue, default: 0] += 1
            var path = "no clip"
            if let stem = moment.audioStem {
                let url = CoachAudio.file(stem)
                XCTAssertNotNil(url)
                path = "Content/" + stem + "." + (url?.pathExtension ?? "?")
                let start = seconds + moment.delay
                if let prior, !(prior.chatter && !moment.line.scenario.isChatter) {
                    XCTAssertGreaterThanOrEqual(start, prior.end - 0.001, "\(moment.line.id) over the clip before", file: file, line: line)
                }
                prior = (start + (moment.line.audioSeconds ?? 0), moment.line.scenario.isChatter)
                sounded += 1
            }
            if voice && tier == .savage {
                print("MOMENT|\(coach.rawValue)|\(language.rawValue)|\(Int(seconds))|\(moment.form.rawValue)|\(moment.text)|\(path)")
            }
            session.endPresentation()
        }
        record(session.send(.workoutStarted(id: "scripted-hour")))
        for index in 0..<12 {
            let base = Double(index * 300)
            seconds = base + 2
            let move = index < 6 ? squat : press
            record(session.send(.exercisePreview(move)))
            seconds = base + 5
            _ = session.send(.nextSetStarted)
            for offset in [8, 18, 28] {
                seconds = base + Double(offset)
                XCTAssertNil(session.send(.exercisePreview(move)))
                XCTAssertNil(session.send(.restPulse))
                midSetAttempts += 2
            }
            seconds = base + 42
            var row = LoggedSet(exercise: move, kg: index < 6 ? 50 : 40, reps: 8)
            row.completedSets = index + 1; row.plannedSets = 12; row.targetReps = 8
            row.personalRecord = index == 6; row.rpe = index == 11 ? 10 : 8
            record(session.send(.setLogged(row)))
            record(session.send(.restStarted(id: "r-\(index)", duration: 80, heavy: row.rpe == 10)))
            seconds = base + 59
            record(session.send(.restPulse))
            seconds = base + 122
            record(session.send(.restEnded))
            if index == 2 || index == 7 {
                seconds = base + 153
                record(session.send(.restOvertimeTick))
            }
        }
        seconds = 3600
        record(session.send(.workoutFinished(effectiveMinutes: 60)))
        XCTAssertNil(session.workoutID)
        XCTAssertGreaterThan(forms["interrupt",default: 0], 0)
        XCTAssertGreaterThan(forms["banterBox",default: 0], 0)
        XCTAssertGreaterThan(forms["banner",default: 0], 0)
        XCTAssertEqual(midSetAttempts, 72)
        // TASK-035: the amount follows Coach talk (Normal here), never the tier; no voice, no clip.
        if !voice { XCTAssertEqual(sounded, 0) }
        print("COACH_60_MIN \(coach.rawValue) \(tier.rawValue) \(language.rawValue) voice=\(voice) moments=\(seen.count) forms=\(forms.sorted { $0.key < $1.key }) midSetChecks=\(midSetAttempts) repeated=0 audio=\(sounded)")
    }
}
