// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest

@testable import BARKBELL

/// TASK-028 A4: which session lands in which group of the Plan page (`PlanWeekPresenter.groups`). The strip's week is
/// Sun 22 – Sat 28 November 2026; `later` is what the store's coming days hold (today and the six after it).
final class PlanGroupsTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    private func date(_ day: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: day))! }
    private func names(_ id: UUID) -> String { [a: "Full Body A", b: "Full Body B", c: "Full Body C", d: "Upper B"][id] ?? "" }

    private func presenter(today: Int, shieldThrough: Int? = nil) -> PlanWeekPresenter {
        PlanWeekPresenter(copy: TrainingCopy(locale: Locale(identifier: "en_US")), locale: Locale(identifier: "en_US"),
                          calendar: calendar, shieldThrough: shieldThrough.map(date), today: date(today))
    }

    /// The week Sun 22 … Sat 28: `plan` maps a day of the month to its kind and session.
    private func week(today: Int, _ plan: [Int: (PlanDayKind, UUID?)]) -> [PlanWeekDay] {
        (22...28).map { day in
            let (kind, id) = plan[day] ?? (day > today ? .upcoming : .rest, nil)
            let session = id.map { PlanSession(routineID: $0, name: names($0), origin: date(day), makeUpOf: nil) }
            return PlanWeekDay(date: date(day), isToday: day == today, kind: kind, session: session, targets: [])
        }
    }

    /// The store's coming days from `today` (days of the month; 29 … are next week).
    private func later(_ plan: [Int: UUID]) -> [PlanLater] {
        plan.map { PlanLater(date: date($0.key), routineID: $0.value, name: names($0.value), lifts: 6, cardio: 20) }
    }

    private func strip(_ days: [Int]) -> [Int] { days.map { $0 - 22 } }

    /// Set up on a Friday, Mon / Wed / Fri: today's card, then next week's Monday and Wednesday.
    func testFridayStart() {
        let days = week(today: 27, [27: (.pending, c)])
        let groups = presenter(today: 27).groups(days, later: later([27: c, 30: a, 32: b]))
        XCTAssertEqual(groups.cards, strip([27]))
        XCTAssertEqual(groups.done, [])
        XCTAssertEqual(groups.next.map(\.routineID), [a, b])
        XCTAssertEqual(groups.next.map(\.date), [date(30), date(32)])
    }

    /// Thursday of a four-day week: Monday and Tuesday trained, today and Friday still to do, nothing next week.
    func testMidWeek() {
        let days = week(today: 26, [23: (.trained, a), 24: (.trained, b), 26: (.pending, c), 27: (.upcoming, d)])
        let groups = presenter(today: 26).groups(days, later: later([26: c, 27: d, 30: a, 31: b]))
        XCTAssertEqual(groups.cards, strip([26, 27]))
        XCTAssertEqual(groups.done, strip([23, 24]))
        XCTAssertEqual(groups.next, [])
    }

    /// Tuesday missed (no shift): it waits under NEXT WEEK on next Tuesday; Monday done; today and Friday are cards.
    func testMissedDayGoesToNextWeek() {
        let days = week(today: 26, [23: (.trained, a), 24: (.missed, b), 26: (.pending, c), 27: (.upcoming, d)])
        let groups = presenter(today: 26).groups(days, later: later([26: c, 27: d, 30: a, 31: b]))
        XCTAssertEqual(groups.cards, strip([26, 27]))
        XCTAssertEqual(groups.done, strip([23]))
        XCTAssertEqual(groups.next.map(\.routineID), [b])
        XCTAssertEqual(groups.next.map(\.date), [date(31)])
    }

    /// Saturday after a full week: every workout once, under DONE; no card and no repeat under NEXT WEEK.
    func testFinishedWeek() {
        let days = week(today: 28, [23: (.trained, a), 25: (.trained, b), 27: (.trained, c)])
        let groups = presenter(today: 28).groups(days, later: later([30: a, 32: b, 34: c]))
        XCTAssertEqual(groups.cards, [])
        XCTAssertEqual(groups.done, strip([23, 25, 27]))
        XCTAssertEqual(groups.next, [])
    }

    /// Today trained and nothing else left this week: today's session is done, the others come next week.
    func testTrainedTodayLastOfTheWeek() {
        let days = week(today: 27, [27: (.trained, c)])
        let groups = presenter(today: 27).groups(days, later: later([30: a, 32: b]))
        XCTAssertEqual(groups.cards, [])
        XCTAssertEqual(groups.done, strip([27]))
        XCTAssertEqual(groups.next.map(\.routineID), [a, b])
    }

    /// A shield from Wednesday to Saturday: Monday done; Wednesday's and Friday's sessions under NEXT WEEK, Friday's on
    /// its own weekday next week although the store's days stop at next Wednesday.
    func testShieldWeek() {
        let days = week(today: 26, [23: (.trained, a), 25: (.shield, b), 26: (.shield, nil), 27: (.upcoming, c)])
        let groups = presenter(today: 26, shieldThrough: 28).groups(days, later: later([27: c, 30: a, 32: b]))
        XCTAssertEqual(groups.cards, [])
        XCTAssertEqual(groups.done, strip([23]))
        XCTAssertEqual(groups.next.map(\.routineID), [b, c])
        XCTAssertEqual(groups.next.map(\.date), [date(32), date(34)])
    }

    /// The rows the page draws come from the same groups (one per workout, by day, next week's with its cardio).
    func testBuiltRows() {
        let days = week(today: 27, [23: (.trained, a), 27: (.pending, c)])
        let built = presenter(today: 27).build(days, later: later([27: c, 30: a, 32: b])) { _ in (6, 18, 20) }
        XCTAssertEqual(built.sessions.map(\.title), ["Full body C"])
        XCTAssertEqual(built.done.map(\.day), ["MON"])
        XCTAssertEqual(built.done.map(\.routineID), [a])
        XCTAssertEqual(built.next.map(\.day), ["WED"])
        XCTAssertEqual(built.next.map(\.cardio), ["+20 cardio"])
    }
}
