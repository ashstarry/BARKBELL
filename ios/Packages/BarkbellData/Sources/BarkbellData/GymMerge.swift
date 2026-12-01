// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SwiftData

/// What one run of `GymMerge` did.
public struct GymMergeReport: Equatable, Sendable {
    /// Something was written (the run saved).
    public var changed = false
    /// Distinct gyms (profiles) found before the run.
    public var gymsBefore = 0
    /// Two or more gyms met and were made one.
    public var mergedGyms = false
    /// The gym's profile after the run (nil: no gym on this device yet).
    public var profileID: UUID?
    /// Rows removed as duplicates (same id, or the same workout recorded twice).
    public var removedDuplicates = 0
    /// Settled workouts the reward ledger had lost and got back from their receipts.
    public var repairedSettlements = 0
    /// TASK-022: workouts removed because the user deleted them (a tombstone in a programme journal) and a copy of
    /// them was still in the store (an older device, a restored backup).
    public var removedDeleted = 0
    /// Duplicates whose copies were identical in every field: one copy was kept at random (the copies carry nothing
    /// that every device could agree on). Each is a partial backup (format 4) of the copy kept; the caller keeps
    /// them for a while and passes them to `restoreMissing` after later imports, in case another device kept the
    /// other copy and both were deleted.
    public var safetyCopies: [Data] = []
    /// The gym has a profile and was there before this run, or arrived with the data the run looked at.
    public var hasGym: Bool { profileID != nil }
}

/// Makes the store hold exactly one gym, whatever two devices, a restore or a half-finished import left in it
/// (TASK-018, `docs/02` §5.42). The app runs it at launch and after every iCloud import.
///
/// Rules (all decided from the data alone, so every device reaches the same result; a second run changes nothing):
/// - **Same row twice** (same `id`): one survives — the more advanced copy (a finished workout over a running one,
///   an opened pack over a sealed one, …), else the first in canonical order; children of the other copy that the
///   survivor lacks move over.
/// - **Two gyms** (profiles): the gym with finished workouts wins over one without; between two with workouts the
///   earlier pact; between two without, the earlier pact. The other gym's history stays (history is a union), its
///   plan (programme journal, routines without history, calendar rows without a workout) and profile go; its Rest
///   Shields are kept. Coach, tier, address, language, units, rest and voice come from the most recently active
///   profile (latest of pact date and last finished workout).
/// - **One per gym**: streak (the longest streak is the larger), weekly score rows (per week: larger points, claimed
///   if either), card copies per card (the larger count, at least what the opened packs prove), deck slots (the
///   most recently active gym's), card journal (ledgers merged: `CardJournalMerge`), calendar rows (one per day and
///   routine without a workout).
/// - **History**: union by id; the same finished workout recorded twice (same start and end to the second, same
///   content) collapses to the smallest id. Body weights are not gym data: they never sync (FIXLIST-002), so the
///   merge never touches them.
/// - **Never touched**: a workout that is still running (on this or another device), except to collapse an exact
///   copy of itself.
/// - **Deleted and edited history** (TASK-022): a finished workout whose id is a tombstone of any programme journal
///   (`deletedWorkouts`, a union across copies) is removed with its workout journal, and calendar rows that pointed at
///   it are unlinked; its rewards (packs, receipts, the ledger) stay. Of two copies of an edited workout (the
///   journal's `workoutEdits` mark: the content signature right after the latest edit) the copy that matches the mark
///   survives and takes nothing from the other, so sets the user removed never come back.
/// - Watch receipts of a workout that ended more than a day ago are cleared (`DeviceOnlyState`).
/// - A heart rate found in a workout journal (one written by an app version before FIXLIST-002) is dropped: heart
///   rate is health data and never travels.
///
/// The streak, the day ledger and the month rewards are then recomputed by the app (`TrainingStore.refreshDay`).
public enum GymMerge {
    /// Run on a fresh context of `container` and save when anything changed.
    public static func run(
        in container: ModelContainer, now: Date = .now, calendar: Calendar = .current
    ) throws -> GymMergeReport {
        var random = SystemRandomNumberGenerator()
        return try run(in: container, now: now, calendar: calendar, random: &random)
    }

    /// `run` with the generator that picks among identical copies (tests make it deterministic).
    public static func run<R: RandomNumberGenerator>(
        in container: ModelContainer, now: Date, calendar: Calendar, random: inout R
    ) throws -> GymMergeReport {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var merger = Merger(context: context, now: now, calendar: calendar)
        try merger.run(random: &random)
        if context.hasChanges {
            merger.report.changed = true
            try context.save()
        }
        return merger.report
    }

    /// Re-insert the rows of each safety copy (`GymMergeReport.safetyCopies`) whose rows have all disappeared.
    /// Returns the copies still worth keeping (those whose rows exist; a restored copy exists again).
    /// A copy that holds a workout the user deleted (TASK-022) is never restored and not kept.
    public static func restoreMissing(_ copies: [Data], in container: ModelContainer) throws -> [Data] {
        var kept: [Data] = []
        let deleted = try deletedWorkouts(in: ModelContext(container))
        for copy in copies {
            guard let ids = try? SafetyCopy.ids(in: copy) else { continue }
            if !deleted.isDisjoint(with: ids["workoutSession"] ?? []) { continue }
            let context = ModelContext(container)
            if try SafetyCopy.anyPresent(ids, in: context) { kept.append(copy); continue }
            try BarkbellBackup.restore(copy, into: container, mode: .merge)
            kept.append(copy)
        }
        return kept
    }

    /// TASK-022: the workouts the user deleted, by the tombstones of every programme journal in `context`.
    public static func deletedWorkouts(in context: ModelContext) throws -> Set<UUID> {
        var ids = Set<UUID>()
        for row in try context.fetch(FetchDescriptor<TrainingProgramJournal>()) {
            ids.formUnion(ProgramJournalMerge.deletedWorkouts(try? JSONValue(data: row.payload)))
        }
        return ids
    }

    /// TASK-022: a stable signature of a workout's whole content (its fields, every movement, set and cardio block,
    /// with their ids), the same on every device. The edit mark (`workoutEdits`) stores it after each edit, so the
    /// merge can tell the edited copy of a workout from an older one.
    public static func workoutSignature(_ workout: WorkoutSession) -> String {
        func n(_ value: Double?) -> String { value.map { String(format: "%.4f", $0) } ?? "-" }
        func t(_ date: Date?) -> String { date.map { String(Int64($0.timeIntervalSince1970.rounded(.down))) } ?? "-" }
        var parts = [workout.id.uuidString, t(workout.startedAt), t(workout.endedAt), workout.outcome, workout.name]
        for entry in (workout.entries ?? []).sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            // b34: the superset joins only when set, so every signature written before it stays the same.
            parts.append((["E", entry.id.uuidString, entry.exerciseID, String(entry.position), entry.note]
                          + (entry.supersetGroup.map { ["g" + $0, String(entry.supersetRestSeconds), String(entry.supersetGapSeconds)] } ?? []))
                .joined(separator: ","))
            for row in (entry.sets ?? []).sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
                // b29: the load direction joins only when set, so every signature written before it stays the same.
                parts.append((["S", row.id.uuidString, String(row.position), n(row.kg), String(row.reps), n(row.rpe),
                               String(row.isWarmup), String(row.isFailed), String(row.isFilledFromPlan), t(row.completedAt)]
                              + (row.assistLoad.map { ["a" + String($0)] } ?? [])
                              // b34: drops join only when present (older signatures unchanged).
                              + (row.dropKg.isEmpty ? [] : ["d" + zip(row.dropKg, zip(row.dropReps, row.dropDone))
                                  .map { n($0.0) + "x" + String($0.1.0) + ($0.1.1 ? "+" : "-") }.joined(separator: ";")]))
                    .joined(separator: ","))
            }
        }
        for segment in (workout.segments ?? []).sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            parts.append(["C", segment.id.uuidString, String(segment.position), segment.kind, segment.exerciseID ?? "-",
                          String(segment.durationSeconds), n(segment.distanceMeters), n(segment.speedKPH),
                          n(segment.inclinePercent), segment.resistance.map(String.init) ?? "-"].joined(separator: ","))
        }
        // FNV-1a, 64 bit: short, stable across processes and platforms (Swift's `Hasher` is seeded per process).
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in parts.joined(separator: "|").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(format: "%016llx", hash)
    }

    /// The deck slot id that marks a slot as belonging to the gym of `profile` (so the rows say whose deck they
    /// are when two gyms meet). A name-based UUID with version nibble 8, never equal to a random (v4) id.
    public static func deckSlotID(profile: UUID, position: Int) -> UUID {
        var bytes = profile.uuid
        bytes.6 = (bytes.6 & 0x0F) | 0x80
        bytes.8 = (bytes.8 & 0x3F) | 0x80
        bytes.15 ^= UInt8(truncatingIfNeeded: position &+ 1)
        bytes.14 ^= 0xD5
        return UUID(uuid: bytes)
    }
}

/// Partial backups used as safety copies.
enum SafetyCopy {
    static func ids(in copy: Data) throws -> [String: [UUID]] {
        guard let document = try JSONSerialization.jsonObject(with: copy) as? [String: Any] else { return [:] }
        var result: [String: [UUID]] = [:]
        for (table, rows) in document {
            guard let rows = rows as? [[String: Any]] else { continue }
            let ids = rows.compactMap { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) }
            if !ids.isEmpty { result[table] = ids }
        }
        return result
    }

    static func anyPresent(_ ids: [String: [UUID]], in context: ModelContext) throws -> Bool {
        for (table, list) in ids {
            for id in list where try present(table, id, context) { return true }
        }
        return false
    }

    private static func present(_ table: String, _ id: UUID, _ context: ModelContext) throws -> Bool {
        func count<T: PersistentModel>(_: T.Type, _ predicate: Predicate<T>) throws -> Bool {
            try context.fetchCount(FetchDescriptor<T>(predicate: predicate)) > 0
        }
        switch table {
        case "userProfile": return try count(UserProfile.self, #Predicate { $0.id == id })
        case "routine": return try count(Routine.self, #Predicate { $0.id == id })
        case "plannedWorkout": return try count(PlannedWorkout.self, #Predicate { $0.id == id })
        case "workoutSession": return try count(WorkoutSession.self, #Predicate { $0.id == id })
        case "cardOwnership": return try count(CardOwnership.self, #Predicate { $0.id == id })
        case "deckSlot": return try count(DeckSlot.self, #Predicate { $0.id == id })
        case "cardPack": return try count(CardPack.self, #Predicate { $0.id == id })
        case "weeklyScore": return try count(WeeklyScore.self, #Predicate { $0.id == id })
        case "streakState": return try count(StreakState.self, #Predicate { $0.id == id })
        case "tradeRecord": return try count(TradeRecord.self, #Predicate { $0.id == id })
        case "cardRewardJournal": return try count(CardRewardJournal.self, #Predicate { $0.id == id })
        case "cardSettlementReceipt": return try count(CardSettlementReceipt.self, #Predicate { $0.id == id })
        case "cardPackReceipt": return try count(CardPackReceipt.self, #Predicate { $0.id == id })
        case "trainingProgramJournal": return try count(TrainingProgramJournal.self, #Predicate { $0.id == id })
        case "activeTrainingJournal": return try count(ActiveTrainingJournal.self, #Predicate { $0.id == id })
        case "importBatchRecord": return try count(ImportBatchRecord.self, #Predicate { $0.id == id })
        default: return false
        }
    }
}

private struct Merger {
    let context: ModelContext
    let now: Date
    let calendar: Calendar
    var report = GymMergeReport()
    /// Workouts removed as copies of another workout: the ledger forgets them.
    var dropped = Set<UUID>()
    /// Profiles before the gyms were made one, the most recently active first (for the deck's provenance).
    var gymsByRecency: [UUID] = []
    /// The rows kept from groups of identical copies (one safety copy per group).
    var safety: [[PersistentIdentifier]] = []

    init(context: ModelContext, now: Date, calendar: Calendar) {
        self.context = context
        self.now = now
        self.calendar = calendar
    }

    /// TASK-022: tombstones and edit marks of every programme journal, read before anything is merged.
    var deleted = Set<UUID>()
    var edited: [UUID: String] = [:]

    mutating func run<R: RandomNumberGenerator>(random: inout R) throws {
        try readHistoryMarks()
        try honourDeletions()
        try collapseSameID(random: &random)
        try mergeGyms()
        try oneStreak()
        try oneWeeklyScorePerWeek()
        try packsStayOpened()
        try copiesNeverDrop()
        try oneDeck()
        try collapseRepeatedWorkouts()
        try oneCalendarRowPerDay()
        try mergeCardJournals()
        try pruneWatchReceipts()
        try pruneHeartRates()
        report.profileID = try context.fetch(FetchDescriptor<UserProfile>()).first?.id
        for rows in safety { report.safetyCopies.append(try BarkbellBackup.export(rows: Set(rows), from: context)) }
    }

    // MARK: - Same id

    /// Canonical text of a row: its backup fields (journal payloads in canonical JSON).
    func content<T: BackupModel>(_ row: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dataEncodingStrategy = .custom { data, encoder in
            var single = encoder.singleValueContainer()
            if let json = try? JSONValue(data: data), !data.isEmpty { try single.encode(json.canonical) }
            else { try single.encode(data.base64EncodedString()) }
        }
        let text = (try? encoder.encode(ExportRow(model: row))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        // Children are part of a workout's or routine's content.
        if let workout = row as? WorkoutSession { return text + workoutChildren(workout) }
        if let routine = row as? Routine {
            return text + (routine.exercises ?? []).map { content($0) }.sorted().joined()
        }
        return text
    }

    func workoutChildren(_ workout: WorkoutSession) -> String {
        let entries = (workout.entries ?? []).map { entry in
            content(entry) + (entry.sets ?? []).map { content($0) }.sorted().joined()
        }.sorted()
        return entries.joined() + (workout.segments ?? []).map { content($0) }.sorted().joined()
    }

    /// One row per id. `rank`: larger survives; ties by canonical content. Identical groups: a random survivor and
    /// a safety copy. `absorb(survivor, other)` moves what the survivor lacks before the other copy is deleted.
    mutating func collapse<T: BackupModel, R: RandomNumberGenerator>(
        _: T.Type, random: inout R, rank: (T) -> [Double] = { _ in [] }, absorb: (T, T) -> Void = { _, _ in }
    ) throws {
        let rows = try context.fetch(FetchDescriptor<T>())
        for (_, group) in Dictionary(grouping: rows, by: \.id) where group.count > 1 {
            let texts = group.map { content($0) }
            let survivor: T
            if Set(texts).count == 1 {
                survivor = group.randomElement(using: &random)!
                safety.append([survivor.persistentModelID] + children(of: survivor))
            } else {
                let ordered = zip(group, texts).sorted { a, b in
                    let ra = rank(a.0), rb = rank(b.0)
                    if ra != rb { return ra.lexicographicallyPrecedes(rb) == false }
                    return a.1 < b.1
                }
                survivor = ordered[0].0
            }
            for other in group where other.persistentModelID != survivor.persistentModelID {
                absorb(survivor, other)
                context.delete(other)
                report.removedDuplicates += 1
            }
        }
    }

    func children<T: BackupModel>(of row: T) -> [PersistentIdentifier] {
        if let workout = row as? WorkoutSession {
            let entries = workout.entries ?? []
            return entries.map(\.persistentModelID) + entries.flatMap { ($0.sets ?? []).map(\.persistentModelID) }
                + (workout.segments ?? []).map(\.persistentModelID)
        }
        if let routine = row as? Routine { return (routine.exercises ?? []).map(\.persistentModelID) }
        // A calendar row's copy carries its routine, which the restore needs to link it.
        if let day = row as? PlannedWorkout, let routine = day.routine {
            return [routine.persistentModelID] + (routine.exercises ?? []).map(\.persistentModelID)
        }
        return []
    }

    mutating func collapseSameID<R: RandomNumberGenerator>(random: inout R) throws {
        try collapse(UserProfile.self, random: &random, rank: { [$0.pactSignedAt == nil ? 0 : 1] })
        try collapse(Routine.self, random: &random, absorb: { keep, other in
            let have = Set((keep.exercises ?? []).map(\.id))
            for slot in other.exercises ?? [] where !have.contains(slot.id) { slot.routine = keep }
            for day in other.plannedDays ?? [] { day.routine = keep }
        })
        try collapse(PlannedWorkout.self, random: &random, rank: { [$0.workoutID == nil ? 0 : 1] })
        let edited = self.edited
        func matchesEdit(_ workout: WorkoutSession) -> Bool {
            edited[workout.id].map { $0 == GymMerge.workoutSignature(workout) } ?? false
        }
        try collapse(WorkoutSession.self, random: &random, rank: { workout in
            [matchesEdit(workout) ? 1 : 0, workout.endedAt == nil ? 0 : 1,
             Double((workout.entries ?? []).reduce(0) { $0 + ($1.sets?.count ?? 0) })]
        }, absorb: { keep, other in
            // The copy the user edited last is complete as it is: nothing it lost may come back from the other.
            if matchesEdit(keep) { return }
            var entries = Dictionary((keep.entries ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for entry in other.entries ?? [] {
                if let mine = entries[entry.id] {
                    let have = Set((mine.sets ?? []).map(\.id))
                    for row in entry.sets ?? [] where !have.contains(row.id) { row.exercise = mine }
                } else {
                    entry.workout = keep
                    entries[entry.id] = entry
                }
            }
            let segments = Set((keep.segments ?? []).map(\.id))
            for segment in other.segments ?? [] where !segments.contains(segment.id) { segment.workout = keep }
        })
        try collapse(CardOwnership.self, random: &random, rank: { [Double($0.copies)] })
        try collapse(DeckSlot.self, random: &random)
        try collapse(CardPack.self, random: &random, rank: { [Self.packRank($0.state)] }, absorb: { keep, other in
            if keep.openedAt == nil { keep.openedAt = other.openedAt }
        })
        try collapse(WeeklyScore.self, random: &random, rank: { [Double($0.points)] })
        try collapse(StreakState.self, random: &random, rank: { [Double($0.longestDays), Double($0.currentDays)] })
        try collapse(TradeRecord.self, random: &random)
        try collapse(CardSettlementReceipt.self, random: &random)
        try collapse(CardPackReceipt.self, random: &random, rank: { [$0.opened == nil ? 0 : 1] })
        try collapse(TrainingProgramJournal.self, random: &random, rank: { journal in
            let json = try? JSONValue(data: journal.payload)
            return [ProgramJournalMerge.latestFinished(json) == nil ? 0 : 1,
                    ProgramJournalMerge.routines(json).isEmpty ? 0 : 1]
        }, absorb: { keep, other in
            Self.unionShields(into: keep, from: [other])
        })
        try collapse(ActiveTrainingJournal.self, random: &random, rank: { [Double($0.payload.count)] })
        try collapse(ImportBatchRecord.self, random: &random)
        // CardRewardJournal: every row (one fixed id for every gym) is merged in `mergeCardJournals`.
    }

    // MARK: - Deleted and edited history (TASK-022)

    mutating func readHistoryMarks() throws {
        for row in try context.fetch(FetchDescriptor<TrainingProgramJournal>()) {
            let json = try? JSONValue(data: row.payload)
            deleted.formUnion(ProgramJournalMerge.deletedWorkouts(json))
            for (id, mark) in ProgramJournalMerge.editedSignatures(json) { edited[id] = mark.signature }
        }
    }

    /// Every copy of a deleted, finished workout goes, with its workout journal; calendar rows forget it.
    /// Rewards it earned (packs, settlement receipts, the ledger) are never taken back.
    mutating func honourDeletions() throws {
        guard !deleted.isEmpty else { return }
        let deleted = self.deleted
        var gone = Set<UUID>()
        for workout in try context.fetch(FetchDescriptor<WorkoutSession>())
        where deleted.contains(workout.id) && workout.endedAt != nil {
            gone.insert(workout.id)
            context.delete(workout)
            report.removedDeleted += 1
        }
        guard !gone.isEmpty else { return }
        for row in try context.fetch(FetchDescriptor<ActiveTrainingJournal>()) where gone.contains(row.id) {
            context.delete(row)
        }
        for day in try context.fetch(FetchDescriptor<PlannedWorkout>()) {
            guard let id = day.workoutID, gone.contains(id) else { continue }
            day.workoutID = nil
            // DECISION: the row is open again; the app's day ledger (`TrainingStore.refreshDay`) settles what the
            // day now is (missed, made up, rest …) for this and last week.
            day.status = "planned"
        }
    }

    static func packRank(_ state: String) -> Double {
        switch state {
        case "opened": return 4
        case "available": return 3
        case "locked": return 2
        case "pending": return 1
        default: return 0
        }
    }

    static func unionShields(into keep: TrainingProgramJournal, from others: [TrainingProgramJournal]) {
        guard let base = try? JSONValue(data: keep.payload) else { return }
        let merged = ProgramJournalMerge.merge(base, others.compactMap { try? JSONValue(data: $0.payload) })
        if merged.canonical != base.canonical { keep.payload = merged.data }
    }

    // MARK: - Gyms

    mutating func mergeGyms() throws {
        let profiles = try context.fetch(FetchDescriptor<UserProfile>()).sorted { $0.id.uuidString < $1.id.uuidString }
        report.gymsBefore = profiles.count
        let journals = try context.fetch(FetchDescriptor<TrainingProgramJournal>())
        func journal(_ profile: UserProfile) -> TrainingProgramJournal? { journals.first { $0.id == profile.id } }
        let workouts = try context.fetch(FetchDescriptor<WorkoutSession>())
        let ends = Dictionary(workouts.compactMap { w in w.endedAt.map { (w.id, $0) } }, uniquingKeysWith: max)
        func latest(_ profile: UserProfile) -> UUID? {
            ProgramJournalMerge.latestFinished(journal(profile).flatMap { try? JSONValue(data: $0.payload) })
        }
        func recency(_ profile: UserProfile) -> Date {
            max(profile.pactSignedAt ?? .distantPast, latest(profile).flatMap { ends[$0] } ?? .distantPast)
        }
        gymsByRecency = profiles.sorted {
            let a = recency($0), b = recency($1)
            return a != b ? a > b : $0.id.uuidString < $1.id.uuidString
        }.map(\.id)
        guard profiles.count > 1 else {
            if let only = profiles.first {
                // Programme journals of no profile (left by an earlier gym) go.
                for orphan in journals where orphan.id != only.id { context.delete(orphan) }
            }
            return
        }
        report.mergedGyms = true
        let winner = profiles.sorted { a, b in
            let wa = latest(a) != nil, wb = latest(b) != nil
            if wa != wb { return wa }
            let pa = a.pactSignedAt ?? .distantFuture, pb = b.pactSignedAt ?? .distantFuture
            if pa != pb { return pa < pb }
            return a.id.uuidString < b.id.uuidString
        }[0]
        let donor = profiles.first { $0.id == gymsByRecency[0] }!
        if donor.id != winner.id {
            winner.coachID = donor.coachID
            winner.tier = donor.tier
            winner.addressMode = donor.addressMode
            winner.languageCode = donor.languageCode
            winner.weightUnit = donor.weightUnit
            winner.distanceUnit = donor.distanceUnit
            winner.restSeconds = donor.restSeconds
            winner.voiceEnabled = donor.voiceEnabled
        }
        let losers = profiles.filter { $0.id != winner.id }
        let winnerJournal = journal(winner)
        let keepRoutines = ProgramJournalMerge.routines(winnerJournal.flatMap { try? JSONValue(data: $0.payload) })
        var loserRoutines = Set<UUID>()
        for loser in losers {
            if let row = journal(loser) {
                loserRoutines.formUnion(ProgramJournalMerge.routines(try? JSONValue(data: row.payload)))
            }
        }
        loserRoutines.subtract(keepRoutines)
        if let winnerJournal { Self.unionShields(into: winnerJournal, from: losers.compactMap(journal)) }
        // The other gym's plan: calendar rows without a workout and routines nothing in the history points at.
        let trained = Set(workouts.compactMap(\.routineID))
        for routine in try context.fetch(FetchDescriptor<Routine>()) where loserRoutines.contains(routine.id) {
            for day in routine.plannedDays ?? [] where day.workoutID == nil { context.delete(day) }
            let history = (routine.plannedDays ?? []).contains { $0.workoutID != nil }
            if !history && !trained.contains(routine.id) { context.delete(routine) }
        }
        for row in journals where row.id != winner.id { context.delete(row) }
        for loser in losers { context.delete(loser) }
    }

    // MARK: - One per gym

    mutating func oneStreak() throws {
        let rows = try context.fetch(FetchDescriptor<StreakState>())
        guard rows.count > 1 else { return }
        let ordered = rows.sorted {
            ($0.longestDays, $0.currentDays) != ($1.longestDays, $1.currentDays)
                ? ($0.longestDays, $0.currentDays) > ($1.longestDays, $1.currentDays)
                : $0.id.uuidString < $1.id.uuidString
        }
        let keep = ordered[0]
        keep.longestDays = rows.map(\.longestDays).max() ?? keep.longestDays
        for other in ordered.dropFirst() { context.delete(other); report.removedDuplicates += 1 }
    }

    mutating func oneWeeklyScorePerWeek() throws {
        let rows = try context.fetch(FetchDescriptor<WeeklyScore>())
        for (_, group) in Dictionary(grouping: rows, by: { calendar.startOfDay(for: $0.weekStart) }) where group.count > 1 {
            let ordered = group.sorted { $0.id.uuidString < $1.id.uuidString }
            let keep = ordered[0]
            let points = group.map(\.points).max() ?? keep.points
            let claimed = group.contains { $0.rewardClaimed }
            if keep.points != points { keep.points = points }
            if keep.rewardClaimed != claimed { keep.rewardClaimed = claimed }
            for other in ordered.dropFirst() { context.delete(other); report.removedDuplicates += 1 }
        }
    }

    /// A durable opening receipt wins over a pack row that still says sealed.
    func packsStayOpened() throws {
        let receipts = Dictionary(try context.fetch(FetchDescriptor<CardPackReceipt>()).map { ($0.id, $0) },
                                  uniquingKeysWith: { a, _ in a })
        for pack in try context.fetch(FetchDescriptor<CardPack>()) where pack.state != "opened" {
            if receipts[pack.id]?.opened != nil { pack.state = "opened" }
        }
    }

    /// Per card: one row; copies = the larger of the rows, and never fewer than the opened packs prove.
    mutating func copiesNeverDrop() throws {
        var proven: [Int: (copies: Int, foils: Int)] = [:]
        for receipt in try context.fetch(FetchDescriptor<CardPackReceipt>()) {
            guard let opened = receipt.opened,
                  let items = (try? JSONSerialization.jsonObject(with: opened)) as? [[String: Any]] else { continue }
            for item in items {
                guard let copy = item["copy"] as? [String: Any], let id = copy["id"] as? String,
                      let number = Int(id) else { continue }
                let foil = copy["foil"] as? Bool ?? false
                let old = proven[number] ?? (0, 0)
                proven[number] = (old.copies + 1, old.foils + (foil ? 1 : 0))
            }
        }
        let rows = try context.fetch(FetchDescriptor<CardOwnership>())
        let groups = Dictionary(grouping: rows, by: \.cardNumber)
        for (number, group) in groups {
            let ordered = group.sorted { $0.id.uuidString < $1.id.uuidString }
            let keep = ordered[0]
            let copies = max(group.map(\.copies).max() ?? 0, proven[number]?.copies ?? 0)
            let foils = max(group.map(\.foilCopies).max() ?? 0, proven[number]?.foils ?? 0)
            let ever = group.contains { $0.hasEverOwnedFoil } || foils > 0
            if keep.copies != copies { keep.copies = copies }
            if keep.foilCopies != foils { keep.foilCopies = foils }
            if keep.hasEverOwnedFoil != ever { keep.hasEverOwnedFoil = ever }
            for other in ordered.dropFirst() { context.delete(other); report.removedDuplicates += 1 }
        }
        for (number, value) in proven where groups[number] == nil && value.copies > 0 {
            let row = CardOwnership()
            row.cardNumber = number
            row.copies = value.copies
            row.foilCopies = value.foils
            row.hasEverOwnedFoil = value.foils > 0
            context.insert(row)
        }
    }

    /// Per slot position: the most recently active gym's slot, its id marking the gym it belongs to now.
    mutating func oneDeck() throws {
        guard let gym = try context.fetch(FetchDescriptor<UserProfile>()).first?.id else { return }
        let rows = try context.fetch(FetchDescriptor<DeckSlot>())
        let gyms = gymsByRecency.isEmpty ? [gym] : gymsByRecency
        func owner(_ slot: DeckSlot) -> UUID? { gyms.first { GymMerge.deckSlotID(profile: $0, position: slot.position) == slot.id } }
        let attributed = Set(rows.compactMap(owner))
        let unmarked = gyms.filter { !attributed.contains($0) }
        for (position, group) in Dictionary(grouping: rows, by: \.position) {
            let ordered = group.sorted { $0.id.uuidString < $1.id.uuidString }
            var keep: DeckSlot?
            for candidate in gyms {
                if let mine = ordered.first(where: { owner($0) == candidate }) { keep = mine; break }
                // Slots nobody marked yet belong to the only gym that has no marked slot.
                if unmarked == [candidate], let loose = ordered.first(where: { owner($0) == nil }) { keep = loose; break }
            }
            let survivor = keep ?? ordered[0]
            for other in group where other.persistentModelID != survivor.persistentModelID {
                context.delete(other)
                report.removedDuplicates += 1
            }
            let id = GymMerge.deckSlotID(profile: gym, position: position)
            if survivor.id != id { survivor.id = id }
        }
    }

    // MARK: - History

    /// The same finished workout twice (another gym imported the same file, a restore before the sync): one stays.
    mutating func collapseRepeatedWorkouts() throws {
        let finished = try context.fetch(FetchDescriptor<WorkoutSession>()).filter { $0.endedAt != nil }
        func second(_ date: Date?) -> Int64? { date.map { Int64($0.timeIntervalSince1970.rounded(.down)) } }
        let byStart = Dictionary(grouping: finished) { second($0.startedAt)! }
        var removed: [UUID: UUID] = [:]
        for (_, group) in byStart where group.count > 1 {
            let signatures = Dictionary(grouping: group) { signature($0) }
            for (_, same) in signatures where same.count > 1 {
                let ordered = same.sorted { $0.id.uuidString < $1.id.uuidString }
                for other in ordered.dropFirst() {
                    removed[other.id] = ordered[0].id
                    context.delete(other)
                    report.removedDuplicates += 1
                }
            }
        }
        guard !removed.isEmpty else { return }
        dropped.formUnion(removed.keys)
        for day in try context.fetch(FetchDescriptor<PlannedWorkout>()) {
            if let id = day.workoutID, let keep = removed[id] { day.workoutID = keep }
        }
        for pack in try context.fetch(FetchDescriptor<CardPack>()) {
            if let id = pack.workoutID, let keep = removed[id] { pack.workoutID = keep }
        }
        let receipts = try context.fetch(FetchDescriptor<CardSettlementReceipt>())
        let journals = try context.fetch(FetchDescriptor<ActiveTrainingJournal>())
        for row in receipts where removed[row.id] != nil {
            if receipts.contains(where: { $0.id == removed[row.id] }) { context.delete(row) } else { row.id = removed[row.id]! }
        }
        for row in journals where removed[row.id] != nil {
            if journals.contains(where: { $0.id == removed[row.id] }) { context.delete(row) } else { row.id = removed[row.id]! }
        }
    }

    func signature(_ workout: WorkoutSession) -> String {
        func second(_ date: Date?) -> String { date.map { String(Int64($0.timeIntervalSince1970.rounded(.down))) } ?? "-" }
        let entries = (workout.entries ?? []).sorted { ($0.position, $0.exerciseID) < ($1.position, $1.exerciseID) }.map { entry in
            entry.exerciseID + "#" + String(entry.position) + ":" + (entry.sets ?? []).sorted { $0.position < $1.position }.map {
                ([String($0.position), String($0.kg), String($0.reps), String($0.rpe ?? -1), String($0.isWarmup),
                  String($0.isFailed), String($0.isFilledFromPlan), second($0.completedAt)]
                 + ($0.assistLoad.map { ["a" + String($0)] } ?? [])).joined(separator: ",")
            }.joined(separator: ";")
        }
        let segments = (workout.segments ?? []).sorted { $0.position < $1.position }.map {
            [$0.kind, $0.exerciseID ?? "", String($0.durationSeconds), String($0.distanceMeters ?? -1)].joined(separator: ",")
        }
        return [second(workout.startedAt), second(workout.endedAt), workout.outcome, workout.name,
                entries.joined(separator: "|"), segments.joined(separator: "|")].joined(separator: "/")
    }

    /// Two devices that both laid out the same week: one calendar row per day and routine without a workout
    /// (a day that holds a workout keeps only its rows with workouts).
    mutating func oneCalendarRowPerDay() throws {
        let rows = try context.fetch(FetchDescriptor<PlannedWorkout>())
        // Rows the programme journal placed (a moved session) are the ones its next day replay looks for.
        var placed = Set<UUID>()
        for journal in try context.fetch(FetchDescriptor<TrainingProgramJournal>()) {
            for (_, pair) in EncodedMap((try? JSONValue(data: journal.payload))?["placedRows"]).entries {
                if let id = pair.key.stringValue.flatMap(UUID.init(uuidString:)) { placed.insert(id) }
            }
        }
        let groups = Dictionary(grouping: rows) { "\(calendar.startOfDay(for: $0.day).timeIntervalSince1970)/\($0.routine?.id.uuidString ?? "-")" }
        for (_, group) in groups where group.count > 1 {
            let open = group.filter { $0.workoutID == nil }.sorted {
                let a = placed.contains($0.id), b = placed.contains($1.id)
                return a != b ? a : $0.id.uuidString < $1.id.uuidString
            }
            let drop = group.contains { $0.workoutID != nil } ? open : Array(open.dropFirst())
            for row in drop { context.delete(row); report.removedDuplicates += 1 }
        }
    }

    // MARK: - Journals

    mutating func mergeCardJournals() throws {
        let rows = try context.fetch(FetchDescriptor<CardRewardJournal>())
        guard !rows.isEmpty else { return }
        let decoded = rows.compactMap { row in (try? JSONValue(data: row.payload)).map { (row, $0) } }
        guard !decoded.isEmpty else { return }
        let ordered = decoded.sorted { a, b in
            let ca = RewardLedgerMerge.settledCount(a.1["ledger"]), cb = RewardLedgerMerge.settledCount(b.1["ledger"])
            return ca != cb ? ca > cb : a.1.canonical < b.1.canonical
        }
        let (keep, base) = ordered[0]
        let others = ordered.dropFirst().map(\.1)
        // Workouts paid (receipt) that no ledger remembers.
        let workouts = Dictionary(try context.fetch(FetchDescriptor<WorkoutSession>()).map { ($0.id, $0) },
                                  uniquingKeysWith: { a, _ in a })
        var repairs: [RewardLedgerMerge.Repair] = []
        for receipt in try context.fetch(FetchDescriptor<CardSettlementReceipt>()) {
            guard !dropped.contains(receipt.id), let end = workouts[receipt.id]?.endedAt,
                  !decoded.contains(where: { RewardLedgerMerge.contains($0.1["ledger"], workout: receipt.id) }) else { continue }
            let paid = try? JSONValue(data: receipt.payload)
            let points: Double
            if let after = paid?["weeklyAfter"]?.double, let before = paid?["weeklyBefore"]?.double { points = after - before }
            else { points = Double(workouts[receipt.id]?.score ?? 0) }
            repairs.append(.init(workoutID: receipt.id, week: RewardLedgerMerge.weekKey(end, calendar: calendar), points: points))
        }
        var tiers: [Double: Int] = [:], golds: [Double: Int] = [:]
        for pack in try context.fetch(FetchDescriptor<CardPack>()) where pack.source == "tier" || pack.source == "record" {
            let week = RewardLedgerMerge.weekKey(pack.earnedAt, calendar: calendar).timeIntervalSinceReferenceDate
            if pack.source == "tier" { tiers[week, default: 0] += 1 } else { golds[week, default: 0] += 1 }
        }
        let ledgerDrop = dropped.filter { id in decoded.contains { RewardLedgerMerge.contains($0.1["ledger"], workout: id) } }
        let needed = !others.isEmpty || !repairs.isEmpty || !ledgerDrop.isEmpty
            || floorsMissing(base["ledger"], tiers: tiers, golds: golds)
        guard needed else { return }
        let merged = CardJournalMerge.merge(base, Array(others), repairs: repairs, drop: Set(ledgerDrop),
                                            tierPacksByWeek: tiers, goldPacksByWeek: golds)
        report.repairedSettlements = repairs.count
        if merged.canonical != base.canonical { keep.payload = merged.data }
        for (row, _) in ordered.dropFirst() { context.delete(row); report.removedDuplicates += 1 }
    }

    func floorsMissing(_ ledger: JSONValue?, tiers: [Double: Int], golds: [Double: Int]) -> Bool {
        let awarded = EncodedMap(ledger?["highestAwarded"]), quota = EncodedMap(ledger?["golds"])
        return tiers.contains { (awarded[.number($0.key)]?.double ?? 0) < Double($0.value) }
            || golds.contains { (quota[.number($0.key)]?.double ?? 0) < Double($0.value) }
    }

    func pruneWatchReceipts() throws {
        let cutoff = now.addingTimeInterval(-86_400)
        let ended = Dictionary(try context.fetch(FetchDescriptor<WorkoutSession>()).compactMap { w in w.endedAt.map { (w.id, $0) } },
                               uniquingKeysWith: max)
        for row in try context.fetch(FetchDescriptor<ActiveTrainingJournal>()) {
            guard let end = ended[row.id], end < cutoff, let json = try? JSONValue(data: row.payload),
                  let pruned = ActiveJournalPrune.withoutWatchReceipts(json) else { continue }
            row.payload = pruned.data
        }
    }

    /// FIXLIST-002: no heart rate in a synced journal (the app keeps the watch's average in the device store).
    func pruneHeartRates() throws {
        for row in try context.fetch(FetchDescriptor<ActiveTrainingJournal>()) {
            guard let json = try? JSONValue(data: row.payload),
                  let (clean, _) = ActiveJournalPrune.withoutHeartRate(json) else { continue }
            row.payload = clean.data
        }
    }
}
