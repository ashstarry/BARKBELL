// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import CryptoKit
import Foundation
import OpenGymCore
import SwiftData
import WatchLink

// WATCH-002: the store side of the watch link. Everything the watch needs to survive a restart lives in the workout's
// own runtime journal (`TrainingRuntime.watch`), so it is written in the same save as the change it describes.

/// The store's clock. A watch command pins it to its receive time so the whole command is judged at one instant.
final class TrainingClock {
    private let base: () -> Date
    private(set) var pinned: Date?
    init(base: @escaping () -> Date) { self.base = base }
    func read() -> Date { pinned ?? base() }
    /// Run `body` with the clock reading `date`.
    func pin<T>(_ date: Date, _ body: () throws -> T) rethrows -> T {
        let previous = pinned
        pinned = date
        defer { pinned = previous }
        return try body()
    }
}

/// Set by the watch adapter around a watch command: the identity of the command (its rest identity).
struct WatchCommandContext {
    let identity: String
}

/// A row the wrist marked missed: the numbers it showed before (the store records a missed set with 0 reps).
struct WatchRowMark: Codable, Equatable {
    var kg: Double
    var amount: Int
}

/// A set the wrist began (GO): when, and whether inside the 15-second window after the rest ended.
struct WatchBegin: Codable, Equatable {
    var at: Date
    var onTime: Bool
}

/// Which preview a confirmed finish confirms: the device that asked, the content version it saw, the exit.
struct WatchPreviewStamp: Codable, Equatable {
    var device: UUID
    var content: UInt64
    var exit: String
}

/// The watch's ledger of one workout. Ids are small, non-negative, never reused; `revision` only rises.
struct WatchLedger: Codable {
    /// Rises with every change the watch can see (content or published preview); never for heart rate alone.
    var revision: UInt64 = 0
    /// When the workout was created, for the watch's ordering of sessions; set once, never changed (a start that is
    /// moved later does not reorder sessions).
    var createdAt: Date?
    /// Rises with every change of the training itself (not the published preview): what makes a preview stale.
    var content: UInt64 = 0
    var fingerprint: String?
    var previewPrint: String?
    var moveIDs: [UUID: Int] = [:]
    var rowIDs: [UUID: Int] = [:]
    var nextMove = 0
    var nextRow = 0
    /// Terminal receipts of watch commands addressed to this workout, keyed "device/sequence".
    var receipts: [String: Receipt] = [:]
    var restIdentity: String?
    var restGeneration: UInt64 = 0
    var restLength: Int?
    /// The set the running rest follows (what the wrist may undo); cleared by undo and by a missed set.
    var lastLogged: UUID?
    var missed: [UUID: WatchRowMark] = [:]
    var begun: [UUID: WatchBegin] = [:]
    var addedBy: [UUID: String] = [:]
    var cardioCompletedAt: Date?
    var preview: WatchLink.FinishPreview?
    var previewStamp: WatchPreviewStamp?
    var summary: Summary?
    /// The Health workout the watch saved for this session (external UUID = session id): the watch owns it.
    var healthWorkout: UUID?
    // FIXLIST-002: no heart rate here. This ledger is part of the synced workout journal; the watch's average heart
    // rate lives in the device store (`TrainingStore.watchAverageHeartRate`), keyed by the workout's id.
    /// The watch took part in this workout (a command or live measurements arrived): a watch Health save is expected.
    var joined: Bool?

    static func key(_ device: UUID, _ sequence: UInt64) -> String { "\(device.uuidString)/\(sequence)" }
}

/// Receipts of watch commands answered while no workout journal existed. Bounded.
struct WatchIdleLedger: Codable, Equatable {
    var receipts: [String: Receipt] = [:]
    var order: [String] = []
    /// Workouts the watch may hold were deleted at this moment: an idle placeholder of that day starts here (newer than
    /// anything the watch has, and a fresh id), so the watch takes it over a deleted workout.
    var floor: Date?
    mutating func insert(_ receipt: Receipt) {
        let key = WatchLedger.key(receipt.device, receipt.sequence)
        if receipts.updateValue(receipt, forKey: key) == nil { order.append(key) }
        while order.count > 200 { receipts.removeValue(forKey: order.removeFirst()) }
    }
}

/// What a change looked like before its edit, for the stamp.
struct WatchStampBase {
    let completed: [UUID: Date]
    /// b34: logged drops per row before the edit (a drop logged after its set is a log for the wrist too).
    var drops: [UUID: Int] = [:]
}

extension TrainingStore {
    /// Give every entry and row of the workout its watch id (in plan order), before an edit.
    func prepareWatchLedger(_ s: WorkoutSession, _ rt: inout TrainingRuntime) -> WatchStampBase {
        var ledger = rt.watch ?? WatchLedger()
        assignWatchIDs(s, &ledger)
        rt.watch = ledger
        var completed: [UUID: Date] = [:]
        var drops: [UUID: Int] = [:]
        for row in ordered(s).flatMap({ $0.sets ?? [] }) {
            if let at = row.completedAt { completed[row.id] = at }
            let logged = row.drops.filter(\.done).count
            if logged > 0 { drops[row.id] = logged }
        }
        return WatchStampBase(completed: completed, drops: drops)
    }

    /// Ids for entries and rows that have none yet, in plan order. Deterministic, so a projection of a workout
    /// whose ledger was never written computes the same ids the next save writes.
    func assignWatchIDs(_ s: WorkoutSession, _ ledger: inout WatchLedger) {
        for entry in ordered(s) {
            if ledger.moveIDs[entry.id] == nil {
                ledger.moveIDs[entry.id] = ledger.nextMove
                ledger.nextMove += 1
            }
            for row in (entry.sets ?? []).sorted(by: { $0.position < $1.position }) where ledger.rowIDs[row.id] == nil {
                ledger.rowIDs[row.id] = ledger.nextRow
                ledger.nextRow += 1
            }
        }
    }

    /// After an edit, in the same transaction: new ids, rest bookkeeping for a set that was just logged or taken back,
    /// the summary of a workout that just ended, and the revision (raised only when something the watch sees changed).
    func stampWatchLedger(
        _ s: WorkoutSession, _ rt: inout TrainingRuntime, before: WatchStampBase, tx: CardInventoryTransaction
    ) throws {
        var ledger = rt.watch ?? WatchLedger()
        assignWatchIDs(s, &ledger)
        if ledger.createdAt == nil { ledger.createdAt = s.startedAt }
        let rows = ordered(s).flatMap { $0.sets ?? [] }
        for row in rows {
            switch (before.completed[row.id], row.completedAt) {
            case (nil, let at?) where !row.isFilledFromPlan:
                if ledger.missed[row.id] != nil {
                    ledger.lastLogged = nil
                } else {
                    ledger.lastLogged = row.id
                }
                if let deadline = rt.restDeadline {
                    ledger.restGeneration += 1
                    ledger.restIdentity = watchContext?.identity ?? "phone/\(row.id.uuidString)/\(ledger.restGeneration)"
                    ledger.restLength = max(0, Int(deadline.timeIntervalSince(at).rounded()))
                }
            case (_?, nil):
                // Taken back (undo): the row is open again with no trace of the wrist's marks.
                ledger.missed[row.id] = nil
                ledger.begun[row.id] = nil
                if ledger.lastLogged == row.id { ledger.lastLogged = nil }
            case (_?, _?) where row.drops.filter(\.done).count > before.drops[row.id, default: 0]:
                // b34: a drop logged after its set: the set is the one an undo takes back from (its drop first), and
                // the rest after the last drop is a new rest for the wrist's signal.
                ledger.lastLogged = row.id
                if let deadline = rt.restDeadline {
                    ledger.restGeneration += 1
                    ledger.restIdentity = watchContext?.identity ?? "phone/\(row.id.uuidString)/\(ledger.restGeneration)"
                    ledger.restLength = max(0, Int(deadline.timeIntervalSince(rt.lastLoggedAt ?? now()).rounded()))
                }
            default: break
            }
        }
        if s.endedAt != nil, ledger.summary == nil {
            ledger.summary = try watchSummary(s, rt, ledger: ledger, tx: tx)
        }
        let print = watchFingerprint(s, rt, ledger: ledger, profile: tx.profile)
        let previewPrint = ledger.preview.map { "\($0.counted)/\($0.planned)/\($0.cards)/\($0.voidPack)" }
        if print != ledger.fingerprint {
            ledger.fingerprint = print
            ledger.content += 1
            ledger.revision += 1
        } else if previewPrint != ledger.previewPrint {
            ledger.revision += 1
        }
        ledger.previewPrint = previewPrint
        rt.watch = ledger
    }

    /// The final figures for the watch, computed in the finishing transaction.
    func watchSummary(_ s: WorkoutSession, _ rt: TrainingRuntime, ledger: WatchLedger, tx: CardInventoryTransaction)
        throws -> Summary
    {
        var summary = Summary()
        // TASK-027: paused time is not part of the workout's length.
        let paused = rt.pausedSeconds(from: s.startedAt, to: s.endedAt ?? s.startedAt)
        summary.elapsed = max(0, Int((s.endedAt ?? s.startedAt).timeIntervalSince(s.startedAt) - paused))
        summary.logged = s.loggedWorkingSets
        summary.byPlan = s.filledWorkingSets
        let packs = tx.packs.filter { $0.workoutID == s.id }.compactMap { try? tx.preview($0) }
        summary.cards = packs.first { $0.reason == .workout }?.cardCount ?? 0
        summary.packs = packs.count
        summary.goldPack = packs.contains { $0.type == .gold }
        summary.streak = try tx.context.fetch(FetchDescriptor<StreakState>()).first?.currentDays ?? 0
        let unit = MassUnit(rawValue: tx.profile?.weightUnit ?? "kg") ?? .kg
        var volume = 0.0
        for row in ordered(s).flatMap({ $0.sets ?? [] })
        where !row.isWarmup && row.completedAt != nil && !row.isFailed && row.reps > 0 {
            let load: Double = Mass.kilograms(row.kg).value(in: unit)
            volume += load * Double(row.reps)
            // b34: logged drops count toward the volume (never toward records).
            volume += Mass.kilograms(row.dropVolumeKg).value(in: unit)
        }
        summary.volume = volume
        // FIXLIST-002: the summary's average heart rate is filled in from the device store when the watch's
        // projection is built; the stored summary never carries it.
        summary.exit = s.outcome == TrainingExit.unwell.rawValue ? .unwell : .finish
        return summary
    }

    /// A stable digest of everything the watch's projection of this workout is made of, except the published
    /// preview, receipts and live measurements. SHA-256 of a canonical text (never Swift's seeded `Hasher`).
    func watchFingerprint(_ s: WorkoutSession, _ rt: TrainingRuntime, ledger: WatchLedger, profile: UserProfile?)
        -> String
    {
        var text = ""
        func put(_ parts: Any?...) {
            for part in parts {
                switch part {
                case let date as Date: text += String(date.timeIntervalSinceReferenceDate)
                case let value?: text += String(describing: value)
                default: text += "-"
                }
                text += "|"
            }
            text += "\n"
        }
        put(s.name, s.startedAt, s.endedAt, s.outcome)
        put(profile?.coachID, profile?.tier, profile?.languageCode, profile?.weightUnit, profile?.restSeconds)
        for entry in ordered(s) {
            let target = rt.targets[entry.id]
            put("e", entry.id, entry.exerciseID, entry.position, target?.kg, target?.reps, target?.timed)
            // b34: the superset and finisher the wire's tags and drop rules are made of.
            if entry.supersetGroup != nil || entry.finisherDrops > 0 {
                put("g", entry.supersetGroup, entry.supersetRestSeconds, entry.supersetGapSeconds, entry.finisherDrops,
                    entry.finisherDropPercent)
            }
            for row in (entry.sets ?? []).sorted(by: { $0.position < $1.position }) {
                put(
                    "r", row.id, row.position, row.kg, row.reps, rt.holdSeconds?[row.id], row.isWarmup, row.completedAt,
                    row.isFailed, row.isFilledFromPlan, row.isPR, rt.addedRows.contains(row.id),
                    rt.previousRows?[row.id]?.kg, rt.previousRows?[row.id]?.reps)
                for drop in row.drops { put("d", drop.kg, drop.reps, drop.done) }
            }
        }
        // b34: the drop chain, the drop offer and the rest's kind.
        if rt.dropRow != nil || rt.dropOffer != nil || rt.restKind != nil { put("x", rt.dropRow, rt.dropOffer, rt.restKind) }
        put(rt.cursor, rt.restDeadline, rt.cardioMinutes, rt.cardioBegan, rt.cardioDone, rt.cardioSeconds,
            rt.cardioStartedAt, rt.cardioGoalSeconds, rt.cardioKind, rt.banked.count, rt.pausedAt)
        // The set's window the wire's `setEnd` is made of (a GO with no rest running changes nothing else).
        if rt.setFrom != nil || rt.firstSetFrom != nil { put("w", rt.setFrom, rt.firstSetFrom) }
        put(ledger.restIdentity, ledger.restGeneration, ledger.restLength, ledger.lastLogged, ledger.cardioCompletedAt)
        for (id, mark) in ledger.missed.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            put("m", id, mark.kg, mark.amount)
        }
        for (id, mark) in ledger.begun.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            put("b", id, mark.at, mark.onTime)
        }
        for (id, who) in ledger.addedBy.sorted(by: { $0.key.uuidString < $1.key.uuidString }) { put("a", id, who) }
        if let summary = ledger.summary {
            put("s", summary.elapsed, summary.logged, summary.byPlan, summary.cards, summary.packs, summary.streak,
                summary.volume, summary.averageHeartRate, summary.goldPack, summary.exit.rawValue)
        }
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: watch transactions

    /// Run `edit` on the journal of the workout `id` (running or ended) in one card transaction, stamp the watch
    /// ledger, save, then refresh. `edit` returns its value and may change the runtime freely.
    func watchTransaction<T>(
        _ id: UUID, _ edit: (CardInventoryTransaction, WorkoutSession, inout TrainingRuntime) throws -> T,
        stamped: ((inout TrainingRuntime) -> Void)? = nil
    ) throws -> T {
        let result = try cards.transaction { tx in
            guard let session = try tx.context.fetch(
                FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })
            ).first, !session.isImported
            else { throw TrainingError.missingSession }
            let (record, stored) = try runtime(tx.context, session)
            var state = stored
            let before = prepareWatchLedger(session, &state)
            let first = firstSetMark(session, state)
            let value = try edit(tx, session, &state)
            restartFirstSet(session, &state, since: first)
            try stampWatchLedger(session, &state, before: before, tx: tx)
            stamped?(&state)
            try save(state, to: record, in: tx.context)
            return value
        }
        try refresh()
        return result
    }

    /// Change the programme journal (the idle receipts) in its own save.
    func editWatchIdle(_ edit: (inout WatchIdleLedger) -> Void) throws {
        let ctx = ModelContext(container)
        ctx.autosaveEnabled = false
        guard let user = try profile(ctx) else { return }
        let (row, initial) = try program(ctx, user.id)
        var data = initial
        var idle = data.watchIdle ?? WatchIdleLedger()
        edit(&idle)
        data.watchIdle = idle
        try save(data, to: row, in: ctx)
        try ctx.save()
    }

    /// The idle receipts (no workout journal at the time of the command).
    func watchIdle() throws -> WatchIdleLedger? {
        let ctx = ModelContext(container)
        guard let user = try profile(ctx) else { return nil }
        return try program(ctx, user.id).1.watchIdle
    }

    /// FIXLIST-001 item 8, for the phone's rest notice: the generation of the live workout's running rest (the number
    /// the watch knows as `WorkoutState.restGeneration`), when workout `id` is live and its rest ends at `deadline`
    /// (within half a second). Nil otherwise: another workout, no rest, or a deadline the store does not hold.
    func restGeneration(workoutID id: UUID, deadline: Date) -> UInt64? {
        let ctx = ModelContext(container)
        guard let s = try? running(ctx), s.id == id, let (_, rt) = try? runtime(ctx, s), let end = rt.restDeadline,
            abs(end.timeIntervalSince(deadline)) < 0.5
        else { return nil }
        return rt.watch?.restGeneration ?? 0
    }

    /// The stored session and journal of workout `id`, for reading. The ledger carries ids for every row, also for
    /// a journal written before WATCH-002 (computed the way the next save writes them).
    func watchRecord(_ id: UUID, in ctx: ModelContext) throws -> (WorkoutSession, TrainingRuntime)? {
        guard let session = try ctx.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })).first
        else { return nil }
        var (_, rt) = try runtime(ctx, session)
        var ledger = rt.watch ?? WatchLedger()
        assignWatchIDs(session, &ledger)
        rt.watch = ledger
        return (session, rt)
    }

    // MARK: heart rate (device-only, FIXLIST-002)

    /// The watch's average heart rate of workout `id`, from this device's store (nil on any other device).
    func watchAverageHeartRate(_ id: UUID, in ctx: ModelContext? = nil) -> Double? {
        let kind = HealthObservation.watchAverageHeartRateKind
        let rows = try? (ctx ?? ModelContext(container)).fetch(
            FetchDescriptor<HealthObservation>(predicate: #Predicate { $0.kind == kind && $0.workoutID == id }))
        return rows?.first?.value
    }

    /// Keep the watch's average heart rate of workout `id` on this device (one row per workout, replaced by a newer
    /// report), in `ctx`'s save. Never in the synced journal.
    func keepWatchAverageHeartRate(_ bpm: Double, workout id: UUID, in ctx: ModelContext) throws {
        let kind = HealthObservation.watchAverageHeartRateKind
        let rows = try ctx.fetch(
            FetchDescriptor<HealthObservation>(predicate: #Predicate { $0.kind == kind && $0.workoutID == id }))
        let row = rows.first ?? HealthObservation()
        for extra in rows.dropFirst() { ctx.delete(extra) }
        row.kind = kind
        row.workoutID = id
        row.unit = "bpm"
        row.value = bpm
        if row.modelContext == nil { ctx.insert(row) }
    }

    /// A Rest Shield (raised, or lowered today) covers today.
    func shieldCovers(_ day: Date) -> Bool {
        shieldStatus.lastDay.map { calendar.startOfDay(for: day) <= $0 } ?? false
    }

    /// The live workout already earned a record (its pack turns gold).
    func watchRecordPending(_ view: TrainingSessionView) -> Bool { view.milestones.contains(.record) }

    /// The workouts the watch may still address: the running one, and those started in the last two days.
    func recentWatchSessions(in ctx: ModelContext) throws -> [WorkoutSession] {
        let since = now().addingTimeInterval(-2 * 86_400)
        return try ctx.fetch(
            FetchDescriptor<WorkoutSession>(
                predicate: #Predicate { $0.startedAt >= since }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        ).filter { !$0.isImported }
    }
}
