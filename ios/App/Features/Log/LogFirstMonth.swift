// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// TASK-028 B2: the rules of the first month on the LOG tab (mock-up `b12_log.png`, middle phone).
///
/// Days before the first day draw no square, only a faint number. Until the first workout, a chalk note ("DAY ONE /
/// starts here") fills the whole calendar rows above today's row that hold no square, with an arrow to today; with no
/// such row there is no note. The next training day after today shows a faint outlined bolt.
enum LogFirstMonth {
    /// The first day: the day the user finished setup (the pact), or the day of the earliest finished workout when that
    /// is older (imported history). Nil without either.
    // DECISION: the profile keeps no creation date; `pactSignedAt` is written once, when setup completes.
    static func firstDay(pact: Date?, earliestWorkout: Date?, calendar: Calendar) -> Date? {
        [pact, earliestWorkout].compactMap { $0 }.map { calendar.startOfDay(for: $0) }.min()
    }

    /// The next day after `today` that holds a planned session, looking `horizon` days ahead.
    static func nextTrainingDay(after today: Date, calendar: Calendar, horizon: Int = 14,
                                holdsSession: (Date) -> Bool) -> Date? {
        let start = calendar.startOfDay(for: today)
        for offset in 1...max(1, horizon) {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            if holdsSession(day) { return day }
        }
        return nil
    }

    /// How many whole calendar rows, counted from the top, lie above today's row and hold no square (only the empty
    /// cells before the 1st and days before the first day).
    /// - Parameters:
    ///   - leading: empty cells before the 1st (a week of seven columns).
    ///   - beforeStart: per day of the month, in order, whether it comes before the first day.
    ///   - today: today's day number, nil when the month does not hold today.
    static func blankRows(leading: Int, beforeStart: [Bool], today: Int?) -> Int {
        guard let today, today >= 1, today <= beforeStart.count else { return 0 }
        let todayRow = (leading + today - 1) / 7
        var rows = 0
        for row in 0..<todayRow {
            let cells = (row * 7)..<(row * 7 + 7)
            // A cell index below `leading` is an empty cell; above it, day `index - leading + 1`.
            let blank = cells.allSatisfy { index in index < leading || beforeStart[index - leading] }
            guard blank else { break }
            rows += 1
        }
        return rows
    }
}
