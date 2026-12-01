// SPDX-License-Identifier: AGPL-3.0-only
// Uses openGym exercise-substitutes.js, active-exercise-swap.js and machine-kinds.js at e4a68a94.
import BarkbellData
import Foundation
import OpenGymCore
import SwiftData

extension TrainingStore {
    func removableMachine(entryID: UUID) -> String? {
        guard let entry = active?.entries.first(where: { $0.id == entryID }),
            let ex = catalogue[entry.exerciseID]?.movement,
            let p = try? profile(ModelContext(container))
        else { return nil }
        return machineKinds.removableKind(ex, in: equipmentProfile(p))
    }

    private func equipmentProfile(_ p: UserProfile) -> EquipmentProfile {
        EquipmentProfile(id: p.id.uuidString, equipment: p.equipment, machines: p.machineKinds)
    }

    private func replacementKit(_ p: UserProfile, _ ex: ExerciseMovement, removing: Bool) throws
        -> MachineSelection?
    {
        guard removing else { return nil }
        let profile = equipmentProfile(p)
        guard let id = machineKinds.removableKind(ex, in: profile),
            let selection = machineKinds.removing(id, from: profile)
        else {
            throw TrainingError.unavailable
        }
        return selection
    }

    func swapChoices(entryID: UUID, removingMachine: Bool = false) throws -> [CatalogueExercise] {
        guard let entry = active?.entries.first(where: { $0.id == entryID }),
            let ex = catalogue[entry.exerciseID]?.movement,
            let user = try profile(ModelContext(container))
        else { throw TrainingError.unknownExercise }
        let selection = try replacementKit(user, ex, removing: removingMachine)
        let equipment = selection?.equipment ?? user.equipment
        let kinds = selection?.machines ?? user.machineKinds
        let pool = catalogue.exercises.map(\.movement).filter {
            planner.equipmentRules.available($0, equipment: equipment, machines: kinds)
        }
        let suggested = substitutes.suggested(pool, for: ex)
        var seen = Set<String>()
        return (suggested + substitutes.related(pool, for: ex)).filter { seen.insert($0.id).inserted }
            .compactMap { catalogue[$0.id] }
    }

    @discardableResult func swap(
        entryID: UUID, to exerciseID: String, removingMachine: Bool = false,
        confirmed: Bool = false
    ) throws -> Bool {
        try change { tx, s, rt in
            let entries = ordered(s)
            guard let idx = entries.firstIndex(where: { $0.id == entryID }), let p = tx.profile,
                let ex = catalogue[entries[idx].exerciseID]?.movement,
                let next = catalogue[exerciseID]?.movement,
                next.id != ex.id, let target = rt.targets[entryID]
            else { throw TrainingError.unknownExercise }
            let revised = try replacementKit(p, ex, removing: removingMachine)
            guard
                planner.equipmentRules.available(
                    next, equipment: revised?.equipment ?? p.equipment,
                    machines: revised?.machines ?? p.machineKinds)
            else {
                throw TrainingError.unavailable
            }
            var engine = engineSession(s)
            let new = ActiveExerciseEntry(exerciseID: exerciseID, sets: [], recordingUnit: unit)
            guard
                let verdict = swapEngine.swap(
                    &engine, index: idx, replacement: new, loggedConfirmed: confirmed, groupDisposition: .keep
                )
            else { throw TrainingError.unavailable }
            if case .needsConfirmation = verdict { return false }
            let (programRow, initialProgram) = try program(tx.context, p.id)
            var pr = initialProgram
            var setup = try existingSetup()
            if let revised {
                p.equipment = revised.equipment
                p.machineKinds = revised.machines
                setup.equipment = revised.equipment
                setup.machineKinds = revised.machines
                let (_, plan) = try normalized(setup)
                try fit(plan, setup: setup, in: tx.context, state: &pr)
                try save(pr, to: programRow, in: tx.context)
            }
            let insertIndex: Int
            let remaining: Int
            let old = entries[idx]
            let carried = (group: old.supersetGroup, name: old.supersetName, rest: old.supersetRestSeconds,
                           gap: old.supersetGapSeconds, drops: old.finisherDrops, percent: old.finisherDropPercent)
            switch verdict {
            case .replaced(let index):
                insertIndex = index
                remaining = target.sets
                rt.targets.removeValue(forKey: entryID)
                tx.context.delete(entries[idx])
            case .inserted(let index):
                insertIndex = index
                let pending = (entries[idx].sets ?? []).filter { $0.completedAt == nil }
                remaining = max(1, pending.filter { !$0.isWarmup && !rt.addedRows.contains($0.id) }.count)
                for row in pending {
                    rt.addedRows.remove(row.id)
                    tx.context.delete(row)
                }
                for entry in entries where entry.position >= index { entry.position += 1 }
            case .needsConfirmation: return false
            }
            let (prior, hist) = try history(tx.context)
            var move = TrainingMove(
                id: exerciseID, sets: remaining, reps: target.reps, kg: try firstLoad(next, setup: setup),
                timed: target.timed)
            // b34: the replacement takes the swapped move's place in its superset and its finisher.
            move.superset = carried.group
            move.supersetName = carried.name
            move.supersetRest = carried.rest
            move.supersetGap = carried.gap
            move.finisherDrops = carried.drops
            move.finisherPercent = carried.percent
            let entry = try addEntry(
                move, index: insertIndex, session: s, rt: &rt, ctx: tx.context, user: p, program: pr,
                history: hist, prior: prior)
            rt.cursor = entry.id
            rt.swappedEntries.insert(entry.id)
            if revised != nil {
                // Re-fit other still-unlogged occurrences in this active session as well as future calendar slots.
                var taken = Set(ordered(s).map(\.exerciseID))
                for other in entries where other.id != entryID {
                    guard let movement = catalogue[other.exerciseID]?.movement,
                        let old = rt.targets[other.id],
                        !(other.sets ?? []).contains(where: { $0.completedAt != nil }),
                        !planner.equipmentRules.available(
                            movement, equipment: p.equipment, machines: p.machineKinds)
                    else { continue }
                    let replacement = planner.substituteFor(
                        movement, equipment: p.equipment, taken: taken, machines: p.machineKinds)
                    let position = other.position
                    tx.context.delete(other)
                    rt.targets.removeValue(forKey: other.id)
                    if let replacement {
                        taken.insert(replacement.id)
                        let move = TrainingMove(
                            id: replacement.id, sets: old.sets, reps: old.reps,
                            kg: try firstLoad(replacement, setup: setup), timed: old.timed)
                        let changed = try addEntry(
                            move, index: position, session: s, rt: &rt, ctx: tx.context, user: p, program: pr,
                            history: hist, prior: prior)
                        rt.swappedEntries.insert(changed.id)
                    }
                }
            }
            return true
        }
    }

    func suggestedMachine(_ profile: UserProfile, moves: [TrainingMove]) -> String {
        let available =
            profile.hasCardioEquipment
            ? ["inclineWalk", "bike", "rower", "stairs", "outdoorWalk", "jumpRope"]
            : ["outdoorWalk", "jumpRope"]
        let used = profile.usedCardioKinds.filter(available.contains)
        if used.count >= 2 { return used[used.count - 2] }
        if let last = used.last { return last }
        if !profile.hasCardioEquipment { return "outdoorWalk" }
        return moves.contains { matchesFocus($0.id, in: ["lower"]) } ? "bike" : "inclineWalk"
    }

    func rememberCardio(_ kind: String) throws {
        try change { tx, _, rt in
            guard let user = tx.profile else { throw TrainingError.noProfile }
            try validateCardio(kind)
            guard !rt.cardioBegan || rt.cardioKind == kind else { throw TrainingError.invalidInput }
            user.usedCardioKinds.removeAll { $0 == kind }
            user.usedCardioKinds.append(kind)
            rt.cardioKind = kind
        }
    }

    private func validateCardio(_ kind: String) throws {
        guard
            [
                "inclineWalk", "bike", "rower", "stairs", "outdoorWalk", "jumpRope", "tabata", "emom",
                "elliptical", "resistance",
            ].contains(kind)
        else {
            throw TrainingError.invalidInput
        }
    }

    func beginCardio(kind: String) throws {
        try validateCardio(kind)
        try change { tx, s, rt in
            guard !rt.cardioDone else { return }
            guard !rt.cardioBegan || rt.cardioKind == kind else { throw TrainingError.invalidInput }
            _ = try cards.frozenDeck(s, in: tx)
            rt.cardioKind = kind
            rt.cardioBegan = true
            if rt.cardioStartedAt == nil {
                rt.cardioStartedAt = now()
                rt.lastActivity = now()
            }
            rt.restDeadline = nil
            rt.setFrom = nil
        }
    }

    /// Persist elapsed active seconds under the settings used during that exact slice.
    func checkpointCardio(
        to end: Date, session: WorkoutSession, state rt: inout TrainingRuntime,
        context: ModelContext, pause: Bool
    ) throws {
        let running = rt.cardioStartedAt
        let elapsed = rt.cardioSeconds + max(0, Int(end.timeIntervalSince(running ?? end)))
        let sinceFlush = elapsed - (rt.cardioPersistedSeconds ?? 0)
        if sinceFlush > 0 {
            let row = BarkbellData.CardioSegment()
            row.position = ((session.segments ?? []).map(\.position).max() ?? -1) + 1
            row.workout = session
            row.kind = rt.cardioKind
            row.durationSeconds = sinceFlush
            row.inclinePercent = rt.cardioIncline
            row.resistance = rt.cardioResistance
            row.speedKPH = rt.cardioSpeedKPH
            if let speed = row.speedKPH { row.distanceMeters = speed * Double(sinceFlush) / 3.6 }
            row.exerciseID =
                [
                    "inclineWalk": "3666", "bike": "3893", "rower": "1161", "stairs": "2311",
                    "elliptical": "2192",
                ][rt.cardioKind]
            if rt.continueNextSegment == true {
                var continuous = rt.continuousSegments ?? []
                continuous.insert(row.id)
                rt.continuousSegments = continuous
            }
            context.insert(row)
            rt.cardioPersistedSeconds = elapsed
        }
        rt.cardioSeconds = elapsed
        if running != nil { rt.cardioStartedAt = pause ? nil : end }
        rt.continueNextSegment = !pause && (rt.cardioPersistedSeconds ?? 0) > 0
    }

    /// A dial change finishes the preceding interval and anchors the new one at the same instant.
    func setCardioDials(speedKPH: Double?, incline: Double?, resistance: Int?, goalSeconds: Int)
        throws
    {
        guard goalSeconds > 0,
            [speedKPH, incline, resistance.map(Double.init)].compactMap({ $0 }).allSatisfy({
                $0.isFinite && $0 >= 0
            })
        else {
            throw TrainingError.invalidInput
        }
        try change { tx, session, rt in
            guard !rt.cardioDone else { return }
            guard
                rt.cardioSpeedKPH != speedKPH || rt.cardioIncline != incline
                    || rt.cardioResistance != resistance || rt.cardioGoalSeconds != goalSeconds
            else { return }
            if rt.cardioStartedAt != nil {
                try checkpointCardio(
                    to: now(), session: session, state: &rt, context: tx.context, pause: false)
            }
            rt.cardioSpeedKPH = speedKPH
            rt.cardioIncline = incline
            rt.cardioResistance = resistance
            rt.cardioGoalSeconds = goalSeconds
        }
    }

    func pauseCardio() throws {
        try change { tx, s, rt in
            if rt.cardioStartedAt != nil {
                try checkpointCardio(to: now(), session: s, state: &rt, context: tx.context, pause: true)
                rt.lastActivity = now()
                try bank(s, &rt, tx: tx)
            }
        }
    }

    func resumeCardio() throws {
        guard let s = active, s.cardioPaused else { return }
        try beginCardio(kind: s.suggestedCardio)
    }

    func finishCardio(
        kind: String, seconds: Int, speedKPH: Double? = nil, incline: Double? = nil,
        resistance: Int? = nil
    ) throws {
        try validateCardio(kind)
        guard seconds > 0,
            [speedKPH, incline, resistance.map(Double.init)].compactMap({ $0 }).allSatisfy({
                $0.isFinite && $0 >= 0
            })
        else {
            throw TrainingError.invalidInput
        }
        try change { tx, s, rt in
            try finishCardio(
                kind: kind, seconds: seconds, speedKPH: speedKPH, incline: incline, resistance: resistance, at: nil,
                tx: tx, session: s, state: &rt)
        }
    }

    /// The body of `finishCardio` inside the caller's transaction, ended at the tap time `at`
    /// (clamped to `min(now, max(start, at))`; nil: now). The watch's "cardio done" uses it (WATCH-002).
    func finishCardio(
        kind: String, seconds: Int, speedKPH: Double?, incline: Double?, resistance: Int?, at tap: Date?,
        tx: CardInventoryTransaction, session s: WorkoutSession, state rt: inout TrainingRuntime
    ) throws {
        guard !rt.cardioDone else { return }
        guard !rt.cardioBegan || rt.cardioKind == kind else { throw TrainingError.invalidInput }
        let end = tap.map { min(now(), max(s.startedAt, $0)) } ?? now()
        _ = try cards.frozenDeck(s, in: tx)
        rt.cardioKind = kind
        if rt.cardioSpeedKPH == nil { rt.cardioSpeedKPH = speedKPH }
        if rt.cardioIncline == nil { rt.cardioIncline = incline }
        if rt.cardioResistance == nil { rt.cardioResistance = resistance }
        if !rt.cardioBegan { rt.cardioSeconds = seconds }
        try checkpointCardio(to: end, session: s, state: &rt, context: tx.context, pause: true)
        guard rt.cardioSeconds > 0 else { throw TrainingError.invalidInput }
        rt.cardioDone = true
        rt.lastActivity = end
        if let user = tx.profile {
            user.usedCardioKinds.removeAll { $0 == kind }
            user.usedCardioKinds.append(kind)
        }
        try bank(s, &rt, tx: tx)
    }
}
