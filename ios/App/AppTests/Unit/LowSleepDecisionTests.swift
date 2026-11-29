// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
@testable import BARKBELL

final class LowSleepDecisionTests: XCTestCase {
    private let zone = TimeZone(identifier: "America/Los_Angeles")!
    // All afternoon/evening times belong to the previous calendar day.
    private func time(_ hhmm: Int) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c.date(from: DateComponents(year: 2026, month: 11, day: hhmm >= 1300 ? 24 : 25, hour: hhmm / 100, minute: hhmm % 100))!
    }
    private func sleep(_ start: Int, _ end: Int, _ kind: SleepKind = .asleepCore) -> SleepInterval {
        SleepInterval(start: time(start), end: time(end), kind: kind)
    }
    private func heart(_ start: Int, _ end: Int) -> [Date] {
        stride(from: time(start).timeIntervalSince1970, through: time(end).timeIntervalSince1970, by: 300).map(Date.init(timeIntervalSince1970:))
    }
    func testElevenNights() {
        let cases: [([SleepInterval], [Date], SleepDecision)] = [
            ([],[],.noData),
            ([sleep(2300,700,.inBed)],[],.noData),
            ([sleep(2330,500)],heart(2200,510),.low(330)),
            ([sleep(2300,630)],heart(2130,640),.ok(450)),
            ([sleep(2300,500)],heart(2130,500),.ok(360)),
            ([sleep(300,600)],heart(255,600),.noData),
            ([sleep(2300,100),sleep(400,600)],heart(2200,110)+heart(350,600),.noData),
            ([sleep(2300,100),sleep(100,230,.asleepDeep),sleep(230,450,.asleepREM)],heart(2200,450),.low(350)),
            ([sleep(2300,430),sleep(2300,430)],heart(2200,430),.low(330)),
            ([sleep(1400,1530),sleep(2300,510)],heart(1300,510),.ok(370)),
            ([sleep(2300,400),sleep(400,440,.awake),sleep(440,530)],heart(2200,530),.low(350))
        ]
        for (index,row) in cases.enumerated() {
            let assessment = SleepAssessment.evaluate(samples: row.0, watchHeartRates: row.1, at: time(1200), zone: zone)
            XCTAssertEqual(assessment.decision, row.2, "case \(index+1)")
            print("SLEEP_CASE \(index+1) \(assessment.decision)")
        }
    }
}
