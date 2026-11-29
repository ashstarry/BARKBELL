// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData

/// What today is for the Train home (b20_home_done, founder 2026-11-29).
enum TodayState: Equatable {
    /// A planned day not trained yet (or a workout ended earlier without counting, see `cutShort`).
    case planned
    /// Nothing planned today and nothing trained: the rest-day card ("REST DAY", "Train anyway").
    case rest
    /// A workout that started today has ended and counted: the done card ("TODAY'S DONE", "Train again today").
    case done
    /// A workout started today ended under the counting line (the user was called away): the normal home, today's
    /// workout still there, a sticky note on START.
    case cutShort
    /// A workout is running: the home resumes it.
    case running
}

/// The rules behind `TodayState`. Pure.
enum TodayRule {
    /// One workout as the rule needs it.
    struct Workout: Equatable {
        var started: Date
        var ended: Date?
        /// It passed the card engine's line (`WorkoutSummary.eligible`: 6 working sets or 10 minutes).
        var counted: Bool
        var unwell = false
    }

    /// Today's state. A running workout wins; then a counted workout started today (local day); then one started
    /// today and ended under the line; then the plan. A workout that crossed midnight belongs to the day it started.
    /// `newcomer`: nobody has trained in this app yet. A brand-new user who finishes setup on a day the plan calls a
    /// rest day is not asked "sure you want to lift?": the home keeps its lime START until the first workout is in.
    static func state(_ workouts: [Workout], running: Bool, plannedToday: Bool, newcomer: Bool = false, now: Date,
                      calendar: Calendar) -> TodayState
    {
        if running { return .running }
        let today = workouts.filter { $0.ended != nil && calendar.isDate($0.started, inSameDayAs: now) }
        if today.contains(where: \.counted) { return .done }
        // DECISION: a workout ended "unwell" under the line is not "cut short": the home does not ask "Go again?"
        // after the user said they felt unwell.
        if today.contains(where: { !$0.counted && !$0.unwell }) { return .cutShort }
        return plannedToday || newcomer ? .planned : .rest
    }

    /// The card engine's own line, read from the stored workout: the same evidence `CardStore.summary(for:)` gives
    /// `WorkoutSummary.eligible` (every logged set with its warm-up flag, every cardio segment's minutes). Imported
    /// workouts are history only and never count.
    static func counted(_ session: WorkoutSession) -> Bool {
        guard let end = session.endedAt, !session.isImported else { return false }
        var summary = WorkoutSummary(start: session.startedAt, end: end, timeZone: .current)
        for entry in session.entries ?? [] {
            for row in entry.sets ?? [] where row.completedAt != nil {
                var set = WorkoutSet(exerciseID: entry.exerciseID)
                set.warmup = row.isWarmup
                summary.sets.append(set)
            }
        }
        summary.cardio = (session.segments ?? []).map { CardEngine.CardioSegment(minutes: Double(max(0, $0.durationSeconds)) / 60) }
        return summary.eligible
    }

    static func workout(_ session: WorkoutSession) -> Workout {
        Workout(started: session.startedAt, ended: session.endedAt, counted: counted(session), unwell: session.outcome == "unwell")
    }

    /// The workout START begins and the home card shows: the first day of the coming week with exercises, today's
    /// skipped once today is done. With nothing else planned this week (one training day a week) it is today's own
    /// workout again, which next comes round a week from today.
    static func next(in week: [TrainingDay], done: Bool) -> TrainingDay? {
        let ahead = week.dropFirst(done ? 1 : 0).first { !$0.exercises.isEmpty }
        return ahead ?? (done ? week.first { !$0.exercises.isEmpty } : nil)
    }

    /// When `next` comes round: its date, or a week later when it is today's own workout again.
    static func date(of day: TrainingDay, now: Date, calendar: Calendar) -> Date {
        calendar.isDate(day.date, inSameDayAs: now) ? calendar.date(byAdding: .day, value: 7, to: day.date) ?? day.date : day.date
    }

    /// "NEXT: %@": nil for tomorrow (the card says TOMORROW), otherwise the weekday in `locale`, e.g. "Thursday",
    /// "jueves".
    static func weekday(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String? {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        if calendar.isDate(date, inSameDayAs: tomorrow) { return nil }
        return weekdayName(date, calendar: calendar, locale: locale)
    }

    /// The full weekday name of `date` in `locale`.
    static func weekdayName(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.wide).locale(locale)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}

extension TrainingStore {
    /// Today's state from the store's workouts (`refresh` keeps `todayState` current).
    func readTodayState(_ ctx: ModelContext, running: Bool) throws -> TodayState {
        let start = calendar.startOfDay(for: now())
        let sessions = try ctx.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.startedAt >= start }))
        if !everTrained {
            everTrained = try ctx.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.endedAt != nil }))
                .contains { !$0.isImported }
        }
        return TodayRule.state(sessions.map(TodayRule.workout), running: running,
                               plannedToday: week.first.map { !$0.exercises.isEmpty } ?? false, newcomer: !everTrained,
                               now: now(), calendar: calendar)
    }

    /// The workout START begins (`TodayRule.next`).
    var nextWorkout: TrainingDay? { TodayRule.next(in: week, done: todayState == .done) }

    /// Eligible workouts that may still pay a pack today (the ledger's daily quota), nil when unreadable.
    func packWorkoutsLeftToday() -> Int? {
        guard let tx = try? CardInventoryTransaction(container: container, catalog: cards.catalog, seed: 0, calendar: calendar)
        else { return nil }
        let used = tx.journal.ledger.eligibleWorkouts(onDayOf: now(), calendar: calendar)
        return max(0, RewardLedger.packWorkoutsPerDay - used)
    }

    /// A calendar row whose workout ended without counting stays available: START may take it again (b20).
    func isCutShort(_ workoutID: UUID?, in ctx: ModelContext) throws -> Bool {
        guard let workoutID else { return false }
        let session = try ctx.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == workoutID })).first
        guard let session, session.endedAt != nil else { return false }
        return !TodayRule.counted(session)
    }
}
