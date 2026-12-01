// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import SwiftData

/// Height and body fat (b29, `docs/02` §5.57) and the body readings from Apple Health. Everything here lives in the
/// body store (`BarkbellStore.bodyModels`): on this device and in its backups, never in iCloud. Apple Health wins when
/// it has a value (the sheet tags it APPLE HEALTH); otherwise the user types it once on the weight sheet.
struct BodyReading: Equatable {
    /// The Health sample's UUID (the stored row takes it as its id, so a reading is stored once).
    let id: UUID
    let at: Date
    /// Kilograms, centimetres or percent (0–100).
    let value: Double
}

/// What one read of Apple Health returned; nil = that type could not be read this time (left as stored).
struct BodyHealthRead: Equatable {
    var weights: [BodyReading]?
    var heights: [BodyReading]?
    var bodyFat: [BodyReading]?
    /// The window the weights and body-fat readings cover (rows of Health outside it are kept).
    var since: Date
}

/// The weight sheet's two rows.
struct BodyMeasureValue: Equatable {
    let value: Double
    let fromHealth: Bool
}

extension TrainingStore {
    /// The latest height (cm), Health's if it has one.
    func height() throws -> BodyMeasureValue? { try latest(BodyMeasurement.heightKind) }
    /// The latest body fat (%), Health's if it has one.
    func bodyFat() throws -> BodyMeasureValue? { try latest(BodyMeasurement.bodyFatKind) }

    private func latest(_ kind: String) throws -> BodyMeasureValue? {
        let rows = try ModelContext(container).fetch(FetchDescriptor<BodyMeasurement>(
            predicate: #Predicate { $0.kind == kind }, sortBy: [SortDescriptor(\.measuredAt, order: .reverse)]))
        let pick = rows.first { $0.source == "health" } ?? rows.first
        return pick.map { BodyMeasureValue(value: $0.value, fromHealth: $0.source == "health") }
    }

    /// The body-fat trend: the same 7-day rule as the weight (`bodyWeightTrend`), over Health's readings when it has
    /// any, else the typed ones.
    func bodyFatTrend() throws -> BodyWeightTrend {
        let kind = BodyMeasurement.bodyFatKind
        let rows = try ModelContext(container).fetch(FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.kind == kind }))
        let health = rows.filter { $0.source == "health" }
        return Self.bodyWeightTrend((health.isEmpty ? rows : health).map { ($0.measuredAt, $0.value) }, now: now(), calendar: ledgerCalendar)
    }

    /// Saves a typed height (cm) or body fat (%). A height is kept once: a new one replaces the typed one.
    func saveMeasurement(_ kind: String, value: Double) throws {
        guard value.isFinite, value > 0, [BodyMeasurement.heightKind, BodyMeasurement.bodyFatKind].contains(kind) else {
            throw TrainingError.invalidInput
        }
        let ctx = ModelContext(container)
        ctx.autosaveEnabled = false
        if kind == BodyMeasurement.heightKind {
            for row in try ctx.fetch(FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.kind == kind && $0.source == "manual" })) {
                ctx.delete(row)
            }
        }
        let row = BodyMeasurement()
        row.kind = kind; row.value = value; row.measuredAt = now(); row.source = "manual"
        ctx.insert(row)
        try ctx.save()
    }

    /// Stores what Health returned: for each type read, Health's rows in the window are replaced by the readings (a
    /// reading deleted in Health goes here too); typed rows are never touched. Body weights join the weigh-ins
    /// (`BodyweightEntry`, source "health"), so the average, BMI and body-weight records use them.
    func storeHealthReadings(_ read: BodyHealthRead) throws {
        let ctx = ModelContext(container)
        ctx.autosaveEnabled = false
        let since = read.since
        if let weights = read.weights {
            let old = try ctx.fetch(FetchDescriptor<BodyweightEntry>(predicate: #Predicate { $0.source == "health" && $0.measuredAt >= since }))
            let byID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let keep = Set(weights.map(\.id))
            for row in old where !keep.contains(row.id) { ctx.delete(row) }
            for reading in weights where reading.value.isFinite && reading.value > 0 {
                let row = byID[reading.id] ?? { let r = BodyweightEntry(); r.id = reading.id; ctx.insert(r); return r }()
                row.kg = reading.value; row.measuredAt = reading.at; row.source = "health"
            }
        }
        func replace(_ kind: String, _ readings: [BodyReading]?, from: Date) throws {
            guard let readings else { return }
            let old = try ctx.fetch(FetchDescriptor<BodyMeasurement>(predicate: #Predicate {
                $0.kind == kind && $0.source == "health" && $0.measuredAt >= from }))
            let byID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let keep = Set(readings.map(\.id))
            for row in old where !keep.contains(row.id) { ctx.delete(row) }
            for reading in readings where reading.value.isFinite && reading.value > 0 {
                let row = byID[reading.id] ?? { let r = BodyMeasurement(); r.id = reading.id; ctx.insert(r); return r }()
                row.kind = kind; row.value = reading.value; row.measuredAt = reading.at; row.source = "health"
            }
        }
        // Height: Health's latest reading only (any age).
        try replace(BodyMeasurement.heightKind, read.heights, from: .distantPast)
        try replace(BodyMeasurement.bodyFatKind, read.bodyFat, from: since)
        if ctx.hasChanges { try ctx.save() }
        try refresh()
    }
}
