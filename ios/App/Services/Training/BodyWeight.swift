// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData

// TASK-012 Part G: body-weight entries (`docs/02` §5.37: manual entry on the Body tab; Apple Health later).
// openGym `bodyweight.js` / `weigh-ins.js` average by calendar week and keep a day's FIRST reading by default;
// BARKBELL's rule is a rolling 7-day mean of daily values where the LAST entry of a day wins, so it is not ported.
extension TrainingStore {
    /// Save a body weight (kilograms) measured at `date`. Several a day are allowed; the last of a day wins.
    /// The weight typed in onboarding is the first entry (`completeSetup`). Suggested loads use the latest entry.
    /// - Returns: the entry's id (for `deleteBodyWeight`).
    @discardableResult func logBodyWeight(_ kg: Double, at date: Date) throws -> UUID {
        guard kg.isFinite, kg > 0 else { throw TrainingError.invalidInput }
        let ctx = ModelContext(container)
        ctx.autosaveEnabled = false
        let entry = BodyweightEntry()
        entry.kg = kg
        entry.measuredAt = date
        entry.source = "manual"
        ctx.insert(entry)
        try ctx.save()
        try refresh()
        return entry.id
    }

    /// Delete one body-weight entry (no-op for an unknown id).
    func deleteBodyWeight(_ id: UUID) throws {
        let ctx = ModelContext(container)
        ctx.autosaveEnabled = false
        for entry in try ctx.fetch(FetchDescriptor<BodyweightEntry>(predicate: #Predicate { $0.id == id })) {
            ctx.delete(entry)
        }
        if ctx.hasChanges { try ctx.save() }
        try refresh()
    }

    /// Stored entries of the last `days` days, newest first (for a list with delete).
    func bodyWeightEntries(days: Int = 30) throws -> [BodyWeightEntryView] {
        let cal = ledgerCalendar
        let from = TrainingWeek.day(now(), plus: -(days - 1), calendar: cal)
        return try ModelContext(container).fetch(
            FetchDescriptor<BodyweightEntry>(
                predicate: #Predicate { $0.measuredAt >= from }, sortBy: [SortDescriptor(\.measuredAt, order: .reverse)])
        ).map { BodyWeightEntryView(id: $0.id, measuredAt: $0.measuredAt, kg: $0.kg, fromHealth: $0.source == "health") }
    }

    /// The 7-day average, its change against the 7 days before, and the last 30 days' daily values.
    func bodyWeightTrend() throws -> BodyWeightTrend {
        let entries = try ModelContext(container).fetch(FetchDescriptor<BodyweightEntry>())
        return Self.bodyWeightTrend(entries.map { ($0.measuredAt, $0.kg) }, now: now(), calendar: ledgerCalendar)
    }

    /// Pure: daily value = the day's last entry; average = mean of the daily values in days today−6 … today;
    /// change = that mean minus the mean over days today−13 … today−7 (nil when either has no value);
    /// points = daily values of days today−29 … today, oldest first.
    static func bodyWeightTrend(_ entries: [(Date, Double)], now: Date, calendar: Calendar) -> BodyWeightTrend {
        var daily: [Date: (Date, Double)] = [:]
        for (at, kg) in entries where kg.isFinite && kg > 0 {
            let day = calendar.startOfDay(for: at)
            if let existing = daily[day], existing.0 > at { continue }
            daily[day] = (at, kg)
        }
        let today = calendar.startOfDay(for: now)
        func mean(_ range: ClosedRange<Int>) -> Double? {
            let values = range.compactMap { daily[TrainingWeek.day(today, plus: -$0, calendar: calendar)]?.1 }
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        let average = mean(0...6)
        let before = mean(7...13)
        let points = (0...29).reversed().compactMap { back -> BodyWeightPoint? in
            let day = TrainingWeek.day(today, plus: -back, calendar: calendar)
            return daily[day].map { BodyWeightPoint(day: day, kg: $0.1) }
        }
        let latest = entries.filter { $0.1.isFinite && $0.1 > 0 }.max { $0.0 < $1.0 }?.1
        return BodyWeightTrend(
            averageKg: average, changeKg: average.flatMap { a in before.map { a - $0 } }, points: points, latestKg: latest)
    }
}
