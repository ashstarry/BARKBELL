// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftData

/// The one-time move from store layout 1 to the current layout (TASK-018; since FIXLIST-002 straight to layout 3).
///
/// Layout 1 kept `BodyweightEntry` in the device store (never synced, not in device backups) and `CoachHistory` in the
/// training store. The current layout keeps body weights in the body store (never synced, in device backups) and the
/// coach's stored line history in the device store. The schema version is unchanged (V6); only the entity-to-store
/// assignment moved, so rows saved under layout 1 sit in the other file and must be copied across once.
///
/// Crash-safe in two steps: `stage()` (before layout 2 opens) copies the rows into a staging file and only then
/// deletes them from their old store; `finish(into:)` inserts every staged row whose `id` is not present yet, saves,
/// removes the staging file and writes the marker. A crash in between repeats the remaining step at the next launch.
struct LegacyLayout {
    let trainingURL: URL
    let deviceURL: URL

    /// Beside `Training.store` (so it travels with the device backup): this installation already runs layout 2.
    var marker: URL { trainingURL.deletingLastPathComponent().appendingPathComponent("Training.layout2") }
    var staging: URL { trainingURL.deletingLastPathComponent().appendingPathComponent("Training.layout2-staging.json") }

    struct Staged: Codable {
        var bodyweights: [Weight] = []
        var coachHistory: [Coach] = []
        struct Weight: Codable { var id: UUID; var measuredAt: Date; var kg: Double; var source: String }
        struct Coach: Codable { var id: UUID; var coachID: String; var languageCode: String; var payload: Data; var updatedAt: Date? }
    }

    func stage() throws {
        let files = FileManager.default
        guard !files.fileExists(atPath: marker.path), !files.fileExists(atPath: staging.path) else { return }
        // A fresh installation has nothing to move.
        guard files.fileExists(atPath: trainingURL.path) || files.fileExists(atPath: deviceURL.path) else { return }
        var staged = Staged()
        try autoreleasepool {
            let schema = Schema(versionedSchema: BarkbellSchemaV6.self)
            let legacy = try ModelContainer(for: schema, migrationPlan: BarkbellMigrationPlan.self, configurations: [
                ModelConfiguration("Training", schema: Schema(BarkbellSchemaV6.trainingModels), url: trainingURL,
                                   cloudKitDatabase: .none),
                ModelConfiguration("DeviceHealth", schema: Schema(BarkbellSchemaV2.healthModels), url: deviceURL,
                                   cloudKitDatabase: .none),
            ])
            let context = ModelContext(legacy)
            context.autosaveEnabled = false
            let weights = try context.fetch(FetchDescriptor<BodyweightEntry>())
            let coach = try context.fetch(FetchDescriptor<CoachHistory>())
            guard !weights.isEmpty || !coach.isEmpty else { return }
            staged.bodyweights = weights.map { .init(id: $0.id, measuredAt: $0.measuredAt, kg: $0.kg, source: $0.source) }
            staged.coachHistory = coach.map {
                .init(id: $0.id, coachID: $0.coachID, languageCode: $0.languageCode, payload: $0.payload, updatedAt: $0.updatedAt)
            }
            try JSONEncoder().encode(staged).write(to: staging, options: .atomic)
            for row in weights { context.delete(row) }
            for row in coach { context.delete(row) }
            try context.save()
        }
    }

    func finish(into container: ModelContainer) throws {
        let files = FileManager.default
        if files.fileExists(atPath: staging.path) {
            let staged = try JSONDecoder().decode(Staged.self, from: Data(contentsOf: staging))
            let context = ModelContext(container)
            context.autosaveEnabled = false
            let weightIDs = Set(try context.fetch(FetchDescriptor<BodyweightEntry>()).map(\.id))
            for value in staged.bodyweights where !weightIDs.contains(value.id) {
                let row = BodyweightEntry()
                row.id = value.id; row.measuredAt = value.measuredAt; row.kg = value.kg; row.source = value.source
                context.insert(row)
            }
            let coachIDs = Set(try context.fetch(FetchDescriptor<CoachHistory>()).map(\.id))
            for value in staged.coachHistory where !coachIDs.contains(value.id) {
                let row = CoachHistory()
                row.id = value.id; row.coachID = value.coachID; row.languageCode = value.languageCode
                row.payload = value.payload; row.updatedAt = value.updatedAt
                context.insert(row)
            }
            if context.hasChanges { try context.save() }
            try files.removeItem(at: staging)
        }
        if !files.fileExists(atPath: marker.path) {
            try Data("2".utf8).write(to: marker, options: .atomic)
        }
    }
}

/// The one-time move from store layout 2 (TASK-018) to layout 3 (FIXLIST-002, App Store Review Guideline 5.1.3:
/// no personal health information in iCloud).
///
/// Layout 2 kept `BodyweightEntry` in the synced gym store; layout 3 keeps it in the body store (`Body.store`, never
/// synced, kept in device backups). The watch's average heart rate of a workout, which the app used to keep in the
/// synced workout journal (`watch.averageHeartRate`, `watch.summary.averageHeartRate`), moves to the device store
/// (`HealthObservation`, kind `HealthObservation.watchAverageHeartRateKind`) and leaves the journal.
///
/// Crash-safe like `LegacyLayout`: `stage()` (before layout 3 opens) copies the weights into a staging file and only
/// then deletes them from the gym store; `finish(into:)` inserts every staged weight whose `id` is not present yet,
/// moves the heart rates out of the journals (idempotent), saves, removes the staging file and writes the marker.
/// A store still on layout 1 needs nothing of this (`LegacyLayout` brings it to layout 3 directly).
struct LayoutThree {
    let trainingURL: URL
    let deviceURL: URL

    /// Layout 2 is what this installation ran before (written by `LegacyLayout`).
    var layoutTwoMarker: URL { trainingURL.deletingLastPathComponent().appendingPathComponent("Training.layout2") }
    /// Beside `Training.store`: this installation already runs layout 3.
    var marker: URL { trainingURL.deletingLastPathComponent().appendingPathComponent("Training.layout3") }
    var staging: URL { trainingURL.deletingLastPathComponent().appendingPathComponent("Training.layout3-staging.json") }

    struct Staged: Codable {
        var bodyweights: [LegacyLayout.Staged.Weight] = []
    }

    func stage() throws {
        let files = FileManager.default
        guard files.fileExists(atPath: layoutTwoMarker.path), !files.fileExists(atPath: marker.path),
              !files.fileExists(atPath: staging.path), files.fileExists(atPath: trainingURL.path) else { return }
        try autoreleasepool {
            let schema = Schema(versionedSchema: BarkbellSchemaV6.self)
            // Layout 2's assignment, under configuration names of its own (see `BarkbellStore.gymConfiguration`).
            let layoutTwo = try ModelContainer(for: schema, migrationPlan: BarkbellMigrationPlan.self, configurations: [
                ModelConfiguration("GymLayout2", schema: Schema(BarkbellStore.syncedModels + BarkbellStore.bodyModels),
                                   url: trainingURL, cloudKitDatabase: .none),
                ModelConfiguration("DeviceLayout2", schema: Schema(BarkbellStore.deviceOnlyModels), url: deviceURL,
                                   cloudKitDatabase: .none),
            ])
            let context = ModelContext(layoutTwo)
            context.autosaveEnabled = false
            let weights = try context.fetch(FetchDescriptor<BodyweightEntry>())
            guard !weights.isEmpty else { return }
            let staged = Staged(bodyweights: weights.map {
                .init(id: $0.id, measuredAt: $0.measuredAt, kg: $0.kg, source: $0.source)
            })
            try JSONEncoder().encode(staged).write(to: staging, options: .atomic)
            for row in weights { context.delete(row) }
            try context.save()
        }
    }

    func finish(into container: ModelContainer) throws {
        let files = FileManager.default
        if files.fileExists(atPath: staging.path) {
            let staged = try JSONDecoder().decode(Staged.self, from: Data(contentsOf: staging))
            let context = ModelContext(container)
            context.autosaveEnabled = false
            let weightIDs = Set(try context.fetch(FetchDescriptor<BodyweightEntry>()).map(\.id))
            for value in staged.bodyweights where !weightIDs.contains(value.id) {
                let row = BodyweightEntry()
                row.id = value.id; row.measuredAt = value.measuredAt; row.kg = value.kg; row.source = value.source
                context.insert(row)
            }
            if context.hasChanges { try context.save() }
            try files.removeItem(at: staging)
        }
        guard !files.fileExists(atPath: marker.path) else { return }
        try Self.moveHeartRatesToDevice(in: container)
        try Data("3".utf8).write(to: marker, options: .atomic)
    }

    /// Every heart rate found in a workout journal goes to the device store (one row per workout, an existing row
    /// wins) and leaves the journal. Idempotent.
    static func moveHeartRatesToDevice(in container: ModelContainer) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let kind = HealthObservation.watchAverageHeartRateKind
        var known = Set(try context.fetch(FetchDescriptor<HealthObservation>(predicate: #Predicate { $0.kind == kind }))
            .compactMap(\.workoutID))
        for row in try context.fetch(FetchDescriptor<ActiveTrainingJournal>()) {
            guard let json = try? JSONValue(data: row.payload),
                  let (clean, average) = ActiveJournalPrune.withoutHeartRate(json) else { continue }
            row.payload = clean.data
            if let average, average.isFinite, average > 0, !known.contains(row.id) {
                let sample = HealthObservation()
                sample.kind = kind; sample.workoutID = row.id; sample.unit = "bpm"; sample.value = average
                context.insert(sample)
                known.insert(row.id)
            }
        }
        if context.hasChanges { try context.save() }
    }
}
