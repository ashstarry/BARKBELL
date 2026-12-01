// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import Observation
import OpenGymCore
import AVFoundation
import ImportKit
import SwiftData
import UIKit

/// Single local training writer. Card mutations and the corresponding workout log share one context and save.
@Observable @MainActor final class TrainingStore {
    let container: ModelContainer, cards: CardStore
    let lowSleep: LowSleepDay
    let now: () -> Date, calendar: Calendar
    let planner: StarterPlanner, rules: TrainingRules, substitutes: ExerciseSubstitutes,
        swapEngine: ActiveExerciseSwap
    let catalogue: ExerciseCatalogue, machineKinds: MachineKinds
    let restOverride: Int?
    private(set) var week: [TrainingDay] = []
    var today: TrainingDay? { week.first }
    private(set) var active: TrainingSessionView?
    private(set) var setupRemaining = 0
    private(set) var unit: MassUnit = .kg
    /// The Rest Shield for the screens (TASK-012 Part C); updated by every refresh.
    private(set) var shieldStatus: ShieldStatus = .none
    /// Today on the home (b20): planned, rest, done, cut short or running; updated by every refresh.
    private(set) var todayState: TodayState = .planned
    /// A workout (not an imported one) has ever ended in this store: read once it is true (`readTodayState`).
    @ObservationIgnored var everTrained = false
    private var lastFinished: UUID?
    let audioRoute: any AudioRouteProbe
    @ObservationIgnored private let observers = TrainingObservers()
    /// The store's clock. A watch command pins it to the command's receive time for the length of its
    /// transaction (WATCH-002), so one command is judged at one instant.
    @ObservationIgnored let clock: TrainingClock
    /// Called at the end of every `refresh()`, that is after every committed change (WATCH-002: the watch host).
    @ObservationIgnored var didRefresh: (() -> Void)?
    /// Set by the watch adapter while it applies a watch command; read by `change` to stamp the watch ledger.
    @ObservationIgnored var watchContext: WatchCommandContext?

    init(
        container: ModelContainer, cards: CardStore, now: @escaping () -> Date = AppClock.now,
        calendar: Calendar = .current,
        restDurationOverride: Int? = nil, audioRoute: any AudioRouteProbe = SystemAudioRoute()
    ) throws {
        let clock = TrainingClock(base: now)
        self.clock = clock
        let now = { clock.read() }
        lowSleep = LowSleepDay(calendar: calendar, now: now)
        self.audioRoute = audioRoute
        self.container = container
        self.cards = cards
        self.now = now
        self.calendar = calendar
        planner = try StarterPlanner()
        catalogue = planner.catalogue
        machineKinds = planner.equipmentRules.machineKinds
        rules = try TrainingRules(catalogue: catalogue)
        substitutes = try ExerciseSubstitutes()
        swapEngine = try ActiveExerciseSwap()
        #if DEBUG
            restOverride = restDurationOverride
        #else
            restOverride = nil
        #endif
        try refresh()
        observeSystem()
    }

    /// The day ledger is recomputed when the app becomes active (launch included) and at local midnight; the audio
    /// route is watched for card #058. Never in the screenshot harness, whose fixtures are frozen states.
    private func observeSystem() {
        guard !ProcessInfo.processInfo.isFreshGalleryFixture else { return }
        let centre = NotificationCenter.default
        for name in [UIApplication.didBecomeActiveNotification, .NSCalendarDayChanged] {
            observers.values.append(
                centre.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { try? self?.refreshDay() }
                })
        }
        // An import or its undo changed the history: recompute the week and the day (IMPORT-001).
        observers.values.append(
            centre.addObserver(forName: .historyImportChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { try? self?.refreshDay() }
            })
        observers.values.append(
            centre.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated { try? self?.noteAudioRoute() }
            })
    }

    /// Record on the live workout that a headphone or Bluetooth output is connected (card #058). Called at start,
    /// on every audio route change and at finish; a no-op without a live workout or without headphones.
    func noteAudioRoute() throws {
        guard active != nil, audioRoute.headphonesConnected() else { return }
        let seen = try runtimeOfActive()?.headphonesSeen ?? false
        guard !seen else { return }
        try change { _, _, rt in rt.headphonesSeen = true }
    }

    private func runtimeOfActive() throws -> TrainingRuntime? {
        let ctx = ModelContext(container)
        guard let session = try running(ctx) else { return nil }
        return try runtime(ctx, session).1
    }

    func profile(_ ctx: ModelContext) throws -> UserProfile? {
        try ctx.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.id)])).first
    }

    func program(_ ctx: ModelContext, _ id: UUID) throws -> (
        TrainingProgramJournal, TrainingProgramData
    ) {
        if let row = try ctx.fetch(
            FetchDescriptor<TrainingProgramJournal>(predicate: #Predicate { $0.id == id })
        ).first {
            return (row, try JSONDecoder().decode(TrainingProgramData.self, from: row.payload))
        }
        let row = TrainingProgramJournal()
        row.id = id
        return (row, TrainingProgramData())
    }

    func save<T: Encodable>(_ value: T, to row: TrainingProgramJournal, in ctx: ModelContext) throws {
        row.payload = try JSONEncoder().encode(value)
        if row.modelContext == nil { ctx.insert(row) }
    }

    func runtime(_ ctx: ModelContext, _ session: WorkoutSession) throws -> (
        ActiveTrainingJournal, TrainingRuntime
    ) {
        let id = session.id
        if let row = try ctx.fetch(
            FetchDescriptor<ActiveTrainingJournal>(predicate: #Predicate { $0.id == id })
        ).first {
            return (row, try JSONDecoder().decode(TrainingRuntime.self, from: row.payload))
        }
        // Pre-journal active backups retain their rows, last-set/rest timing and inferred working targets.
        var data = TrainingRuntime()
        if session.isImported {
            // An imported workout: its timed holds come from the import batch (IMPORT-001); never resumed.
            let holds = try ImportLedger.holdSeconds(in: ctx)
            data.holdSeconds = holds
            for entry in ordered(session) {
                let rows = (entry.sets ?? []).sorted { $0.position < $1.position }
                let work = rows.filter { !$0.isWarmup }
                let timed = !work.isEmpty && work.allSatisfy { holds[$0.id] != nil }
                data.targets[entry.id] = TrainingMove(
                    id: entry.exerciseID, sets: work.count,
                    reps: timed ? holds[work[0].id] ?? 0 : work.first?.reps ?? 8, kg: work.first?.kg ?? 0, timed: timed)
            }
            return (ActiveTrainingJournal(), data)
        }
        let entries = ordered(session)
        data.cursor =
            entries.first { ($0.sets ?? []).contains { $0.completedAt == nil } }?.id ?? entries.first?.id
        for entry in entries {
            let work = (entry.sets ?? []).filter { !$0.isWarmup }.sorted { $0.position < $1.position }
            data.targets[entry.id] = TrainingMove(
                id: entry.exerciseID, sets: work.count, reps: work.first?.reps ?? 8,
                kg: work.first?.kg ?? 0, timed: false)
        }
        data.lastLoggedAt = entries.flatMap { $0.sets ?? [] }.compactMap(\.completedAt).max()
        if let date = data.lastLoggedAt {
            data.restDeadline = date.addingTimeInterval(Double(try profile(ctx)?.restSeconds ?? 90))
        }
        let row = ActiveTrainingJournal()
        row.id = id
        return (row, data)
    }

    func save(_ value: TrainingRuntime, to row: ActiveTrainingJournal, in ctx: ModelContext) throws {
        var value = value
        // FIXLIST-002: the journal syncs, so no heart rate in it (the watch's average lives in the device store).
        value.watch?.summary?.averageHeartRate = nil
        row.payload = try JSONEncoder().encode(value)
        if row.modelContext == nil { ctx.insert(row) }
    }

    func ordered(_ session: WorkoutSession) -> [ExerciseEntry] {
        (session.entries ?? []).sorted {
            $0.position == $1.position ? $0.id.uuidString < $1.id.uuidString : $0.position < $1.position
        }
    }

    func running(_ ctx: ModelContext) throws -> WorkoutSession? {
        try ctx.fetch(
            FetchDescriptor<WorkoutSession>(
                predicate: #Predicate { $0.endedAt == nil && $0.outcome == "active" },
                sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        ).first(where: { LiveWorkoutClaims.isHere($0.id) })  // TASK-018: never another device's live workout
    }

    /// Rehydrate both the published plan and resumable active session, including timer anchors.
    func refresh() throws {
        let ctx = ModelContext(container)
        ctx.autosaveEnabled = false
        guard let user = try profile(ctx) else {
            week = []
            active = nil
            setupRemaining = 0
            unit = .kg
            lastFinished = nil
            shieldStatus = .none
            todayState = .planned
            return
        }
        if lowSleep.sleepCheckEnabled { Task { await lowSleep.refresh() } }
        unit = MassUnit(rawValue: user.weightUnit) ?? .kg
        let data = try restoredProgram(ctx, user: user)
        lastFinished = data.latestFinished
        if let skipped = data.skippedAt,
            (calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: skipped), to: calendar.startOfDay(for: now())
            ).day ?? 99) < 7
        {
            setupRemaining = data.remaining
        } else {
            setupRemaining = 0
        }
        try extendWeek(ctx, data: data)
        if ctx.hasChanges { try ctx.save() }
        week = try days(ctx, program: data)
        shieldStatus = computeShieldStatus(
            data, state: try ctx.fetch(FetchDescriptor<StreakState>()).first, now: now())
        if let s = try running(ctx) {
            let (_, rt) = try runtime(ctx, s)
            let tx = try CardInventoryTransaction(
                container: container, catalog: cards.catalog, seed: 0, calendar: calendar)
            active = try view(of: s, rt, tx: tx)
        } else {
            active = nil
        }
        let today = try readTodayState(ctx, running: active != nil)
        if today != todayState { todayState = today }
        didRefresh?()
    }

    func change<T>(
        _ edit: (CardInventoryTransaction, WorkoutSession, inout TrainingRuntime) throws -> T
    ) throws -> T {
        try change(edit, stamped: nil)
    }

    /// `change` with `stamped` run on the journal after the watch ledger was stamped, in the same save
    /// (the watch adapter writes its receipt there, with the revision the change produced).
    func change<T>(
        _ edit: (CardInventoryTransaction, WorkoutSession, inout TrainingRuntime) throws -> T,
        stamped: ((inout TrainingRuntime) -> Void)?
    ) throws -> T {
        let result = try cards.transaction { tx in
            guard let session = try running(tx.context) else { throw TrainingError.missingSession }
            let (record, stored) = try runtime(tx.context, session)
            var state = stored
            // WATCH-002: ids, revision and rest bookkeeping for the watch commit with the change itself.
            let before = prepareWatchLedger(session, &state)
            let first = firstSetMark(session, state)
            let result = try edit(tx, session, &state)
            restartFirstSet(session, &state, since: first)
            try stampWatchLedger(session, &state, before: before, tx: tx)
            stamped?(&state)
            try save(state, to: record, in: tx.context)
            return result
        }
        try refresh()
        return result
    }

    func view(of s: WorkoutSession, _ rt: TrainingRuntime, tx: CardInventoryTransaction) throws
        -> TrainingSessionView
    {
        let orderedEntries = ordered(s)
        let badges = supersetBadges(ids: orderedEntries.map(\.exerciseID), groups: orderedEntries.map(\.supersetGroup))
        let entries = orderedEntries.enumerated().map { position, entry in
            let movement = catalogue[entry.exerciseID]?.movement
            let rows = (entry.sets ?? []).sorted { $0.position < $1.position }.map {
                TrainingSetView(
                    id: $0.id, kg: $0.kg, reps: rt.holdSeconds?[$0.id] ?? $0.reps, isWarmup: $0.isWarmup,
                    isFailed: $0.isFailed,
                    completedAt: $0.completedAt, isPR: $0.isPR, previousKg: rt.previousRows?[$0.id]?.kg,
                    previousReps: rt.previousRows?[$0.id]?.reps, isFilledFromPlan: $0.isFilledFromPlan,
                    isAdded: rt.addedRows.contains($0.id),
                    assist: BodyweightLift.assists($0.assistLoad, movement: movement),
                    previousAssist: BodyweightLift.assists(rt.previousRows?[$0.id]?.assist, movement: movement),
                    drops: $0.drops)
            }
            let target = rt.targets[entry.id]
            let previous = rt.history[entry.exerciseID]
            return TrainingEntryView(
                id: entry.id, exerciseID: entry.exerciseID, note: entry.note, rows: rows,
                targetKg: target?.kg ?? 0, targetReps: target?.reps ?? 8, previousKg: previous?.kg,
                previousReps: previous?.reps, timed: target?.timed ?? false,
                bodyweight: !(target?.timed ?? false) && BodyweightLift.applies(to: movement),
                assistsByDefault: BodyweightLift.assistsByDefault(movement), previousAssist: previous?.assist,
                superset: badges[position], finisherDrops: entry.finisherDrops,
                finisherPercent: entry.finisherDropPercent)
        }
        let score = try scored(s, rt, tx: tx)
        let gained = tx.journal.ledger.workoutCardsGained(id: s.id)
        let (rows, fillRows) = finishRows(s, rt)
        var next = nextSet(entries, cursor: rt.cursor)
        // b34: a drop chain running: the next thing is that set's first open drop, no rest.
        if let dropRow = rt.dropRow, let entry = entries.first(where: { $0.rows.contains { $0.id == dropRow } }),
           let row = entry.rows.first(where: { $0.id == dropRow }), let open = row.drops.firstIndex(where: { !$0.done }) {
            let work = entry.rows.filter { !$0.isWarmup }
            next = TrainingNextSet(entryID: entry.id, rowID: row.id, index: (work.firstIndex { $0.id == row.id } ?? 0) + 1,
                                   total: work.count, warmup: false,
                                   seconds: Self.systemTestWindow ?? SetLength.seconds(catalogue[entry.exerciseID], timed: false, amount: row.drops[open].reps),
                                   drop: open, plannedDrops: entry.finisherDrops)
        }
        let restNow = restOverride ?? tx.profile?.restSeconds ?? 90
        let offer: TrainingDropOffer? = rt.dropOffer.flatMap { id in
            guard rt.restDeadline != nil, let entry = entries.first(where: { $0.id == rt.cursor }),
                  let row = entry.rows.first(where: { $0.id == id }) else { return nil }
            return TrainingDropOffer(rowID: id, kg: nextDropKg(row.drops.last?.kg ?? row.kg,
                                                               percent: entry.finisherPercent))
        }
        return TrainingSessionView(
            id: s.id, name: s.name, startedAt: s.startedAt, entries: entries,
            current: entries.first { $0.id == rt.cursor } ?? entries.first,
            restDeadline: rt.restDeadline, lastLoggedAt: rt.lastLoggedAt,
            forgottenDeadline: forgottenDeadline(rt), progress: score.workout.packProgress,
            lockedPacks: tx.journal.ledger.workoutPackLocked(id: s.id), milestones: rt.currentPackReasons,
            deckLocked: tx.journal.locks.contains(s.id) || !s.lockedCardNumbers.isEmpty,
            cardioMinutes: rt.cardioMinutes, suggestedCardio: rt.cardioKind,
            cardioStartedAt: rt.cardioStartedAt, cardioDone: rt.cardioDone,
            cardioElapsedSeconds: rt.cardioSeconds,
            cardioPaused: rt.cardioBegan && !rt.cardioDone && rt.cardioStartedAt == nil,
            score: score, cardioSpeedKPH: rt.cardioSpeedKPH, cardioIncline: rt.cardioIncline,
            cardioResistance: rt.cardioResistance,
            cardioGoalSeconds: rt.cardioGoalSeconds ?? max(1, rt.cardioMinutes) * 60,
            cardsGained: gained,
            cardioContinuesPrevious: rt.continueNextSegment == true,
            undoableSetID: batchUndo(rt, rows) ?? FinishFill.undo(fillRows).map { rows[$0].id },
            pausedAt: rt.pausedAt, pausedSeconds: (rt.pauses ?? []).reduce(0) { $0 + $1.end.timeIntervalSince($1.start) },
            nextSet: next, firstSetFrom: firstSetFrom(s, rt, entries, next: next),
            setFrom: next != nil && rt.restDeadline == nil ? rt.setFrom : nil,
            dropRow: rt.dropRow, dropOffer: offer, restKind: rt.restDeadline == nil ? nil : rt.restKind,
            flow: flowPreview(s, rt, rest: restNow))
    }

    /// TASK-030: when the first set's window began, while nothing of the workout is logged and a set is open (nil
    /// otherwise): the last restart (the workout's start without one), moved on by the pauses since, so the clock
    /// goes on exactly where it stopped. An open pause is not added: the clock shows PAUSED meanwhile.
    func firstSetFrom(_ s: WorkoutSession, _ rt: TrainingRuntime, _ entries: [TrainingEntryView],
                      next: TrainingNextSet?) -> Date? {
        guard next != nil, rt.restDeadline == nil,
              !entries.contains(where: { $0.rows.contains { $0.completedAt != nil } }) else { return nil }
        let base = rt.firstSetFrom ?? s.startedAt
        let paused = (rt.pauses ?? []).reduce(0.0) { $0 + max(0, $1.end.timeIntervalSince(max($1.start, base))) }
        return base.addingTimeInterval(paused)
    }

    /// TASK-030: what the first set's window depends on, read before a change.
    struct FirstSetMark { let cursor: UUID?, logged: Bool }
    func firstSetMark(_ s: WorkoutSession, _ rt: TrainingRuntime) -> FirstSetMark {
        FirstSetMark(cursor: rt.cursor, logged: ordered(s).contains { ($0.sets ?? []).contains { $0.completedAt != nil } })
    }
    /// TASK-030: after a change with nothing logged, another exercise on the logger (picked in the app or on the
    /// wrist, swapped) or an undo back to nothing restarts the first set's window from now.
    // DECISION: an undo of the workout's only logged set restarts the window too (the user is back before the first
    // set; counting from the workout's start would show a stale "+m:ss").
    func restartFirstSet(_ s: WorkoutSession, _ rt: inout TrainingRuntime, since mark: FirstSetMark) {
        let after = firstSetMark(s, rt)
        guard !after.logged, after.cursor != mark.cursor || mark.logged else { return }
        rt.firstSetFrom = now()
    }

    /// TASK-027: the next open set, as the lock screen walks: the current exercise's first open row, otherwise the
    /// first open row of the exercises after it in plan order (wrapping round). Open = neither logged nor missed.
    func nextSet(_ entries: [TrainingEntryView], cursor: UUID?) -> TrainingNextSet? {
        guard !entries.isEmpty else { return nil }
        let start = cursor.flatMap { c in entries.firstIndex { $0.id == c } } ?? 0
        for k in 0..<entries.count {
            let entry = entries[(start + k) % entries.count]
            guard let row = entry.rows.first(where: { $0.completedAt == nil && !$0.isFailed }) else { continue }
            let group = entry.rows.filter { $0.isWarmup == row.isWarmup }
            return TrainingNextSet(
                entryID: entry.id, rowID: row.id, index: (group.firstIndex { $0.id == row.id } ?? 0) + 1,
                total: group.count, warmup: row.isWarmup,
                seconds: Self.systemTestWindow
                    ?? SetLength.seconds(catalogue[entry.exerciseID], timed: entry.timed, amount: row.reps))
        }
        return nil
    }

    /// DEBUG: `-training-system-rest` (the system-surface test's 28-second rest) also makes every set 10 s long, so
    /// the test sees the white, yellow and red clock in a short run; `-training-fast-rest` (the journeys' two-second
    /// rest) makes it 2 s, so their overtime coach still comes about 30 s after the rest.
    static let systemTestWindow: Int? = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-training-system-rest") { return 10 }
        if args.contains("-training-fast-rest") { return 2 }
        #endif
        return nil
    }()

    func scored(_ s: WorkoutSession, _ rt: TrainingRuntime, tx: CardInventoryTransaction) throws
        -> ScoreBreakdown
    {
        if tx.workoutFacts[s.id] == nil { tx.workoutFacts[s.id] = try cardFacts(s, rt, in: tx) }
        var evidence = try cards.summary(for: s, in: tx, through: now())
        let loggedRows = ordered(s).flatMap { e in
            (e.sets ?? []).compactMap { row -> (SetEntry, Int)? in
                row.completedAt == nil ? nil : (row, e.position)
            }
        }.sorted { a, b in
            if a.0.completedAt != b.0.completedAt {
                return (a.0.completedAt ?? .distantPast) < (b.0.completedAt ?? .distantPast)
            }
            return a.1 == b.1 ? a.0.position < b.0.position : a.1 < b.1
        }
        var filtered = 0
        for i in evidence.sets.indices where loggedRows.indices.contains(i) {
            let row = loggedRows[i].0
            evidence.sets[i].restOffsetSeconds = rt.measuredRest[row.id]
            evidence.sets[i].planned = !rt.addedRows.contains(row.id)
            if !row.isWarmup && evidence.sets[i].planned
                && (evidence.sets[i].secondsSincePreviousLog ?? 20) >= 20
            {
                filtered += 1
            }
        }
        let segments = (s.segments ?? []).sorted { $0.position < $1.position }
        for (index, segment) in segments.enumerated() where evidence.cardio.indices.contains(index) {
            evidence.cardio[index].continuousWithPrevious =
                rt.continuousSegments?.contains(segment.id) ?? false
            if segment.kind == "emom" { evidence.cardio[index].intervals = true }
        }
        let plan = planProgress(s, rt)
        let formal = plan.formal, cardioFraction = plan.cardioFraction, total = plan.total
        evidence.completionFraction = plan.fraction
        evidence.filteredPackCompletion = total > 0 ? (Double(filtered) + cardioFraction) / total : 0
        evidence.allPlannedSetsCompleted =
            formal.isEmpty ? cardioFraction == 1 : formal.allSatisfy { $0.completedAt != nil }
        evidence.usedSubstitute = !rt.swappedEntries.isEmpty
        let snapshot: Deck
        if tx.journal.locks.contains(s.id) || !s.lockedCardNumbers.isEmpty {
            snapshot = try cards.frozenDeck(s, in: tx)
        } else {
            snapshot = try tx.currentDeck()
        }
        return ScoreEngine.score(evidence, deck: snapshot)
    }

    func bank(_ s: WorkoutSession, _ rt: inout TrainingRuntime, tx: CardInventoryTransaction) throws {
        let score = try scored(s, rt, tx: tx)
        s.completionFraction = score.workout.completionFraction
        let earned = tx.journal.ledger.recordProgress(id: s.id, score: score)
        rt.banked = rt.currentPackReasons
        rt.banked.append(contentsOf: earned.filter { !rt.banked.contains($0) })
        tx.journal.liveEvidence[s.id] = score.workout
    }

    func forgottenDeadline(_ rt: TrainingRuntime) -> Date? {
        var anchor = rt.lastActivity ?? rt.lastLoggedAt
        if let start = rt.cardioStartedAt {
            let expectedEnd = start.addingTimeInterval(
                Double(max(0, (rt.cardioGoalSeconds ?? rt.cardioMinutes * 60) - rt.cardioSeconds)))
            anchor = max(anchor ?? start, expectedEnd)
        }
        return anchor?.addingTimeInterval(45 * 60)
    }

    /// Fraction of the plan done: planned working sets plus the optional cardio finisher as one unit.
    func planProgress(_ s: WorkoutSession, _ rt: TrainingRuntime) -> (
        fraction: Double, formal: [SetEntry], cardioFraction: Double, total: Double
    ) {
        let formal = ordered(s).flatMap { $0.sets ?? [] }.filter {
            !$0.isWarmup && !rt.addedRows.contains($0.id)
        }
        let cardio = (s.segments ?? []).reduce(0) { $0 + $1.durationSeconds }
        let cardioFraction =
            rt.cardioMinutes > 0
            ? min(1, Double(cardio) / Double(rt.cardioGoalSeconds ?? rt.cardioMinutes * 60)) : 0
        // DECISION: one optional finisher carries one additional plan unit, irrespective of machine.
        let total = Double(formal.count + (rt.cardioMinutes > 0 ? 1 : 0))
        let fraction =
            total > 0 ? (Double(formal.filter { $0.completedAt != nil }.count) + cardioFraction) / total : 0
        return (fraction, formal, cardioFraction, total)
    }

    /// End the live workout. `.completed` and `.abandoned` both mean "the user ended it": open planned sets are
    /// first filled from the plan as far as session time backs them (rulebook §5.4), then the outcome is decided
    /// from the workout itself (`completed` when the whole plan is done, otherwise `abandoned`).
    /// `.unwell` and `.automatic` never fill and keep their outcome.
    @discardableResult func finish(_ exit: TrainingExit = .completed) throws -> UUID {
        try finish(exit, at: nil)
    }

    /// `finish(_:)` ended at the tap time `at` (clamped to `min(now, max(start, at))`); nil ends it now.
    /// The watch's finish uses it (WATCH-002); every phone caller keeps `finish(_:)`.
    @discardableResult func finish(_ exit: TrainingExit, at: Date?, stamped: ((inout TrainingRuntime) -> Void)? = nil) throws -> UUID {
        guard active != nil else {
            if let lastFinished { return lastFinished }
            throw TrainingError.missingSession
        }
        let id = try change({ tx, s, rt in
            _ = try close(exit, at: at, tx: tx, session: s, state: &rt)
            return s.id
        }, stamped: stamped)
        lastFinished = id
        // The workout is saved; a failure to recompute the day must not report the finish as failed.
        try? refreshDay()
        NotificationCenter.default.post(name:.trainingEndedForHealth,object:id)
        return id
    }

    /// Everything `finish` changes, inside the caller's transaction. `finishPreview()` runs it on a
    /// transaction that is rolled back, so both agree by construction.
    func close(
        _ exit: TrainingExit, at tap: Date? = nil, tx: CardInventoryTransaction, session s: WorkoutSession,
        state rt: inout TrainingRuntime
    ) throws -> FinishPreview {
        // A tap time (the watch's finish) ends the workout at the tap, never before the start or after now.
        let moment = tap.map { min(now(), max(s.startedAt, $0)) } ?? now()
        // b34: drops nobody logged are not part of the workout.
        pruneOpenDrops(s)
        rt.dropRow = nil
        rt.dropOffer = nil
        if rt.cardioBegan && !rt.cardioDone {
            let limit =
                exit == .automatic
                ? min(now(), forgottenDeadline(rt)?.addingTimeInterval(-45 * 60) ?? now()) : moment
            try checkpointCardio(to: limit, session: s, state: &rt, context: tx.context, pause: true)
            rt.cardioDone = rt.cardioSeconds > 0
            rt.lastActivity = limit
        }
        var end = moment
        if exit == .automatic {
            let seconds = tx.profile?.restSeconds ?? 90
            let tracked = engineSession(s).record
            let honest = ForgottenWorkout.honestEnd(
                tracked, rest: Double(seconds), now: end.timeIntervalSince1970 * 1000)
            let strengthEnd = Date(timeIntervalSince1970: honest / 1000)
            end = min(
                now(), max(strengthEnd, rt.cardioDone ? rt.lastActivity ?? strengthEnd : strengthEnd))
        }
        // TASK-027: a workout ended while paused: the pause ends with it (never past the end), out of its length.
        if let paused = rt.pausedAt {
            if end > paused { rt.pauses = (rt.pauses ?? []) + [WorkoutPause(start: paused, end: end)] }
            rt.pausedAt = nil
        }
        let counts = try fillOpenSets(exit, session: s, state: &rt, end: end, tx: tx)
        let userEnded = exit == .completed || exit == .abandoned
        s.outcome =
            userEnded
            ? planProgress(s, rt).fraction >= 1 ? TrainingExit.completed.rawValue : TrainingExit.abandoned.rawValue
            : exit.rawValue
        // DECISION: the streak keeps today's rule per exit, and a user-ended workout that turns out complete
        // (after the fill) counts like `.completed`, matching the plan status it receives.
        // TASK-012: that rule now only decides whether the workout is a streak day (stored on the workout); the day
        // ledger decides the streak itself, for the day the workout started.
        var streakDay = false
        if exit == .completed || exit == .unwell || exit == .automatic || s.outcome == "completed" {
            let completedAny =
                ordered(s).contains { ($0.sets ?? []).contains { $0.completedAt != nil } }
                || !(s.segments ?? []).isEmpty
            streakDay = completedAny || exit == .unwell
        }
        rt.streakDay = streakDay
        if audioRoute.headphonesConnected() { rt.headphonesSeen = true }
        let attendanceMonth = try settleLedger(exit, session: s, state: &rt, streakDay: streakDay, tx: tx)
        tx.workoutFacts[s.id] = try cardFacts(s, rt, in: tx)
        try bank(s, &rt, tx: tx)
        let shown = tx.journal.ledger.workoutCardsGained(id: s.id)
        s.endedAt = end
        if let planID = rt.planID,
            let plan = try tx.context.fetch(FetchDescriptor<PlannedWorkout>()).first(where: {
                $0.id == planID
            })
        {
            plan.status =
                exit == .unwell
                ? "unwell"
                : s.completionFraction >= 1
                    ? "completed" : exit.rawValue == "completed" ? "partial" : exit.rawValue
            plan.workoutID = s.id
        }
        rt.restDeadline = nil
        rt.setFrom = nil
        if let user = tx.profile {
            let (row, initial) = try program(tx.context, user.id)
            var data = initial
            data.latestFinished = s.id
            try save(data, to: row, in: tx.context)
        }
        let result = try cards.settle(s, in: tx, sample: false, attendanceMonth: attendanceMonth)
        let pack = result.packs.first { $0.reason == .workout }?.cardCount ?? 0
        return FinishPreview(
            planned: counts.planned, logged: counts.logged, filled: counts.filled, counted: counts.counted,
            completionFraction: s.completionFraction, cards: pack, voidPack: shown > 0 && pack == 0,
            valid: result.score.workout.eligible)
    }

    /// Called from the screens team's pre-prompt or settings switch.
    func setSleepCheckEnabled(_ enabled: Bool) async throws {
        try await lowSleep.setEnabled(enabled)
        try refresh()
    }

    /// Acknowledge the pending decision once and update both the coach and the current week.
    @discardableResult func chooseLowSleep(_ choice: LowSleepDay.Choice, coach: CoachSession) throws -> Bool {
        guard case .prompt(let minutes) = lowSleep.prompt, lowSleep.choose(choice) else { return false }
        coach.rememberSleep(minutes: minutes)
        coach.send(choice == .restToday ? .sleepRestChosen : .sleepLighterChosen)
        // FIXLIST-002: other devices learn only that today is excused (never the sleep behind it).
        if choice == .restToday { try rememberExcusedDay(now()) }
        try refreshDay()
        return true
    }

    func recoverForgotten() throws -> UUID? {
        try refresh()
        guard let deadline = active?.forgottenDeadline, now() >= deadline else { return nil }
        return try finish(.automatic)
    }
}

/// Notification observers removed with the store.
final class TrainingObservers {
    var values: [NSObjectProtocol] = []
    deinit { for value in values { NotificationCenter.default.removeObserver(value) } }
}
