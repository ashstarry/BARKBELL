// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CryptoKit
import Foundation
import OpenGymCore
import SwiftData
import WatchLink

/// `PhoneTrainingPort` over the real `TrainingStore` (WATCH-002; contract in `ios/Watch/PHONE_PORT.md`).
///
/// Durable state lives in the workout's runtime journal (`TrainingRuntime.watch`, see `TrainingWatch.swift`):
/// ids, revision, receipts, rest identity, wrist marks, the published preview and the summary. Every accepted
/// command and its receipt are written in one card transaction; a refused command writes only its receipt. A command
/// answered while no workout journal exists keeps its receipt in the programme journal (`watchIdle`).
///
/// The port is main-actor bound like the store; the host calls it on the main actor.
@MainActor final class TrainingWatchPort {
    /// The store. Nil until the app opened it (the port then answers "unavailable" and asks the host to retry).
    var store: TrainingStore? {
        didSet {
            store?.didRefresh = { [weak self] in self?.storeRefreshed() }
            receiptCache = nil
            invalidate()
        }
    }
    /// Called after a change the app itself made (not a watch command), with the projection before it.
    var phoneChanged: ((WorkoutState?) -> Void)?
    /// Time used for projections outside a command (cardio elapsed, "today", the idle plan). The real clock in the app.
    var clock: () -> Date
    /// The receive time of the last command, measurement or save (the conformance suite's clock).
    private(set) var lastNow: Date?
    /// True while a watch message is being applied (its refreshes are the host's business, not `phoneChanged`).
    private(set) var applyingWatch = false

    private var cache: Projection?
    private var todayCache: WidgetState?
    private var planMark: (print: String, updated: Date)?
    private var vitals: (session: UUID, bpm: Double?, kcal: Double?)?
    private var receiptCache: [String: Receipt]?
    private var failure: (any Error)?

    /// A projection plus what the port needs to resolve wire ids back to the store's rows.
    private struct Projection {
        var state: WorkoutState
        var placeholder: Bool
        var rows: [Int: (entry: UUID, row: UUID)] = [:]
        var moves: [Int: UUID] = [:]
        var content: UInt64 = 0
        var stamp: WatchPreviewStamp?
        var undoable: UUID?
        var ledger: WatchLedger?
    }

    init(store: TrainingStore?, clock: @escaping () -> Date = Date.init) {
        self.clock = clock
        self.store = store
        store?.didRefresh = { [weak self] in self?.storeRefreshed() }
    }

    /// Throw (once) the error of a command that could not be saved; the host then drops its reply.
    func takeFailure() throws {
        if let failure {
            self.failure = nil
            throw failure
        }
    }

    func invalidate() {
        cache = nil
        todayCache = nil
    }

    private func storeRefreshed() {
        guard !applyingWatch else { return }
        let before = cache?.state
        invalidate()
        phoneChanged?(before)
    }

    private func watching<T>(_ body: () throws -> T) rethrows -> T {
        let outer = applyingWatch
        applyingWatch = true
        defer {
            applyingWatch = outer
            if !outer { invalidate() }
        }
        return try body()
    }

    private var projection: Projection {
        if let cache { return cache }
        let built = project()
        cache = built
        return built
    }

    // MARK: projection

    private var projectionNow: Date { store?.clock.pinned ?? clock() }

    private func project() -> Projection {
        let now = projectionNow
        guard let store else { return placeholder(now: now, profile: nil, store: nil) }
        let ctx = ModelContext(store.container)
        let profile = try? store.profile(ctx)
        do {
            if let running = try store.running(ctx), !running.isImported,
                let built = try project(running.id, store: store, ctx: ctx, profile: profile, now: now)
            {
                return built
            }
            let today = store.calendar.startOfDay(for: now)
            let ended = try store.recentWatchSessions(in: ctx).filter {
                guard let end = $0.endedAt else { return false }
                return end >= today && end <= now.addingTimeInterval(60)
            }.max { ($0.endedAt ?? .distantPast) < ($1.endedAt ?? .distantPast) }
            if let ended, let built = try project(ended.id, store: store, ctx: ctx, profile: profile, now: now) {
                return built
            }
        } catch {
            Instrument.note("Watch projection failed \(error)")
        }
        return placeholder(now: now, profile: profile, store: store)
    }

    /// No workout today: a stable per-day session that only accepts "start today's workout".
    private func placeholder(now: Date, profile: UserProfile?, store: TrainingStore?) -> Projection {
        let calendar = store?.calendar ?? .current
        var day = calendar.startOfDay(for: now)
        let idle: WatchIdleLedger? = store.flatMap { try? $0.watchIdle() }
        if let floor = idle?.floor, calendar.isDate(floor, inSameDayAs: now), floor <= now { day = max(day, floor) }
        let seed = "barkbell.watch.idle/\(profile?.id.uuidString ?? "-")/\(day.timeIntervalSince1970)"
        let bytes = Array(SHA256.hash(data: Data(seed.utf8)))
        var b = Array(bytes.prefix(16))
        b[6] = (b[6] & 0x0F) | 0x40
        b[8] = (b[8] & 0x3F) | 0x80
        let id = UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
        var state = WorkoutState(
            session: id, name: store?.today.map { planName($0.name, profile: profile) } ?? "", coach: coach(profile),
            started: day, moves: [])
        state.running = false
        state.tier = tier(profile)
        state.language = language(profile)
        state.canUndo = true
        state.canAdd = true
        return Projection(state: state, placeholder: true)
    }

    private func project(
        _ id: UUID, store: TrainingStore, ctx: ModelContext, profile: UserProfile?, now: Date
    ) throws -> Projection? {
        guard let (s, rt) = try store.watchRecord(id, in: ctx), let ledger = rt.watch else { return nil }
        let unit = MassUnit(rawValue: profile?.weightUnit ?? "kg") ?? .kg
        let language = language(profile)
        let names: ExerciseLanguage = language == .spanish ? .spanish : .english
        let rest = store.restOverride ?? profile?.restSeconds ?? 90
        let running = s.endedAt == nil && s.outcome == "active"
        let live = running ? store.active.flatMap { $0.id == id ? $0 : nil } : nil
        var result = Projection(
            state: WorkoutState(
                session: s.id, name: s.name, coach: coach(profile), started: s.startedAt, moves: []),
            placeholder: false)
        result.ledger = ledger
        result.content = ledger.content
        result.stamp = ledger.previewStamp
        result.undoable = live?.undoableSetID
        var moves: [WatchLink.Move] = []
        var pendingMoves: [Int] = []
        var cursorMove: Int?
        // b34: superset tags (with the round's rest and the reset between members) and drop rules for the wire.
        let ordered = store.ordered(s)
        let badges = store.supersetBadges(ids: ordered.map(\.exerciseID), groups: ordered.map(\.supersetGroup))
        let units = store.supersetUnits(ordered)
        for entry in ordered {
            guard let moveID = ledger.moveIDs[entry.id] else { continue }
            let target = rt.targets[entry.id]
            let timed = target?.timed ?? false
            let movement = store.catalogue[entry.exerciseID]?.movement
            let sets = (entry.sets ?? []).sorted { $0.position < $1.position }
            // b29: every body-weight move is `.bodyweight` on the wrist; its weight is the signed added load in the
            // display unit (+10 = "BW+10", −20 = "BW−20", 0 = "BW"), never stepped with the crown.
            let bodyweight = timed || BodyweightLift.applies(to: movement)
            func bodyLoad(_ kg: Double, _ stored: Bool?) -> Double {
                timed ? 0 : Self.display(kg, unit) * (BodyweightLift.assists(stored, movement: movement) ? -1 : 1)
            }
            let loadUnit: LoadUnit = bodyweight ? .bodyweight : unit == .lb ? .lb : .kg
            var rows: [SetRow] = []
            for row in sets {
                guard let rowID = ledger.rowIDs[row.id] else { continue }
                let amount = timed ? rt.holdSeconds?[row.id] ?? 0 : row.reps
                var wire = SetRow(id: rowID, weight: bodyweight ? bodyLoad(row.kg, row.assistLoad) : Self.display(row.kg, unit), amount: amount)
                wire.warmup = row.isWarmup
                if row.completedAt != nil {
                    if let mark = ledger.missed[row.id] {
                        wire.status = .missed
                        wire.weight = bodyweight ? bodyLoad(mark.kg, row.assistLoad) : Self.display(mark.kg, unit)
                        wire.amount = mark.amount
                    } else {
                        wire.status = row.isFailed && amount == 0 ? .missed : .logged
                    }
                }
                wire.loggedAt = row.completedAt
                wire.addedBy = ledger.addedBy[row.id]
                // b34: the drops hung on the set, in the row's display units (signed like the row on a body-weight move).
                let drops = row.drops.map {
                    DropStep(weight: bodyweight ? bodyLoad($0.kg, row.assistLoad) : Self.display($0.kg, unit), amount: $0.reps,
                             logged: $0.done)
                }
                wire.drops = drops.isEmpty ? nil : drops
                if let begun = ledger.begun[row.id] {
                    wire.startedAt = begun.at
                    wire.onTime = begun.onTime
                }
                rows.append(wire)
                result.rows[rowID] = (entry.id, row.id)
            }
            var move = WatchLink.Move(
                id: moveID, name: store.displayName(exerciseID: entry.exerciseID, language: names), unit: loadUnit,
                amountUnit: timed ? .seconds : .reps,
                loads: bodyweight ? [] : Self.loads(around: sets.map(\.kg), target: target?.kg, movement, unit),
                rows: rows)
            move.rest = rest
            if let index = ordered.firstIndex(where: { $0.id == entry.id }), let badge = badges[index],
                let unitIndexes = units.first(where: { $0.contains(index) })
            {
                move.superset = SupersetTag(
                    tag: badge.tag, group: badge.letter, member: badge.member, size: badge.size, risky: badge.risky,
                    roundRest: store.roundRest(ordered, unit: unitIndexes, rest: rest),
                    gap: unitIndexes.map { ordered[$0].supersetGapSeconds }.max() ?? 0)
            }
            move.drop = DropRule(
                percent: entry.finisherDropPercent, planned: entry.finisherDrops, pounds: unit == .lb,
                offers: !timed && store.droppable(entry))
            if let previous = rt.history[entry.exerciseID] {
                move.previousWeight = bodyweight ? (timed || previous.kg == 0 ? nil : bodyLoad(previous.kg, previous.assist))
                    : Self.display(previous.kg, unit)
                move.previousAmount = previous.reps
            }
            moves.append(move)
            result.moves[moveID] = entry.id
            if rows.contains(where: { $0.status == .pending }) { pendingMoves.append(moveID) }
            if entry.id == rt.cursor { cursorMove = moveID }
        }
        // `createdAt` comes from `started` at init: the ledger's immutable creation time, then the real start.
        var state = WorkoutState(
            session: s.id, name: planName(s.name, profile: profile), coach: coach(profile),
            started: ledger.createdAt ?? s.startedAt, moves: moves)
        state.started = s.startedAt
        state.revision = ledger.revision
        state.running = running
        state.tier = tier(profile)
        state.language = language
        let cursor = cursorMove ?? moves.first?.id
        state.currentMove = cursor.flatMap { pendingMoves.contains($0) ? $0 : nil } ?? pendingMoves.first
        if let last = ledger.lastLogged, last == live?.undoableSetID {
            state.lastLoggedRow = ledger.rowIDs[last]
        }
        // TASK-027: while the phone is paused the wrist sees no rest (it would ring at a deadline that is not moving);
        // on resume the moved deadline arrives like an adjusted rest. The set's end and the pause ride in optional
        // fields an older watch ignores.
        state.restEnd = running && rt.pausedAt == nil ? rt.restDeadline : nil
        state.setEnd = state.restEnd.flatMap { end in live?.nextSet.map { end.addingTimeInterval(Double($0.seconds)) } }
        // TASK-030: before the first logged set there is no rest: `setEnd` alone is the first set's window end (that
        // window is forgiving: white, then "+m:ss", never late).
        // Device report 2026-11-29: after GO (the wrist's or the phone's), the window GO started; the wrist tells it from
        // the first set's by the rows (anything logged: white, yellow, red).
        if state.restEnd == nil, running, rt.pausedAt == nil, let from = live?.firstSetFrom ?? live?.setFrom,
            let next = live?.nextSet
        {
            state.setEnd = from.addingTimeInterval(Double(next.seconds))
        }
        state.paused = running && rt.pausedAt != nil ? true : nil
        // b34: the drop chain, the quiet drop offer, the rest's kind, the superset flow and the drop actions.
        state.canDrop = true
        if running, let id = rt.dropRow, let set = ordered.flatMap({ $0.sets ?? [] }).first(where: { $0.id == id }),
            set.drops.contains(where: { !$0.done })
        {
            state.dropRow = ledger.rowIDs[id]
        }
        if running, let offer = live?.dropOffer, let wireRow = ledger.rowIDs[offer.rowID],
            let set = ordered.flatMap({ $0.sets ?? [] }).first(where: { $0.id == offer.rowID })
        {
            let movement = set.exercise.flatMap { store.catalogue[$0.exerciseID]?.movement }
            let weight = BodyweightLift.applies(to: movement)
                ? Self.display(offer.kg, unit) * (BodyweightLift.assists(set.assistLoad, movement: movement) ? -1 : 1)
                : Self.display(offer.kg, unit)
            state.dropOffer = DropOffer(row: wireRow, weight: weight)
        }
        state.restKind = state.restEnd == nil ? nil : live?.restKind.map(RestKind.init(rawValue:))
        state.straightOn = running && rt.restDeadline == nil && rt.setFrom != nil && rt.setFrom == rt.lastLoggedAt ? true : nil
        switch live?.flow {
        case .partner(let entryID, let gap)?:
            state.flow = ledger.moveIDs[entryID].map { FlowHint(partner: $0, gap: gap, roundRest: nil, round: 0, rounds: 0) }
        case .roundRest(let seconds, let round, let rounds)?:
            state.flow = FlowHint(partner: nil, gap: 0, roundRest: seconds, round: round, rounds: rounds)
        case nil: state.flow = nil
        }
        state.restIdentity = ledger.restIdentity
        state.restGeneration = ledger.restGeneration
        state.restLength = ledger.restLength ?? rest
        state.canUndo = true
        state.canAdd = true
        state.cardioCompletedAt = ledger.cardioCompletedAt
        if running, rt.cardioMinutes > 0, !rt.cardioDone {
            state.cardio = Cardio(
                name: TrainingCopy(locale: TrainingNumber.appLocale(for: profile?.languageCode ?? "en"))
                    .text(CardioWorkbenchView.name(rt.cardioKind)),
                elapsed: store.cardioElapsed(rt, at: now), goal: rt.cardioGoalSeconds ?? rt.cardioMinutes * 60)
            // Device report 2026-11-29: the wrist stayed at 0:00 (a snapshot goes only when something changes, and
            // `elapsed` is frozen in it). While the cardio runs, the instant it has counted from, as
            // `cardioElapsed` counts: the wrist counts on by itself; a pause or a resume changes it and is sent.
            state.cardio?.runningSince = rt.cardioStartedAt.map { $0.addingTimeInterval(-Double(rt.cardioSeconds)) }
        }
        if let vitals, vitals.session == s.id, running {
            state.heartRate = vitals.bpm
            state.activeEnergyKcal = vitals.kcal
        }
        state.healthActivity = moves.isEmpty ? Self.activity(rt.cardioKind) : .strength
        if var summary = ledger.summary {
            // FIXLIST-002: from this device's store; absent on any other device.
            summary.averageHeartRate = store.watchAverageHeartRate(s.id, in: ctx)
            state.summary = summary
            state.packProgress = PackProgress(
                fraction: 1, revealed: summary.cards, goldPending: summary.goldPack)
        } else if let live {
            state.packProgress = PackProgress(
                fraction: live.progress, revealed: live.cardsGained, goldPending: store.watchRecordPending(live))
        }
        state.preview = ledger.preview
        result.state = state
        return result
    }

    /// A stored kg value in the display unit, rounded to the gram so loads and weights compare exactly.
    static func display(_ kg: Double, _ unit: MassUnit) -> Double {
        (Mass.kilograms(kg).value(in: unit) * 1000).rounded() / 1000
    }

    /// The weights the crown steps through, in display units and ascending: loadable steps from half to one and a
    /// half times the working weight (at least four steps either side, at most twenty), the move's own weights always
    /// included. The band keeps every choice clear of the phone's typo check (a third of last time, twice the best).
    static func loads(around kgs: [Double], target: Double?, _ movement: ExerciseMovement?, _ unit: MassUnit)
        -> [Double]
    {
        let shown = kgs.filter { $0.isFinite && $0 > 0 }.map { display($0, unit) }
        var step = unit == .lb ? 5.0 : 2.5
        var floor = step
        var owned: [Double]?
        if let movement {
            if ["barbell", "olympic barbell"].contains(movement.equipment) {
                floor = unit == .lb ? 45 : 20
            } else {
                switch LoadingProfile(record: ["unit": .string(unit.rawValue)]).grid(for: movement) {
                case .step(let increment): step = increment?.value(in: unit) ?? step
                case .owned(let list): owned = list.map { ($0.value(in: unit) * 1000).rounded() / 1000 }
                default: break
                }
                floor = step
            }
        }
        var values = Set(shown)
        let working = target.flatMap { $0 > 0 ? display($0, unit) : nil } ?? shown.max() ?? floor
        let base = max(floor, (working / step).rounded() * step)
        let low = max(floor, min(base - 4 * step, working * 0.5))
        let high = max(base + 4 * step, working * 1.5)
        let band = (low - 1e-9)...(high + 1e-9)
        if let owned {
            values.formUnion(owned.filter { band.contains($0) })
        } else {
            for k in -20...20 {
                let v = base + Double(k) * step
                if band.contains(v) { values.insert((v * 1000).rounded() / 1000) }
            }
        }
        return values.sorted()
    }

    static func activity(_ kind: String) -> HealthActivity {
        switch kind {
        case "inclineWalk", "outdoorWalk": .walking
        case "bike": .cycling
        case "rower": .rowing
        case "stairs": .stairClimbing
        case "jumpRope": .jumpRope
        case "elliptical": .elliptical
        case "tabata", "emom": .intervals
        default: .other
        }
    }

    private func coach(_ profile: UserProfile?) -> WatchLink.Coach {
        WatchLink.Coach(rawValue: profile?.coachID ?? "mack") ?? .mack
    }
    private func tier(_ profile: UserProfile?) -> WatchLink.Tier {
        WatchLink.Tier(rawValue: profile?.tier ?? "drill") ?? .drill
    }
    private func language(_ profile: UserProfile?) -> WatchLink.Language {
        (profile?.languageCode ?? "en").hasPrefix("es") ? .spanish : .english
    }
    private func planName(_ raw: String, profile: UserProfile?) -> String {
        TrainingCopy(locale: TrainingNumber.appLocale(for: profile?.languageCode ?? "en")).plan(raw)
    }

    // MARK: today's plan

    private func buildToday() -> WidgetState {
        let now = projectionNow
        let state = projection.state
        var plan = WidgetState(updated: now)
        plan.sessionID = state.session
        plan.coach = state.coach
        plan.language = state.language
        guard let store else { return plan }
        let ctx = ModelContext(store.container)
        let profile = try? store.profile(ctx)
        guard profile != nil else { return plan }
        let calendar = store.calendar
        let today = calendar.startOfDay(for: now)
        plan.streak = (try? ctx.fetch(FetchDescriptor<StreakState>()).first?.currentDays) ?? 0
        plan.packsWaiting = store.cards.waitingPacks.count
        let day = store.week.first { calendar.isDate($0.date, inSameDayAs: today) }
        if let next = store.week.first(where: { $0.date > today && !$0.exercises.isEmpty }) {
            plan.nextWorkout = planName(next.name, profile: profile)
            plan.nextTrainingDay = next.date
        }
        let working = state.moves.flatMap(\.rows).filter { !$0.warmup }
        if state.running {
            plan.mode = .live
            plan.pose = .idle
            plan.name = state.name.isEmpty ? planName(day?.name ?? "", profile: profile) : planName(state.name, profile: profile)
            plan.moves = state.moves.count
            plan.planned = working.count
            plan.setsDone = working.filter { $0.status == .logged }.count
            plan.elapsedStart = state.started
        } else if let summary = state.summary {
            plan.mode = .done
            plan.pose = summary.exit == .unwell ? .care : .proud
            plan.name = planName(state.name, profile: profile)
            plan.moves = state.moves.count
            plan.planned = working.count
            plan.setsDone = summary.logged + summary.byPlan
            plan.cardsRevealed = summary.cards
        } else if let day, !day.exercises.isEmpty, !store.shieldCovers(today),
            store.lowSleep.choice(on: today) != .restToday,
            // Today's workout is done and counted (the home's "TODAY'S DONE"): the wrist does not offer it again
            // either; it shows the next training day, as on a rest day.
            store.todayState != .done
        {
            plan.mode = .today
            plan.pose = .waiting
            plan.name = planName(day.name, profile: profile)
            plan.moves = day.exercises.count
            plan.planned = day.exercises.reduce(0) { $0 + max(1, $1.sets) }
            // DECISION: about 2.5 minutes per planned set plus the finisher; the plan stores no duration.
            plan.minutes = Int((Double(plan.planned) * 2.5).rounded()) + day.cardioMinutes
            let starts =
                ((try? ctx.fetch(FetchDescriptor<WorkoutSession>()))?.filter { !$0.isImported }.map(\.startedAt)) ?? []
            // The usual training time is the reminder's (30 minutes after it fires); late is two hours after that.
            let usual = min(1439, fireMinute(now: now, starts: starts, chosen: ReminderChoice.minute(in: .standard), calendar: calendar) + 30)
            plan.expectedTraining = calendar.date(bySettingHour: usual / 60, minute: usual % 60, second: 0, of: today)
            plan.lateAt = plan.expectedTraining?.addingTimeInterval(2 * 3600)
        } else {
            plan.mode = .restDay
            plan.pose = .idle
        }
        var probe = plan
        probe.updated = today
        let print = String(describing: probe)
        if let mark = planMark, mark.print == print {
            plan.updated = mark.updated
        } else {
            planMark = (print, now)
        }
        return plan
    }
}

// MARK: - PhoneTrainingPort

extension TrainingWatchPort: @preconcurrency PhoneTrainingPort {
    var snapshot: WorkoutState { projection.state }

    var today: WidgetState {
        if let todayCache { return todayCache }
        let built = buildToday()
        todayCache = built
        return built
    }

    func receipt(device: UUID, sequence: UInt64) -> Receipt? {
        receipts()[WatchLedger.key(device, sequence)]
    }

    private func receipts() -> [String: Receipt] {
        if let receiptCache { return receiptCache }
        var all: [String: Receipt] = [:]
        if let store {
            let ctx = ModelContext(store.container)
            if let idle = try? store.watchIdle() { all.merge(idle.receipts) { a, _ in a } }
            for session in (try? store.recentWatchSessions(in: ctx)) ?? [] {
                if let (_, rt) = try? store.watchRecord(session.id, in: ctx), let ledger = rt.watch {
                    all.merge(ledger.receipts) { a, _ in a }
                }
            }
            receiptCache = all
        }
        return all
    }

    func transact(_ command: Command, now: Date) -> Receipt {
        lastNow = now
        if let stored = receipt(device: command.device, sequence: command.sequence) { return stored }
        if case .finish(let exit, let confirmed) = command.action {
            return finish(exit: exit, confirmed: confirmed, command: command, now: now)
        }
        return commit(command, now: now)
    }

    func finish(exit: WorkoutExit, confirmed: Bool, command: Command, now: Date) -> Receipt {
        lastNow = now
        guard command.action == .finish(exit, confirmed: confirmed) else {
            return Receipt(command, .rejected(.invalidValue))
        }
        if let stored = receipt(device: command.device, sequence: command.sequence) { return stored }
        return commit(command, now: now)
    }

    func finishPreview() -> WatchLink.FinishPreview {
        guard let store else { return WatchLink.FinishPreview(counted: 0, planned: 0, cards: 0, voidPack: false) }
        let value = { try? store.finishPreview(.completed, at: nil) }
        let preview = lastNow.map { now in store.clock.pin(now) { value() } } ?? value()
        return preview.map(Self.wire) ?? WatchLink.FinishPreview(counted: 0, planned: 0, cards: 0, voidPack: false)
    }

    static func wire(_ preview: BARKBELL.FinishPreview) -> WatchLink.FinishPreview {
        WatchLink.FinishPreview(
            counted: preview.counted, planned: preview.planned, cards: preview.cards, voidPack: preview.voidPack)
    }

    func watchSaved(session: UUID, workout: UUID, average: Double?) {
        guard let store else { return }
        lastNow = lastNow ?? clock()
        watching {
            let ctx = ModelContext(store.container)
            guard let (_, rt) = try? store.watchRecord(session, in: ctx), let ledger = rt.watch else { return }
            if let known = ledger.healthWorkout, known != workout { return }
            let valid = average.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let kept = store.watchAverageHeartRate(session, in: ctx)
            guard ledger.healthWorkout == nil || (valid != nil && valid != kept) else { return }
            do {
                // FIXLIST-002: the average goes to the device store (same save), never into the synced journal.
                try store.watchTransaction(session, { tx, _, rt in
                    rt.watch?.healthWorkout = workout
                    rt.watch?.joined = true
                    if let valid { try store.keepWatchAverageHeartRate(valid, workout: session, in: tx.context) }
                }, stamped: { rt in
                    // A finished workout's summary changed for the watch: a new revision, as before.
                    if let valid, valid != kept, rt.watch?.summary != nil { rt.watch?.revision += 1 }
                })
            } catch { failure = error }
        }
    }

    func healthRecordOwner(for session: UUID) -> HealthRecordOwner {
        guard let store, let (_, rt) = try? store.watchRecord(session, in: ModelContext(store.container)) else {
            return .phone
        }
        return rt.watch?.healthWorkout == nil ? .phone : .watch
    }

    func updateVitals(session: UUID, bpm: Double?, kcal: Double?) {
        let state = projection
        guard !state.placeholder, session == state.state.session, state.state.running, state.state.summary == nil
        else { return }
        guard vitals?.session != session || vitals?.bpm != bpm || vitals?.kcal != kcal else { return }
        vitals = (session, bpm, kcal)
        if cache != nil {
            cache?.state.heartRate = bpm
            cache?.state.activeEnergyKcal = kcal
        }
        if state.ledger?.joined != true, let store {
            // First measurements: the watch takes part, so a watch Health save is expected for this workout.
            watching {
                do {
                    try store.watchTransaction(session, { _, _, rt in rt.watch?.joined = true })
                } catch { failure = error }
            }
        }
    }
}

// MARK: - applying commands

/// A refusal decided after the store started changing: the transaction rolls back, then only the receipt is saved.
private struct Refusal: Error { let reason: Rejection }

extension TrainingWatchPort {
    private func commit(_ command: Command, now: Date) -> Receipt {
        guard let store else {
            failure = TrainingError.unavailable
            return Receipt(command, .rejected(.unavailable))
        }
        return watching {
            store.clock.pin(now) {
                let view = projection
                do {
                    let receipt: Receipt
                    do {
                        receipt = try apply(command, view, store: store, now: now)
                    } catch let refusal as Refusal {
                        receipt = try refuse(command, refusal.reason, view, store: store)
                    } catch let error as TrainingError where error != .missingSession {
                        receipt = try refuse(command, .invalidValue, view, store: store)
                    }
                    receiptCache?[WatchLedger.key(command.device, command.sequence)] = receipt
                    return receipt
                } catch {
                    failure = error
                    Instrument.note("Watch command not saved \(error)")
                    return Receipt(command, .rejected(.unavailable), revision: view.state.revision)
                }
            }
        }
    }

    /// Save a terminal refusal: in the addressed workout's journal, else among the idle receipts.
    private func refuse(_ command: Command, _ reason: Rejection, _ view: Projection, store: TrainingStore) throws
        -> Receipt
    {
        let key = WatchLedger.key(command.device, command.sequence)
        if !view.placeholder {
            var stored: Receipt?
            try store.watchTransaction(view.state.session, { _, _, _ in }, stamped: { rt in
                let receipt = Receipt(command, .rejected(reason), revision: rt.watch?.revision)
                rt.watch?.receipts[key] = receipt
                stored = receipt
            })
            if let stored { return stored }
        }
        let receipt = Receipt(command, .rejected(reason), revision: view.state.revision)
        try store.editWatchIdle { $0.insert(receipt) }
        return receipt
    }

    private func apply(_ command: Command, _ view: Projection, store: TrainingStore, now: Date) throws -> Receipt {
        let state = view.state
        let key = WatchLedger.key(command.device, command.sequence)
        func accept(_ edit: (CardInventoryTransaction, WorkoutSession, inout TrainingRuntime) throws -> Void) throws
            -> Receipt
        {
            var stored: Receipt?
            store.watchContext = WatchCommandContext(identity: command.restIdentity)
            defer { store.watchContext = nil }
            try store.change(edit, stamped: { rt in
                let receipt = Receipt(command, .accepted, revision: rt.watch?.revision)
                rt.watch?.receipts[key] = receipt
                stored = receipt
            })
            guard let stored else { throw TrainingError.missingSession }
            return stored
        }
        if command.session != state.session || state.summary != nil { throw Refusal(reason: .sessionEnded) }
        if !state.running && command.action != .startToday { throw Refusal(reason: .unavailable) }
        if command.revision > state.revision { throw Refusal(reason: .staleRevision) }
        let event = command.eventTime(start: state.started, received: now)
        func target(_ id: Int?) throws -> (move: WatchLink.Move, row: SetRow, entry: UUID, set: UUID) {
            guard let id, let found = view.rows[id],
                let move = state.moves.first(where: { $0.rows.contains { $0.id == id } }),
                let row = move.rows.first(where: { $0.id == id })
            else { throw Refusal(reason: .setGone) }
            return (move, row, found.entry, found.row)
        }
        switch command.action {
        case .startToday:
            guard !state.running, [.today, .late].contains(today.mode) else { throw Refusal(reason: .unsupported) }
            var stored: Receipt?
            store.watchContext = WatchCommandContext(identity: command.restIdentity)
            defer { store.watchContext = nil }
            try store.startToday(journal: { rt in
                let receipt = Receipt(command, .accepted, revision: rt.watch?.revision)
                rt.watch?.receipts[key] = receipt
                rt.watch?.joined = true
                stored = receipt
            })
            guard let stored else { throw Refusal(reason: .unsupported) }
            return stored
        case .log(let weight, let amount):
            let t = try target(command.row)
            guard t.row.status == .pending else { throw Refusal(reason: .alreadyLogged) }
            let bodyweight = t.move.unit == .bodyweight
            // b29: a body-weight row logs as it stands (BW, BW+10 …): the wrist sends its weight back, or 0.
            guard weight.isFinite, amount > 0, bodyweight ? (weight == 0 || weight == t.row.weight) : t.move.loads.contains(weight) else {
                throw Refusal(reason: .invalidValue)
            }
            let unit = store.unit
            let typed = bodyweight ? 0 : Mass(weight, unit: unit).kilograms
            return try accept { tx, s, rt in
                rt.watch?.joined = true
                Self.follow(t.entry, &rt)
                let own = store.ordered(s).flatMap { $0.sets ?? [] }.first { $0.id == t.set }?.kg ?? 0
                let kg = bodyweight ? own : typed
                let result = try store.logRow(
                    t.set, kg: kg, reps: amount, failed: false, rpe: nil, confirmTypo: false, startedAt: nil,
                    at: event, tx: tx, session: s, state: &rt)
                if case .typo = result { throw Refusal(reason: .invalidValue) }
                // TASK-036: a set logged from the wrist ends the watch tip.
                RestTipLedger.standard.noteUsed(.watch)
                if !Self.anyOpen(store, s) { rt.restDeadline = nil }
            }
        case .miss:
            let t = try target(command.row)
            guard t.row.status == .pending else { throw Refusal(reason: .alreadyLogged) }
            return try accept { tx, s, rt in
                guard let set = store.ordered(s).flatMap({ $0.sets ?? [] }).first(where: { $0.id == t.set }) else {
                    throw Refusal(reason: .setGone)
                }
                rt.watch?.joined = true
                Self.follow(t.entry, &rt)
                rt.watch?.missed[t.set] = WatchRowMark(kg: set.kg, amount: t.row.amount)
                _ = try store.logRow(
                    t.set, kg: set.kg, reps: 0, failed: true, rpe: nil, confirmTypo: true, startedAt: nil, at: event,
                    tx: tx, session: s, state: &rt)
                rt.restDeadline = nil
            }
        case .select(let move):
            guard let entry = view.moves[move] else { throw Refusal(reason: .setGone) }
            return try accept { _, s, rt in try store.select(entry, s, &rt) }
        case .add(let move):
            guard state.canAdd else { throw Refusal(reason: .unsupported) }
            guard let entry = view.moves[move] else { throw Refusal(reason: .setGone) }
            let idle = state.row == nil
            return try accept { tx, s, rt in
                let row = try store.addRow(entry, tx, s, &rt)
                rt.watch?.addedBy[row] = command.restIdentity
                if idle { rt.cursor = entry }
            }
        case .undo:
            guard state.canUndo else { throw Refusal(reason: .unsupported) }
            guard let id = command.row, id == state.lastLoggedRow, let end = state.restEnd, now < end,
                let found = view.rows[id], found.row == view.undoable
            else { throw Refusal(reason: .setGone) }
            return try accept { tx, s, rt in
                guard try store.undoLast(tx, s, &rt) == found.row else { throw Refusal(reason: .setGone) }
            }
        case .adjustRest(let steps, let deadline):
            guard let end = state.restEnd, abs(end.timeIntervalSince(deadline)) <= 0.001, now < end else {
                throw Refusal(reason: .staleRestDeadline)
            }
            guard (-1000...1000).contains(steps) else { throw Refusal(reason: .invalidValue) }
            return try accept { _, _, rt in
                rt.restDeadline = max(now, end.addingTimeInterval(Double(steps) * 15))
            }
        case .begin(_, let deadline):
            guard let end = state.restEnd, abs(end.timeIntervalSince(deadline)) <= 0.001 else {
                throw Refusal(reason: .staleRestDeadline)
            }
            guard let id = command.row, state.row?.id == id, let found = view.rows[id] else {
                throw Refusal(reason: .setGone)
            }
            let onTime = event >= end && event.timeIntervalSince(end) < 15
            return try accept { _, s, rt in
                Self.follow(found.entry, &rt)
                store.endRest(at: event, s, &rt)
                rt.watch?.begun[found.row] = WatchBegin(at: event, onTime: onTime)
            }
        case .preview(let exit):
            let figures = try store.finishPreview(exit == .unwell ? .unwell : .completed, at: nil)
            let content = view.content
            return try accept { _, _, rt in
                rt.watch?.preview = Self.wire(figures)
                rt.watch?.previewStamp = WatchPreviewStamp(device: command.device, content: content, exit: exit.rawValue)
            }
        case .finish(let exit, let confirmed):
            if !state.allWorkLogged || exit == .unwell {
                // DECISION: a preview is stale when the training changed since (content version), not when time passed:
                // the time-backed fill only grows, so a later confirm can only count more sets than it showed.
                guard confirmed else { throw Refusal(reason: .needsPreview) }
                guard let stamp = view.stamp, stamp.device == command.device, stamp.content == view.content,
                    stamp.exit == exit.rawValue
                else { throw Refusal(reason: .stalePreview) }
            }
            var stored: Receipt?
            store.watchContext = WatchCommandContext(identity: command.restIdentity)
            defer { store.watchContext = nil }
            _ = try store.finish(exit == .unwell ? .unwell : .completed, at: event, stamped: { rt in
                let receipt = Receipt(command, .accepted, revision: rt.watch?.revision)
                rt.watch?.receipts[key] = receipt
                stored = receipt
            })
            guard let stored else { throw TrainingError.missingSession }
            return stored
        case .logDrop(let weight, let amount):
            // b34: the set's next open drop, through the store's `logDrop` in the receipt's transaction. The wrist sends
            // the drop's own load back (or a load from the move's choices); the stored kilograms are kept for the former.
            let t = try target(command.row)
            guard t.row.status == .logged else { throw Refusal(reason: .setGone) }
            guard let open = t.row.drops?.first(where: { !$0.logged }) else { throw Refusal(reason: .alreadyLogged) }
            guard weight.isFinite, amount > 0,
                weight == open.weight || (t.move.unit != .bodyweight && weight >= 0 && t.move.loads.contains(weight))
            else { throw Refusal(reason: .invalidValue) }
            let typed = Mass(weight, unit: store.unit).kilograms
            return try accept { tx, s, rt in
                guard let set = store.ordered(s).flatMap({ $0.sets ?? [] }).first(where: { $0.id == t.set }),
                    let stored = set.drops.first(where: { !$0.done })
                else { throw Refusal(reason: .alreadyLogged) }
                rt.watch?.joined = true
                Self.follow(t.entry, &rt)
                try store.logDrop(
                    t.set, kg: weight == open.weight ? stored.kg : typed, reps: amount, at: event, tx: tx, session: s,
                    state: &rt)
                if !Self.anyOpen(store, s) { rt.restDeadline = nil }
            }
        case .addDrop:
            // b34: "DROP 37.5?" on the wrist: one drop under the move's last logged set, next with no rest.
            let t = try target(command.row)
            guard t.row.status == .logged, !t.row.warmup, t.move.drop != nil else { throw Refusal(reason: .setGone) }
            guard (t.row.drops ?? []).allSatisfy(\.logged), (t.row.drops?.count ?? 0) < TrainingStore.dropLimit else {
                throw Refusal(reason: .invalidValue)
            }
            return try accept { _, s, rt in
                rt.watch?.joined = true
                _ = try store.addDrop(t.set, s, &rt, at: event)
            }
        case .completeCardio:
            guard state.cardio != nil else { throw Refusal(reason: .unavailable) }
            return try accept { tx, s, rt in
                guard rt.cardioMinutes > 0, !rt.cardioDone else { throw Refusal(reason: .unavailable) }
                // DECISION: cardio never timed on the phone counts from the last logged set (or the start) to the
                // tap, at most the planned length; a timed one ends at the tap.
                let goal = rt.cardioGoalSeconds ?? rt.cardioMinutes * 60
                let from = rt.lastLoggedAt ?? s.startedAt
                let seconds = min(goal, max(1, Int(event.timeIntervalSince(from))))
                try store.finishCardio(
                    kind: rt.cardioKind, seconds: seconds, speedKPH: nil, incline: nil, resistance: nil, at: event,
                    tx: tx, session: s, state: &rt)
                rt.watch?.cardioCompletedAt = event
            }
        }
    }

    /// Device report 2026-11-29: the phone's logger follows the wrist. A set begun, logged or missed on the wrist in
    /// another exercise than the phone's current one makes that exercise current, as a log from the lock screen does
    /// (`LiveWorkout`); otherwise the phone's logger stayed on the finished exercise ("DONE.", its last set ticked,
    /// the clock running for the next exercise's set) while the wrist walked on through the rest of the workout.
    private static func follow(_ entry: UUID, _ rt: inout TrainingRuntime) {
        if rt.cursor != entry { rt.cursor = entry }
    }

    /// Whether any row of the workout is still open (the last one starts no rest on the wrist's terms).
    private static func anyOpen(_ store: TrainingStore, _ s: WorkoutSession) -> Bool {
        store.ordered(s).contains { ($0.sets ?? []).contains { $0.completedAt == nil } }
    }
}
