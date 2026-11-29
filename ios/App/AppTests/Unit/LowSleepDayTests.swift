// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
import BarkbellData
import SwiftData
import OpenGymCore
@testable import BARKBELL

@MainActor final class LowSleepDayTests: XCTestCase {
    private func diary() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("days.json")
    }
    /// Noon today: the check deliberately judges nothing before 04:00, so these tests must not run on the wall clock
    /// (they failed when the suite ran between midnight and four in the morning).
    private let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    private func make(_ enabled: Bool) throws -> LowSleepDay {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(enabled, forKey: "sleepCheckEnabled")
        let noon = noon
        return LowSleepDay(defaults: defaults, historyURL: diary(), now: { noon })
    }
    private let night = SleepAssessment(minutes: 280, largestHeartRateGap: 300, decision: .low(280))
    func testOneReadAndPromptPerDay() async throws {
        let day = try make(true)
        var reads = 0
        let first = await day.evaluate { _ in reads += 1; return self.night }
        let second = await day.evaluate { _ in reads += 1; return self.night }
        XCTAssertEqual(first,.prompt(280))
        XCTAssertNil(second)
        XCTAssertEqual(reads,1)
    }
    func testLighterTargets() async throws {
        let day = try make(true)
        _ = await day.evaluate { _ in self.night }
        XCTAssertTrue(day.choose(.trainLighter))
        let bar = try XCTUnwrap(ExerciseCatalogue()["0025"]?.movement)
        let kg = day.target(Mass.pounds(205).kilograms, for: bar, unit: .lb, day: noon)
        XCTAssertEqual(Mass.kilograms(kg).value(in:.lb),155,accuracy:0.00001)
        XCTAssertEqual(day.target(100, for: bar, unit: .kg, day: noon),75)
        XCTAssertFalse(day.choose(.restToday))
    }
    func testRestPreservesStreakAndSkipsNudge() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        var date = noon
        defaults.set(true, forKey:"sleepCheckEnabled")
        let url = diary()
        let day = LowSleepDay(defaults:defaults, historyURL:url, now:{date})
        _ = await day.evaluate { _ in self.night }
        XCTAssertTrue(day.choose(.restToday))
        let rest = date
        date = Calendar.current.date(byAdding:.day,value:1,to:rest)!
        let restored = LowSleepDay(defaults:defaults,historyURL:url,now:{date})
        XCTAssertFalse(restored.shouldNudge(on:rest))
        XCTAssertTrue(restored.shouldNudge(on:date))
        XCTAssertEqual(restored.streak(previous:7,on:rest,attendance:.missed),7)
    }
    func testDisabledSkipsEvaluation() async throws {
        let day = try make(false)
        var reads = 0
        let answer = await day.evaluate { _ in reads += 1; return self.night }
        XCTAssertNil(answer)
        XCTAssertEqual(reads,0)
    }

    private func exerciseTiming(_ steps: [(String,SleepDecision,Int,SleepDecision?,LowSleepDay.Prompt?)]) async throws -> Int {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        defaults.set(true, forKey: "sleepCheckEnabled")
        var date = Task004Cases.date("2026-11-26"), calls = 0
        let day = LowSleepDay(defaults:defaults, historyURL:diary(),calendar:Task004Cases.calendar,now:{date})
        for (time,reading,expectedCalls,stored,prompt) in steps {
            date = Task004Cases.date("2026-11-26T" + time)
            _ = await day.evaluate { _ in
                calls += 1
                let minutes: Int
                switch reading { case .ok(let m), .low(let m): minutes = m; case .noData: minutes = 0 }
                return SleepAssessment(minutes:minutes,largestHeartRateGap:nil,decision:reading)
            }
            XCTAssertEqual(calls,expectedCalls)
            XCTAssertEqual(day.assessment?.decision,stored)
            XCTAssertEqual(day.prompt,prompt)
        }
        return calls
    }
    func testMidnightThenMorning() async throws {
        let calls = try await exerciseTiming([("00:30",.noData,0,nil,nil),("07:10",.low(330),1,.low(330),.prompt(330))])
        XCTAssertEqual(calls,1)
    }
    func testNoDataReplacedBeforeNoon() async throws {
        let calls = try await exerciseTiming([("06:00",.noData,1,.noData,nil),("09:00",.ok(400),2,.ok(400),nil),("10:00",.noData,2,.ok(400),nil)])
        XCTAssertEqual(calls,2)
    }
    func testNoDataIsFinalAfterNoon() async throws {
        let calls = try await exerciseTiming([("06:00",.noData,1,.noData,nil),("13:00",.ok(400),1,.noData,nil)])
        XCTAssertEqual(calls,1)
    }
}
