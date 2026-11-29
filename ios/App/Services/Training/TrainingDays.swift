// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData

/// TASK-012: the day ledger in the store — streak, missed-day shift, Rest Shield, moving sessions, weekly days and
/// the month reward. The rules themselves are the pure `DayLedger` / `ShieldRules` in CardEngine; this file feeds
/// them from the journal and writes their results back (streak, calendar rows, the month's gold pack).
extension TrainingStore {
    /// The workout being closed, before it is saved as ended.
    struct ClosingWorkout {
        let id: UUID
        /// Local day the workout started (the day it counts for).
        let day: Date
        /// Counts as a streak day (TASK-010's rule, unwell exits included).
        let streakDay: Bool
        let unwell: Bool
    }

    /// Gregorian calendar in the store's time zone: weeks, months and days of every training rule.
    var ledgerCalendar: Calendar { Self.gregorian(calendar) }

    static func gregorian(_ base: Calendar) -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = base.timeZone
        result.locale = base.locale
        return result
    }

    // MARK: Reading the ledger

    /// The ledger as of now (nil before the pact is signed). Read-only.
    func dayLedger(now date: Date? = nil) throws -> DayLedger? {
        let ctx = ModelContext(container)
        guard let user = try profile(ctx) else { return nil }
        let (_, data) = try program(ctx, user.id)
        return try Self.ledger(
            in: ctx, user: user, data: data, calendar: ledgerCalendar, now: date ?? now(),
            restToday: { [lowSleep] in lowSleep.choice(on: $0) == .restToday })
    }

    /// The ledger for any reader holding only the container (the reminder service): `restToday` says whether the
    /// user chose "rest today" on a low-sleep day (`!LowSleepDay.shouldNudge(on:)`).
    static func dayLedger(
        container: ModelContainer, calendar: Calendar, now: Date, restToday: (Date) -> Bool
    ) throws -> DayLedger? {
        let ctx = ModelContext(container)
        guard let user = try ctx.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.id)])).first else {
            return nil
        }
        let id = user.id
        let journal = try ctx.fetch(
            FetchDescriptor<TrainingProgramJournal>(predicate: #Predicate { $0.id == id })
        ).first
        let data = try journal.map { try JSONDecoder().decode(TrainingProgramData.self, from: $0.payload) }
            ?? TrainingProgramData()
        return try ledger(in: ctx, user: user, data: data, calendar: gregorian(calendar), now: now, restToday: restToday)
    }

    /// The reminder "missed days": missed planned days counted back from yesterday to the last trained or made-up
    /// day. Replaces the loop in `WorkoutSystemServices.input()`.
    static func remindersMissedDays(
        container: ModelContainer, calendar: Calendar, now: Date, restToday: (Date) -> Bool
    ) throws -> Int {
        try dayLedger(container: container, calendar: calendar, now: now, restToday: restToday)?
            .missedSinceLastTraining() ?? 0
    }

    /// The month as the Log's wall draws it (rows 1–7, 8–14, 15–21, 22–end), from the same ledger as the reward.
    func monthProgress(for date: Date) throws -> MonthProgress? {
        try dayLedger()?.monthProgress(containing: date)
    }

    static func shieldPeriods(_ data: TrainingProgramData, _ state: StreakState?, calendar: Calendar) -> [ShieldPeriod] {
        if let shields = data.shields { return shields }
        // Before TASK-012 nothing raised a shield, but an imported or seeded store may carry one in the mirror.
        guard let from = state?.shieldFrom, let until = state?.shieldUntil, from <= until else { return [] }
        return [ShieldPeriod(from: calendar.startOfDay(for: from), through: calendar.startOfDay(for: until))]
    }

    /// Whether a finished workout counts as a streak day. Workouts ended by this version carry the flag; older ones
    /// follow the rule that was in force then: a completed, automatic or (ended-by-the-user) complete workout with
    /// anything recorded, or one whose calendar row says "partial" (ended with "finish" below 100 %).
    static func countsAsStreakDay(
        _ session: WorkoutSession, runtime: TrainingRuntime?, rows: [PlannedWorkout]
    ) -> Bool {
        let recorded =
            (session.entries ?? []).contains { ($0.sets ?? []).contains { $0.completedAt != nil } }
            || !(session.segments ?? []).isEmpty
        // TASK-022: the flag was decided at the finish; a workout edited down to nothing recorded no longer counts
        // (the flag is only ever true with something recorded, so for an unedited workout nothing changes).
        guard recorded else { return false }
        if let flag = runtime?.streakDay { return flag }
        if ["completed", "automatic", "autoSaved"].contains(session.outcome) { return true }
        return rows.contains { $0.workoutID == session.id && $0.status == "partial" }
    }

    static func ledger(
        in ctx: ModelContext, user: UserProfile, data: TrainingProgramData, calendar: Calendar, now: Date,
        restToday: (Date) -> Bool, closing: ClosingWorkout? = nil
    ) throws -> DayLedger? {
        guard let pact = user.pactSignedAt else { return nil }
        var input = DayLedgerInput(calendar: calendar, planStart: pact, now: now, trainingDays: user.trainingDays)
        input.trainingDaysChanges = data.trainingDaysChanges ?? []
        input.shiftMissed = user.rescheduleMissed
        input.shiftChanges = data.shiftChanges ?? []
        input.moves = data.moves ?? []
        let state = try ctx.fetch(FetchDescriptor<StreakState>()).first
        input.shield = ShieldRules.days(shieldPeriods(data, state, calendar: calendar), calendar: calendar)
        let rows = try ctx.fetch(FetchDescriptor<PlannedWorkout>())
        var runtimes: [UUID: TrainingRuntime] = [:]
        for journal in try ctx.fetch(FetchDescriptor<ActiveTrainingJournal>()) {
            runtimes[journal.id] = try? JSONDecoder().decode(TrainingRuntime.self, from: journal.payload)
        }
        var trainedOn: [UUID: Date] = [:]
        for session in try ctx.fetch(FetchDescriptor<WorkoutSession>()) where session.id != closing?.id {
            // Workouts imported from another app are history only: never a trained, unwell or made-up day, so they
            // feed no streak, month reward, reminder count or card fact (IMPORT-001).
            guard session.endedAt != nil, !session.isImported else { continue }
            let day = calendar.startOfDay(for: session.startedAt)
            if session.outcome == "unwell" {
                input.unwell.insert(day)
            } else if countsAsStreakDay(session, runtime: runtimes[session.id], rows: rows) {
                input.trained.insert(day)
                trainedOn[session.id] = day
            }
        }
        if let closing, closing.streakDay {
            if closing.unwell {
                input.unwell.insert(closing.day)
            } else {
                input.trained.insert(closing.day)
                trainedOn[closing.id] = closing.day
            }
        }
        let today = calendar.startOfDay(for: now)
        // FIXLIST-002: "rest today" on a low-sleep day is known from this device's sleep diary; any other device sees
        // only the synced, reason-free excused day (`excusedDays`). Both excuse the day the same way.
        let excused = Set((data.excusedDays ?? []).map { calendar.startOfDay(for: $0) })
        var day = input.planStart
        while day <= today {
            if restToday(day) || excused.contains(day) { input.sleepRest.insert(day) }
            day = TrainingWeek.day(day, plus: 1, calendar: calendar)
        }
        let placed = data.placedRows ?? [:]
        for row in rows {
            guard let workout = row.workoutID, let done = trainedOn[workout] else { continue }
            let sits = calendar.startOfDay(for: row.day)
            if done < sits { input.doneEarly[placed[row.id] ?? sits] = done }
        }
        return DayLedger(input)
    }

    // MARK: refreshDay

    /// Recompute the day ledger and write what follows from it: current and longest streak (`StreakState`), the
    /// shield mirror, the calendar rows of this and last week (statuses, sessions moved by the shift or by the user),
    /// a weekly-days change that starts this week, and the month reward of a month that has ended (a waiting gold
    /// pack). Idempotent. The store calls it itself when the app becomes active, at local midnight, after `finish`,
    /// after a shield change, after a plan move and after a low-sleep choice.
    func refreshDay(now date: Date? = nil) throws {
        let moment = date ?? now()
        let cal = ledgerCalendar
        try cards.transaction { tx in
            guard let user = tx.profile, user.pactSignedAt != nil else { return }
            let (row, stored) = try program(tx.context, user.id)
            var data = stored
            applyDueTrainingDays(user, &data, today: cal.startOfDay(for: moment))
            guard
                let ledger = try Self.ledger(
                    in: tx.context, user: user, data: data, calendar: cal, now: moment,
                    restToday: { [lowSleep] in lowSleep.choice(on: $0) == .restToday })
            else { return }
            try writeStreak(ledger, data: data, in: tx.context)
            try project(ledger, data: &data, in: tx.context)
            try payEndedMonths(ledger, data: &data, tx: tx, now: moment)
            if data != stored { try save(data, to: row, in: tx.context) }
        }
        try refresh()
    }

    /// FIXLIST-002: the user chose to rest on `date` (a low-sleep day). The programme journal syncs, so it keeps only
    /// that the day is excused: no reason, no sleep minutes, nothing read from Apple Health. The reason stays in the
    /// device's sleep diary (`LowSleepDay`).
    func rememberExcusedDay(_ date: Date) throws {
        let day = ledgerCalendar.startOfDay(for: date)
        try cards.transaction { tx in
            guard let user = tx.profile else { return }
            let (row, stored) = try program(tx.context, user.id)
            guard !(stored.excusedDays ?? []).contains(day) else { return }
            var data = stored
            data.excusedDays = ((stored.excusedDays ?? []) + [day]).sorted()
            try save(data, to: row, in: tx.context)
        }
    }

    /// Current and longest streak, and the shield mirror the screens and reminders read.
    func writeStreak(_ ledger: DayLedger, data: TrainingProgramData, in ctx: ModelContext) throws {
        let state = try ctx.fetch(FetchDescriptor<StreakState>()).first ?? StreakState()
        if state.modelContext == nil { ctx.insert(state) }
        let longest = max(state.longestDays, ledger.longest)
        if state.currentDays != ledger.streak { state.currentDays = ledger.streak }
        if state.longestDays != longest { state.longestDays = longest }
        if state.lastEvaluatedDay != ledger.today { state.lastEvaluatedDay = ledger.today }
        let cal = ledger.input.calendar
        let periods = Self.shieldPeriods(data, state, calendar: cal)
        guard data.shields != nil, let latest = periods.max(by: { $0.from < $1.from }) else { return }
        // `shieldUntil` is the end of the last day (or the moment it was lowered): the home key reads
        // `shieldUntil >= now`, the reminders and the Log read its day.
        let until = latest.loweredAt ?? TrainingWeek.day(latest.through, plus: 1, calendar: cal).addingTimeInterval(-1)
        if state.shieldFrom != latest.from { state.shieldFrom = latest.from }
        if state.shieldUntil != until { state.shieldUntil = until }
    }

    func applyDueTrainingDays(_ user: UserProfile, _ data: inout TrainingProgramData, today: Date) {
        guard let from = data.nextRotationFrom, from <= today else { return }
        if let next = data.nextRotation { data.rotation = next }
        if let days = data.trainingDaysChanges?.filter({ $0.from <= today }).max(by: { $0.from < $1.from })?.weekdays,
            user.trainingDays != days
        {
            user.trainingDays = days
        }
        data.nextRotation = nil
        data.nextRotationFrom = nil
    }

    /// The routine a template day gets in its week (the pending rotation from its first day on).
    func routineID(forTemplateDay day: Date, _ data: TrainingProgramData) -> UUID? {
        let weekday = TrainingWeek.isoWeekday(day, calendar: ledgerCalendar)
        if let from = data.nextRotationFrom, day >= from, let next = data.nextRotation { return next[weekday] }
        return data.rotation[weekday]
    }

    /// Make this and last week's calendar rows say what the ledger says. Rows with a workout are never touched.
    /// A session sitting away from its own day gets a row of its own on the day it sits (remembered in
    /// `placedRows`); its original row reads "rescheduled".
    func project(_ ledger: DayLedger, data: inout TrainingProgramData, in ctx: ModelContext) throws {
        let cal = ledger.input.calendar
        let today = ledger.today
        let rows = try ctx.fetch(FetchDescriptor<PlannedWorkout>())
        let routines = try ctx.fetch(FetchDescriptor<Routine>())
        var placed = (data.placedRows ?? [:]).filter { id, _ in rows.contains { $0.id == id } }
        func set(_ row: PlannedWorkout, _ status: String) { if row.status != status { row.status = status } }
        let thisWeek = TrainingWeek.start(of: today, calendar: cal)
        for start in [TrainingWeek.day(thisWeek, plus: -7, calendar: cal), thisWeek] {
            let week = ledger.week(containing: start)
            let weekRows = rows.filter { week.days.contains(cal.startOfDay(for: $0.day)) }
                .sorted { $0.id.uuidString < $1.id.uuidString }
            func originRow(_ origin: Date) -> PlannedWorkout? {
                weekRows.filter { placed[$0.id] == nil && cal.startOfDay(for: $0.day) == origin }
                    .min { a, b in
                        let left = (a.workoutID != nil ? 0 : 1, a.status == "planned" ? 0 : 1)
                        let right = (b.workoutID != nil ? 0 : 1, b.status == "planned" ? 0 : 1)
                        return left < right
                    }
            }
            var kept = Set<UUID>()
            for (index, day) in week.days.enumerated() where day >= today {
                guard let origin = week.sessions[index] else { continue }
                let status = ledger.input.shield.contains(day) ? "shielded" : "planned"
                let own = originRow(origin)
                if origin == day {
                    if let own, own.workoutID == nil,
                        ["planned", "shielded", "rescheduled", "cancelled"].contains(own.status)
                    {
                        set(own, status)
                    }
                    continue
                }
                if let own, own.workoutID == nil, ["planned", "shielded"].contains(own.status) { set(own, "rescheduled") }
                if let existing = weekRows.first(where: { placed[$0.id] == origin }) {
                    kept.insert(existing.id)
                    guard existing.workoutID == nil else { continue }
                    if cal.startOfDay(for: existing.day) != day { existing.day = day }
                    set(existing, status)
                } else {
                    let row = PlannedWorkout()
                    row.day = day
                    row.status = status
                    let id = own?.routine?.id ?? routineID(forTemplateDay: origin, data)
                    row.routine = routines.first { $0.id == id }
                    ctx.insert(row)
                    placed[row.id] = origin
                    kept.insert(row.id)
                }
            }
            for origin in week.cancelled {
                if let own = originRow(origin), own.workoutID == nil { set(own, "cancelled") }
            }
            for day in week.days where day < today {
                guard let kind = ledger.kinds[day] else { continue }
                for row in weekRows where cal.startOfDay(for: row.day) == day && row.workoutID == nil {
                    if placed[row.id] != nil {
                        kept.insert(row.id)
                        switch kind {
                        case .missed: set(row, "missed")
                        case .shield: set(row, "shielded")
                        case .rest: set(row, "cancelled")
                        default: break
                        }
                    } else {
                        switch kind {
                        case .missed: set(row, "missed")
                        case .madeUp: set(row, "madeUp")
                        case .shield: set(row, "shielded")
                        case .unwell: set(row, "unwell")
                        case .pending, .rest:
                            if ["planned", "shielded"].contains(row.status) { set(row, "rescheduled") }
                        default: break
                        }
                    }
                }
            }
            for row in weekRows where placed[row.id] != nil && !kept.contains(row.id) && row.workoutID == nil {
                placed[row.id] = nil
                ctx.delete(row)
            }
        }
        let result = placed.isEmpty ? nil : placed
        if data.placedRows != result { data.placedRows = result }
    }

    /// (b) of the month reward: at the first refresh after a month has ended, a perfect month that was not paid with
    /// its last planned workout gets its gold pack now, as a waiting pack. Each ended month is checked once.
    func payEndedMonths(
        _ ledger: DayLedger, data: inout TrainingProgramData, tx: CardInventoryTransaction, now: Date
    ) throws {
        let cal = ledger.input.calendar
        func monthStart(_ date: Date) -> Date { cal.dateInterval(of: .month, for: date)!.start }
        let current = monthStart(ledger.today)
        var month = data.monthCheckedThrough.map { cal.date(byAdding: .month, value: 1, to: $0)! }
            ?? monthStart(ledger.input.planStart)
        while month < current {
            if ledger.monthProgress(containing: month).isPerfect, !attendancePaid(month, tx: tx, calendar: cal),
                let pack = tx.journal.ledger.claimAttendance(month: month, calendar: cal)
            {
                let cards = tx.opener.seal(pack.pack, using: &tx.journal.rng)
                _ = try tx.enqueue(
                    cards, pack: pack.pack, reason: pack.reason.rawValue, workoutID: nil, date: now, index: 0)
            }
            data.monthCheckedThrough = month
            month = cal.date(byAdding: .month, value: 1, to: month)!
        }
    }

    /// The month's gold pack was paid: by the reward journal, or (belt and braces after a partial restore) by an
    /// attendance pack earned in that month or in the first week after it.
    func attendancePaid(_ month: Date, tx: CardInventoryTransaction, calendar: Calendar) -> Bool {
        if tx.journal.ledger.attendancePaid(month: month, calendar: calendar) { return true }
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return false }
        let late = interval.end.addingTimeInterval(7 * 86_400)
        return tx.packs.contains {
            $0.source == PackReason.attendance.rawValue && $0.earnedAt >= interval.start && $0.earnedAt < late
        }
    }

    // MARK: Inside finish

    /// Inside `close`: the day ledger with the closing workout counted. Writes the streak before the workout is
    /// scored (its card evidence reads today's streak, as before), records #039 on the workout, remembers an unwell
    /// exit for the shield offer, and returns the month to pay when this workout completes a perfect month (a).
    func settleLedger(
        _ exit: TrainingExit, session s: WorkoutSession, state rt: inout TrainingRuntime, streakDay: Bool,
        tx: CardInventoryTransaction
    ) throws -> Date? {
        guard let user = tx.profile else { return nil }
        let cal = ledgerCalendar
        let (row, stored) = try program(tx.context, user.id)
        var data = stored
        let day = cal.startOfDay(for: s.startedAt)
        let closing = ClosingWorkout(id: s.id, day: day, streakDay: streakDay, unwell: exit == .unwell)
        if exit == .unwell {
            data.unwellOfferDay = cal.startOfDay(for: now())
            data.shieldOfferDismissed = nil
        }
        defer { if data != stored { try? save(data, to: row, in: tx.context) } }
        guard
            let ledger = try Self.ledger(
                in: tx.context, user: user, data: data, calendar: cal, now: now(),
                restToday: { [lowSleep] in lowSleep.choice(on: $0) == .restToday }, closing: closing)
        else { return nil }
        try writeStreak(ledger, data: data, in: tx.context)
        let trained = streakDay && exit != .unwell
        rt.perfectWeekEnd = trained && ledger.completesPerfectWeek(on: day)
        return trained && ledger.completesPerfectMonth(on: day) ? day : nil
    }

    /// The training facts a workout's card evidence needs (Part F).
    func cardFacts(_ s: WorkoutSession, _ rt: TrainingRuntime, in tx: CardInventoryTransaction) throws
        -> CardWorkoutFacts
    {
        var facts = CardWorkoutFacts(perfectWeekEnd: rt.perfectWeekEnd ?? false, headphones: rt.headphonesSeen ?? false)
        if let user = tx.profile, let shared = try program(tx.context, user.id).1.planSharedAt {
            facts.sharedPlanThisMonth = ledgerCalendar.isDate(shared, equalTo: s.endedAt ?? now(), toGranularity: .month)
        }
        return facts
    }

    // MARK: Rest Shield (Part C)

    func computeShieldStatus(_ data: TrainingProgramData, state: StreakState?, now: Date) -> ShieldStatus {
        let cal = ledgerCalendar
        let today = cal.startOfDay(for: now)
        let periods = Self.shieldPeriods(data, state, calendar: cal)
        let index = ShieldRules.current(periods, today: today, calendar: cal)
        let up = index.map { periods[$0].loweredAt == nil } ?? false
        let raise3 = ShieldRules.grant(days: 3, today: today, periods: periods, calendar: cal)
        let raise7 = ShieldRules.grant(days: 7, today: today, periods: periods, calendar: cal)
        let offer =
            data.unwellOfferDay.map { cal.isDate($0, inSameDayAs: today) } == true && data.shieldOfferDismissed != true
            && !up && (raise3.granted > 0 || raise7.granted > 0)
        return ShieldStatus(
            isUp: up, lastDay: index.map { periods[$0].through },
            daysLeftThisMonth: max(
                0, ShieldRules.monthlyLimit - ShieldRules.used(inMonthOf: today, periods: periods, calendar: cal)),
            raise3: raise3, raise7: raise7, offerAfterUnwell: offer)
    }

    /// Raise the Rest Shield for 3 or 7 days from today (or extend the one that is up to that later end), clipped to
    /// this month's allowance. Afterwards send `CoachEvent.shieldChanged(true)` to the coach.
    /// - Throws: `ShieldRefusal` (`invalidLength`, `allowanceSpent`, `alreadyCovered`) when nothing would be added.
    @discardableResult func raiseShield(days: Int) throws -> ShieldStatus {
        let moment = now()
        let cal = ledgerCalendar
        try cards.transaction { tx in
            guard let user = tx.profile else { throw TrainingError.noProfile }
            let (row, stored) = try program(tx.context, user.id)
            var data = stored
            let state = try tx.context.fetch(FetchDescriptor<StreakState>()).first
            let periods = Self.shieldPeriods(data, state, calendar: cal)
            let grant = ShieldRules.grant(days: days, today: moment, periods: periods, calendar: cal)
            if let refusal = grant.refusal { throw refusal }
            data.shields = ShieldRules.raising(periods, grant: grant, today: moment, calendar: cal)
            data.unwellOfferDay = nil
            data.shieldOfferDismissed = nil
            try save(data, to: row, in: tx.context)
        }
        try refreshDay(now: moment)
        // TASK-036: the shield tip is over once a shield has been raised.
        RestTipLedger.standard.noteUsed(.shield)
        return shieldStatus
    }

    /// End the shield now. Today still counts as a shield day; later days return to the allowance. Afterwards send
    /// `CoachEvent.shieldChanged(false)`.
    @discardableResult func lowerShield() throws -> ShieldStatus {
        let moment = now()
        let cal = ledgerCalendar
        try cards.transaction { tx in
            guard let user = tx.profile else { throw TrainingError.noProfile }
            let (row, stored) = try program(tx.context, user.id)
            var data = stored
            let state = try tx.context.fetch(FetchDescriptor<StreakState>()).first
            data.shields = ShieldRules.lowering(Self.shieldPeriods(data, state, calendar: cal), now: moment, calendar: cal)
            if data != stored { try save(data, to: row, in: tx.context) }
        }
        try refreshDay(now: moment)
        return shieldStatus
    }

    /// The user declined the shield offered after an unwell exit.
    func dismissShieldOffer() throws {
        try editProgram { $0.shieldOfferDismissed = true }
    }

    // MARK: Moving sessions and weekly days (Part D)

    /// Days whose session has a workout running (it cannot move).
    func startedDays(_ ctx: ModelContext) throws -> Set<Date> {
        let cal = ledgerCalendar
        var result = Set<Date>()
        for row in try ctx.fetch(FetchDescriptor<PlannedWorkout>()) where row.status == "active" {
            result.insert(cal.startOfDay(for: row.day))
        }
        return result
    }

    /// The training week containing `date` (Sunday first, as the Plan strip draws it), each day with its ledger kind
    /// (`upcoming` after today), the session on it, and — in the current week — the days the session may move to.
    func planWeek(containing date: Date) throws -> PlanWeek {
        let cal = ledgerCalendar
        let ctx = ModelContext(container)
        guard let user = try profile(ctx), let ledger = try dayLedger() else {
            let days = TrainingWeek.days(containing: date, calendar: cal)
            return PlanWeek(
                start: days[0],
                days: days.map {
                    PlanWeekDay(date: $0, isToday: $0 == cal.startOfDay(for: now()), kind: .upcoming, session: nil, targets: [])
                }, cancelled: [])
        }
        let (_, data) = try program(ctx, user.id)
        let week = ledger.week(containing: date)
        let rows = try ctx.fetch(FetchDescriptor<PlannedWorkout>())
        let routines = try ctx.fetch(FetchDescriptor<Routine>())
        let started = try startedDays(ctx)
        let placed = data.placedRows ?? [:]
        let current = week.start == TrainingWeek.start(of: ledger.today, calendar: cal)
        let days = week.days.enumerated().map { index, day -> PlanWeekDay in
            let session = week.sessions[index].map { origin -> PlanSession in
                let row =
                    rows.first { placed[$0.id] == origin && cal.startOfDay(for: $0.day) == day }
                    ?? rows.first { placed[$0.id] == nil && cal.startOfDay(for: $0.day) == origin && $0.routine != nil }
                let routine = row?.routine ?? routines.first { $0.id == routineID(forTemplateDay: origin, data) }
                return PlanSession(
                    routineID: routine?.id, name: routine?.name ?? "", origin: origin, makeUpOf: week.makeUps[index])
            }
            let kind = day > ledger.today ? PlanDayKind.upcoming : ledger.kinds[day].map(PlanDayKind.init) ?? .rest
            let targets = current && session != nil ? ledger.moveTargets(from: day, started: started) : []
            return PlanWeekDay(date: day, isToday: day == ledger.today, kind: kind, session: session, targets: targets)
        }
        return PlanWeek(start: week.start, days: days, cancelled: week.cancelled)
    }

    /// Move the session on `from` to `to`, both in the current week and today or later; when `to` holds a session
    /// the two exchange days, otherwise `from` becomes a rest day this week only. Returns the new week.
    /// - Throws: `SessionMoveRefusal`.
    @discardableResult func moveSession(from: Date, to: Date) throws -> PlanWeek {
        let moment = now()
        let cal = ledgerCalendar
        guard let ledger = try dayLedger(now: moment) else { throw TrainingError.noProfile }
        let started = try startedDays(ModelContext(container))
        if let refusal = ledger.moveRefusal(from: from, to: to, started: started) { throw refusal }
        try editProgram {
            $0.moves = ($0.moves ?? []) + [
                SessionMove(at: moment, from: cal.startOfDay(for: from), to: cal.startOfDay(for: to))
            ]
        }
        try refreshDay(now: moment)
        return try planWeek(containing: moment)
    }

    /// Change which weekdays the plan trains on, keeping the number of days: takes effect from the next week; this
    /// week stays as laid out. The routines keep their order (first training day → first routine, …).
    /// - Throws: `TrainingDaysRefusal.differentCount` (a different number of days needs a new plan: the setup flow).
    func setTrainingDays(_ days: [Int]) throws {
        let moment = now()
        let cal = ledgerCalendar
        let wanted = Array(Set(days)).sorted()
        guard wanted.count == days.count, wanted.allSatisfy({ (1...7).contains($0) }) else {
            throw TrainingDaysRefusal.invalidDays
        }
        try cards.transaction { tx in
            guard let user = tx.profile, let pact = user.pactSignedAt else { throw TrainingDaysRefusal.noPlan }
            let current = user.trainingDays.sorted()
            guard wanted.count == current.count else { throw TrainingDaysRefusal.differentCount(current: current.count) }
            let (row, stored) = try program(tx.context, user.id)
            var data = stored
            let next = TrainingWeek.day(TrainingWeek.start(of: moment, calendar: cal), plus: 7, calendar: cal)
            var changes = data.trainingDaysChanges ?? [TrainingDaysChange(from: cal.startOfDay(for: pact), weekdays: current)]
            changes.removeAll { $0.from >= next }
            if wanted == current {
                data.nextRotation = nil
                data.nextRotationFrom = nil
            } else {
                changes.append(TrainingDaysChange(from: next, weekdays: wanted))
                data.nextRotation = Dictionary(
                    uniqueKeysWithValues: zip(wanted, current).compactMap { new, old in data.rotation[old].map { (new, $0) } })
                data.nextRotationFrom = next
            }
            data.trainingDaysChanges = changes
            // The calendar already holds next week's days from the old layout; rebuild them.
            let placed = data.placedRows ?? [:]
            for planned in try tx.context.fetch(FetchDescriptor<PlannedWorkout>())
            where planned.day >= next && planned.status == "planned" && planned.workoutID == nil && placed[planned.id] == nil {
                tx.context.delete(planned)
            }
            try save(data, to: row, in: tx.context)
        }
        try refreshDay(now: moment)
    }

    /// Turn the missed-day shift on or off, for days missed from today on (sessions already moved stay moved).
    func setRescheduleMissed(_ on: Bool) throws {
        let moment = now()
        let cal = ledgerCalendar
        try cards.transaction { tx in
            guard let user = tx.profile else { throw TrainingError.noProfile }
            guard user.rescheduleMissed != on else { return }
            let (row, stored) = try program(tx.context, user.id)
            var data = stored
            var changes = data.shiftChanges ?? []
            if changes.isEmpty, let pact = user.pactSignedAt {
                changes.append(ShiftSettingChange(from: cal.startOfDay(for: pact), on: user.rescheduleMissed))
            }
            // A day ends before its shift is decided: the new value applies to days missed from today on.
            let today = cal.startOfDay(for: moment)
            changes.removeAll { $0.from >= today }
            changes.append(ShiftSettingChange(from: today, on: on))
            data.shiftChanges = changes
            user.rescheduleMissed = on
            try save(data, to: row, in: tx.context)
        }
        try refreshDay(now: moment)
    }

    /// Card #040: the Plan screen calls this when the share sheet opens ("shared a plan this month").
    func notePlanShared() throws {
        let moment = now()
        try editProgram { $0.planSharedAt = moment }
    }

    /// Edit the programme journal in its own transaction (no-op without a profile).
    func editProgram(_ edit: (inout TrainingProgramData) -> Void) throws {
        try cards.transaction { tx in
            guard let user = tx.profile else { throw TrainingError.noProfile }
            let (row, stored) = try program(tx.context, user.id)
            var data = stored
            edit(&data)
            if data != stored { try save(data, to: row, in: tx.context) }
        }
        try refresh()
    }

    /// A new plan (the setup flow) changes the weekly days from today; this week's manual moves are dropped.
    func recordNewPlanDays(old: [Int], new: [Int], pact: Date, data: inout TrainingProgramData) {
        let cal = ledgerCalendar
        let today = cal.startOfDay(for: now())
        guard old.sorted() != new.sorted() else { return }
        var changes = data.trainingDaysChanges ?? [TrainingDaysChange(from: cal.startOfDay(for: pact), weekdays: old.sorted())]
        changes.removeAll { $0.from >= today }
        changes.append(TrainingDaysChange(from: today, weekdays: new.sorted()))
        data.trainingDaysChanges = changes
        data.nextRotation = nil
        data.nextRotationFrom = nil
        // DECISION: moves recorded for days from today on were made on the old layout; a new plan drops them.
        if let moves = data.moves {
            let kept = moves.filter { $0.from < today && $0.to < today }
            data.moves = kept.isEmpty ? nil : kept
        }
    }
}
