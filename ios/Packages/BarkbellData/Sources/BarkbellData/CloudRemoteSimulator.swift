// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG
import Foundation
import SwiftData

/// A stand-in for CloudKit mirroring, so the sync paths can be exercised without iCloud (debug builds and tests
/// only; TASK-018 "Do" 5): one "server" and any number of local stores ("devices") in one process.
///
/// It behaves like SwiftData's private-database mirroring where it matters to the merge:
/// - a record is a row of the gym store (`BarkbellStore.syncedModels`; the device-only and body models never travel);
/// - record identity is not the row's `id`: two devices that each created a row with the same `id` (the card journal's
///   fixed id, a restored backup) produce two records, and both rows arrive on every device;
/// - an edit replaces the whole record, last push wins; a local delete deletes the record;
/// - `pull` can deliver only some tables, like an import that arrives in batches.
public final class CloudRemoteSimulator {
    /// One local store taking part in the sync.
    public final class Device {
        public let container: ModelContainer
        fileprivate var records: [String: (table: String, row: PersistentIdentifier)] = [:]
        fileprivate var seen: [String: Data] = [:]
        init(container: ModelContainer) { self.container = container }
    }

    private struct Record { var table: String; var content: Data }
    private var server: [String: Record] = [:]
    private var nextName = 0

    public init() {}

    /// A device over `container` (not yet pushed or pulled).
    public func device(_ container: ModelContainer) -> Device { Device(container: container) }

    /// Records on the server.
    public var recordCount: Int { server.count }

    /// Upload every local change of `device` (inserts, edits, deletes since its last push or pull).
    public func push(_ device: Device) throws {
        let context = ModelContext(device.container)
        let byRow = Dictionary(device.records.map { ($0.value.row, $0.key) }, uniquingKeysWith: { a, _ in a })
        var present = Set<String>()
        for table in mirrorTables {
            for (row, content) in try table.rows(context) {
                let name: String
                if let known = byRow[row] { name = known } else {
                    nextName += 1
                    name = "rec-\(nextName)"
                    device.records[name] = (table.name, row)
                }
                present.insert(name)
                if device.seen[name] != content || server[name] == nil {
                    server[name] = Record(table: table.name, content: content)
                    device.seen[name] = content
                }
            }
        }
        for (name, _) in device.records where !present.contains(name) {
            server.removeValue(forKey: name)
            device.records.removeValue(forKey: name)
            device.seen.removeValue(forKey: name)
        }
    }

    /// Download the server's state into `device` (optionally only some backup table names, e.g. "userProfile").
    public func pull(_ device: Device, tables only: Set<String>? = nil) throws {
        let context = ModelContext(device.container)
        context.autosaveEnabled = false
        let index = RestoreIndex()
        for table in mirrorTables { try table.index(context, index) }
        var inserted: [(String, String, any PersistentModel)] = []
        for table in mirrorTables where only?.contains(table.name) ?? true {
            let local = Dictionary(try table.rows(context), uniquingKeysWith: { a, _ in a })
            for (name, record) in server.filter({ $0.value.table == table.name }).sorted(by: { $0.key < $1.key }) {
                if let mine = device.records[name] {
                    guard let current = local[mine.row] else { continue }  // deleted here, not pushed yet
                    if current != record.content { try table.update(context, mine.row, record.content, index) }
                } else {
                    let model = try table.insert(context, record.content, index)
                    inserted.append((name, table.name, model))
                }
                device.seen[name] = record.content
            }
            for (name, mine) in device.records where mine.table == table.name && server[name] == nil {
                try table.delete(context, mine.row)
                device.records.removeValue(forKey: name)
                device.seen.removeValue(forKey: name)
            }
        }
        if context.hasChanges { try context.save() }
        for (name, table, model) in inserted { device.records[name] = (table, model.persistentModelID) }
    }

    /// `push` then `pull`.
    public func sync(_ device: Device) throws {
        try push(device)
        try pull(device)
    }
}

/// Per synced table: list rows with their record content, insert / update / delete from a record.
private struct MirrorTable {
    let name: String
    let rows: (ModelContext) throws -> [(PersistentIdentifier, Data)]
    let index: (ModelContext, RestoreIndex) throws -> Void
    let insert: (ModelContext, Data, RestoreIndex) throws -> any PersistentModel
    let update: (ModelContext, PersistentIdentifier, Data, RestoreIndex) throws -> Void
    let delete: (ModelContext, PersistentIdentifier) throws -> Void

    init<T: BackupModel>(_ name: String, _: T.Type) {
        self.name = name
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        rows = { context in
            try context.fetch(FetchDescriptor<T>()).map { ($0.persistentModelID, try encoder.encode(ExportRow(model: $0))) }
        }
        index = { context, index in for row in try context.fetch(FetchDescriptor<T>()) { index.registerIfAbsent(row) } }
        insert = { context, content, index in
            let row = try JSONDecoder().decode(ImportRow<T>.self, from: content)
            context.insert(row.model)
            index.registerIfAbsent(row.model)
            for (link, parent) in zip(T.backupLinks, row.parentIDs) { try? link.bind(row.model, parent, index) }
            return row.model
        }
        update = { context, id, content, index in
            guard let target = try context.fetch(FetchDescriptor<T>()).first(where: { $0.persistentModelID == id }) else { return }
            let row = try JSONDecoder().decode(ImportRow<T>.self, from: content)
            for field in T.backupFields { field.copy(row.model, target) }
            for (link, parent) in zip(T.backupLinks, row.parentIDs) { try? link.bind(target, parent, index) }
        }
        delete = { context, id in
            for row in try context.fetch(FetchDescriptor<T>()) where row.persistentModelID == id { context.delete(row) }
        }
    }
}

/// The gym store's tables, parents before children (the backup's order without the device-only tables).
private let mirrorTables: [MirrorTable] = [
    .init("userProfile", UserProfile.self),
    .init("routine", Routine.self),
    .init("routineExercise", RoutineExercise.self),
    .init("plannedWorkout", PlannedWorkout.self),
    .init("workoutSession", WorkoutSession.self),
    .init("exerciseEntry", ExerciseEntry.self),
    .init("setEntry", SetEntry.self),
    .init("cardioSegment", CardioSegment.self),
    .init("cardOwnership", CardOwnership.self),
    .init("deckSlot", DeckSlot.self),
    .init("cardPack", CardPack.self),
    .init("weeklyScore", WeeklyScore.self),
    .init("streakState", StreakState.self),
    .init("tradeRecord", TradeRecord.self),
    .init("cardRewardJournal", CardRewardJournal.self),
    .init("cardSettlementReceipt", CardSettlementReceipt.self),
    .init("cardPackReceipt", CardPackReceipt.self),
    .init("trainingProgramJournal", TrainingProgramJournal.self),
    .init("activeTrainingJournal", ActiveTrainingJournal.self),
    .init("importBatchRecord", ImportBatchRecord.self),
]

/// The simulator's table names, for tests that check it covers exactly the synced models.
public let cloudSimulatorTables: [String] = mirrorTables.map(\.name)
#endif
