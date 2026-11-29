// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// The coach's face on the widget (`docs/05` §8.1).
enum WidgetMood: String, CaseIterable, Sendable {
    /// Training day, from 04:00 until two hours before the usual start: arms crossed, waiting.
    case calm
    /// Training day, the four hours around the usual start, not trained yet: checking the time.
    case impatient
    /// Training day, from two hours after the usual start until 04:00, not trained: furious
    /// (on the gentle tier the view draws a softer nudge, see `CoachWidgetState.gentle`).
    case furious
    /// Trained (or training) today: charged up, proud.
    case done
    /// Planned rest day: relaxing.
    case rest
    /// Rest Shield up: caring, protective.
    case shield
    /// Excused today (ended early unwell, or rest chosen after a short night): caring.
    case care
    /// Planned training days missed without a shield, today a training day: the coach waits next to a barbell
    /// that grows cobwebs (three stages, see `CoachWidgetState.cobwebStage`).
    case absent
    /// No profile yet: an invitation.
    case invite
}

/// Everything one widget entry draws. Pure value; the views never compute dates or moods themselves.
struct CoachWidgetState: Equatable, Sendable {
    struct Next: Equatable, Sendable {
        var date: Date
        var name: String
    }
    var mood: WidgetMood
    var coach: String
    var tier: String
    var language: String
    var localeIdentifier: String
    /// Streak as of this entry (the documented rule replayed over the days since the app last evaluated it).
    var streak: Int
    /// Consecutive planned training days missed before this widget day.
    var missed: Int
    /// Today's session name on a training day (also on a done day).
    var session: String?
    /// Today at the usual training start (training days only).
    var start: Date?
    /// The next training day after today.
    var next: Next?
    /// The coach's line for the medium widget, `{days}` already filled in.
    var line: String?
    /// The user poked the coach on the medium widget a moment ago: the coach reacts (another line, another face).
    var poked = false
    /// Pokes so far (TASK-014 Part D: each one brings the next of the mood's four reactions).
    var pokeCount = 0

    /// Cobweb stage of the barbell on missed days: 1 for 1–2 missed planned days, 2 for 3–5, 3 beyond.
    var cobwebStage: Int { missed <= 2 ? 1 : missed <= 5 ? 2 : 3 }

    /// The gentle tier never turns red or shouts.
    var gentle: Bool { tier == "chill" }
    var spanish: Bool { language.hasPrefix("es") }
    var locale: Locale { Locale(identifier: localeIdentifier) }
}

/// Snapshot + date → state, and snapshot → timeline. No clocks, no I/O: everything is injected.
struct WidgetPlanner {
    /// The widget's day changes at 04:00, so a late-night workout still counts for the day it belongs to.
    static let dayStartHour = 4
    /// The mood shifts two hours before and after the usual start.
    static let moodSpan = 120

    /// How long a poke keeps the coach's reaction on the widget.
    static let pokeSpan: TimeInterval = 15 * 60

    /// The last poke on the medium widget (stored by the widget's intent, never by the app).
    struct Poke: Codable, Equatable, Sendable {
        var at: Date
        /// Pokes so far; each one moves the line one further through the pool.
        var count: Int
    }

    let snapshot: CoachWidgetSnapshot
    let calendar: Calendar
    let poke: Poke?

    init(_ snapshot: CoachWidgetSnapshot, calendar: Calendar = .current, poke: Poke? = nil) {
        self.snapshot = snapshot
        self.calendar = calendar
        self.poke = poke
        dayIndex = Dictionary(snapshot.days.map { ($0.date, $0) }, uniquingKeysWith: { _, last in last })
        windowStart = snapshot.days.map(\.date).min()
    }

    private let dayIndex: [String: CoachWidgetSnapshot.Day]
    private let windowStart: String?

    // MARK: Days

    /// The widget day a moment belongs to: the calendar day of (moment − 4 h), at its midnight.
    func moodDay(_ date: Date) -> Date {
        calendar.startOfDay(for: date.addingTimeInterval(-Double(Self.dayStartHour) * 3600))
    }
    func key(_ day: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    func add(_ days: Int, to day: Date) -> Date { calendar.date(byAdding: .day, value: days, to: day) ?? day }
    private func iso(_ day: Date) -> Int { (calendar.component(.weekday, from: day) + 5) % 7 + 1 }

    /// The plan for a day: the explicit row inside the written window, otherwise the weekly pattern.
    func plan(_ day: Date) -> (kind: CoachWidgetSnapshot.Day.Kind, name: String?) {
        if let row = dayIndex[key(day)] { return (row.kind, row.name) }
        if let name = snapshot.weekly[iso(day)] { return (.training, name) }
        return (.rest, nil)
    }
    func trained(_ day: Date) -> Bool {
        if plan(day).kind == .trained { return true }
        if let active = snapshot.activeSince, moodDay(active) == day { return true }
        return snapshot.finishes.contains { !$0.unwell && moodDay($0.at) == day }
    }
    func excused(_ day: Date) -> Bool {
        plan(day).kind == .excused || snapshot.finishes.contains { $0.unwell && moodDay($0.at) == day }
    }
    func shielded(_ day: Date) -> Bool {
        guard let from = snapshot.shieldFrom else { return false }
        let k = key(day)
        return k >= from && (snapshot.shieldThrough.map { k <= $0 } ?? true)
    }

    /// Planned training days missed in a row before `day` (rest, shield and excused days are skipped over;
    /// a trained day ends the run). Days before the written window or before the pact are never counted.
    func missed(before day: Date) -> Int {
        var count = 0
        var cursor = add(-1, to: day)
        for _ in 0..<400 {
            let k = key(cursor)
            if let start = windowStart, k < start { break }
            if let first = snapshot.firstDay, k < first { break }
            if trained(cursor) { break }
            if !excused(cursor) && !shielded(cursor) && plan(cursor).kind == .training { count += 1 }
            cursor = add(-1, to: cursor)
        }
        return count
    }

    /// `docs/06` §6, replayed from the day after the app's last evaluation: a kept day (trained, planned rest,
    /// excused) adds one, a shielded day freezes, a missed training day resets. Today adds one only once trained.
    func streak(on day: Date) -> Int {
        guard let through = snapshot.streakThrough else { return 0 }
        var value = snapshot.streak
        var cursor = add(1, to: dateFromKey(through) ?? day)
        while cursor < day {
            if shielded(cursor) {
            } else if trained(cursor) || excused(cursor) || plan(cursor).kind == .rest {
                value += 1
            } else {
                value = 0
            }
            cursor = add(1, to: cursor)
        }
        if key(day) > through, !shielded(day), trained(day) || excused(day) { value += 1 }
        return value
    }

    private func dateFromKey(_ key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    // MARK: State

    func state(at date: Date) -> CoachWidgetState {
        let day = moodDay(date)
        let today = plan(day)
        var state = CoachWidgetState(mood: .invite, coach: snapshot.coach, tier: snapshot.tier, language: snapshot.language,
                                localeIdentifier: snapshot.localeIdentifier, streak: 0, missed: 0)
        guard snapshot.onboarded else {
            state.line = nil
            return state
        }
        state.streak = streak(on: day)
        state.missed = missed(before: day)
        if today.kind == .training || today.kind == .trained { state.session = today.name }
        if today.kind == .training {
            state.start = calendar.date(byAdding: .minute, value: snapshot.startMinute, to: day)
        }
        state.next = next(after: day)

        let minute = Int(date.timeIntervalSince(day) / 60)
        let hour: WidgetMood = minute < snapshot.startMinute - Self.moodSpan ? .calm
            : minute < snapshot.startMinute + Self.moodSpan ? .impatient : .furious
        var pool: WidgetMood
        if shielded(day) { state.mood = .shield; pool = .shield }
        else if excused(day) { state.mood = .care; pool = .care }
        else if trained(day) { state.mood = .done; pool = .done }
        else if today.kind != .training { state.mood = .rest; pool = .rest }
        // The delivered "idle" lines are written for two days or more ("{days} days off"); after one missed day
        // the coach keeps the time-of-day line while the barbell already collects its first web.
        else if state.missed >= 1 { state.mood = .absent; pool = state.missed >= 2 ? .absent : hour }
        else { state.mood = hour; pool = hour }
        if let poke, date >= poke.at, date < poke.at.addingTimeInterval(Self.pokeSpan) {
            state.poked = true
            state.pokeCount = poke.count
            state.line = line(for: pool, on: day, missed: state.missed, shift: poke.count)
        } else {
            state.line = line(for: pool, on: day, missed: state.missed)
        }
        return state
    }

    func next(after day: Date) -> CoachWidgetState.Next? {
        for offset in 1...14 {
            let d = add(offset, to: day)
            let p = plan(d)
            if p.kind == .training, !shielded(d) { return .init(date: d, name: p.name ?? "") }
        }
        return nil
    }

    /// The line pool a mood draws from (the delivered `widget*` scenarios).
    static func pool(for mood: WidgetMood) -> String? {
        switch mood {
        case .calm: "morning"
        case .impatient: "afternoon"
        case .furious: "evening"
        case .done: "done"
        case .rest: "rest"
        case .shield: "shield"
        case .care: "unwell"
        case .absent: "idle"
        case .invite: nil
        }
    }

    /// One line per pool per day, rotating through the pool so it does not repeat until the pool is used up.
    func line(for mood: WidgetMood, on day: Date, missed: Int, shift: Int = 0) -> String? {
        guard let name = Self.pool(for: mood), let lines = snapshot.lines[name], !lines.isEmpty else { return nil }
        let ordinal = (calendar.ordinality(of: .day, in: .era, for: day) ?? 0) + shift
        let raw = lines[((ordinal % lines.count) + lines.count) % lines.count]
        return raw.replacingOccurrences(of: "{days}", with: String(missed))
    }

    // MARK: Timeline

    /// Entries from `date` across `days` widget days: one at `date`, then one at every moment the state can change
    /// (each 04:00 and the two mood shifts around the usual start). Consecutive identical states are merged.
    func timeline(from date: Date, days: Int = 7) -> [(date: Date, state: CoachWidgetState)] {
        var moments: [Date] = [date]
        if let poke, poke.at.addingTimeInterval(Self.pokeSpan) > date { moments.append(poke.at.addingTimeInterval(Self.pokeSpan)) }
        let first = moodDay(date)
        for offset in 0...days {
            let day = add(offset, to: first)
            for minute in [Self.dayStartHour * 60 + 24 * 60, snapshot.startMinute - Self.moodSpan,
                           snapshot.startMinute + Self.moodSpan] {
                if let moment = calendar.date(byAdding: .minute, value: minute, to: day), moment > date {
                    moments.append(moment)
                }
            }
        }
        var result: [(date: Date, state: CoachWidgetState)] = []
        for moment in Set(moments).sorted() {
            let s = state(at: moment)
            if result.last?.state != s { result.append((moment, s)) }
        }
        return result
    }
}
