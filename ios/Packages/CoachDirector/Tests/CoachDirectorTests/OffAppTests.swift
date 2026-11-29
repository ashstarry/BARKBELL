// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
@testable import CoachDirector

final class OffAppTests: XCTestCase {
    func testWidgetLadderForAllTiersAndLocales() throws {
        for tier in Tier.allCases {
            for language in Language.allCases {
                var d = director(seed,Timebox(),tier)
                d.settings.language = language
                var day = DayStatus(period: .morning)
                func check(_ key: Scenario) throws {
                    let m = try XCTUnwrap(d.widget(day))
                    XCTAssertEqual(m.form,.widget)
                    XCTAssertEqual(m.line.scenario,key)
                    let script = m.line.text[language].neutral.replacingOccurrences(of: "{days}", with: "\(day.missed)")
                    XCTAssertEqual(m.text,script)
                    XCTAssertNil(d.state.activePriority)
                    let alternate = try XCTUnwrap(d.widget(day))
                    XCTAssertNotEqual(alternate.text,m.text)
                    XCTAssertNil(d.widget(day))
                }
                try check(.widgetMorning)
                day.period = .afternoon
                try check(.widgetAfternoon)
                day.period = .evening
                try check(.widgetEvening)
                day.missed = 3
                try check(.widgetIdle)
                day.plannedRest = true
                try check(.widgetRest)
                day.completed = true
                try check(.widgetDone)
                day.shield = true
                try check(.widgetShield)
            }
        }
    }

    func testReminderRoutesAndMute() throws {
        for tier in Tier.allCases {
            for language in Language.allCases {
                var d = director(seed,Timebox(),tier)
                d.settings.language = language
                for (level,scenario): (ReminderLevel,Scenario) in [(.early,.notifyEarly),(.late,.notifyLate),(.last,.notifyLast)] {
                    let moment = try XCTUnwrap(d.reminder(level:level,days:3))
                    XCTAssertEqual(moment.form,.notification)
                    XCTAssertEqual(moment.line.scenario,scenario)
                    XCTAssertFalse(moment.text.contains("{"))
                }
                d.settings.notifications = false
                XCTAssertNil(d.reminder(level:.last,days:5))
            }
        }
    }
    func testLiveAndBackgroundAtDeadline() throws {
        for tier in Tier.allCases {
            for language in Language.allCases {
                let t = Timebox()
                var d = director(seed,t,tier)
                d.settings.language = language
                _ = d.handle(.workoutStarted(id: "1"))
                _ = d.handle(.restStarted(id: "r", duration: 30, heavy: false))
                let rest = try XCTUnwrap(d.liveActivity())
                XCTAssertEqual(rest.line.scenario,.liveRest)
                XCTAssertEqual(rest.form,.liveActivity)
                XCTAssertTrue(rest.text.contains("30"))
                t.seconds = 33
                let over = try XCTUnwrap(d.liveActivity())
                XCTAssertEqual(over.line.scenario,.liveOver)
                XCTAssertTrue(over.redOvertime)
                XCTAssertTrue(over.text.contains("+0:03"))
                XCTAssertEqual(d.timerNotification(at: t.now.addingTimeInterval(30))?.line.scenario,.backgroundOver)
                _ = d.handle(.nextSetStarted)
                XCTAssertNil(d.timerNotification())
                _ = d.handle(.setLogged(logged()))
                XCTAssertNil(d.forgottenReminder(at: t.now.addingTimeInterval(2699)))
                XCTAssertEqual(d.forgottenReminder(at: t.now.addingTimeInterval(2700))?.line.scenario,.forgotten)
            }
        }
    }
}
