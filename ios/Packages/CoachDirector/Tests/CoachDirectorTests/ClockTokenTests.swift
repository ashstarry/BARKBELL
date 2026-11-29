// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
@testable import CoachDirector

final class ClockTokenTests: XCTestCase {
    func testTokensInBothLanguages() throws {
        let rows = [("overtime",45,"0:45"),("overtime",135,"2:15"),("overtime",600,"10:00"),("overtime",3725,"62:05"),("seconds",90,"1:30"),("sleep",280,"4h 40m"),("sleep",300,"5h"),("sleep",45,"45m")]
        for lang in Language.allCases {
            for (key, value, expected) in rows {
                let scenario: Scenario = key == "sleep" ? .lowSleep : key == "seconds" ? .liveRest : .liveOver
                let text = "{\(key)}"
                let pack = try LinePack.load(data([row("clock",scenario,en:text,es:text)]))
                let t = Timebox()
                var d = director(pack,t)
                d.settings.language = lang
                XCTAssertEqual(d.deal(Opportunity(scenario, values: [key: Double(value)]), now: t.now, foreground: false)?.text, expected)
            }
        }
    }
    func testOneThousandDeadlinePicks() throws {
        let pack = try LinePack.load(data([row("plain",.backgroundOver),row("time",.backgroundOver,en:"{overtime}", es:"{overtime}")]))
        let t = Timebox()
        var eligible = 0
        for seed in 0..<1000 {
            var d = Director(pack: pack, clock: { t.now }, random: Dice(seed: UInt64(seed)))
            _ = d.handle(.workoutStarted(id: "hour"))
            _ = d.handle(.restStarted(id: "rest", duration: 90, heavy: false))
            var later = d
            XCTAssertEqual(d.timerNotification(at: t.now.addingTimeInterval(90))?.line.id, "plain")
            if later.timerNotification(at: t.now.addingTimeInterval(120))?.line.id == "time" { eligible += 1 }
        }
        XCTAssertGreaterThan(eligible, 0)
        print("deadline token picks 0/1000; +30s token picks \(eligible)/1000")
    }
}
