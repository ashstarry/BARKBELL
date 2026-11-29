// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

// Rest Shield (rulebook §6 v1.3, `docs/02` §5.37): raised for 3 or 7 days starting today, at most 10 shield days
// per calendar month, one shield at a time. Pure rules; the app stores the periods.

/// One shield, by local day starts (both ends included).
public struct ShieldPeriod: Codable, Sendable, Equatable {
    /// First day under the shield.
    public var from: Date
    /// Last day under the shield.
    public var through: Date
    /// When the user lowered it (that day still counts as a shield day).
    public var loweredAt: Date?

    public init(from: Date, through: Date, loweredAt: Date? = nil) {
        self.from = from
        self.through = through
        self.loweredAt = loweredAt
    }
}

/// Why a raise gives nothing.
public enum ShieldRefusal: String, Error, Sendable, Equatable {
    /// Only 3 or 7 days can be asked for.
    case invalidLength
    /// This month's 10 shield days are used up.
    case allowanceSpent
    /// The shield already covers every day the raise would add.
    case alreadyCovered
}

/// What a raise of `requested` days would really do today.
public struct ShieldGrant: Sendable, Equatable {
    public let requested: Int
    /// Days actually added (clipped by the monthly allowance); 0 with a refusal.
    public let granted: Int
    /// The shield's last day afterwards (nil when refused).
    public let through: Date?
    public let refusal: ShieldRefusal?

    public init(requested: Int, granted: Int, through: Date?, refusal: ShieldRefusal?) {
        self.requested = requested
        self.granted = granted
        self.through = through
        self.refusal = refusal
    }
}

public enum ShieldRules {
    /// Shield days allowed per calendar month, counted by the days actually under a shield in that month.
    public static let monthlyLimit = 10
    /// The lengths a shield can be raised for.
    public static let lengths = [3, 7]

    /// Every day under any of the periods.
    public static func days(_ periods: [ShieldPeriod], calendar: Calendar) -> Set<Date> {
        var result = Set<Date>()
        for period in periods {
            var day = calendar.startOfDay(for: period.from)
            let last = calendar.startOfDay(for: period.through)
            while day <= last {
                result.insert(day)
                day = TrainingWeek.day(day, plus: 1, calendar: calendar)
            }
        }
        return result
    }

    /// Shield days falling in the calendar month of `date` (days still ahead in a raised shield included).
    public static func used(inMonthOf date: Date, periods: [ShieldPeriod], calendar: Calendar) -> Int {
        guard let month = calendar.dateInterval(of: .month, for: date) else { return 0 }
        return days(periods, calendar: calendar).filter { $0 >= month.start && $0 < month.end }.count
    }

    /// The period a raise today extends: the latest one still covering today (raised, or lowered today).
    public static func current(_ periods: [ShieldPeriod], today: Date, calendar: Calendar) -> Int? {
        let day = calendar.startOfDay(for: today)
        return periods.indices.last { periods[$0].from <= day && calendar.startOfDay(for: periods[$0].through) >= day }
    }

    /// A raise of `requested` days today: the shield runs to the end of day today + requested − 1 (or extends the
    /// current one to that later end). Days are added in order while their month has allowance left; the shield
    /// stays one unbroken period, so it stops at the first day without allowance.
    public static func grant(days requested: Int, today: Date, periods: [ShieldPeriod], calendar: Calendar) -> ShieldGrant {
        guard lengths.contains(requested) else {
            return ShieldGrant(requested: requested, granted: 0, through: nil, refusal: .invalidLength)
        }
        let day = calendar.startOfDay(for: today)
        let wanted = TrainingWeek.day(day, plus: requested - 1, calendar: calendar)
        let covered = days(periods, calendar: calendar)
        var first = day
        if let index = current(periods, today: day, calendar: calendar) {
            first = TrainingWeek.day(periods[index].through, plus: 1, calendar: calendar)
        }
        guard first <= wanted else {
            return ShieldGrant(requested: requested, granted: 0, through: nil, refusal: .alreadyCovered)
        }
        var used: [Date: Int] = [:]
        func month(_ date: Date) -> Date { calendar.dateInterval(of: .month, for: date)!.start }
        for date in covered { used[month(date), default: 0] += 1 }
        var granted = 0
        var cursor = first
        while cursor <= wanted {
            let key = month(cursor)
            guard used[key, default: 0] < monthlyLimit else { break }
            used[key, default: 0] += 1
            granted += 1
            cursor = TrainingWeek.day(cursor, plus: 1, calendar: calendar)
        }
        guard granted > 0 else {
            return ShieldGrant(requested: requested, granted: 0, through: nil, refusal: .allowanceSpent)
        }
        return ShieldGrant(
            requested: requested, granted: granted,
            through: TrainingWeek.day(first, plus: granted - 1, calendar: calendar), refusal: nil)
    }

    /// The periods after a granted raise today.
    public static func raising(_ periods: [ShieldPeriod], grant: ShieldGrant, today: Date, calendar: Calendar)
        -> [ShieldPeriod]
    {
        guard let through = grant.through else { return periods }
        var result = periods
        if let index = current(periods, today: today, calendar: calendar) {
            result[index].through = through
            result[index].loweredAt = nil
        } else {
            result.append(ShieldPeriod(from: calendar.startOfDay(for: today), through: through))
        }
        return result
    }

    /// The periods after lowering the shield now: today stays a shield day, later days return to the allowance.
    public static func lowering(_ periods: [ShieldPeriod], now: Date, calendar: Calendar) -> [ShieldPeriod] {
        let day = calendar.startOfDay(for: now)
        guard let index = current(periods, today: day, calendar: calendar), periods[index].loweredAt == nil else {
            return periods
        }
        var result = periods
        result[index].through = day
        result[index].loweredAt = now
        return result
    }
}
