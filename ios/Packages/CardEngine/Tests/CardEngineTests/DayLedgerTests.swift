// SPDX-License-Identifier: AGPL-3.0-only

import CardEngine
import XCTest

/// A plan in November 2026 (Los Angeles). Monday 2 November is the first day of the plan ("week 1").
/// Day numbers below are November dates: Mon 2, Tue 3, Wed 4, Thu 5, Fri 6, Sat 7, Sun 8, Mon 9 …
struct PlanScenario {
    var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()
    var input: DayLedgerInput

    init(days: [Int] = [1, 3, 5], shift: Bool = false, start: Int = 2) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        self.calendar = calendar
        let first = calendar.date(from: DateComponents(year: 2026, month: 11, day: start, hour: 9))!
        input = DayLedgerInput(calendar: calendar, planStart: first, now: first, trainingDays: days)
        input.shiftMissed = shift
    }

    /// Start of a November day (days past 30 run into December).
    func day(_ n: Int) -> Date {
        calendar.startOfDay(for: calendar.date(from: DateComponents(year: 2026, month: 11, day: n, hour: 12))!)
    }
    func at(_ n: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: n, hour: hour))!
    }
    mutating func trained(_ days: Int...) { for n in days { input.trained.insert(day(n)) } }
    mutating func unwell(_ days: Int...) { for n in days { input.unwell.insert(day(n)) } }
    mutating func sleepRest(_ days: Int...) { for n in days { input.sleepRest.insert(day(n)) } }
    mutating func shield(_ days: ClosedRange<Int>) { for n in days { input.shield.insert(day(n)) } }
    mutating func move(on n: Int, from: Int, to: Int) {
        input.moves.append(SessionMove(at: at(n, 10), from: day(from), to: day(to)))
    }
    func ledger(_ n: Int, _ hour: Int) -> DayLedger {
        var copy = input
        copy.now = at(n, hour)
        return DayLedger(copy)
    }
}

final class DayLedgerTests: XCTestCase {
    /// TASK-012 Part A table: plan Mon / Wed / Fri, start Monday of week 1, shift off unless stated.
    func testStreakTable() {
        struct Row {
            let number: Int
            let shift: Bool
            let build: (inout PlanScenario) -> Void
            let day: Int, hour: Int
            let streak: Int
        }
        let rows: [Row] = [
            Row(number: 1, shift: false, build: { $0.trained(2) }, day: 2, hour: 20, streak: 1),
            Row(number: 2, shift: false, build: { $0.trained(2) }, day: 3, hour: 12, streak: 2),
            Row(number: 3, shift: false, build: { $0.trained(2) }, day: 4, hour: 8, streak: 2),
            Row(number: 4, shift: false, build: { $0.trained(2, 4, 6) }, day: 9, hour: 8, streak: 7),
            Row(number: 5, shift: false, build: { $0.trained(2) }, day: 5, hour: 12, streak: 0),
            Row(number: 6, shift: false, build: { $0.trained(2, 6) }, day: 6, hour: 20, streak: 1),
            Row(number: 7, shift: false, build: { $0.trained(2) }, day: 8, hour: 12, streak: 0),
            Row(number: 8, shift: false, build: { _ in }, day: 8, hour: 12, streak: 0),
            Row(number: 9, shift: false, build: { $0.trained(2); $0.unwell(4) }, day: 5, hour: 12, streak: 4),
            Row(number: 10, shift: false, build: { $0.trained(2); $0.sleepRest(4) }, day: 5, hour: 12, streak: 4),
            Row(number: 11, shift: false, build: { $0.trained(2, 6); $0.shield(3...5) }, day: 6, hour: 20, streak: 2),
            Row(number: 12, shift: false, build: { $0.trained(2, 4, 6); $0.shield(3...5) }, day: 6, hour: 20, streak: 3),
            Row(number: 13, shift: true, build: { $0.trained(2) }, day: 5, hour: 8, streak: 2),
            Row(number: 14, shift: true, build: { $0.trained(2, 5) }, day: 5, hour: 20, streak: 4),
            Row(number: 15, shift: true, build: { $0.trained(2) }, day: 6, hour: 8, streak: 0),
            // Row 16: a workout ended 60 s after its start with nothing logged is not a streak day, so the day has
            // no `trained` fact (the app-level rule is covered by `DayLedgerAppTests`).
            Row(number: 16, shift: false, build: { _ in }, day: 2, hour: 20, streak: 0),
        ]
        for row in rows {
            var scenario = PlanScenario(shift: row.shift)
            row.build(&scenario)
            XCTAssertEqual(scenario.ledger(row.day, row.hour).streak, row.streak, "row \(row.number)")
        }
        // The kinds behind a few rows.
        var s = PlanScenario(shift: true)
        s.trained(2)
        XCTAssertEqual(s.ledger(5, 8).kind(on: s.day(4)), .pending)
        XCTAssertEqual(s.ledger(5, 8).kind(on: s.day(5)), .pending)
        s.trained(5)
        XCTAssertEqual(s.ledger(5, 20).kind(on: s.day(4)), .madeUp)
        var off = PlanScenario()
        off.trained(2)
        XCTAssertEqual(off.ledger(8, 12).kind(on: off.day(4)), .missed)
        XCTAssertEqual(off.ledger(8, 12).kind(on: off.day(6)), .missed)
        XCTAssertEqual(off.ledger(8, 12).kind(on: off.day(7)), .rest)
    }

    func testLongestStreakNeverDrops() {
        var s = PlanScenario()
        s.trained(2, 4, 6)
        XCTAssertEqual(s.ledger(9, 20).streak, 7)
        XCTAssertEqual(s.ledger(9, 20).longest, 7)
        // Nothing on Mon 9 and Wed 11: broken on Tue 10 (Mon over), longest stays.
        let broken = s.ledger(12, 12)
        XCTAssertEqual(broken.streak, 0)
        XCTAssertEqual(broken.longest, 7)
        s.trained(13)
        let again = s.ledger(13, 20)
        XCTAssertEqual(again.streak, 1)
        XCTAssertEqual(again.longest, 7)
        var previous = 0
        for day in 2...20 {
            let longest = s.ledger(day, 23).longest
            XCTAssertGreaterThanOrEqual(longest, previous, "day \(day)")
            previous = longest
        }
    }

    func testMissedCountForReminders() {
        var s = PlanScenario()
        s.trained(2)
        XCTAssertEqual(s.ledger(3, 12).missedSinceLastTraining(), 0)
        XCTAssertEqual(s.ledger(7, 12).missedSinceLastTraining(), 2)
        s.shield(6...6)
        XCTAssertEqual(s.ledger(7, 12).missedSinceLastTraining(), 1)
    }

    func testTrainingWeekStartsOnSundayLikeThePlanStrip() {
        let s = PlanScenario()
        XCTAssertEqual(TrainingWeek.start(of: s.at(4, 12), calendar: s.calendar), s.day(1))
        XCTAssertEqual(TrainingWeek.start(of: s.at(1, 0), calendar: s.calendar), s.day(1))
        XCTAssertEqual(TrainingWeek.start(of: s.at(7, 23), calendar: s.calendar), s.day(1))
        XCTAssertEqual(TrainingWeek.days(containing: s.at(8, 1), calendar: s.calendar).first, s.day(8))
        XCTAssertEqual(TrainingWeek.isoWeekday(s.day(2), calendar: s.calendar), 1)
        XCTAssertEqual(TrainingWeek.isoWeekday(s.day(8), calendar: s.calendar), 7)
    }

    func testPerfectWeekEnd() {
        var s = PlanScenario()
        s.trained(2, 4, 6)
        XCTAssertTrue(s.ledger(6, 20).completesPerfectWeek(on: s.day(6)))
        XCTAssertFalse(s.ledger(4, 20).completesPerfectWeek(on: s.day(4)))
        var miss = PlanScenario()
        miss.trained(2, 6)
        XCTAssertFalse(miss.ledger(6, 20).completesPerfectWeek(on: miss.day(6)))
        // A week cut short by the Sunday start: the strip's week is Sun 1 – Sat 7; Fri 6 is its last session.
        var shield = PlanScenario()
        shield.trained(2, 6)
        shield.shield(4...4)
        XCTAssertTrue(shield.ledger(6, 20).completesPerfectWeek(on: shield.day(6)))
    }

    /// FIXLIST-001 item 1: rows that lie wholly before the pact are `notStarted`, never `clean`; a row the plan
    /// started inside is judged normally; a late start reaches the gold month only with 8 trained days.
    func testRowsBeforePlanStartAreNotStarted() {
        // A brand-new user: the pact is signed on Monday 23 November, the day it is evaluated.
        let fresh = PlanScenario(start: 23)
        let first = fresh.ledger(23, 10).monthProgress(containing: fresh.day(23))
        XCTAssertEqual(first.rows.map(\.state), [.notStarted, .notStarted, .notStarted, .upcoming])
        XCTAssertEqual(first.trainedDays, 0)
        XCTAssertFalse(first.isPerfect)

        // The same user trains every planned day to the end of the month: three rows not started, the last clean,
        // still not a perfect month (3 trained days < 8).
        var late = PlanScenario(start: 23)
        late.trained(23, 25, 27, 30)
        let november = late.ledger(31, 10).monthProgress(containing: late.day(23))
        XCTAssertEqual(november.rows.map(\.state), [.notStarted, .notStarted, .notStarted, .clean])
        XCTAssertFalse(november.hasMissedDay)
        XCTAssertTrue(november.isOver)
        XCTAssertEqual(november.trainedDays, 4)
        XCTAssertFalse(november.isPerfect)
        XCTAssertFalse(late.ledger(30, 20).completesPerfectMonth(on: late.day(30)))
        // A month wholly before the plan: every row not started.
        let october = late.ledger(31, 10).monthProgress(containing: late.day(-5))
        XCTAssertEqual(october.rows.map(\.state), [.notStarted, .notStarted, .notStarted, .notStarted])
        XCTAssertFalse(october.isPerfect)

        // Plan started on the 9th (Monday): row 1 is before it; rows 2–4 are judged. Eight trained days still make it.
        var ninth = PlanScenario(start: 9)
        ninth.trained(9, 11, 13, 16, 18, 20, 23, 25, 27, 30)
        let month = ninth.ledger(31, 10).monthProgress(containing: ninth.day(9))
        XCTAssertEqual(month.rows.map(\.state), [.notStarted, .clean, .clean, .clean])
        XCTAssertEqual(month.trainedDays, 10)
        XCTAssertTrue(month.isPerfect)
        XCTAssertTrue(ninth.ledger(30, 20).completesPerfectMonth(on: ninth.day(30)))

        // A plan that starts inside a row (Thursday 5th): that row is judged, not "not started".
        var midRow = PlanScenario(start: 5)
        midRow.trained(6)
        let partial = midRow.ledger(9, 10).monthProgress(containing: midRow.day(9))
        XCTAssertEqual(partial.rows.map(\.state), [.clean, .upcoming, .upcoming, .upcoming])
    }
}

final class MissedShiftTests: XCTestCase {
    func testShiftOntoRestDay() {
        var s = PlanScenario(shift: true)
        // Mon 2 missed (nothing). Tuesday morning Monday's session sits on Tuesday.
        let tuesday = s.ledger(3, 8)
        XCTAssertEqual(tuesday.kind(on: s.day(2)), .pending)
        let week = tuesday.week(containing: s.day(3))
        XCTAssertNil(week.session(on: s.day(2)))
        XCTAssertEqual(week.session(on: s.day(3)), s.day(2))
        XCTAssertEqual(week.makeUps[week.index(of: s.day(3))!], s.day(2))
        XCTAssertEqual(week.session(on: s.day(4)), s.day(4))
        s.trained(3)
        let done = s.ledger(3, 20)
        XCTAssertEqual(done.kind(on: s.day(2)), .madeUp)
        XCTAssertEqual(done.kind(on: s.day(3)), .trained)
        XCTAssertEqual(done.streak, 2)
    }

    func testShiftCascadesThroughPlannedDays() {
        let s = PlanScenario(days: [1, 2, 3], shift: true)
        let week = s.ledger(3, 8).week(containing: s.day(3))
        XCTAssertNil(week.session(on: s.day(2)))
        XCTAssertEqual(week.session(on: s.day(3)), s.day(2))
        XCTAssertEqual(week.session(on: s.day(4)), s.day(3))
        XCTAssertEqual(week.session(on: s.day(5)), s.day(4))
        XCTAssertNil(week.session(on: s.day(6)))
        XCTAssertEqual(week.cancelled, [])
    }

    func testSessionPastWeekEndIsCancelled() {
        // Thu / Fri / Sat; the strip's week ends on Saturday 7.
        var s = PlanScenario(days: [4, 5, 6], shift: true)
        let friday = s.ledger(6, 8)
        let week = friday.week(containing: s.day(6))
        XCTAssertEqual(week.session(on: s.day(6)), s.day(5))
        XCTAssertEqual(week.session(on: s.day(7)), s.day(6))
        XCTAssertEqual(week.cancelled, [s.day(7)])
        s.trained(2, 6, 7)
        let saturday = s.ledger(7, 20)
        XCTAssertEqual(saturday.kind(on: s.day(5)), .madeUp)
        XCTAssertFalse(saturday.kinds.values.contains(.missed))
        XCTAssertEqual(saturday.streak, 6)
        // The week's last day itself has nowhere to go: missed.
        var last = PlanScenario(days: [6], shift: true)
        last.trained(2)
        XCTAssertEqual(last.ledger(8, 12).kind(on: last.day(7)), .missed)
    }

    func testSecondMissIsNotChased() {
        var s = PlanScenario(shift: true)
        s.trained(2)
        // Wed 4 missed → its session on Thu 5; Thu not trained → Wed missed, Thu rest, nothing chased to Friday.
        let friday = s.ledger(6, 8)
        XCTAssertEqual(friday.kind(on: s.day(4)), .missed)
        XCTAssertEqual(friday.kind(on: s.day(5)), .rest)
        let week = friday.week(containing: s.day(6))
        XCTAssertEqual(week.session(on: s.day(6)), s.day(6))
        XCTAssertNil(week.session(on: s.day(7)))
        XCTAssertNil(week.makeUps[week.index(of: s.day(6))!])
        XCTAssertEqual(friday.streak, 0)
        // Friday missed as well: its own session is shifted once (to Saturday), like any other.
        XCTAssertEqual(s.ledger(7, 8).week(containing: s.day(7)).session(on: s.day(7)), s.day(6))
    }

    func testShiftSkipsShieldDays() {
        var s = PlanScenario(shift: true)
        s.shield(3...5)
        // Mon 2 missed; Tue–Thu shielded (Wed's session stays shielded); Monday's session lands on Fri 6, Friday's on Sat.
        let thursday = s.ledger(5, 12)
        let week = thursday.week(containing: s.day(5))
        XCTAssertEqual(week.session(on: s.day(4)), s.day(4))
        XCTAssertEqual(thursday.kind(on: s.day(4)), .shield)
        XCTAssertEqual(week.session(on: s.day(6)), s.day(2))
        XCTAssertEqual(week.session(on: s.day(7)), s.day(6))
        XCTAssertEqual(thursday.kind(on: s.day(2)), .pending)
        s.trained(6)
        let friday = s.ledger(6, 20)
        XCTAssertEqual(friday.kind(on: s.day(2)), .madeUp)
        XCTAssertEqual(friday.streak, 2)
    }

    func testShiftOffLeavesPlanAlone() {
        var s = PlanScenario(shift: false)
        s.trained(4)
        let ledger = s.ledger(5, 12)
        XCTAssertEqual(ledger.kind(on: s.day(2)), .missed)
        let week = ledger.week(containing: s.day(5))
        XCTAssertEqual(week.sessions, [nil, s.day(2), nil, s.day(4), nil, s.day(6), nil])
        XCTAssertEqual(week.makeUps, Array(repeating: nil, count: 7))
    }

    func testNextWeekStartsFromTemplate() {
        let s = PlanScenario(shift: true)
        // Fri 6 missed → Saturday holds it; the next week (Sun 8 – Sat 14) is the template again.
        let saturday = s.ledger(7, 8)
        XCTAssertEqual(saturday.week(containing: s.day(7)).session(on: s.day(7)), s.day(6))
        let next = s.ledger(9, 8).week(containing: s.day(9))
        XCTAssertEqual(next.sessions, [nil, s.day(9), nil, s.day(11), nil, s.day(13), nil])
        XCTAssertEqual(saturday.week(containing: s.day(10)).sessions, next.sessions)
    }
}

final class SessionMoveEngineTests: XCTestCase {
    func testMoveAndExchangeReplay() {
        var s = PlanScenario()
        s.move(on: 2, from: 4, to: 5)
        let week = s.ledger(2, 12).week(containing: s.day(2))
        XCTAssertEqual(week.sessions, [nil, s.day(2), nil, nil, s.day(4), s.day(6), nil])
        XCTAssertEqual(s.ledger(9, 12).week(containing: s.day(9)).sessions,
                       [nil, s.day(9), nil, s.day(11), nil, s.day(13), nil])
        s.move(on: 2, from: 5, to: 6)
        XCTAssertEqual(s.ledger(2, 12).week(containing: s.day(2)).sessions,
                       [nil, s.day(2), nil, nil, s.day(6), s.day(4), nil])
        // Wednesday is a rest day now: not a miss.
        s.trained(2, 5, 6)
        XCTAssertEqual(s.ledger(6, 20).kind(on: s.day(4)), .rest)
        XCTAssertEqual(s.ledger(6, 20).streak, 5)
    }

    func testRefusals() {
        var s = PlanScenario(shift: true)
        s.shield(6...6)
        let ledger = s.ledger(3, 8)  // Tuesday: Monday's make-up sits here
        XCTAssertEqual(ledger.moveRefusal(from: s.day(2), to: s.day(4)), .inThePast)
        XCTAssertEqual(ledger.moveRefusal(from: s.day(4), to: s.day(9)), .notThisWeek)
        XCTAssertEqual(ledger.moveRefusal(from: s.day(5), to: s.day(7)), .noSession)
        XCTAssertEqual(ledger.moveRefusal(from: s.day(4), to: s.day(4)), .sameDay)
        XCTAssertEqual(ledger.moveRefusal(from: s.day(3), to: s.day(5)), .makeUpSession)
        XCTAssertEqual(ledger.moveRefusal(from: s.day(4), to: s.day(6)), .targetShielded)
        XCTAssertEqual(ledger.moveRefusal(from: s.day(4), to: s.day(7), started: [s.day(4)]), .sessionStarted)
        XCTAssertNil(ledger.moveRefusal(from: s.day(4), to: s.day(5)))
        XCTAssertEqual(ledger.moveTargets(from: s.day(4)), [s.day(5), s.day(7)])
    }

    func testTrainingDaysChangeAppliesFromItsDay() {
        var s = PlanScenario()
        s.input.trainingDaysChanges = [TrainingDaysChange(from: s.day(8), weekdays: [2, 4, 6])]
        let ledger = s.ledger(9, 12)
        XCTAssertEqual(ledger.week(containing: s.day(2)).sessions, [nil, s.day(2), nil, s.day(4), nil, s.day(6), nil])
        XCTAssertEqual(ledger.week(containing: s.day(9)).sessions, [nil, nil, s.day(10), nil, s.day(12), nil, s.day(14)])
    }
}

final class ShieldRulesTests: XCTestCase {
    func testAllowanceClipsRefusesAndLowers() {
        let s = PlanScenario()
        let cal = s.calendar
        var periods: [ShieldPeriod] = []
        let first = ShieldRules.grant(days: 7, today: s.at(2, 9), periods: periods, calendar: cal)
        XCTAssertEqual(first.granted, 7)
        XCTAssertEqual(first.through, s.day(8))
        periods = ShieldRules.raising(periods, grant: first, today: s.at(2, 9), calendar: cal)
        // Extending while up: to the later end only.
        let extend = ShieldRules.grant(days: 3, today: s.at(8, 9), periods: periods, calendar: cal)
        XCTAssertEqual(extend.granted, 2)
        XCTAssertEqual(extend.through, s.day(10))
        XCTAssertEqual(ShieldRules.grant(days: 3, today: s.at(3, 9), periods: periods, calendar: cal).refusal,
                       .alreadyCovered)
        periods = ShieldRules.raising(periods, grant: extend, today: s.at(8, 9), calendar: cal)
        XCTAssertEqual(ShieldRules.used(inMonthOf: s.day(2), periods: periods, calendar: cal), 9)
        periods = ShieldRules.lowering(periods, now: s.at(9, 15), calendar: cal)
        XCTAssertEqual(ShieldRules.used(inMonthOf: s.day(2), periods: periods, calendar: cal), 8)
        let clipped = ShieldRules.grant(days: 7, today: s.at(20, 9), periods: periods, calendar: cal)
        XCTAssertEqual(clipped.granted, 2)
        periods = ShieldRules.raising(periods, grant: clipped, today: s.at(20, 9), calendar: cal)
        XCTAssertEqual(ShieldRules.grant(days: 3, today: s.at(25, 9), periods: periods, calendar: cal).refusal,
                       .allowanceSpent)
        XCTAssertEqual(ShieldRules.grant(days: 5, today: s.at(25, 9), periods: periods, calendar: cal).refusal,
                       .invalidLength)
        // Across the month boundary: November is spent, December has its own ten days.
        let december = ShieldRules.grant(days: 3, today: s.at(30, 9), periods: periods, calendar: cal)
        XCTAssertEqual(december.refusal, .allowanceSpent)
        var fresh: [ShieldPeriod] = []
        let span = ShieldRules.grant(days: 7, today: s.at(28, 9), periods: fresh, calendar: cal)
        XCTAssertEqual(span.granted, 7)
        fresh = ShieldRules.raising(fresh, grant: span, today: s.at(28, 9), calendar: cal)
        XCTAssertEqual(ShieldRules.used(inMonthOf: s.day(28), periods: fresh, calendar: cal), 3)
        XCTAssertEqual(ShieldRules.used(inMonthOf: s.day(32), periods: fresh, calendar: cal), 4)
    }
}
