// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// TASK-028 B1/B3: how far back the workout history reaches. The LOG tab goes back 36 months before the current month,
/// and imported history older than 36 months before today is left out.
///
/// Removing stored workouts older than the window (B3) is not built: keeping records, the ROUND count and the streak
/// unchanged needs a stored summary inside the synced programme journal (see the TASK-028 report).
enum HistoryWindow {
    /// The window's length.
    static let months = 36

    /// The first day kept: the start of today, 36 months back. A workout whose day is before it is "more than 36 months
    /// before today"; a workout on that very day is still inside.
    static func cutoff(today: Date, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: today)
        return calendar.date(byAdding: .month, value: -months, to: day).map { calendar.startOfDay(for: $0) } ?? day
    }

    /// The first day of the earliest month the LOG tab shows: the current month, 36 months back.
    static func earliestMonth(today: Date, calendar: Calendar) -> Date {
        let current = calendar.dateInterval(of: .month, for: today)?.start ?? calendar.startOfDay(for: today)
        return calendar.date(byAdding: .month, value: -months, to: current) ?? current
    }

    /// Whether the month starting at `monthStart` has an earlier month the LOG tab may show.
    static func canGoBack(from monthStart: Date, today: Date, calendar: Calendar) -> Bool {
        let month = calendar.dateInterval(of: .month, for: monthStart)?.start ?? monthStart
        return month > earliestMonth(today: today, calendar: calendar)
    }
}
