// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import ImportKit
import OpenGymCore
import SwiftData

extension Notification.Name {
    /// Posted on the main actor after an import or an undo changed the workout history.
    static let historyImportChanged = Notification.Name("historyImportChanged")
}

/// What the summary screen shows before the user confirms.
struct HistoryImportPreview: Equatable {
    /// The parsed file: format, counts, matched and unmatched names, skipped rows.
    let result: ImportResult
    /// What "Import" would write. `plan.workouts.count` is what is new.
    let plan: ImportPlan
    var source: ImportSource { result.format.source }
    var summary: ImportSummary { result.summary }
    var newWorkouts: Int { plan.workouts.count }
    var newSets: Int { plan.setCount }
    /// Workouts in the file that an earlier import already brought in.
    var alreadyImported: Int { plan.alreadyImported.count }
    /// Workouts in the file that fall inside a workout logged in BARKBELL.
    var overlapsLogged: Int { plan.overlapsLogged.count }
    /// TASK-028 B3: workouts in the file older than the 36 months of history the app keeps.
    var tooOld: Int { plan.tooOld.count }
}

enum HistoryImportServiceError: Error, Equatable {
    /// Larger than any realistic export; refused before reading.
    case fileTooLarge
    case unreadable
}

/// Store-side application of a Strong / Hevy history import, for the two-screen flow
/// (pick file → summary → confirm → done) and "undo last import".
///
/// Writes through the data layer directly (ImportKit's `ImportWriter`). Imported workouts are finished history: they
/// show in the log and feed records and "previous best", and pay no packs, count no streak, rank or monthly reward,
/// and are not written to Apple Health (`HealthWriter` must skip `WorkoutSession.isImported`). Undo gives back the
/// record flags the removed history had blocked on the remaining workouts.
@MainActor final class HistoryImportService {
    static let maxFileBytes = 50 * 1024 * 1024
    let container: ModelContainer
    let catalogue: ExerciseCatalogue
    private let importer: HistoryImporter
    private let now: () -> Date
    private let timeZone: TimeZone
    private let lowSleep: LowSleepDay

    init(container: ModelContainer, catalogue: ExerciseCatalogue, now: @escaping () -> Date = AppClock.now,
         timeZone: TimeZone = .current, lowSleep: LowSleepDay? = nil) {
        self.lowSleep = lowSleep ?? LowSleepDay()
        self.container = container
        self.catalogue = catalogue
        importer = HistoryImporter(catalogue: catalogue)
        self.now = now
        self.timeZone = timeZone
    }

    /// Reads a file the user picked (security-scoped URL from the document picker) and plans the import.
    /// - Parameter assumedUnit: unit for Strong's older export, which does not state one; nil uses the profile's.
    ///   The summary's `weightUnitAssumed` tells the screen to offer a one-tap switch, which calls this again.
    func preview(fileAt url: URL, assumedUnit: MassUnit? = nil) throws -> HistoryImportPreview {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= Self.maxFileBytes else { throw HistoryImportServiceError.fileTooLarge }
        guard let data = try? Data(contentsOf: url) else { throw HistoryImportServiceError.unreadable }
        return try preview(data: data, fileName: url.lastPathComponent, assumedUnit: assumedUnit)
    }

    /// Plans an import from file bytes. Throws `ImportError` for a file that is not a Strong or Hevy export.
    func preview(data: Data, fileName: String, assumedUnit: MassUnit? = nil) throws -> HistoryImportPreview {
        guard data.count <= Self.maxFileBytes else { throw HistoryImportServiceError.fileTooLarge }
        let context = ModelContext(container)
        let unit = assumedUnit ?? profileUnit(context)
        let result = try importer.parse(data, options: ImportOptions(assumedWeightUnit: unit, timeZone: timeZone, now: now()))
        // TASK-028 B3: history older than 36 months before today is not imported.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let plan = ImportPlanner.plan(result, fileName: fileName, existing: try ImportWriter.existingHistory(in: context),
                                      catalogue: catalogue, keepFrom: HistoryWindow.cutoff(today: now(), calendar: calendar))
        return HistoryImportPreview(result: result, plan: plan)
    }

    /// Writes the previewed workouts as one batch. Returns nil when nothing was new.
    @discardableResult func confirm(_ preview: HistoryImportPreview) throws -> ImportBatchInfo? {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let batch = try ImportWriter.apply(preview.plan, in: context, now: now())
        if batch != nil { NotificationCenter.default.post(name: .historyImportChanged, object: batch?.id) }
        return batch
    }

    /// The most recent import, for the "undo last import" row; nil when there is none.
    func lastBatch() throws -> ImportBatchInfo? { try ImportWriter.batches(in: ModelContext(container)).first }

    /// Removes exactly that import's workouts. Returns how many were removed.
    @discardableResult func undo(_ batchID: UUID) throws -> Int {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        // Records come back on the remaining history by the logger's rule: no records on train-lighter days.
        let sleep = lowSleep
        let removed = try ImportWriter.undo(batch: batchID, in: context) { sleep.choice(on: $0.startedAt) != .trainLighter }
        NotificationCenter.default.post(name: .historyImportChanged, object: batchID)
        return removed
    }

    private func profileUnit(_ context: ModelContext) -> MassUnit {
        let profile = try? context.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.id)])).first
        return profile.flatMap { MassUnit(rawValue: $0.weightUnit) } ?? .kg
    }
}
