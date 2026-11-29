// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

// The day ledger (rulebook §6 v1.3, `docs/02` §5.37, TASK-012). One pure function decides, for every local
// calendar day from the plan's start up to today, what the day was. The streak, the plan statuses, the reminder
// "missed days", the month reward and the card facts all read it.
//
// openGym (`frontend/src/lib/streak.js`) counts a WEEK streak with banked freezes; BARKBELL's streak is by
// calendar day with a missed-day shift and a Rest Shield, so nothing of it is ported. Like openGym, the ledger is
// read back from what happened and is never stored, so a restored backup arrives at the same answer.

/// What one local calendar day was. Priority when several apply: `trained` > `unwell` > `sleepRest` > `shield` >
/// the rest.
public enum DayKind: String, Codable, Sendable, CaseIterable {
    /// A finished workout that counts as a streak day started that day.
    case trained
    /// The user left a workout as unwell that day (and did not train).
    case unwell
    /// The user chose "rest today" on a low-sleep day.
    case sleepRest
    /// No session to do that day: not a planned day in that week's effective plan (a session moved away, a session
    /// already done earlier in the week, the day a failed make-up sat on).
    case rest
    /// Under a Rest Shield and not trained. The streak skips it: it neither counts nor breaks.
    case shield
    /// A missed planned day whose session was done on the next (non-shielded) day.
    case madeUp
    /// Not decided yet: today when it holds a session not trained yet; a missed day whose make-up is today or later.
    case pending
    /// A planned day that is over and none of the above.
    case missed

    /// Counts inside a run (`trained`, `unwell`, `sleepRest`, `rest`, `madeUp`).
    public var holds: Bool { [.trained, .unwell, .sleepRest, .rest, .madeUp].contains(self) }
    /// Starts a run (`trained`, `madeUp`).
    public var startsRun: Bool { self == .trained || self == .madeUp }
}

/// The training week as the Plan tab's strip draws it (`PlanScreen`: Gregorian, `firstWeekday = 1`): seven local
/// days starting on Sunday. "The week" in every training rule (shift, moves, perfect week) is this one; this type is
/// its single owner. (The weekly rank in `RewardLedger` keeps its own Monday weeks.)
public enum TrainingWeek {
    /// Weekday the week starts on, in `Calendar` numbering (1 = Sunday).
    public static let firstWeekday = 1

    /// The first day (start of day) of the week containing `date`.
    public static func start(of date: Date, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        let back = (calendar.component(.weekday, from: day) - firstWeekday + 7) % 7
        return Self.day(day, plus: -back, calendar: calendar)
    }

    /// The seven day starts of the week containing `date`, first day first.
    public static func days(containing date: Date, calendar: Calendar) -> [Date] {
        let first = start(of: date, calendar: calendar)
        return (0..<7).map { day(first, plus: $0, calendar: calendar) }
    }

    /// ISO weekday of a date: Monday = 1 … Sunday = 7 (the numbering of `UserProfile.trainingDays`).
    public static func isoWeekday(_ date: Date, calendar: Calendar) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7 + 1
    }

    /// Start of the day `n` days after (or before) `date`, safe across daylight-saving changes.
    public static func day(_ date: Date, plus n: Int, calendar: Calendar) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: n, to: calendar.startOfDay(for: date))!)
    }
}

/// The weekly training days in force from a day on (ISO weekdays). Changing which days takes effect from the next
/// week; a new plan takes effect from the day it is made.
public struct TrainingDaysChange: Codable, Sendable, Equatable {
    /// First local day (start of day) it applies to.
    public var from: Date
    /// ISO weekdays, Monday = 1 … Sunday = 7.
    public var weekdays: [Int]
    public init(from: Date, weekdays: [Int]) {
        self.from = from
        self.weekdays = weekdays
    }
}

/// The "move a missed workout to the next day" setting in force for days missed from `from` on.
public struct ShiftSettingChange: Codable, Sendable, Equatable {
    public var from: Date
    public var on: Bool
    public init(from: Date, on: Bool) {
        self.from = from
        self.on = on
    }
}

/// A session the user moved inside its week (Part D). Replayed on the day it was made, after that day's shift.
/// When `to` holds a session the two exchange days.
public struct SessionMove: Codable, Sendable, Equatable {
    public var at: Date, from: Date, to: Date
    public init(at: Date, from: Date, to: Date) {
        self.at = at
        self.from = from
        self.to = to
    }
}

/// Everything the ledger reads. All day sets hold local day starts in `calendar`.
public struct DayLedgerInput: Sendable {
    public var calendar: Calendar
    /// First day of the plan (the day the pact was signed). Earlier days are not judged.
    public var planStart: Date
    /// The moment the ledger is evaluated; its day is "today".
    public var now: Date
    /// Weekly training days (ISO) when no change applies.
    public var trainingDays: [Int]
    public var trainingDaysChanges: [TrainingDaysChange] = []
    /// The shift setting when no change applies.
    public var shiftMissed = true
    public var shiftChanges: [ShiftSettingChange] = []
    public var trained: Set<Date> = [], unwell: Set<Date> = [], sleepRest: Set<Date> = [], shield: Set<Date> = []
    /// Sessions done on an earlier day than the one they sat on: origin day → day done.
    public var doneEarly: [Date: Date] = [:]
    public var moves: [SessionMove] = []

    public init(calendar: Calendar, planStart: Date, now: Date, trainingDays: [Int]) {
        self.calendar = calendar
        self.planStart = calendar.startOfDay(for: planStart)
        self.now = now
        self.trainingDays = trainingDays
    }
}

/// One week's layout. `sessions[i]` is the origin day (the template day it came from) of the session sitting on
/// `days[i]`: as it stood at the end of that day for days already over, as it stands now for today and later.
public struct LedgerWeek: Sendable, Equatable {
    public let start: Date
    public let days: [Date]
    public let sessions: [Date?]
    /// For each day, the missed day its session makes up (it has to be done that very day), or nil.
    public let makeUps: [Date?]
    /// Origins of sessions pushed past the week's last day: dropped this week, not a miss.
    public let cancelled: [Date]

    /// Index of a day in this week.
    public func index(of date: Date) -> Int? { days.firstIndex(of: date) }
    /// The session sitting on a day, by its origin day.
    public func session(on date: Date) -> Date? { index(of: date).flatMap { sessions[$0] } }
}

/// The verdict for every day from the plan's start to today, the streak, and the week layouts.
public struct DayLedger: Sendable {
    public let input: DayLedgerInput
    public let today: Date
    /// Every judged day (plan start … today) and its kind.
    public let kinds: [Date: DayKind]
    /// Held days in the unbroken run that ends today (or before the trailing pending days).
    public let streak: Int
    /// The highest the streak ever reached in this history.
    public let longest: Int
    private let weeks: [Date: LedgerWeek]

    public init(_ input: DayLedgerInput) {
        self.input = input
        let calendar = input.calendar
        let today = calendar.startOfDay(for: input.now)
        self.today = today
        var kinds: [Date: DayKind] = [:]
        var weeks: [Date: LedgerWeek] = [:]
        if input.planStart <= today {
            var week = TrainingWeek.start(of: input.planStart, calendar: calendar)
            let last = TrainingWeek.start(of: today, calendar: calendar)
            while week <= last {
                let (layout, judged) = Self.simulate(week, input, today: today)
                weeks[week] = layout
                kinds.merge(judged) { _, new in new }
                week = TrainingWeek.day(week, plus: 7, calendar: calendar)
            }
        }
        self.kinds = kinds
        self.weeks = weeks
        var count = 0, longest = 0, inRun = false
        var day = input.planStart
        while day <= today {
            switch kinds[day] ?? .rest {
            case .trained, .madeUp:
                inRun = true
                count += 1
            case .unwell, .sleepRest, .rest:
                if inRun { count += 1 }
            case .shield, .pending:
                break
            case .missed:
                count = 0
                inRun = false
            }
            longest = max(longest, count)
            day = TrainingWeek.day(day, plus: 1, calendar: calendar)
        }
        streak = count
        self.longest = longest
    }

    /// The kind of a judged day, or nil before the plan's start or after today.
    public func kind(on date: Date) -> DayKind? { kinds[input.calendar.startOfDay(for: date)] }

    /// The layout of the week containing `date`. Weeks after the current one are the weekly template.
    public func week(containing date: Date) -> LedgerWeek {
        let start = TrainingWeek.start(of: date, calendar: input.calendar)
        if let known = weeks[start] { return known }
        let days = (0..<7).map { TrainingWeek.day(start, plus: $0, calendar: input.calendar) }
        let sessions: [Date?] = days.map { Self.isTemplateDay($0, input) ? $0 : nil }
        return LedgerWeek(start: start, days: days, sessions: sessions, makeUps: Array(repeating: nil, count: 7),
                          cancelled: [])
    }

    /// Whether a day holds a session (in its week's current layout).
    public func holdsSession(_ date: Date) -> Bool { week(containing: date).session(on: input.calendar.startOfDay(for: date)) != nil }

    /// `missed` days counted back from yesterday until the last `trained` or `madeUp` day (for the reminders).
    public func missedSinceLastTraining() -> Int {
        var count = 0
        var day = TrainingWeek.day(today, plus: -1, calendar: input.calendar)
        while day >= input.planStart, let kind = kinds[day] {
            if kind.startsRun { break }
            if kind == .missed { count += 1 }
            day = TrainingWeek.day(day, plus: -1, calendar: input.calendar)
        }
        return count
    }

    /// True when `date` (the day of a workout that counts) completes the last session of its week and no day of
    /// that week was missed (card #039 Sunday Closer, `perfectWeekEnd`).
    public func completesPerfectWeek(on date: Date) -> Bool {
        let day = input.calendar.startOfDay(for: date)
        guard kinds[day] == .trained else { return false }
        let week = week(containing: day)
        guard let index = week.index(of: day), week.sessions[index] != nil,
            !week.sessions[(index + 1)...].contains(where: { $0 != nil })
        else { return false }
        return week.days[...index].allSatisfy { kinds[$0].map { $0 != .missed && $0 != .pending } ?? true }
    }

    static func isTemplateDay(_ day: Date, _ input: DayLedgerInput) -> Bool {
        guard day >= input.planStart else { return false }
        let weekday = TrainingWeek.isoWeekday(day, calendar: input.calendar)
        let change = input.trainingDaysChanges.filter { $0.from <= day }.max { $0.from < $1.from }
        return (change?.weekdays ?? input.trainingDays).contains(weekday)
    }

    static func shiftOn(_ day: Date, _ input: DayLedgerInput) -> Bool {
        input.shiftChanges.filter { $0.from <= day }.max { $0.from < $1.from }?.on ?? input.shiftMissed
    }

    private struct Slot: Equatable {
        var origin: Date
        var makeUpOf: Date?
    }

    /// Replays one week day by day: at each day's start, sessions done earlier leave the layout and the moves made
    /// that day apply; at each day's end the day is judged, and a missed session may move on (Part B).
    private static func simulate(_ start: Date, _ input: DayLedgerInput, today: Date) -> (LedgerWeek, [Date: DayKind]) {
        let calendar = input.calendar
        let days = (0..<7).map { TrainingWeek.day(start, plus: $0, calendar: calendar) }
        var slots: [Slot?] = days.map { isTemplateDay($0, input) ? Slot(origin: $0) : nil }
        var kinds: [Date: DayKind] = [:]
        var cancelled: [Date] = []
        let moves = Dictionary(grouping: input.moves.filter { days.contains(calendar.startOfDay(for: $0.from)) }) {
            calendar.startOfDay(for: $0.at)
        }
        func free(after index: Int) -> Int? {
            (index + 1..<7).first { !input.shield.contains(days[$0]) }
        }
        // Same-week sessions not done yet keep their order: each pushes the next one along to a free day.
        func place(_ slot: Slot, at target: Int) {
            var carry: Slot? = slot
            var index: Int? = target
            while let moving = carry {
                guard let i = index else {
                    cancelled.append(moving.origin)
                    return
                }
                carry = slots[i]
                slots[i] = moving
                index = free(after: i)
            }
        }
        let last = days.firstIndex(of: today) ?? (days[6] < today ? 6 : -1)
        if last >= 0 {
            for i in 0...last {
                let day = days[i]
                for j in i..<7 {
                    if let slot = slots[j], let done = input.doneEarly[slot.origin], done < day { slots[j] = nil }
                }
                for move in (moves[day] ?? []).sorted(by: { $0.at < $1.at }) {
                    guard let f = days.firstIndex(of: calendar.startOfDay(for: move.from)),
                        let t = days.firstIndex(of: calendar.startOfDay(for: move.to)), f != t, slots[f] != nil
                    else { continue }
                    slots.swapAt(f, t)
                }
                guard day >= input.planStart else { continue }
                let slot = slots[i]
                if input.trained.contains(day) {
                    kinds[day] = .trained
                    if let original = slot?.makeUpOf { kinds[original] = .madeUp }
                    continue
                }
                let excused: DayKind? =
                    input.unwell.contains(day) ? .unwell
                    : input.sleepRest.contains(day) ? .sleepRest : input.shield.contains(day) ? .shield : nil
                if day == today {
                    kinds[day] = excused ?? (slot == nil ? .rest : .pending)
                    continue
                }
                if let excused {
                    kinds[day] = excused
                    if let original = slot?.makeUpOf { kinds[original] = .missed }
                    continue
                }
                guard let slot else {
                    kinds[day] = .rest
                    continue
                }
                if let original = slot.makeUpOf {
                    // The make-up was not done: the original day is missed, this one is not a second miss.
                    kinds[original] = .missed
                    kinds[day] = .rest
                } else if shiftOn(day, input), let target = free(after: i) {
                    // DECISION: a missed session cannot move past the week's last day; that day is a plain miss.
                    slots[i] = nil
                    place(Slot(origin: slot.origin, makeUpOf: day), at: target)
                    kinds[day] = .pending
                } else {
                    kinds[day] = .missed
                }
            }
        }
        if let t = days.firstIndex(of: today) {
            for j in (t + 1)..<7 {
                if let slot = slots[j], let done = input.doneEarly[slot.origin], done <= today { slots[j] = nil }
            }
        }
        let week = LedgerWeek(
            start: start, days: days, sessions: slots.map { $0?.origin }, makeUps: slots.map { $0?.makeUpOf },
            cancelled: cancelled)
        return (week, kinds)
    }
}

// MARK: Moving sessions (Part D)

/// Why a session cannot move.
public enum SessionMoveRefusal: String, Error, Equatable, Sendable {
    /// One of the days is not in the current week.
    case notThisWeek
    /// One of the days is already over.
    case inThePast
    /// `from` and `to` are the same day.
    case sameDay
    /// Nothing is planned on `from`.
    case noSession
    /// The session on `from` has a workout running.
    case sessionStarted
    /// The session on `from` is done (trained today).
    case sessionDone
    /// One of the sessions is a make-up of a missed day: it has to be done on its day.
    case makeUpSession
    /// `to` is under the Rest Shield.
    case targetShielded
    /// `to` already has a finished workout.
    case targetDone
}

extension DayLedger {
    /// Whether the session on `from` may move to `to` (both in the current week, today or later). `started` holds
    /// days whose session has a workout running.
    public func moveRefusal(from: Date, to: Date, started: Set<Date> = []) -> SessionMoveRefusal? {
        let calendar = input.calendar
        let from = calendar.startOfDay(for: from), to = calendar.startOfDay(for: to)
        let week = week(containing: today)
        guard let f = week.index(of: from), let t = week.index(of: to) else { return .notThisWeek }
        guard from >= today, to >= today else { return .inThePast }
        guard f != t else { return .sameDay }
        guard week.sessions[f] != nil else { return .noSession }
        if started.contains(from) { return .sessionStarted }
        if input.trained.contains(from) { return .sessionDone }
        if week.makeUps[f] != nil || week.makeUps[t] != nil { return .makeUpSession }
        if input.shield.contains(to) { return .targetShielded }
        if input.trained.contains(to) || started.contains(to) { return .targetDone }
        return nil
    }

    /// The days of the current week the session on `from` may go to.
    public func moveTargets(from: Date, started: Set<Date> = []) -> [Date] {
        week(containing: today).days.filter { moveRefusal(from: from, to: $0, started: started) == nil }
    }
}

// MARK: The month wall and the month reward (Part E)

/// One month as the Log's wall draws it (rows 1–7, 8–14, 15–21, 22–end), judged by the ledger.
public struct MonthProgress: Sendable, Equatable {
    public enum RowState: String, Sendable, Equatable { case clean, broken, upcoming, notStarted }
    public struct Row: Sendable, Equatable {
        /// Day numbers of the month in this row.
        public let days: ClosedRange<Int>
        /// `broken`: a missed day; `clean`: over with no miss; `upcoming`: not over yet, no miss so far;
        /// `notStarted`: every day of the row lies before the plan's first day (the pact) — the user had no plan
        /// then, so the row is neither progress nor a miss (FIXLIST-001 item 1).
        public let state: RowState
    }
    /// First day of the month.
    public let month: Date
    public let rows: [Row]
    /// `trained` + `madeUp` days in the month so far (the reward needs at least 8).
    public let trainedDays: Int
    /// Whether any day of the month is `missed`.
    public let hasMissedDay: Bool
    /// The month is over.
    public let isOver: Bool
    /// The month earns the gold pack: no missed day and at least 8 trained or made-up days. Final once `isOver`.
    /// `notStarted` rows add nothing: a month whose plan started late earns it only by reaching 8 trained days in the
    /// days it had.
    public var isPerfect: Bool { !hasMissedDay && trainedDays >= MonthProgress.minimumTrainedDays }
    public static let minimumTrainedDays = 8
}

extension DayLedger {
    /// The month containing `date`, judged day by day.
    public func monthProgress(containing date: Date) -> MonthProgress {
        let calendar = input.calendar
        let interval = calendar.dateInterval(of: .month, for: date)!
        let first = calendar.startOfDay(for: interval.start)
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        let days = (0..<count).map { TrainingWeek.day(first, plus: $0, calendar: calendar) }
        let ranges = [1...7, 8...14, 15...21, 22...count]
        let rows = ranges.map { range -> MonthProgress.Row in
            let rowDays = range.map { days[$0 - 1] }
            if rowDays.allSatisfy({ $0 < input.planStart }) { return .init(days: range, state: .notStarted) }
            if rowDays.contains(where: { kinds[$0] == .missed }) { return .init(days: range, state: .broken) }
            let over = rowDays.allSatisfy { $0 < today }
            return .init(days: range, state: over ? .clean : .upcoming)
        }
        let trained = days.filter { kinds[$0]?.startsRun == true }.count
        return MonthProgress(
            month: first, rows: rows, trainedDays: trained, hasMissedDay: days.contains { kinds[$0] == .missed },
            isOver: days.last! < today)
    }

    /// True when the workout day `date` is the month's last day holding a session, the day counts as trained, and
    /// the whole month is then accounted for: no missed or pending day, and at least 8 trained or made-up days.
    public func completesPerfectMonth(on date: Date) -> Bool {
        let calendar = input.calendar
        let day = calendar.startOfDay(for: date)
        guard kinds[day] == .trained, holdsSession(day), let interval = calendar.dateInterval(of: .month, for: day)
        else { return false }
        var next = TrainingWeek.day(day, plus: 1, calendar: calendar)
        while next < interval.end {
            if holdsSession(next) { return false }
            next = TrainingWeek.day(next, plus: 1, calendar: calendar)
        }
        var cursor = calendar.startOfDay(for: interval.start)
        while cursor <= day {
            if kinds[cursor] == .pending { return false }
            cursor = TrainingWeek.day(cursor, plus: 1, calendar: calendar)
        }
        return monthProgress(containing: day).isPerfect
    }
}
