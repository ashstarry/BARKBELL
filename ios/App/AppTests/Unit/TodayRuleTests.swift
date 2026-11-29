// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// b20 (founder 2026-11-29): the home after today's workout. Done / cut short / planned / rest, the day boundary, the
/// next-day label, and what a cut-short workout leaves of today's plan.
final class TodayRuleTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }
    /// Sunday 29 November 2026, 18:00 in New York.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 18))! }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: day < 29 ? 11 : day > 30 ? 12 : 11,
                                           day: day > 30 ? day - 30 : day, hour: hour, minute: minute))!
    }
    private func state(_ workouts: [TodayRule.Workout], running: Bool = false, planned: Bool = true) -> TodayState {
        TodayRule.state(workouts, running: running, plannedToday: planned, now: now, calendar: calendar)
    }

    func testClassification() {
        let counted = TodayRule.Workout(started: at(29, 9), ended: at(29, 10), counted: true)
        let short = TodayRule.Workout(started: at(29, 12), ended: at(29, 12, 4), counted: false)
        XCTAssertEqual(state([]), .planned)
        XCTAssertEqual(state([], planned: false), .rest)
        XCTAssertEqual(state([counted]), .done)
        XCTAssertEqual(state([counted], planned: false), .done, "trained anyway on a rest day")
        XCTAssertEqual(state([short]), .cutShort)
        XCTAssertEqual(state([short], planned: false), .cutShort)
        XCTAssertEqual(state([short, counted]), .done, "a counted workout wins over one cut short")
        // A running workout keeps "Resume workout", whatever else happened today.
        XCTAssertEqual(state([counted], running: true), .running)
        XCTAssertEqual(state([TodayRule.Workout(started: at(29, 17), ended: nil, counted: false)]), .planned,
                       "a workout not ended (another device's) neither counts nor cuts short")
        // Felt unwell under the line: no "go again?" note.
        XCTAssertEqual(state([TodayRule.Workout(started: at(29, 12), ended: at(29, 12, 5), counted: false, unwell: true)]), .planned)
    }

    func testTheDayBoundaryIsTheLocalDayTheWorkoutStarted() {
        // Started 23:50 yesterday, ended 00:40 today: yesterday's workout.
        let night = TodayRule.Workout(started: at(28, 23, 50), ended: at(29, 0, 40), counted: true)
        XCTAssertEqual(state([night]), .planned)
        // Started 00:05 today: today's.
        XCTAssertEqual(state([TodayRule.Workout(started: at(29, 0, 5), ended: at(29, 1), counted: true)]), .done)
        // Started today before midnight and still counted after it: done, read at 23:59.
        let late = TodayRule.Workout(started: at(29, 23, 30), ended: at(30, 0, 20), counted: true)
        XCTAssertEqual(TodayRule.state([late], running: false, plannedToday: true, now: at(29, 23, 59), calendar: calendar), .done)
        XCTAssertEqual(TodayRule.state([late], running: false, plannedToday: true, now: at(30, 8), calendar: calendar), .planned)
    }

    func testNextDayAndItsLabel() {
        func day(_ d: Int, _ moves: Bool) -> TrainingDay {
            TrainingDay(date: calendar.startOfDay(for: at(d, 12)), name: moves ? "Leg day" : "",
                        exercises: moves ? [TrainingMove(id: "3593", sets: 4, reps: 8, kg: 40, timed: false)] : [],
                        cardioMinutes: 0, routineID: nil)
        }
        let week = [day(29, true), day(30, false), day(31, false), day(32, true), day(33, false), day(34, true), day(35, false)]
        XCTAssertEqual(TodayRule.next(in: week, done: false)?.date, week[0].date, "not done: today's workout")
        XCTAssertEqual(TodayRule.next(in: week, done: true)?.date, week[3].date, "done: the next planned day")
        // One training day a week: today's again, a week from today.
        let once = [day(29, true)] + (30...35).map { day($0, false) }
        let again = try! XCTUnwrap(TodayRule.next(in: once, done: true))
        XCTAssertEqual(again.date, once[0].date)
        XCTAssertTrue(calendar.isDate(TodayRule.date(of: again, now: now, calendar: calendar), inSameDayAs: at(36, 12)))
        XCTAssertNil(TodayRule.next(in: (29...35).map { day($0, false) }, done: true))

        let en = Locale(identifier: "en_US"), es = Locale(identifier: "es_ES")
        XCTAssertNil(TodayRule.weekday(at(30, 9), now: now, calendar: calendar, locale: en), "the next calendar day is TOMORROW")
        XCTAssertNil(TodayRule.weekday(at(30, 23, 59), now: now, calendar: calendar, locale: en))
        XCTAssertEqual(TodayRule.weekday(at(32, 9), now: now, calendar: calendar, locale: en), "Wednesday")
        XCTAssertEqual(TodayRule.weekday(at(32, 9), now: now, calendar: calendar, locale: es), "miércoles")
        // A week away is a weekday, not tomorrow.
        XCTAssertEqual(TodayRule.weekday(at(36, 9), now: now, calendar: calendar, locale: en), "Sunday")
        // Late at night tomorrow is still the next calendar day.
        XCTAssertNil(TodayRule.weekday(at(30, 6), now: at(29, 23, 59), calendar: calendar, locale: en))
    }

    // MARK: The store

    final class Clock { var date = Date(timeIntervalSince1970: 1_795_622_400) }

    @MainActor private func store() throws -> (ModelContainer, TrainingStore, Clock) {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let clock = Clock()
        let cards = try CardStore(container: db, seed: 34, now: { clock.date })
        let t = try TrainingStore(container: db, cards: cards, now: { clock.date })
        var setup = try t.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.trainingDays = Array(1...7)
        setup.cardioPreference = "none"
        t.chooseVenue("gym", in: &setup)
        try t.completeSetup(setup)
        return (db, t, clock)
    }

    @MainActor private func log(_ t: TrainingStore, _ clock: Clock, sets: Int) throws {
        let rows = try XCTUnwrap(t.active).entries.flatMap(\.rows).filter { !$0.isWarmup }.prefix(sets)
        for row in rows {
            clock.date.addTimeInterval(120)
            _ = try t.logSet(row.id, kg: row.kg, reps: row.reps, confirmTypo: true)
        }
    }

    @MainActor private func todayRow(_ db: ModelContainer, _ t: TrainingStore) throws -> PlannedWorkout {
        let today = t.calendar.startOfDay(for: t.now())
        return try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<PlannedWorkout>()).first {
            t.calendar.isDate($0.day, inSameDayAs: today) && $0.routine != nil
        })
    }

    @MainActor func testACutShortWorkoutLeavesTodaysWorkoutAvailable() throws {
        let (db, t, clock) = try store()
        let planned = try XCTUnwrap(t.nextWorkout)
        XCTAssertTrue(t.calendar.isDate(planned.date, inSameDayAs: clock.date))
        let first = try t.startToday()
        try log(t, clock, sets: 2)
        clock.date.addTimeInterval(60)
        try t.finish(.abandoned)
        XCTAssertEqual(t.todayState, .cutShort)
        XCTAssertFalse(TodayRule.counted(try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == first })))
        // Today's workout is still the one START begins, and starting it again takes today's calendar row.
        XCTAssertTrue(t.calendar.isDate(try XCTUnwrap(t.nextWorkout).date, inSameDayAs: clock.date))
        clock.date.addTimeInterval(300)
        let second = try t.startToday()
        XCTAssertNotEqual(first, second)
        let row = try todayRow(db, t)
        XCTAssertEqual(row.workoutID, second)
        XCTAssertEqual(row.status, "active")
        XCTAssertEqual(t.todayState, .running)
    }

    @MainActor func testACountedWorkoutIsDoneAndStartMovesToTheNextDay() throws {
        let (db, t, clock) = try store()
        let first = try t.startToday()
        try log(t, clock, sets: 6)
        try t.finish(.completed)
        XCTAssertEqual(t.todayState, .done)
        XCTAssertEqual(try todayRow(db, t).workoutID, first, "the counted workout keeps today's row")
        let next = try XCTUnwrap(t.nextWorkout)
        XCTAssertFalse(t.calendar.isDate(next.date, inSameDayAs: clock.date), "START now does the next planned day")
        XCTAssertEqual(t.packWorkoutsLeftToday(), RewardLedger.packWorkoutsPerDay - 1)
        clock.date.addTimeInterval(600)
        _ = try t.startToday()
        let tomorrow = try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<PlannedWorkout>()).first {
            t.calendar.isDate($0.day, inSameDayAs: next.date) && $0.routine != nil
        })
        XCTAssertEqual(tomorrow.status, "active", "the next day's row is the one this workout does")
    }

    /// A brand-new user on a day the plan calls a rest day keeps the normal home (lime START), not the rest-day card.
    func testANewcomerIsNotSentToRestOnTheirFirstDay() {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_795_622_400)
        XCTAssertEqual(TodayRule.state([], running: false, plannedToday: false, newcomer: true, now: now, calendar: calendar), .planned)
        XCTAssertEqual(TodayRule.state([], running: false, plannedToday: false, newcomer: false, now: now, calendar: calendar), .rest)
    }
}
