// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import OpenGymCore
import SwiftData

extension CardStore {
    /// A progress checkpoint can predate the final set. The final persisted log wins for completed work.
    func settlementEvidence(for session: WorkoutSession, in tx: CardInventoryTransaction) throws -> WorkoutSummary {
        let logged = try summary(for: session, in: tx)
        guard var live = tx.journal.liveEvidence[session.id] else { return logged }
        let checkpointMatchesFinalLog = live.sets.count == logged.sets.count && live.completionFraction == logged.completionFraction
        var byExercise = Dictionary(grouping: live.sets, by: \.exerciseID)
        live.sets = logged.sets.map { row in
            guard var earlier = byExercise[row.exerciseID], !earlier.isEmpty else { return row }
            var enriched = earlier.removeFirst()
            byExercise[row.exerciseID] = earlier
            guard enriched.warmup == row.warmup else { return row }
            enriched.weightKg = row.weightKg
            enriched.reps = row.reps
            enriched.rpe = row.rpe
            enriched.personalRecord = row.personalRecord
            enriched.secondsSincePreviousLog = row.secondsSincePreviousLog
            enriched.matchedPrevious = row.matchedPrevious
            return enriched
        }
        live.cardio = logged.cardio.enumerated().map { index, segment in
            guard index < live.cardio.count else { return segment }
            var enriched = live.cardio[index]
            enriched.minutes = segment.minutes
            enriched.inclinePercent = segment.inclinePercent
            return enriched
        }
        if !checkpointMatchesFinalLog {
            live.allPlannedSetsCompleted = logged.allPlannedSetsCompleted ?? live.allPlannedSetsCompleted
        }
        // A partial filtered fraction describes its own checkpoint, not the subsequently completed session.
        if live.completionFraction != logged.completionFraction { live.filteredPackCompletion = nil }
        return live
    }

    /// Evidence from the prescribed and actually completed records. Unmeasured rest and vitals remain unknown.
    func summary(for session: WorkoutSession, in tx: CardInventoryTransaction, through date: Date? = nil) throws -> WorkoutSummary {
        guard let end = session.endedAt ?? date else { throw CardStoreError.unfinishedWorkout }
        var result = WorkoutSummary(start: session.startedAt, end: end, timeZone: calendar.timeZone)
        result.completionFraction = session.completionFraction
        result.unwellExit = session.outcome == "unwell"
        let history = try tx.context.fetch(FetchDescriptor<WorkoutSession>()).filter {
            $0.id != session.id && ($0.endedAt.map { $0 <= session.startedAt } ?? false)
        }.sorted { $0.startedAt > $1.startedAt }
        let routine = try tx.context.fetch(FetchDescriptor<Routine>()).first { $0.id == session.routineID }
        let plan = routine?.exercises ?? []
        result.streakDays = try tx.context.fetch(FetchDescriptor<StreakState>()).first?.currentDays ?? 0
        if let facts = tx.workoutFacts[session.id] { result.apply(facts) }
        let entries = (session.entries ?? []).sorted { $0.position < $1.position }
        result.planContainsNote = entries.contains { !$0.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var timed: [(Date, Int, Int, WorkoutSet)] = []
        // b34 (card #026): a member of a superset of two or more moves today; its sets are superset sets.
        let groups = entries.map(\.supersetGroup)
        let paired = Set(SupersetGroups.units(groups).filter { $0.count > 1 }.flatMap { $0 })
        for (entryIndex, entry) in entries.enumerated() {
            let target = plan.first { $0.exerciseID == entry.exerciseID }
            let previous = history.lazy.compactMap { workout in
                workout.entries?.first { $0.exerciseID == entry.exerciseID }
            }.first?.sets?.filter { !$0.isWarmup && !$0.isFailed && $0.completedAt != nil && !$0.isFilledFromPlan } ?? []
            // DECISION: compare with the previous workout's heaviest completed formal set. Ties use reps.
            // A set filled in from the plan is never a "previous best".
            let bestPrevious = previous.max { a, b in a.kg == b.kg ? a.reps < b.reps : a.kg < b.kg }
            for row in (entry.sets ?? []).sorted(by: { $0.position < $1.position }) {
                guard let timestamp = row.completedAt else { continue }
                var set = taggedSet(entry.exerciseID)
                set.weightKg = row.kg
                set.reps = row.reps
                set.rpe = row.rpe
                set.warmup = row.isWarmup
                set.personalRecord = row.isPR && !row.isWarmup && !row.isFailed
                set.planned = target != nil
                set.metPlannedTarget = target.map { !row.isFailed && row.reps >= $0.targetReps && row.kg >= ($0.targetKg ?? 0) } ?? false
                set.matchedPrevious = !row.isFailed && (bestPrevious.map { row.kg >= $0.kg && row.reps >= $0.reps } ?? false)
                // b34: card #026 counts superset sets (a round = 2 sets); card #036 counts a set with a logged drop,
                // planned or added on the spot. Drops add volume only.
                set.superset = paired.contains(entryIndex) && !row.isWarmup
                let drops = row.drops.filter(\.done)
                set.dropSet = !drops.isEmpty && !row.isWarmup
                if !drops.isEmpty { set.extraVolumeKg = row.dropVolumeKg }
                timed.append((timestamp, entry.position, row.position, set))
            }
        }
        timed.sort {
            if $0.0 != $1.0 { return $0.0 < $1.0 }
            if $0.1 != $1.1 { return $0.1 < $1.1 }
            return $0.2 < $1.2
        }
        for (index, evidence) in timed.enumerated() {
            var set = evidence.3
            if index > 0 { set.secondsSincePreviousLog = evidence.0.timeIntervalSince(timed[index - 1].0) }
            result.sets.append(set)
        }
        if !plan.isEmpty {
            result.allPlannedSetsCompleted = plan.allSatisfy { target in
                result.sets.filter { !$0.warmup && $0.exerciseID == target.exerciseID }.count >= target.targetSets
            }
            let total = plan.reduce(0) { $0 + $1.targetSets }
            if total > 0, (routine?.finisherMinutes ?? 0) == 0 { result.plannedSetFraction = 1 / Double(total) }
        }
        result.cardio = (session.segments ?? []).sorted { $0.position < $1.position }.map(cardioEvidence)
        let cutoff = calendar.date(byAdding: .day, value: -28, to: session.startedAt) ?? session.startedAt
        let similar = history.filter { session.routineID != nil && $0.routineID == session.routineID && $0.startedAt >= cutoff }
        if !similar.isEmpty {
            let volumes = similar.map { workout -> (Double, Double) in
                var total = 0.0, upper = 0.0
                for entry in workout.entries ?? [] {
                    let amount = (entry.sets ?? []).filter { !$0.isWarmup && $0.completedAt != nil }
                        .reduce(0.0) { $0 + $1.kg * Double($1.reps) + $1.dropVolumeKg }
                    total += amount
                    if taggedSet(entry.exerciseID).region == .upper { upper += amount }
                }
                return (total, upper)
            }
            result.averageVolumeKg = volumes.map(\.0).reduce(0,+) / Double(volumes.count)
            result.averageUpperVolumeKg = volumes.map(\.1).reduce(0,+) / Double(volumes.count)
        }
        return result
    }

    private func cardioEvidence(_ row: BarkbellData.CardioSegment) -> CardEngine.CardioSegment {
        var segment = CardEngine.CardioSegment(minutes: Double(max(0, row.durationSeconds)) / 60.0)
        let key = row.kind.lowercased()
        let name = row.exerciseID.flatMap { exercises[$0]?.movement.name.lowercased() } ?? key
        if key.contains("incline") || name.contains("treadmill") { segment.kind = .treadmill }
        else if name.contains("stair") || name.contains("stepmill") { segment.kind = .stairs }
        else if name.contains("row") { segment.kind = .rower }
        else if name.contains("rope") { segment.kind = .rope }
        else if name.contains("air bike") || name.contains("assault bike") || key == "airbike" { segment.kind = .airBike }
        segment.inclinePercent = row.inclinePercent ?? 0
        segment.intervals = key.contains("interval") || key.contains("tabata")
        return segment
    }

    private func taggedSet(_ id: String) -> WorkoutSet {
        var set = WorkoutSet(exerciseID: id)
        guard let movement = exercises[id]?.movement else { return set }
        let name = movement.name.lowercased().replacingOccurrences(of: "-", with: " ")
        switch movement.bodyPart.lowercased() {
        case "upper legs", "lower legs", "hips", "thighs": set.region = .lower
        case "upper arms", "lower arms", "chest", "shoulders", "back", "forearms", "upper back": set.region = .upper
        case "waist", "core", "abdominals": set.region = .core
        default: break
        }
        switch movement.equipment.lowercased() {
        case "barbell", "olympic barbell", "ez barbell", "trap bar": set.equipment = .barbell
        case "dumbbell": set.equipment = .dumbbell
        case "cable": set.equipment = .cable
        case "body weight": set.equipment = .bodyweight
        default: if movement.machineKind != nil { set.equipment = .fixedMachine }
        }
        if name.contains("squat") { set.movements.insert(.squat) }
        if name.contains("split squat") || name.contains("lunge") { set.movements.insert(.splitSquatOrLunge) }
        if name.contains("hip thrust") { set.movements.insert(.hipThrust) }
        if name.contains("deadlift") { set.movements.insert(.deadlift) }
        if name.contains("bench press") || name.contains("chest press") { set.movements.insert(.benchOrChestPress) }
        if name.contains("row") || name.contains("pulldown") || name.contains("pull up") || name.contains("chin up") {
            set.movements.formUnion([.backRowPulldownPullup, .pulling])
        }
        if name.contains("shoulder press") || name.contains("overhead press") || name.contains("military press") || name.contains("lateral raise") {
            set.movements.insert(.shoulderPressOrLateralRaise)
        }
        if set.region == .upper && (name.contains("curl") || name.contains("pushdown")) { set.movements.insert(.curlOrPushdown) }
        if name.contains("pull up") || name.contains("chin up") || name.contains("dip") || name.contains("push up") {
            set.movements.insert(.pullupDipPushup)
        }
        if name.contains("face pull") || name.contains("reverse fly") { set.movements.insert(.facePullOrReverseFly) }
        if name.contains("calf raise") { set.movements.insert(.calfRaise) }
        return set
    }

    func representativeWorkout(for preset: CardDeckPreset? = nil) throws -> WorkoutSummary {
        let tx = try CardInventoryTransaction(container: container, catalog: catalog, seed: 0, calendar: calendar)
        return try representativeWorkout(in: tx, for: preset)
    }

    func representativeWorkout(in tx: CardInventoryTransaction, for preset: CardDeckPreset?) throws -> WorkoutSummary {
        let date = now()
        let upcoming = try tx.context.fetch(FetchDescriptor<PlannedWorkout>(sortBy: [SortDescriptor(\.day)]))
            .filter { $0.status == "planned" && $0.day >= calendar.startOfDay(for: date) }
        var result = WorkoutSummary(start: date, end: date.addingTimeInterval(45 * 60), timeZone: calendar.timeZone)
        result.completionFraction = 1
        result.streakDays = try tx.context.fetch(FetchDescriptor<StreakState>()).first?.currentDays ?? 0
        let routine = upcoming.compactMap(\.routine).first { routine in
            guard let preset else { return true }
            guard preset != .cardio else { return false }
            let region: Region = preset == .leg ? .lower : .upper
            return (routine.exercises ?? []).contains { taggedSet($0.exerciseID).region == region }
        }
        if let routine {
            for target in (routine.exercises ?? []).sorted(by: { $0.position < $1.position }) {
                var set = taggedSet(target.exerciseID)
                set.weightKg = target.targetKg ?? 0; set.reps = target.targetReps; set.metPlannedTarget = true
                result.sets += Array(repeating: set, count: max(0, target.targetSets))
            }
            if routine.finisherMinutes > 0 { result.cardio = [CardEngine.CardioSegment(minutes: Double(routine.finisherMinutes))] }
        } else if preset == .cardio {
            var cardio = CardEngine.CardioSegment(minutes: 20)
            cardio.kind = .treadmill; cardio.inclinePercent = 10
            result.cardio = [cardio]
        } else {
            // DECISION: when there is no upcoming prescription, use a neutral six-set plan in the selected region.
            for id in preset == .upper ? ["0025", "0861"] : ["3593", "0085"] {
                var set = taggedSet(id); set.reps = 8; set.metPlannedTarget = true
                result.sets += Array(repeating: set, count: 3)
            }
        }
        return result
    }

    #if DEBUG
    /// Debug-only tracked sample. Logs a real session and pays it through the same atomic settlement routine.
    func makeSampleWorkout() throws -> UUID {
        try transaction { tx in
            guard tx.profile != nil else { throw CardStoreError.missingProfile }
            let sample = WorkoutSession()
            sample.name = "Sample workout"
            let end = now()
            sample.endedAt = end; sample.startedAt = end.addingTimeInterval(-45 * 60)
            sample.completionFraction = 1; sample.outcome = "completed"
            let routine = try tx.context.fetch(FetchDescriptor<PlannedWorkout>(sortBy: [SortDescriptor(\.day)]))
                .first { $0.status == "planned" && $0.day >= calendar.startOfDay(for: end) }?.routine
            sample.routineID = routine?.id
            tx.context.insert(sample)
            let plan = (routine?.exercises ?? []).sorted { $0.position < $1.position }
            let moves = plan.isEmpty ? ["3593", "0085"] : plan.map(\.exerciseID)
            var timestamp = sample.startedAt
            for (index, id) in moves.enumerated() {
                let entry = ExerciseEntry()
                entry.position = index; entry.exerciseID = id; entry.workout = sample
                tx.context.insert(entry)
                let target = plan.isEmpty ? nil : plan[index]
                for number in 0..<max(3, target?.targetSets ?? 3) {
                    let row = SetEntry()
                    timestamp.addTimeInterval(100)
                    row.position = number; row.completedAt = timestamp
                    row.reps = target?.targetReps ?? 8; row.kg = target?.targetKg ?? 40
                    row.rpe = 8; row.isPR = index == 0 && number == 2; row.exercise = entry
                    tx.context.insert(row)
                }
            }
            let segment = BarkbellData.CardioSegment()
            segment.workout = sample; segment.durationSeconds = 600; segment.kind = "inclineWalk"; segment.inclinePercent = 10
            tx.context.insert(segment)
            _ = try settle(sample, in: tx, sample: true)
            return sample.id
        }
    }
    #endif
}

extension WorkoutSummary {
    /// Copy the training facts into the evidence.
    mutating func apply(_ facts: CardWorkoutFacts) {
        lastPlannedWorkoutOfPerfectWeek = facts.perfectWeekEnd
        headphonesEnabledThroughout = facts.headphones
        sharedPlanThisMonth = facts.sharedPlanThisMonth
    }
}
