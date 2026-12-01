// SPDX-License-Identifier: AGPL-3.0-only
// Adapts openGym progression.js, warmup-ramp.js, typo-check.js, plates.js and active-exercise-swap.js at e4a68a94.
import BarkbellData
import Foundation
import ImportKit
import OpenGymCore
import SwiftData

extension TrainingStore {
    /// The openGym record of a workout. History readers pass `withoutFilled`: a set filled in from the plan
    /// (rulebook §5.4) is left out entirely, as if it never existed, so progression, "previous best" (which in
    /// openGym reads every row, done or not) and strength estimates never see it.
    func engineSession(_ session: WorkoutSession, runtime: TrainingRuntime? = nil, withoutFilled: Bool = false)
        -> ActiveExerciseSession
    {
        var engine = ActiveExerciseSession(
            id: session.id.uuidString, startedAt: session.startedAt,
            entries: ordered(session).map { entry in
                let rows = (entry.sets ?? []).filter { !(withoutFilled && $0.isFilledFromPlan) }
                    .sorted { $0.position < $1.position }.map {
                    set -> WorkoutSetRecord in
                    var row = WorkoutSetRecord(
                        repetitions: set.reps, load: .kilograms(set.kg), recordingUnit: unit,
                        completedAt: set.completedAt)
                    if let seconds = runtime?.holdSeconds?[set.id] {
                        row.fields["sec"] = .number(Double(seconds))
                        row.fields["r"] = .number(0)
                    }
                    if set.isWarmup {
                        row.fields["phase"] = "warmup"
                        row.fields["warmup"] = true
                    }
                    if set.isFailed { row.fields["failure"] = true }
                    // b34: logged drops ride on the row as openGym's drop set (`type`, `drops`): volume counts them,
                    // progression, records and the 1-rep max read the row's own weight and reps only.
                    let drops = set.drops.filter(\.done)
                    if !drops.isEmpty {
                        row.fields["type"] = "dropset"
                        row.fields["drops"] = .array(drops.map {
                            ["w": .number(Mass.kilograms($0.kg).value(in: unit)), "r": .number(Double($0.reps))]
                        })
                    }
                    if let rpe = set.rpe { row.fields["rpe"] = .number(rpe) }
                    return row
                }
                var occurrence = ActiveExerciseEntry(
                    exerciseID: entry.exerciseID, sets: rows, recordingUnit: unit,
                    routineID: session.routineID?.uuidString)
                if let timed = runtime?.targets[entry.id], timed.timed {
                    occurrence.fields["mode"] = "time"
                    occurrence.fields["target"] = [
                        "id": .string(entry.exerciseID), "mode": "time", "sec": .number(Double(timed.reps)),
                    ]
                }
                return occurrence
            })
        engine.metadata["d"] = .number(
            (session.endedAt ?? session.startedAt).timeIntervalSince1970 * 1000)
        if let routine = session.routineID { engine.metadata["rid"] = .string(routine.uuidString) }
        return engine
    }

    /// The runtime an imported workout reads as: only its timed-hold seconds (IMPORT-001).
    static func importedRuntime(holds: [UUID: Int]) -> TrainingRuntime {
        var runtime = TrainingRuntime()
        runtime.holdSeconds = holds
        return runtime
    }

    /// `excluding`: a workout left out (TASK-022: the typo check of a past workout's edit compares with the rest).
    func history(_ ctx: ModelContext, forProgression: Bool = true, excluding: UUID? = nil) throws
        -> ([WorkoutSession], TrainingHistory)
    {
        let sessions = try ctx.fetch(
            FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt)])
        )
        .filter { $0.endedAt != nil && $0.id != excluding && (!forProgression || lowSleep.choice(on: $0.startedAt) != .trainLighter) }
        let weights = try ctx.fetch(
            FetchDescriptor<BodyweightEntry>(sortBy: [SortDescriptor(\.measuredAt)]))
        let calibration = try ctx.fetch(FetchDescriptor<BodyCalibration>()).first
        let journals = try ctx.fetch(FetchDescriptor<ActiveTrainingJournal>())
        var states = try Dictionary(
            uniqueKeysWithValues: journals.map {
                ($0.id, try JSONDecoder().decode(TrainingRuntime.self, from: $0.payload))
            })
        // Imported workouts have no runtime journal; their timed holds (planks) are kept by the import batch.
        if sessions.contains(where: \.isImported) {
            let imported = Self.importedRuntime(holds: try ImportLedger.holdSeconds(in: ctx))
            for session in sessions where session.isImported && states[session.id] == nil { states[session.id] = imported }
        }
        return (
            sessions,
            TrainingHistory(
                unit: unit,
                workouts: sessions.map { engineSession($0, runtime: states[$0.id], withoutFilled: true).record },
                weighIns: weights.map { .kilograms($0.kg) },
                sex: calibration?.sex.flatMap(StrengthSex.init(rawValue:)))
        )
    }

    @discardableResult func startToday() throws -> UUID {
        try start(quick: nil, focus: nil, cardio: false)
    }
    /// `startToday()` with an edit of the new workout's journal in the same transaction (the watch's receipt).
    @discardableResult func startToday(journal: @escaping (inout TrainingRuntime) -> Void) throws -> UUID {
        try start(quick: nil, focus: nil, cardio: false, journal: journal)
    }
    @discardableResult func startQuick(minutes: Int, focus: String? = nil) throws -> UUID {
        guard [20, 40, 60].contains(minutes) else { throw TrainingError.invalidInput }
        return try start(quick: minutes, focus: focus, cardio: false)
    }
    @discardableResult func startCardio() throws -> UUID {
        try start(quick: nil, focus: nil, cardio: true)
    }

    private func start(
        quick: Int?, focus: String?, cardio: Bool, journal: ((inout TrainingRuntime) -> Void)? = nil
    ) throws -> UUID {
        try refresh()
        if let active { return active.id }
        let id = try cards.transaction { tx -> UUID in
            guard let p = tx.profile else { throw TrainingError.noProfile }
            if let existing = try running(tx.context) { return existing.id }
            let (_, pr) = try program(tx.context, p.id)
            // b20: once today is done, START does the next planned day's workout (today's is not repeated).
            let prescription = nextWorkout
            var moves = cardio ? [] : prescription?.exercises ?? []
            if let quick {
                let count = quick / 10
                let maxExercises = quick == 20 ? 2 : quick == 40 ? 4 : 6
                var seen = Set<String>()
                let options = planner.catalogue.exercises.filter {
                    planner.equipmentRules.available(
                        $0.movement, equipment: p.equipment, machines: p.machineKinds)
                        && $0.movement.category == "strength"
                }
                let setup = try existingSetup()
                if let focus { moves = moves.filter { matchesFocus($0.id, in: [focus]) } }
                for move in moves { seen.insert(move.id) }
                for ex in options where moves.count < maxExercises && !seen.contains(ex.id) {
                    if let focus, !matchesFocus(ex.id, in: [focus]) { continue }
                    seen.insert(ex.id)
                    moves.append(
                        TrainingMove(
                            id: ex.id, sets: 3, reps: 8, kg: try firstLoad(ex.movement, setup: setup),
                            timed: false))
                }
                moves = Array(moves.prefix(count)).map {
                    TrainingMove(id: $0.id, sets: min(3, $0.sets), reps: $0.reps, kg: $0.kg, timed: $0.timed, baselineKg: $0.baselineKg)
                }
                // b34: only for someone who has linked a superset themselves: accessory moves go back to back.
                if pr.usedSupersets == true { moves = quickPairs(moves) }
            }
            guard cardio || !moves.isEmpty else { throw TrainingError.unavailable }
            let s = WorkoutSession()
            s.startedAt = now()
            s.name =
                cardio
                ? (p.languageCode == "es" ? "Cardio" : "Cardio")
                : quick.map {
                    p.languageCode == "es" ? "Sesión de \($0) min" : "\($0)-minute workout"
                } ?? prescription?.name ?? ""
            s.routineID = quick == nil && !cardio ? prescription?.routineID : nil
            tx.context.insert(s)
            LiveWorkoutClaims.claim(s.id)  // TASK-018: this device runs it
            let (record, _) = try runtime(tx.context, s)
            var rt = TrainingRuntime()
            rt.cardioMinutes = cardio ? 10 : quick == nil ? prescription?.cardioMinutes ?? 0 : 0
            rt.cardioKind = suggestedMachine(p, moves: moves)
            if audioRoute.headphonesConnected() { rt.headphonesSeen = true }
            // b20: a row whose workout was cut short (ended under the counting line) is still to do: taken again.
            if let date = prescription?.date, let rid = s.routineID,
                let match = try tx.context.fetch(FetchDescriptor<PlannedWorkout>()).first(where: {
                    calendar.isDate($0.day, inSameDayAs: date) && $0.routine?.id == rid
                        && (["planned", "shielded"].contains($0.status)
                            || (["partial", "abandoned", "automatic"].contains($0.status)
                                && (try? isCutShort($0.workoutID, in: tx.context)) == true))
                })
            {
                rt.planID = match.id
                match.workoutID = s.id
                match.status = "active"
            }
            let (prior, hist) = try history(tx.context)
            for (idx, move) in moves.enumerated() {
                _ = try addEntry(
                    move, index: idx, session: s, rt: &rt, ctx: tx.context, user: p, program: pr,
                    history: hist, prior: prior)
            }
            rt.cursor = ordered(s).first?.id
            // WATCH-002: the new workout's watch ids and first revision commit with it.
            let before = prepareWatchLedger(s, &rt)
            try stampWatchLedger(s, &rt, before: before, tx: tx)
            journal?(&rt)
            try save(rt, to: record, in: tx.context)
            return s.id
        }
        try refresh()
        NotificationCenter.default.post(name:.trainingStartedForReminders,object:id)
        return id
    }

    /// b34: the quick builder's pairs: two neighbouring accessory moves (never a heavy barbell lift, a timed or cardio
    /// move, or a risky pair) become a superset, first come first paired. The rest is the ordinary one.
    func quickPairs(_ moves: [TrainingMove]) -> [TrainingMove] {
        var out = moves
        var i = 0
        func fits(_ move: TrainingMove) -> ExerciseMovement? {
            guard !move.timed, move.superset == nil, let m = catalogue[move.id]?.movement, m.category != "cardio",
                  !SupersetRisk.heavy(m) else { return nil }
            return m
        }
        while i + 1 < out.count {
            if let a = fits(out[i]), let b = fits(out[i + 1]), SupersetRisk.assess(a, b) == nil {
                let group = "q-" + String(i)
                out[i].superset = group
                out[i + 1].superset = group
                i += 2
            } else {
                i += 1
            }
        }
        return out
    }

    func addEntry(
        _ move: TrainingMove, index: Int, session: WorkoutSession, rt: inout TrainingRuntime,
        ctx: ModelContext, user: UserProfile, program: TrainingProgramData,
        history hist: TrainingHistory, prior: [WorkoutSession]
    ) throws -> ExerciseEntry {
        guard let ex = catalogue[move.id]?.movement else { throw TrainingError.unknownExercise }
        let baseline = move.baselineKg ?? move.kg
        let target =
            move.timed
            ? ProgressionTarget(record: [
                "id": .string(move.id), "mode": "time", "sets": .number(Double(move.sets)),
                "sec": .number(Double(move.reps)),
            ])
            : ProgressionTarget(exerciseID: move.id, sets: move.sets, reps: move.reps, weight: .kilograms(baseline))
        let rx = try rules.prescription(for: target, history: hist)
        // Weight increases require the separate result-screen opt-in. The saved slot is the accepted target.
        let proposed =
            move.timed ? 0 : rx.kind == .deload ? min(baseline, rx.weight?.kilograms ?? baseline) : baseline
        let kg = move.timed ? 0 : lowSleep.target(proposed, for: ex, unit: unit, day: session.startedAt)
        let reps = Int((move.timed ? rx.holdSeconds : rx.repetitions) ?? Double(move.reps))
        let entry = ExerciseEntry()
        entry.exerciseID = move.id
        entry.position = index
        entry.workout = session
        entry.note = program.notes[move.id] ?? ""
        // b34: the plan's superset and finisher (a timed or cardio move takes no drops).
        entry.supersetGroup = move.superset
        entry.supersetName = move.supersetName
        entry.supersetRestSeconds = max(0, move.supersetRest ?? 0)
        entry.supersetGapSeconds = max(0, move.supersetGap ?? 0)
        entry.finisherDrops = move.timed || ex.category == "cardio" || BodyweightLift.applies(to: ex)
            ? 0 : min(Self.dropLimit, max(0, move.finisherDrops ?? 0))
        entry.finisherDropPercent = move.finisherPercent.map { min(90, max(1, $0)) } ?? Self.defaultDropPercent
        ctx.insert(entry)
        rt.targets[entry.id] = TrainingMove(
            id: move.id, sets: move.sets, reps: reps, kg: kg, timed: move.timed)
        let best = TypoCheck.bests(for: move.id, in: hist)
        var bests = rt.previousBests ?? [:]
        bests[move.id] = TrainingPrevious(kg: best.weight.kilograms, reps: Int(best.repetitions))
        rt.previousBests = bests
        let last = prior.reversed().lazy.compactMap {
            $0.entries?.first(where: { $0.exerciseID == move.id })
        }.first
        if let work = last?.sets?.filter({ $0.completedAt != nil && !$0.isWarmup && !$0.isFailed && !$0.isFilledFromPlan })
            .sorted(by: { $0.position < $1.position }).first
        {
            let previousAmount: Int
            if move.timed, let previousSession = last?.workout {
                let (_, state) = try runtime(ctx, previousSession)
                previousAmount = state.holdSeconds?[work.id] ?? work.reps
            } else {
                previousAmount = work.reps
            }
            rt.history[move.id] = TrainingPrevious(kg: work.kg, reps: previousAmount, assist: work.assistLoad)
        }
        let previous = (last?.sets ?? []).filter { $0.completedAt != nil }.sorted { $0.position < $1.position }
        var previousRuntime: TrainingRuntime?
        if move.timed, let workout = last?.workout { previousRuntime = try runtime(ctx, workout).1 }
        var ordinal = [true: 0, false: 0]
        var index = 0
        func row(_ weight: Double, _ reps: Int, _ warm: Bool) {
            let row = SetEntry()
            row.exercise = entry
            row.position = index
            row.kg = weight
            row.reps = move.timed ? 0 : reps
            if move.timed {
                var durations = rt.holdSeconds ?? [:]
                durations[row.id] = reps
                rt.holdSeconds = durations
            }
            row.isWarmup = warm
            let group = previous.filter { $0.isWarmup == warm }
            let position = ordinal[warm, default: 0]
            // A row filled in from the plan is not a previous performance.
            if group.indices.contains(position), !group[position].isFilledFromPlan {
                let past = group[position]
                var lastRows = rt.previousRows ?? [:]
                lastRows[row.id] = TrainingPrevious(
                    kg: past.kg, reps: previousRuntime?.holdSeconds?[past.id] ?? past.reps, assist: past.assistLoad)
                // b29: a body-weight move keeps the direction the user last chose for this set (band, vest).
                row.assistLoad = past.assistLoad
                rt.previousRows = lastRows
            }
            ordinal[warm] = position + 1
            ctx.insert(row)
            index += 1
        }
        if !move.timed, WarmupRamp.isCompound(ex), kg > 0 {
            let base =
                PlateLoading.resolve(equipment: ex.equipment) == .pairs ? barMass(user, exercise: ex) : nil
            let work = Mass.kilograms(kg)
            let rungs = WarmupRamp.rungs(
                work: work, bar: base, compound: true, bodyweight: ex.equipment == "body weight")
            for rung in WarmupRamp.rows(rungs, work: work, grid: .step(.kilograms(2.5)), base: base) {
                if case .number(let w) = rung["w"], case .number(let r) = rung["r"] { row(LoadableWeight.kilograms(w, for: ex, unit: unit), Int(r), true) }
            }
        }
        for _ in 0..<max(1, move.sets) { row(kg, reps, false) }
        stampFinisher(entry)
        return entry
    }

    func selectExercise(_ entryID: UUID) throws {
        try change { _, s, rt in try select(entryID, s, &rt) }
    }
    func select(_ entryID: UUID, _ s: WorkoutSession, _ rt: inout TrainingRuntime) throws {
        guard ordered(s).contains(where: { $0.id == entryID }) else {
            throw TrainingError.unknownExercise
        }
        // b34: moving to another exercise ends a drop chain (open spot drops go) and the "Add a drop?" offer.
        if rt.cursor != entryID {
            leaveDrops(s, &rt)
            if rt.restKind == "gap" { rt.restKind = nil }
        }
        rt.cursor = entryID
    }

    /// Mock-up b21, the NEXT UP key at an exercise's end: the rest ends as a tap on the clock ends it (the next set
    /// starts now, `endRest(at:)`) and `entryID` becomes the logger's exercise, in one change.
    func beginExercise(_ entryID: UUID) throws {
        try change { _, s, rt in
            endRest(at: nil, s, &rt)
            try select(entryID, s, &rt)
        }
    }

    /// Mock-up b21: this workout's exercises in a new order (`proposed`: the unfinished exercises' ids in the order the
    /// user dragged them to). Finished exercises keep their places (`ExerciseOrder.reordered`). Only this session's
    /// entries move; the plan is not changed. Every reader of the order (`ordered(_:)`: the logger, the lock-screen
    /// card, the watch through its ledger fingerprint) sees the new order after this change.
    func reorderExercises(_ proposed: [UUID]) throws {
        try change { _, s, _ in
            let entries = ordered(s)
            let finished = Set(entries.filter { e in
                let sets = e.sets ?? []
                return !sets.isEmpty && sets.allSatisfy { $0.completedAt != nil || $0.isFailed }
            }.map(\.id))
            let current = entries.map(\.id)
            let order = ExerciseOrder.reordered(current, finished: finished, proposed: proposed)
            guard order != current else { return }
            let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (position, id) in order.enumerated() where byID[id]?.position != position {
                byID[id]?.position = position
            }
        }
    }

    func setNote(_ note: String, entryID: UUID) throws {
        try change { tx, s, _ in
            guard let entry = ordered(s).first(where: { $0.id == entryID }), let p = tx.profile else {
                throw TrainingError.unknownExercise
            }
            entry.note = note
            let (row, old) = try program(tx.context, p.id)
            var pr = old
            pr.notes[entry.exerciseID] = note
            try save(pr, to: row, in: tx.context)
        }
    }

    func addSet(entryID: UUID) throws {
        try change { tx, s, rt in _ = try addRow(entryID, tx, s, &rt) }
    }
    /// The body of `addSet(entryID:)` inside the caller's transaction; returns the new row's id.
    func addRow(_ entryID: UUID, _ tx: CardInventoryTransaction, _ s: WorkoutSession, _ rt: inout TrainingRuntime)
        throws -> UUID
    {
        guard let entry = ordered(s).first(where: { $0.id == entryID }),
            let target = rt.targets[entryID]
        else { throw TrainingError.unknownExercise }
        let row = SetEntry()
        row.exercise = entry
        row.position = ((entry.sets ?? []).map(\.position).max() ?? -1) + 1
        row.kg = target.kg
        row.reps = target.timed ? 0 : target.reps
        // b29: an added set follows the direction of the exercise's last set (BW−20 stays BW−20).
        row.assistLoad = (entry.sets ?? []).max { $0.position < $1.position }?.assistLoad
        if target.timed {
            var durations = rt.holdSeconds ?? [:]
            durations[row.id] = target.reps
            rt.holdSeconds = durations
        }
        tx.context.insert(row)
        rt.addedRows.insert(row.id)
        return row.id
    }

    /// `assist` (b29, body-weight moves): the direction the user chose on the number sheet; nil keeps the row's own.
    @discardableResult func logSet(
        _ rowID: UUID, kg: Double, reps: Int, failed: Bool = false,
        rpe: Double? = nil, confirmTypo: Bool = false, startedAt: Date? = nil, assist: Bool? = nil
    ) throws -> TrainingLogResult {
        try logSet(rowID, kg: kg, reps: reps, failed: failed, rpe: rpe, confirmTypo: confirmTypo, startedAt: startedAt, at: nil,
                   assist: assist)
    }

    /// `logSet` completed at the tap time `at` (clamped to `min(now, max(start, at))`; nil: now). The set's
    /// completion and the rest it starts are anchored to that instant (WATCH-002). Phone callers pass no `at`.
    @discardableResult func logSet(
        _ rowID: UUID, kg: Double, reps: Int, failed: Bool = false,
        rpe: Double? = nil, confirmTypo: Bool = false, startedAt: Date? = nil, at: Date?, assist: Bool? = nil
    ) throws -> TrainingLogResult {
        try validateLog(kg: kg, reps: reps, failed: failed, rpe: rpe)
        return try change { tx, s, rt in
            try logRow(
                rowID, kg: kg, reps: reps, failed: failed, rpe: rpe, confirmTypo: confirmTypo, startedAt: startedAt,
                at: at, tx: tx, session: s, state: &rt, assist: assist)
        }
    }

    func validateLog(kg: Double, reps: Int, failed: Bool, rpe: Double?) throws {
        guard kg.isFinite, kg >= 0, reps >= 0, reps > 0 || failed,
            rpe.map({ (1...10).contains($0) }) ?? true
        else {
            throw TrainingError.invalidInput
        }
    }

    /// The body of `logSet` inside the caller's transaction.
    func logRow(
        _ rowID: UUID, kg: Double, reps: Int, failed: Bool, rpe: Double?, confirmTypo: Bool, startedAt: Date?,
        at tap: Date?, tx: CardInventoryTransaction, session s: WorkoutSession, state rt: inout TrainingRuntime,
        assist: Bool? = nil
    ) throws -> TrainingLogResult {
        do {
            guard let row = ordered(s).flatMap({ $0.sets ?? [] }).first(where: { $0.id == rowID }),
                let entry = row.exercise, let target = rt.targets[entry.id]
            else { throw TrainingError.missingRow }
            if row.completedAt != nil { return .saved }
            let best: TrainingPrevious
            if let previous = rt.previousBests?[entry.exerciseID] {
                best = previous
            } else {
                let (_, hist) = try history(tx.context)
                let imported = TypoCheck.bests(for: entry.exerciseID, in: hist)
                best = TrainingPrevious(kg: imported.weight.kilograms, reps: Int(imported.repetitions))
                var restored = rt.previousBests ?? [:]
                restored[entry.exerciseID] = best
                rt.previousBests = restored
            }
            let priorSets = ordered(s).filter { $0.exerciseID == entry.exerciseID }.flatMap { $0.sets ?? [] }
                .filter { $0.completedAt != nil && !$0.isWarmup && !$0.isFailed }
            let previousMax = max(best.kg, priorSets.map(\.kg).max() ?? 0)
            let reference =
                rt.previousRows?[rowID] ?? rt.history[entry.exerciseID]
                ?? TrainingPrevious(kg: row.kg, reps: rt.holdSeconds?[rowID] ?? row.reps)
            let last = LiftNumbers(weight: .kilograms(reference.kg), repetitions: Double(reference.reps))
            // First-session users also have a known prescribed baseline; a pasted extra zero still deserves confirmation.
            let safeBest = LiftNumbers(
                weight: .kilograms(max(previousMax, reference.kg)),
                repetitions: Double(max(best.reps, reference.reps)))
            let typed = LiftNumbers(
                weight: Mass(Mass.kilograms(kg).value(in: unit), unit: unit), repetitions: Double(reps))
            let warnings = TypoCheck.warnings(
                for: typed, best: safeBest, last: last,
                assisted: catalogue[entry.exerciseID]?.movement.equipment == "assisted")
            let actionable = warnings.filter { warning in
                // An explicitly missed set can legitimately end with fewer reps, including zero.
                if case .repetitions(_, _, let low) = warning, failed && low { return false }
                return true
            }
            if !actionable.isEmpty && !confirmTypo { return .typo(actionable) }
            _ = try cards.frozenDeck(s, in: tx)
            let date = tap.map { min(now(), max(s.startedAt, $0)) } ?? now()
            // TASK-027: a set logged while paused ends the pause first; a new log ends the "all sets done" batch's undo.
            resume(&rt, at: date)
            rt.batch = nil
            row.kg = target.timed ? 0 : kg
            row.reps = target.timed ? 0 : reps
            if target.timed {
                var durations = rt.holdSeconds ?? [:]
                durations[row.id] = reps
                rt.holdSeconds = durations
            }
            row.isFailed = failed
            row.rpe = rpe
            row.completedAt = date
            let movement = catalogue[entry.exerciseID]?.movement
            let bodyweight = !target.timed && BodyweightLift.applies(to: movement)
            if bodyweight, let assist { row.assistLoad = assist }
            // b29: a body-weight move's record compares effective loads (the day's body weight ± the added load).
            let (effective, previousBest) = bodyweight
                ? try bodyweightRecordLoads(row, entry: entry, session: s, ctx: tx.context)
                : (kg, previousMax)
            row.isPR =
                lowSleep.choice(on: s.startedAt) != .trainLighter && !target.timed && !failed && !row.isWarmup
                && previousBest > 0 && effective > previousBest
            if let offset = rt.nextRestOffset {
                rt.measuredRest[row.id] = offset
            } else if let start = startedAt, let deadline = rt.restDeadline, start <= date,
                start >= (rt.lastLoggedAt ?? s.startedAt)
            {
                rt.measuredRest[row.id] = start.timeIntervalSince(deadline)
            }
            rt.nextRestOffset = nil
            rt.setFrom = nil
            var cardio = rt.cardioAtLog ?? [:]
            cardio[row.id] = cardioElapsed(rt, at: date)
            rt.cardioAtLog = cardio
            rt.lastLoggedAt = date
            rt.lastActivity = date
            let rest = restOverride ?? tx.profile?.restSeconds ?? 90
            rt.restDeadline = date.addingTimeInterval(Double(rest))
            // b34: planned drops, the superset's next member or round rest, the quiet drop offer.
            flowAfterSet(row, entry: entry, session: s, state: &rt, at: date, rest: rest)
            try bank(s, &rt, tx: tx)
            return .saved
        }
    }

    /// b29: the effective load of `row` (already holding its new numbers) and the best effective load before it — every
    /// earlier finished workout's working sets of the exercise at that workout's nearest weigh-in, and this workout's
    /// earlier sets at today's. Filled, warm-up and failed sets never count.
    func bodyweightRecordLoads(_ row: SetEntry, entry: ExerciseEntry, session s: WorkoutSession, ctx: ModelContext) throws
        -> (now: Double, before: Double)
    {
        let id = entry.exerciseID
        let timeline = try bodyweightTimeline(ctx)
        let today = Self.bodyKg(timeline, at: s.startedAt)
        func counts(_ set: SetEntry) -> Bool {
            set.completedAt != nil && !set.isWarmup && !set.isFailed && !set.isFilledFromPlan && set.reps > 0
        }
        var best = 0.0
        let finished = try ctx.fetch(FetchDescriptor<WorkoutSession>()).filter { $0.endedAt != nil && $0.id != s.id }
        for session in finished {
            let body = Self.bodyKg(timeline, at: session.startedAt)
            for other in session.entries ?? [] where other.exerciseID == id {
                for set in (other.sets ?? []) where counts(set) { best = max(best, effectiveKg(set, exerciseID: id, bodyKg: body)) }
            }
        }
        for other in ordered(s) where other.exerciseID == id {
            for set in (other.sets ?? []) where set.id != row.id && counts(set) {
                best = max(best, effectiveKg(set, exerciseID: id, bodyKg: today))
            }
        }
        return (effectiveKg(row, exerciseID: id, bodyKg: today), best)
    }

    func adjustRest(seconds: Int) throws {
        try change { _, _, rt in adjustRest(seconds: seconds, &rt) }
    }
    func adjustRest(seconds: Int, _ rt: inout TrainingRuntime) {
        // TASK-027: the clock is stopped while paused; only RESUME moves it on.
        guard let deadline = rt.restDeadline, rt.pausedAt == nil else { return }
        rt.restDeadline = max(now(), deadline.addingTimeInterval(Double(seconds)))
    }
    func endRest() throws {
        try endRest(at: nil)
    }
    /// `endRest()` with the next set begun at the tap time `at` (clamped to `min(now, max(start, at))`; nil: now).
    func endRest(at: Date?) throws {
        try change { _, s, rt in endRest(at: at, s, &rt) }
    }
    func endRest(at tap: Date?, _ s: WorkoutSession, _ rt: inout TrainingRuntime) {
        let date = tap.map { min(now(), max(s.startedAt, $0)) } ?? now()
        resume(&rt, at: date)
        // b34: the rest ended, so the "Add a drop?" offer goes with it.
        rt.dropOffer = nil
        rt.restKind = nil
        if let deadline = rt.restDeadline {
            rt.nextRestOffset = date.timeIntervalSince(deadline)
            // Device report 2026-11-29: the set begun now gets its window from now (the clock did not go on the wrist's
            // GO NOW, nor should it on the phone's own tap: the same clock whoever pressed GO).
            rt.setFrom = date
        } else if rt.setFrom != nil {
            // A tap on that set's clock: the set starts again now.
            rt.setFrom = date
        }
        // TASK-030: before the first logged set, "start the next set" (a tap on the clock) starts the first set's
        // window again from the tap.
        // DECISION: the tap restarts the first set's countdown; the clock stays and times the set the user says starts
        // now (since the device report of 2026-11-29 the same holds after a rest: `setFrom`).
        else if !firstSetMark(s, rt).logged { rt.firstSetFrom = date }
        rt.restDeadline = nil
    }

    /// The plate line for a logged total (kg) on this exercise, from the user's own plates in the workout's unit
    /// (kg set in kg, pound set in lb: `plateInventory(_:_:)`) and the exercise's bar (`barMass(_:exercise:)`).
    func plates(kg: Double, exerciseID: String) throws -> PlateCalculator.Row? {
        let ctx = ModelContext(container)
        guard let ex = catalogue[exerciseID]?.movement, let p = try profile(ctx) else { return nil }
        // The profile saves denominations, not counts. Use openGym's six pairs per enabled denomination.
        let inventory = try plateInventory(p, ctx)
        let kind = PlateLoading.resolve(equipment: ex.equipment)
        return PlateCalculator(inventory).row(
            kind: kind, total: .kilograms(kg), base: kind == .pairs ? barMass(p, exercise: ex) : .kilograms(0))
    }

    func trend(exerciseID: String) throws -> [TrainingTrendPoint] {
        let ctx = ModelContext(container)
        let (sessions, history) = try history(ctx, forProgression: false)
        // b29: a body-weight move's 1-rep max is Epley over its effective loads (the workout's nearest weigh-in ± the
        // added load); none of these moves has a strength standard.
        if BodyweightLift.applies(to: catalogue[exerciseID]?.movement) {
            let timeline = try bodyweightTimeline(ctx)
            return sessions.compactMap { s in
                guard let date = s.endedAt, let entry = ordered(s).first(where: { $0.exerciseID == exerciseID }) else { return nil }
                let body = Self.bodyKg(timeline, at: s.startedAt)
                let loads = (entry.sets ?? []).filter {
                    !$0.isWarmup && !$0.isFailed && $0.completedAt != nil && !$0.isFilledFromPlan && $0.reps > 0
                }.map { (effectiveKg($0, exerciseID: exerciseID, bodyKg: body), $0.reps) }.filter { $0.0 > 0 }
                guard !loads.isEmpty else { return nil }
                let estimate = loads.map { $0.1 == 1 ? $0.0 : $0.0 * (1 + Double($0.1) / 30) }.max() ?? 0
                return TrainingTrendPoint(id: s.id, date: date, kg: estimate)
            }
        }
        return try sessions.compactMap { s in
            guard let date = s.endedAt,
                let entry = ordered(s).first(where: { $0.exerciseID == exerciseID })
            else { return nil }
            let local = TrainingHistory(
                unit: unit, workouts: [engineSession(s, withoutFilled: true).record],
                weighIns: history.record["bodyweight"].flatMap { array -> [Mass]? in
                    guard case .array(let rows) = array else { return nil }
                    return rows.compactMap { row in
                        if case .number(let value) = row["w"] { return Mass(value, unit: unit) }
                        return nil
                    }
                } ?? [])
            let best = (entry.sets ?? []).filter {
                !$0.isWarmup && !$0.isFailed && $0.completedAt != nil && !$0.isFilledFromPlan && $0.kg > 0
                    && $0.reps > 0
            }
            guard !best.isEmpty else { return nil }
            if let e = try rules.strength(for: exerciseID, history: local, formula: .epley) {
                return TrainingTrendPoint(id: s.id, date: date, kg: e.estimatedMaximum.kilograms)
            }
            // Unclassified exercises and missing weigh-ins can still show the measured Epley estimate.
            let estimate =
                best.map { $0.reps == 1 ? $0.kg : $0.kg * (1 + Double($0.reps) / 30) }.max() ?? 0
            return TrainingTrendPoint(id: s.id, date: date, kg: estimate)
        }
    }
}
