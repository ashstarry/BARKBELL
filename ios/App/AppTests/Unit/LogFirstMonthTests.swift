// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest

@testable import BARKBELL

/// TASK-028 B1–B3: the 36-month window and the first-month rules of the LOG tab.
final class LogFirstMonthTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 1
        return calendar
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // MARK: HistoryWindow

    func testCutoffIsTheStartOfTheSameDay36MonthsBack() {
        let today = day(2026, 11, 27, 18, 30)
        let cutoff = HistoryWindow.cutoff(today: today, calendar: calendar)
        XCTAssertEqual(cutoff, day(2023, 11, 27))
        XCTAssertLessThan(day(2023, 11, 26, 23, 59), cutoff, "the day before is more than 36 months back")
        XCTAssertGreaterThanOrEqual(day(2023, 11, 27, 6), cutoff, "the very day 36 months back is kept")
        // A day that does not exist 36 months back clamps to the month's last day.
        XCTAssertEqual(HistoryWindow.cutoff(today: day(2028, 2, 29, 9), calendar: calendar), day(2025, 2, 28))
        XCTAssertEqual(HistoryWindow.cutoff(today: day(2026, 3, 31, 9), calendar: calendar), day(2023, 3, 31))
    }

    func testLogGoesBack36MonthsBeforeTheCurrentMonth() {
        let today = day(2026, 11, 27, 18)
        XCTAssertEqual(HistoryWindow.earliestMonth(today: today, calendar: calendar), day(2023, 11, 1))
        XCTAssertTrue(HistoryWindow.canGoBack(from: day(2026, 11, 1), today: today, calendar: calendar))
        XCTAssertTrue(HistoryWindow.canGoBack(from: day(2023, 12, 1), today: today, calendar: calendar))
        XCTAssertFalse(HistoryWindow.canGoBack(from: day(2023, 11, 1), today: today, calendar: calendar))
        XCTAssertFalse(HistoryWindow.canGoBack(from: day(2023, 10, 1), today: today, calendar: calendar))
        // The 36 back steps from the current month all land inside, the 37th does not exist.
        var month = day(2026, 11, 1), steps = 0
        while HistoryWindow.canGoBack(from: month, today: today, calendar: calendar) {
            month = calendar.date(byAdding: .month, value: -1, to: month)!
            steps += 1
        }
        XCTAssertEqual(steps, 36)
    }

    // MARK: LogFirstMonth

    func testFirstDayIsSetupOrOlderHistory() {
        let pact = day(2026, 11, 26, 21, 15)
        XCTAssertEqual(LogFirstMonth.firstDay(pact: pact, earliestWorkout: nil, calendar: calendar), day(2026, 11, 26))
        XCTAssertEqual(LogFirstMonth.firstDay(pact: pact, earliestWorkout: day(2026, 11, 27, 7), calendar: calendar),
                       day(2026, 11, 26), "a later workout does not move the first day")
        XCTAssertEqual(LogFirstMonth.firstDay(pact: pact, earliestWorkout: day(2025, 3, 4, 7), calendar: calendar),
                       day(2025, 3, 4), "imported history older than setup moves it back")
        XCTAssertEqual(LogFirstMonth.firstDay(pact: nil, earliestWorkout: day(2025, 3, 4, 7), calendar: calendar), day(2025, 3, 4))
        XCTAssertNil(LogFirstMonth.firstDay(pact: nil, earliestWorkout: nil, calendar: calendar))
    }

    func testNextTrainingDayIsOnlyTheFirstPlannedDayAfterToday() {
        // Mon / Wed / Fri (Calendar weekdays 2, 4, 6).
        let plan: (Date) -> Bool = { [calendar] in [2, 4, 6].contains(calendar.component(.weekday, from: $0)) }
        // Thursday 26 Nov 2026 → Friday the 27th.
        XCTAssertEqual(LogFirstMonth.nextTrainingDay(after: day(2026, 11, 26, 9), calendar: calendar, holdsSession: plan),
                       day(2026, 11, 27))
        // Friday the 27th (a training day itself) → Monday the 30th, never today.
        XCTAssertEqual(LogFirstMonth.nextTrainingDay(after: day(2026, 11, 27, 9), calendar: calendar, holdsSession: plan),
                       day(2026, 11, 30))
        // Monday the 30th → Wednesday 2 December, across the month.
        XCTAssertEqual(LogFirstMonth.nextTrainingDay(after: day(2026, 11, 30, 9), calendar: calendar, holdsSession: plan),
                       day(2026, 12, 2))
        XCTAssertNil(LogFirstMonth.nextTrainingDay(after: day(2026, 11, 30), calendar: calendar) { _ in false })
    }

    func testChalkNoteNeedsWholeBlankRowsAboveToday() {
        // November 2026 starts on a Sunday (no empty cell before the 1st).
        func before(_ first: Int, count: Int = 30) -> [Bool] { (1...count).map { $0 < first } }
        XCTAssertEqual(LogFirstMonth.blankRows(leading: 0, beforeStart: before(26), today: 26), 3, "the mock-up: rows 1–21")
        XCTAssertEqual(LogFirstMonth.blankRows(leading: 0, beforeStart: before(9), today: 9), 1, "one row: 1–7")
        XCTAssertEqual(LogFirstMonth.blankRows(leading: 0, beforeStart: before(8), today: 8), 1, "today opens the second row")
        XCTAssertEqual(LogFirstMonth.blankRows(leading: 0, beforeStart: before(2), today: 2), 0, "today in the first row")
        XCTAssertEqual(LogFirstMonth.blankRows(leading: 0, beforeStart: before(20), today: 26), 2,
                       "set up on the 20th: the third row holds squares, only rows 1–14 are blank")
        XCTAssertEqual(LogFirstMonth.blankRows(leading: 0, beforeStart: before(1), today: 26), 0, "set up before this month")
        XCTAssertEqual(LogFirstMonth.blankRows(leading: 0, beforeStart: before(26), today: nil), 0, "not today's month")
        // September 2023 starts on a Friday (five empty cells): set up on the 3rd, today the 3rd → the first row
        // still holds the 1st and 2nd as numbers only, so it is blank.
        XCTAssertEqual(LogFirstMonth.blankRows(leading: 5, beforeStart: before(3), today: 3), 1)
        XCTAssertEqual(LogFirstMonth.blankRows(leading: 5, beforeStart: before(2), today: 3), 0, "the 2nd has a square")
    }
}
