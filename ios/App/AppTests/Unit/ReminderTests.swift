// SPDX-License-Identifier: AGPL-3.0-only
import CoachDirector
import XCTest
import UserNotifications
@testable import BARKBELL

// All table values are loaded from task004_cases in the test bundle.
final class ReminderTimeTests: XCTestCase {
    struct Row: Decodable { let now: String, starts: [String], fireMinute: Int }
    func testReference() throws {
        for row in try Task004Cases.rows("fireMinute",Row.self) {
            XCTAssertEqual(fireMinute(now:Task004Cases.date(row.now),starts:row.starts.map(Task004Cases.date),calendar:Task004Cases.calendar),row.fireMinute)
        }
    }
}
final class ReminderPlanTests: XCTestCase {
    struct Expected: Decodable { let at: String, level: ReminderLevel, days: Int }
    struct Row: Decodable {
        let name, now: String
        let trainingDays: [Int], missed: Int, completedToday: Bool, shieldUntil: String?, notifications: Bool, restDays: [String], fireMinute: Int
        let reminders: [Expected]
        func plan() -> [TrainingReminder] {
            reminderPlan(now:Task004Cases.date(now),calendar:Task004Cases.calendar,trainingDays:Set(trainingDays),missed:missed,completedToday:completedToday,
                         shieldUntil:shieldUntil.map(Task004Cases.date),notifications:notifications,restDays:Set(restDays.map(Task004Cases.date)),fireMinute:fireMinute)
        }
    }
    func testReference() throws {
        for row in try Task004Cases.rows("reminderPlan",Row.self) {
            XCTAssertEqual(row.plan(),row.reminders.map { .init(at:Task004Cases.date($0.at),level:$0.level,days:$0.days) },row.name)
        }
    }
}
@MainActor final class ReminderSchedulerTests: XCTestCase {
    final class Fake: NudgeCentre {
        var granted = true, adds = 0
        var requests: [String:UNNotificationRequest] = [:]
        func permitted() async -> Bool { granted }
        func pending() async -> [UNNotificationRequest] { Array(requests.values) }
        func remove(_ ids: [String]) { for id in ids { requests.removeValue(forKey:id) } }
        func add(_ r: UNNotificationRequest) async throws { requests[r.identifier] = r; adds += 1 }
    }
    func testSchedulingPermissionsReplacementAndRotation() async throws {
        let pack = try XCTUnwrap(LocalCoachState.pack)
        // 3,608 before TASK-033, plus its 352 chatter lines.
        XCTAssertEqual(pack.lines.count,3960)
        let cases = try Task004Cases.rows("reminderPlan",ReminderPlanTests.Row.self)
        var plan = try XCTUnwrap(cases.first).plan()
        let fake = Fake()
        let service = ReminderScheduler(centre:fake,calendar:Task004Cases.calendar,pack:pack,defaults:try XCTUnwrap(UserDefaults(suiteName:UUID().uuidString))) {
            NudgeInput(plan:plan,coach:.mack,tier:.chill,language:.en,address:.neutral)
        }
        let ids = ["2026-11-26","2026-11-27","2026-11-30"].map { "barkbell.nudge."+$0 }
        for take in 1...3 {
            await service.reschedule()
            XCTAssertEqual(fake.requests.keys.sorted(),ids)
            let rows = try ids.map { try XCTUnwrap(fake.requests[$0]) }
            XCTAssertEqual(rows.first?.content.userInfo["soundName"] as? String,"mack.nudge.\(take).en.caf")
            XCTAssertEqual(Set(rows.map(\.content.body)).count,3)
            for request in rows {
                XCTAssertEqual(request.content.title,"Mack")
                XCTAssertFalse(request.content.body.contains("{"))
                let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
                XCTAssertEqual(trigger.dateComponents.hour,17); XCTAssertEqual(trigger.dateComponents.minute,30)
            }
            let id = rows.last?.content.userInfo["lineID"] as? String
            XCTAssertEqual(pack.lines.first { $0.id == id }?.scenario,.notifyLast)
        }
        fake.granted = false; fake.adds = 0
        await service.reschedule()
        XCTAssertTrue(fake.requests.isEmpty); XCTAssertEqual(fake.adds,0)
        fake.granted = true; await service.reschedule()
        fake.requests["barkbell.rest"] = .init(identifier:"barkbell.rest",content:UNMutableNotificationContent(),trigger:nil)
        plan = try XCTUnwrap(cases.first { $0.name == "shield with no end" }).plan()
        await service.reschedule()
        XCTAssertEqual(Array(fake.requests.keys),["barkbell.rest"])
    }
    func testAllCoachesTiersLanguagesAndAddresses() throws {
        let pack = try XCTUnwrap(LocalCoachState.pack)
        for coach in Coach.allCases { for tier in Tier.allCases { for language in Language.allCases {
            for address in language == .es ? [Address.male,.female] : [.neutral] {
                var settings = CoachSettings(); settings.coach=coach; settings.tier=tier; settings.language=language; settings.address=address
                var d = CoachDirector(pack:pack,settings:settings,clock:Date.init,random:SystemRandomNumberGenerator())
                for level in ReminderLevel.allCases {
                    let m = try XCTUnwrap(d.reminder(level:level,days:3),"\(coach) \(tier) \(language) \(level)")
                    XCTAssertFalse(m.text.isEmpty || m.text.contains("{"))
                    XCTAssertEqual(m.text,m.line.text[language].resolve(address).replacingOccurrences(of:"{days}",with:"3"))
                }
            }
        } } }
    }
}
