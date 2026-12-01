// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftData

/// Full, versioned JSON backups include the user's device-only health records.
public enum BarkbellBackup {
    /// Serializes committed rows from both stores. Keep the resulting document under user control.
    public static func export(from container: ModelContainer) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(ExportDocument(context: ModelContext(container)))
    }

    /// Controls how records that exist only on this device are handled during restore.
    public enum RestoreMode {
        /// Reproduce the full archived state, removing records absent from the file.
        case replace
        /// Upsert archived records by UUID and keep all other records.
        case merge
    }

    /// Restores a full backup, preserving stable IDs and inverse relationships. Save active editors first.
    public static func restore(_ data: Data, into container: ModelContainer, mode: RestoreMode = .replace) throws {
        let document = try JSONDecoder().decode(ImportDocument.self, from: data)
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let index = RestoreIndex()
        do {
            for table in document.tables {
                try table.stage(context, index)
            }
            // Only definitions in the archive may satisfy an inverse relationship.
            for table in document.tables {
                try table.connect(index)
            }
            if mode == .replace {
                for table in backupTables.reversed() { try table.remove(context, index) }
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        NotificationCenter.default.post(name: didRestore, object: container)
    }

    /// Posted after a successful `restore` (object: the container). The cloud service claims a restored live
    /// workout for this device (TASK-018).
    public static let didRestore = Notification.Name("BarkbellBackupDidRestore")
}

enum ArchiveError: Error {
    case unsupportedVersion(Int)
    case duplicateID(String, UUID)
    case missingParent(String, UUID)
}

struct ArchiveKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ value: String) { stringValue = value }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { return nil }
}

typealias OutputFields = KeyedEncodingContainer<ArchiveKey>
typealias InputFields = KeyedDecodingContainer<ArchiveKey>

protocol BackupModel: PersistentModel {
    var id: UUID { get }
    init()
    static var backupFields: [BackupField<Self>] { get }
    static var backupLinks: [BackupLink<Self>] { get }
}

extension BackupModel {
    static var backupLinks: [BackupLink<Self>] { [] }
}

/// Stable, explicitly named wire fields keep backups independent of SwiftData internals.
struct BackupField<Model> {
    let encode: (Model, inout OutputFields) throws -> Void
    let decode: (Model, InputFields) throws -> Void
    let copy: (Model, Model) -> Void

    init<Value: Codable>(_ name: String, _ path: ReferenceWritableKeyPath<Model, Value>) {
        let key = ArchiveKey(name)
        encode = { try $1.encode($0[keyPath: path], forKey: key) }
        decode = { $0[keyPath: path] = try $1.decode(Value.self, forKey: key) }
        copy = { source, target in target[keyPath: path] = source[keyPath: path] }
    }

    /// A field added after backups were already written: archives without the key read `missing`.
    init<Value: Codable>(_ name: String, _ path: ReferenceWritableKeyPath<Model, Value>, missing: Value) {
        let key = ArchiveKey(name)
        encode = { try $1.encode($0[keyPath: path], forKey: key) }
        decode = { $0[keyPath: path] = try $1.decodeIfPresent(Value.self, forKey: key) ?? missing }
        copy = { source, target in target[keyPath: path] = source[keyPath: path] }
    }
}

private struct RecordKey: Hashable {
    var type: ObjectIdentifier
    var id: UUID
}

final class RestoreIndex {
    private var records: [RecordKey: AnyObject] = [:]

    func register<T: BackupModel>(_ row: T) throws {
        let key = RecordKey(type: ObjectIdentifier(T.self), id: row.id)
        guard records[key] == nil else { throw ArchiveError.duplicateID(String(describing: T.self), row.id) }
        records[key] = row
    }

    /// Register unless a row of the same type and id is already known (the sync simulator's lenient index).
    func registerIfAbsent<T: BackupModel>(_ row: T) {
        let key = RecordKey(type: ObjectIdentifier(T.self), id: row.id)
        if records[key] == nil { records[key] = row }
    }

    func contains<T: BackupModel>(_ row: T) -> Bool {
        records[RecordKey(type: ObjectIdentifier(T.self), id: row.id)] != nil
    }

    func get<T: BackupModel>(_ type: T.Type, _ id: UUID) throws -> T {
        let key = RecordKey(type: ObjectIdentifier(type), id: id)
        guard let row = records[key] as? T else { throw ArchiveError.missingParent(String(describing: type), id) }
        return row
    }
}

struct BackupLink<Model> {
    let key: ArchiveKey
    let parentID: (Model) -> UUID?
    let bind: (Model, UUID?, RestoreIndex) throws -> Void

    init<Parent: BackupModel>(_ name: String, _ path: ReferenceWritableKeyPath<Model, Parent?>) {
        key = ArchiveKey(name)
        parentID = { $0[keyPath: path]?.id }
        bind = { model, id, index in
            model[keyPath: path] = try id.map { try index.get(Parent.self, $0) }
        }
    }
}

struct ExportRow<Model: BackupModel>: Encodable {
    let model: Model
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: ArchiveKey.self)
        for field in Model.backupFields { try field.encode(model, &fields) }
        for link in Model.backupLinks { try fields.encode(link.parentID(model), forKey: link.key) }
    }
}

struct ImportRow<Model: BackupModel>: Decodable {
    let model: Model
    let parentIDs: [UUID?]

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ArchiveKey.self)
        model = Model()
        for field in Model.backupFields { try field.decode(model, fields) }
        parentIDs = try Model.backupLinks.map { try fields.decode(UUID?.self, forKey: $0.key) }
    }
}

struct StagedTable {
    let stage: (ModelContext, RestoreIndex) throws -> Void
    let connect: (RestoreIndex) throws -> Void
}

struct BackupTable {
    let write: (ModelContext, inout OutputFields) throws -> Void
    /// Like `write`, for the rows `keep` selects (the gym merge's safety copies).
    let writeSome: (ModelContext, inout OutputFields, (PersistentIdentifier) -> Bool) throws -> Void
    let read: (InputFields) throws -> StagedTable
    let remove: (ModelContext, RestoreIndex?) throws -> Void
    let count: (ModelContext) throws -> Int

    init<T: BackupModel>(_ name: String, _ type: T.Type) {
        let key = ArchiveKey(name)
        write = { context, fields in
            let rows = try context.fetch(FetchDescriptor<T>()).sorted { $0.id.uuidString < $1.id.uuidString }
            try fields.encode(rows.map(ExportRow.init), forKey: key)
        }
        writeSome = { context, fields, keep in
            let rows = try context.fetch(FetchDescriptor<T>()).filter { keep($0.persistentModelID) }
                .sorted { $0.id.uuidString < $1.id.uuidString }
            try fields.encode(rows.map(ExportRow.init), forKey: key)
        }
        read = { fields in
            let incoming = try fields.decode([ImportRow<T>].self, forKey: key)
            return StagedTable(stage: { context, index in
                var existing: [UUID: T] = [:]
                for row in try context.fetch(FetchDescriptor<T>()) {
                    guard existing.updateValue(row, forKey: row.id) == nil else {
                        throw ArchiveError.duplicateID(name, row.id)
                    }
                }
                for row in incoming {
                    let target: T
                    if let found = existing[row.model.id] {
                        target = found
                        for field in T.backupFields { field.copy(row.model, target) }
                    } else {
                        target = row.model
                        context.insert(target)
                    }
                    try index.register(target)
                }
            }, connect: { index in
                for row in incoming {
                    let target = try index.get(T.self, row.model.id)
                    for (link, parentID) in zip(T.backupLinks, row.parentIDs) {
                        try link.bind(target, parentID, index)
                    }
                }
            })
        }
        remove = { context, retained in
            for row in try context.fetch(FetchDescriptor<T>()) where retained?.contains(row) != true {
                context.delete(row)
            }
        }
        count = { try $0.fetchCount(FetchDescriptor<T>()) }
    }
}

private struct ExportDocument: Encodable {
    var context: ModelContext
    /// nil: every row. Otherwise only these rows (every table key is still written, empty where nothing is kept).
    var only: Set<PersistentIdentifier>?
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: ArchiveKey.self)
        try fields.encode(6, forKey: ArchiveKey("formatVersion"))
        for table in backupTables {
            if let only { try table.writeSome(context, &fields) { only.contains($0) } } else { try table.write(context, &fields) }
        }
    }
}

extension BarkbellBackup {
    /// A format-6 document holding only `rows` (and empty tables), restorable with `.merge`.
    static func export(rows: Set<PersistentIdentifier>, from context: ModelContext) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(ExportDocument(context: context, only: rows))
    }
}

private struct ImportDocument: Decodable {
    let tables: [StagedTable]
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: ArchiveKey.self)
        let version = try fields.decode(Int.self, forKey: ArchiveKey("formatVersion"))
        guard (1...6).contains(version) else { throw ArchiveError.unsupportedVersion(version) }
        let definitions = [legacyBackupTables, cardBackupTables, journalBackupTables, importBackupTables, backupTables, backupTables][version - 1]
        tables = try definitions.map { try $0.read(fields) }
    }
}
