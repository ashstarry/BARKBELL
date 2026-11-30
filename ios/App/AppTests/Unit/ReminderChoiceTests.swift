// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
@testable import BARKBELL

/// The picked reminder time (starter guide "I call you", Settings › Reminders): once picked it wins over the estimate;
/// without a pick the old rule (6 PM − 30 min, or usual start − 30 min, clamped 7:00–21:00) stands.
final class ReminderChoiceTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 6))! }
    /// Three recent workouts started at 7:12 AM: the estimate learns 6:40 → clamped to 7:00.
    private var early: [Date] {
        [3, 2, 1].map { calendar.date(from: DateComponents(year: 2026, month: 11, day: 26 - $0, hour: 7, minute: 12))! }
    }

    func testPickedTimeWinsOverHistoryAndDefault() {
        XCTAssertEqual(usualReminderTime(now: now, starts: [], chosen: 690, calendar: calendar),
                       ReminderTime(minute: 690, learned: false, chosen: true))
        XCTAssertEqual(usualReminderTime(now: now, starts: early, chosen: 1200, calendar: calendar).minute, 1200)
        XCTAssertEqual(fireMinute(now: now, starts: early, chosen: 1200, calendar: calendar), 1200)
    }

    func testNoPickKeepsTheOldRule() {
        XCTAssertEqual(usualReminderTime(now: now, starts: [], chosen: nil, calendar: calendar),
                       ReminderTime(minute: 1050, learned: false))
        XCTAssertEqual(usualReminderTime(now: now, starts: early, chosen: nil, calendar: calendar),
                       ReminderTime(minute: 420, learned: true))
        XCTAssertEqual(usualReminderTime(now: now, starts: early, chosen: nil, calendar: calendar),
                       usualReminderTime(now: now, starts: early, calendar: calendar))
    }

    func testPickedTimeIsNotClampedButNonsenseIsIgnored() {
        // A pick outside the estimate's 7:00–21:00 window is kept as picked, to the minute.
        XCTAssertEqual(fireMinute(now: now, starts: [], chosen: 0, calendar: calendar), 0)
        XCTAssertEqual(fireMinute(now: now, starts: [], chosen: 5 * 60 + 13, calendar: calendar), 313)
        XCTAssertEqual(fireMinute(now: now, starts: [], chosen: 1439, calendar: calendar), 1439)
        // Not a minute of a day: the estimate stands.
        for bad in [-1, 1440, 99_999] {
            XCTAssertEqual(usualReminderTime(now: now, starts: early, chosen: bad, calendar: calendar),
                           ReminderTime(minute: 420, learned: true), "\(bad)")
        }
    }

    func testStoredPickRoundTripsAndClears() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        XCTAssertNil(ReminderChoice.minute(in: defaults))
        ReminderChoice.store(1050, in: defaults)
        XCTAssertEqual(ReminderChoice.minute(in: defaults), 1050)
        ReminderChoice.store(0, in: defaults)
        XCTAssertEqual(ReminderChoice.minute(in: defaults), 0)
        ReminderChoice.store(nil, in: defaults)
        XCTAssertNil(ReminderChoice.minute(in: defaults))
        ReminderChoice.store(2000, in: defaults)
        XCTAssertNil(ReminderChoice.minute(in: defaults))
        defaults.set("17:30", forKey: ReminderChoice.key)
        XCTAssertNil(ReminderChoice.minute(in: defaults))
        defaults.set(-5, forKey: ReminderChoice.key)
        XCTAssertNil(ReminderChoice.minute(in: defaults))
    }

    func testPlanFiresAtThePickedMinute() {
        let minute = fireMinute(now: now, starts: early, chosen: 6 * 60 + 45, calendar: calendar)
        let plan = reminderPlan(now: now, calendar: calendar, trainingDays: Set(1...7), missed: 0, completedToday: false,
                                shieldUntil: nil, notifications: true, restDays: [], fireMinute: minute)
        XCTAssertEqual(plan.count, 3)
        // 6:00 now, picked 6:45: today's nudge is still ahead.
        XCTAssertEqual(plan.first?.at, calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 6, minute: 45)))
    }

    func testSettingsLineNamesAPickedTime() {
        let en = Locale(identifier: "en_US")
        let picked = RemindersPanel.line(ReminderTime(minute: 690, learned: false, chosen: true), copy: TrainingCopy(locale: en), locale: en)
        let estimate = RemindersPanel.line(ReminderTime(minute: 690, learned: true), copy: TrainingCopy(locale: en), locale: en)
        XCTAssertNotEqual(picked, estimate)
        XCTAssertTrue(picked.replacingOccurrences(of: "\u{202F}", with: " ").contains("11:30 AM"))
    }
}
