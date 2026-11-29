// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import SwiftData

struct WorkoutWritePlan: Equatable {
    let activity: String, indoor: Bool, start: Date, end: Date
    let distanceMeters: Double?, distanceType: String?
    /// TASK-027: the workout's pauses, saved as pause / resume events so Health leaves them out of its length.
    var pauses: [DateInterval] = []
}

func workoutMapping(_ session: WorkoutSession) -> WorkoutWritePlan? {
    guard let end = session.endedAt, end.timeIntervalSince(session.startedAt) >= 60 else { return nil }
    if (session.entries ?? []).contains(where: { ($0.sets ?? []).contains { !$0.isWarmup && $0.completedAt != nil && $0.reps > 0 } }) {
        return .init(activity:"traditionalStrengthTraining",indoor:true,start:session.startedAt,end:end,distanceMeters:nil,distanceType:nil)
    }
    let segments = (session.segments ?? []).sorted { $0.position < $1.position }
    guard let best = segments.filter({ $0.durationSeconds > 0 }).max(by:{ $0.durationSeconds < $1.durationSeconds }) else { return nil }
    let names = ["run":"running","walk":"walking","hike":"hiking","ride":"cycling","row":"rowing","ski":"crossCountrySkiing","swim":"swimming","elliptical":"elliptical","stairs":"stairClimbing","rope":"jumpRope","tabata":"highIntensityIntervalTraining","hiit":"highIntensityIntervalTraining",
                 "inclineWalk":"walking","outdoorWalk":"walking","bike":"cycling","rower":"rowing","jumpRope":"jumpRope"]
    let activity = names[best.kind] ?? "other"
    let meters = segments.filter { $0.kind == best.kind }.reduce(0.0) { $0 + ($1.distanceMeters ?? 0) }
    let type = ["running":"distanceWalkingRunning","walking":"distanceWalkingRunning","hiking":"distanceWalkingRunning","cycling":"distanceCycling"][activity]
    return .init(activity:activity,indoor:activity != "hiking",start:session.startedAt,end:end,
                 distanceMeters:type != nil && meters > 0 ? meters : nil,distanceType:meters > 0 ? type : nil)
}

func averageHeartRate(samples: [Double]) -> Int? {
    guard samples.count >= 3 else { return nil }
    return Int(floor(samples.reduce(0,+)/Double(samples.count) + 0.5))
}

@MainActor protocol WorkoutHealthStore {
    func contains(sampleID: UUID) async throws -> Bool
    func savedWorkout(externalID: UUID) async throws -> UUID?
    func save(_ plan: WorkoutWritePlan, externalID: UUID) async throws -> UUID
    func heartRates(from: Date, to: Date) async throws -> [Double]
    /// TASK-022: whether the app may still save workouts (and so delete its own). Never asks.
    func canDeleteWorkouts() -> Bool
    /// TASK-022: delete this app's workout sample `sampleID` and the samples saved with it; false when not found.
    func deleteWorkout(sampleID: UUID) async throws -> Bool
    /// TASK-022: the sample was saved by an Apple Watch; nil when Health cannot tell (not found, no access).
    func isFromWatch(sampleID: UUID) async throws -> Bool?
}

extension WorkoutHealthStore {
    func canDeleteWorkouts() -> Bool { false }
    func deleteWorkout(sampleID: UUID) async throws -> Bool { false }
    func isFromWatch(sampleID: UUID) async throws -> Bool? { nil }
}

/// TASK-022: who put a workout into Apple Health, as far as the phone knows.
enum HealthWorkoutOrigin: Equatable {
    /// Not in Health (never written, writing was off, too short).
    case none
    /// The phone wrote it: the phone can delete it.
    case phone
    /// The watch wrote it: only the Health app can delete it.
    case watch
}

/// Who writes a session's one Health workout when an Apple Watch took part (WATCH-002).
enum WorkoutHealthOwner: Equatable {
    /// The phone writes it (no watch, or the watch never saved one).
    case phone
    /// The watch saved it under the session's external UUID; the phone only records it (and its average).
    case watch(workout: UUID, average: Double?)
    /// The watch took part and its save is still expected: wait before any fallback write.
    case awaitingWatch
}

/// Answers `WorkoutHealthOwner` for a session (the watch link's ledger).
@MainActor protocol WorkoutHealthOwnership: AnyObject {
    func healthOwner(for session: UUID) -> WorkoutHealthOwner
}

@MainActor final class HealthWriter {
    private let container: ModelContainer, store: any WorkoutHealthStore
    private let defaults: UserDefaults, now: () -> Date, calendar: Calendar
    private var jobs: [UUID:Task<String,Never>] = [:]
    /// WATCH-002: asked before the phone writes a workout; nil (no watch link) means the phone owns every workout.
    weak var watchOwnership: (any WorkoutHealthOwnership)?
    /// How long a fallback write waits for an outstanding watch save, and how often it asks again.
    var watchGrace: Duration = .seconds(90), watchPoll: Duration = .seconds(2)
    init(container: ModelContainer, store: any WorkoutHealthStore, defaults: UserDefaults = .standard, calendar: Calendar = .current, now: @escaping () -> Date = AppClock.now) {
        self.container=container; self.store=store; self.defaults=defaults; self.now=now; self.calendar=calendar
    }
    var healthWriteEnabled: Bool { defaults.bool(forKey:"healthWriteEnabled") }

    func activate() async {
        guard healthWriteEnabled else { return }
        let context = ModelContext(container), date = now()
        guard let since = calendar.date(byAdding:.day,value:-7,to:date),
              let sessions = try? context.fetch(FetchDescriptor<WorkoutSession>()) else { return }
        for s in sessions where s.endedAt.map({ $0 >= since && $0 <= date }) == true {
            _ = await write(s.id)
        }
    }

    func write(_ id: UUID, verifySaved: Bool = false) async -> String {
        if let busy = jobs[id] { return await busy.value }
        let task = Task { () -> String in
            do { return try await persist(id,verifySaved:verifySaved) }
            catch { return error.localizedDescription }
        }
        jobs[id] = task
        let result = await task.value
        jobs.removeValue(forKey:id)
        return result
    }

    private func persist(_ id: UUID, verifySaved: Bool) async throws -> String {
        guard healthWriteEnabled else { return "skipped: Health writing is off" }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard let s = try context.fetch(FetchDescriptor<WorkoutSession>(predicate:#Predicate { $0.id == id })).first, !s.isImported,
              var plan = workoutMapping(s) else { return "skipped: no eligible workout" }
        plan.pauses = TrainingStore.pauses(s, in: context)
        let records = try context.fetch(FetchDescriptor<HealthObservation>(predicate:#Predicate { $0.workoutID == id }))
        let old = records.first { $0.kind == "workoutWrite" }
        var message = "skipped: already saved"
        var needsRecord = old?.sampleID == nil
        if verifySaved, let storedID = old?.sampleID {
            needsRecord = try await !store.contains(sampleID:storedID)
            if !needsRecord { message = "skipped: already saved \(storedID.uuidString)" }
        }
        // WATCH-002: one Health workout per session. A watch that saved it owns it; a save still on its way is waited for.
        var owner = watchOwnership?.healthOwner(for: id) ?? .phone
        let waitUntil = ContinuousClock.now + watchGrace
        while needsRecord, owner == .awaitingWatch, ContinuousClock.now < waitUntil {
            try? await Task.sleep(for: watchPoll)
            owner = watchOwnership?.healthOwner(for: id) ?? .phone
        }
        if case .watch(let workout, let average) = owner {
            if old?.sampleID != workout {
                // Reconcile only: the watch's workout (found by external UUID once Health has it) is this session's.
                let sampleID = (try? await store.savedWorkout(externalID:id)) ?? workout
                let record = old ?? HealthObservation()
                record.kind = "workoutWrite"; record.workoutID = id; record.sampleID = sampleID
                record.startedAt = plan.start; record.endedAt = plan.end
                // TASK-022: remembered, so deleting the workout later knows the phone cannot delete this sample.
                record.unit = Self.watchWritten
                if old == nil { context.insert(record) }
                try context.save()
            }
            if !records.contains(where: { $0.kind == "avgHeartRate" }), let average, average.isFinite, average > 0 {
                let record = HealthObservation()
                record.kind = "avgHeartRate"; record.workoutID = id; record.unit = "bpm"; record.value = average.rounded()
                record.startedAt = plan.start; record.endedAt = plan.end
                context.insert(record); try context.save()
            }
            return "skipped: saved by the watch \(workout.uuidString)"
        }
        if needsRecord {
            let remote = try await store.savedWorkout(externalID:id)
            if remote != old?.sampleID || remote == nil {
                let sampleID: UUID
                if let remote { sampleID = remote }
                else { sampleID = try await store.save(plan,externalID:id) }
                let record = old ?? HealthObservation()
                record.kind = "workoutWrite"; record.workoutID = id; record.sampleID = sampleID
                record.startedAt = plan.start; record.endedAt = plan.end
                if old == nil { context.insert(record) }
                try context.save()
                message = "saved \(sampleID.uuidString)"
            } else if let remote { message = "skipped: already saved \(remote.uuidString)" }
        }
        if !records.contains(where: { $0.kind == "avgHeartRate" }),
           (0...86400).contains(now().timeIntervalSince(plan.end)),
           let samples = try? await store.heartRates(from:plan.start,to:plan.end),
           let bpm = averageHeartRate(samples:samples) {
            let record = HealthObservation()
            record.kind = "avgHeartRate"; record.workoutID = id; record.unit = "bpm"; record.value = Double(bpm)
            record.startedAt = plan.start; record.endedAt = plan.end
            context.insert(record); try context.save()
        }
        return message
    }

    // MARK: TASK-022 — a past workout deleted or moved

    /// `HealthObservation.unit` of a "workoutWrite" record whose sample the watch saved.
    static let watchWritten = "watch"

    /// Who put the workout `id` into Apple Health: the device's write record, the watch link, else the sample's source.
    func origin(of id: UUID) async -> HealthWorkoutOrigin {
        let context = ModelContext(container)
        let record = (try? context.fetch(FetchDescriptor<HealthObservation>(predicate: #Predicate { $0.workoutID == id })))?
            .first { $0.kind == "workoutWrite" }
        if case .watch = watchOwnership?.healthOwner(for: id) { return .watch }
        guard let record, let sample = record.sampleID else { return .none }
        if record.unit == Self.watchWritten { return .watch }
        if let watch = try? await store.isFromWatch(sampleID: sample) { return watch ? .watch : .phone }
        return .phone
    }

    /// The workout `id` was deleted in BARKBELL: the phone's own sample goes from Health (only by its stored
    /// identifier; no permission prompt; skipped silently when saving workouts is no longer allowed), a watch's
    /// sample stays. The device's Health records of the workout (write record, average heart rate) go either way.
    @discardableResult func removeDeleted(_ id: UUID) async -> String {
        let origin = await origin(of: id)
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let records = (try? context.fetch(FetchDescriptor<HealthObservation>(predicate: #Predicate { $0.workoutID == id }))) ?? []
        var message = "skipped: nothing in Health"
        if origin == .watch { message = "skipped: saved by the watch" }
        if origin == .phone, let sample = records.first(where: { $0.kind == "workoutWrite" })?.sampleID {
            if store.canDeleteWorkouts() {
                let removed = (try? await store.deleteWorkout(sampleID: sample)) ?? false
                message = removed ? "deleted \(sample.uuidString)" : "skipped: not found"
            } else {
                message = "skipped: no permission"
            }
        }
        for record in records { context.delete(record) }
        if context.hasChanges { try? context.save() }
        return message
    }

    /// The workout `id`'s start moved: a sample the phone wrote is deleted and written again at the new time (same
    /// external id). Only when saving is on and allowed and the old sample really went; otherwise Health keeps it.
    @discardableResult func rewriteMoved(_ id: UUID) async -> String {
        guard healthWriteEnabled else { return "skipped: Health writing is off" }
        guard await origin(of: id) == .phone, store.canDeleteWorkouts() else { return "skipped: not the phone's" }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let records = (try? context.fetch(FetchDescriptor<HealthObservation>(predicate: #Predicate { $0.workoutID == id }))) ?? []
        guard let sample = records.first(where: { $0.kind == "workoutWrite" })?.sampleID,
              (try? await store.deleteWorkout(sampleID: sample)) == true else { return "skipped: old sample kept" }
        // The old window's average heart rate is not this workout's any more.
        for record in records { context.delete(record) }
        try? context.save()
        return await write(id)
    }

    func latestID() throws -> UUID? {
        let rows = try ModelContext(container).fetch(FetchDescriptor<WorkoutSession>(sortBy:[SortDescriptor(\.endedAt,order:.reverse)]))
        return rows.first { $0.endedAt != nil }?.id
    }
    func latestRecords() throws -> String {
        guard let id = try latestID() else { return "No ended workout" }
        let rows = try ModelContext(container).fetch(FetchDescriptor<HealthObservation>(predicate:#Predicate { $0.workoutID == id }))
        let lines = rows.map { "\($0.kind)  \($0.sampleID?.uuidString ?? String($0.value)) \($0.unit)" }.sorted()
        return lines.isEmpty ? "No Health records" : lines.joined(separator:"\n")
    }
}
