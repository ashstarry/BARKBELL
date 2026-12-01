// SPDX-License-Identifier: AGPL-3.0-only
// Adapts openGym starter.js, machine-kinds.js and strength-level.js at e4a68a94.
import BarkbellData
import Foundation
import OpenGymCore
import SwiftData

extension TrainingStore {
    /// The venue key's preset (`TrainingGearGroup.preset`, TASK-029 defaults).
    func chooseVenue(_ venue: String, in setup: inout TrainingSetup) {
        setup.venue = ["gym", "apartment", "home"].contains(venue) ? venue : "gym"
        TrainingGearGroup.apply(venue: setup.venue, to: &setup)
    }

    func guessedSetup(from current: TrainingSetup, remaining: Int) -> TrainingSetup {
        var result = current
        chooseVenue("gym", in: &result)
        result.trainingDays = [1, 3, 5]
        result.cardioPreference = "none"
        result.focusAreas = []
        // Calibrate comes before focus and where-you-train: a skip from those two pages (`remaining` 2 or 1) keeps the
        // body, bodyweight and experience the person already gave; they are not asked again when the setup resumes.
        if remaining > 2 {
            result.experience = "beginner"
            result.addressMode = "neutral"
            result.sex = nil
            result.bodyweightKg = nil
        }
        result.skippedSteps = min(3, max(1, remaining))
        return result
    }

    func existingSetup() throws -> TrainingSetup {
        let ctx = ModelContext(container)
        var s = TrainingSetup()
        guard let p = try profile(ctx) else {
            chooseVenue("gym", in: &s)
            return s
        }
        let (_, pr) = try program(ctx, p.id)
        s.coachID = p.coachID
        s.tier = p.tier
        s.languageCode = p.languageCode
        s.weightUnit = p.weightUnit
        s.goal = pr.goal
        s.addressMode = p.addressMode
        s.venue = p.venue
        s.experience = p.experience
        s.cardioPreference = p.cardioPreference
        s.focusAreas = p.focusAreas
        s.equipment = p.equipment
        s.machineKinds = machineKinds.machines(
            of: EquipmentProfile(id: p.id.uuidString, equipment: p.equipment, machines: p.machineKinds))
        s.trainingDays = p.trainingDays
        s.hasCardioEquipment = p.hasCardioEquipment
        s.pactSigned = p.pactSignedAt != nil
        s.skippedSteps = pr.remaining
        s.sex = try ctx.fetch(FetchDescriptor<BodyCalibration>()).first?.sex
        s.bodyweightKg = try ctx.fetch(
            FetchDescriptor<BodyweightEntry>(sortBy: [SortDescriptor(\.measuredAt, order: .reverse)])
        ).first?.kg
        return s
    }

    func normalized(_ s: TrainingSetup) throws -> (MachineSelection, StarterPlan) {
        let daySet = Set(s.trainingDays)
        guard !daySet.isEmpty, daySet.allSatisfy({ (1...7).contains($0) }) else {
            throw TrainingError.incompleteSetup
        }
        let selection = machineKinds.fields(equipment: s.equipment, machines: s.machineKinds)
        let hasLoaded = selection.equipment.contains {
            !["bench", "adjustable bench", "pull-up bar"].contains($0)
        }
        let template = hasLoaded ? "full-body" : "home-bw"
        guard
            let plan = planner.week(
                equipment: selection.equipment, machines: selection.machines, days: daySet.map { $0 % 7 },
                templateID: template, language: s.languageCode == "es" ? .spanish : .english),
            !plan.routines.isEmpty
        else { throw TrainingError.incompleteSetup }
        return (selection, plan)
    }

    func cardioLength(_ preference: String) -> Int { Self.cardioMinutes(preference) }

    /// Cardio after lifting, per session (TASK-024): "little" 20, "medium" 40, "lot" 60 minutes; "none" (or
    /// anything unknown) 0. The plan, the Plan tab and the Body tab's weekly goal all read this.
    static let cardioOptions = ["none", "little", "medium", "lot"]
    static func cardioMinutes(_ preference: String) -> Int {
        switch preference {
        case "little": 20
        case "medium": 40
        case "lot": 60
        default: 0
        }
    }

    func firstLoad(_ ex: ExerciseMovement, setup: TrainingSetup) throws -> Double {
        switch ex.equipment {
        case "body weight", "band", "resistance band", "rope", "assisted": return 0
        default: break
        }
        let bar = ["barbell", "olympic barbell", "smith machine"].contains(ex.equipment)
        let base = bar ? 20.0 : ex.equipment == "dumbbell" ? 2.5 : 5
        let unit = MassUnit(rawValue: setup.weightUnit) ?? .kg
        func snap(_ raw: Double) -> Double { LoadableWeight.kilograms(raw, for: ex, unit: unit) }
        guard setup.skippedSteps == 0, let mass = setup.bodyweightKg, mass > 0,
            let lift = try rules.standard(for: ex.id) ?? (ex.id == "0314" ? .dbBench : nil)
        else { return snap(base) }
        // DECISION: use half the beginner strength-standard 1RM as an initial working estimate.
        // Experienced athletes may start at 60% or 70%; round down, never above their first logged prescription.
        let ratio =
            try rules.thresholds(for: lift, sex: setup.sex.flatMap(StrengthSex.init(rawValue:))).first
            ?? 0
        let fraction =
            setup.experience == "advanced" ? 0.7 : setup.experience == "intermediate" ? 0.6 : 0.5
        return snap(max(base, mass * ratio * fraction))
    }

    /// TASK-029: barbell lifts that need a squat rack or an incline / decline station: full, front and back squat,
    /// lunge, standing military press, standing calf raise, incline and decline bench press (catalogue ids).
    // DECISION: an apartment gym's barbell is a bench-press station (a barbell on two posts over a flat bench), so
    // in an apartment these lifts are swapped for the nearest move without the barbell (openGym's own substitute
    // search over the rest of the gear; the Smith squat when the Smith is on), and dropped when nothing fits.
    // Barbell pressing on the flat bench, rows, curls, deadlifts and hip thrusts stay.
    static let rackOnly: Set<String> = ["0043", "0042", "3593", "0054", "1162", "1372", "0047", "0033"]

    func buildMoves(_ template: StarterRoutine, _ setup: TrainingSetup) throws -> [TrainingMove] {
        let rackless = setup.venue == "apartment" && setup.equipment.contains("barbell")
        let withoutBar = rackless
            ? machineKinds.fields(equipment: setup.equipment.filter { $0 != "barbell" }, machines: setup.machineKinds) : nil
        var taken = Set(template.ex.map(\.id))
        var moves = try template.ex.compactMap { row -> TrainingMove? in
            guard var ex = catalogue[row.id]?.movement else { return nil }
            if let withoutBar, Self.rackOnly.contains(ex.id) {
                guard let swap = planner.substituteFor(ex, equipment: withoutBar.equipment, taken: taken,
                                                       machines: withoutBar.machines) else { return nil }
                taken.insert(swap.id)
                ex = swap
            }
            return TrainingMove(
                id: ex.id, sets: row.sets, reps: row.sec ?? row.reps ?? 8,
                kg: row.sec == nil ? try firstLoad(ex, setup: setup) : 0, timed: row.sec != nil)
        }
        // Preserve the upstream exercise roster and prescription; bring the chosen emphasis to the front.
        let priority = Set(setup.focusAreas)
        if !priority.isEmpty {
            moves = moves.enumerated().sorted {
                let l = matchesFocus($0.element.id, in: priority)
                let r = matchesFocus($1.element.id, in: priority)
                return l == r ? $0.offset < $1.offset : l
            }.map(\.element)
        }
        return moves
    }

    func matchesFocus(_ id: String, in focus: Set<String>) -> Bool {
        guard let ex = catalogue[id]?.movement else { return false }
        let region = ex.bodyPart.lowercased()
        if focus.contains(region) || focus.contains(ex.target.lowercased()) { return true }
        if focus.contains("lower") || focus.contains("legs") {
            if region.contains("legs") { return true }
        }
        if focus.contains("upper") {
            return ["upper arms", "lower arms", "chest", "back", "shoulders"].contains(region)
        }
        if focus.contains("arms") && region.contains("arms") { return true }
        return focus.contains("core") && region == "waist"
    }

    private func iso(_ date: Date) -> Int { (calendar.component(.weekday, from: date) + 5) % 7 + 1 }
    private func dates() -> [Date] {
        (0..<7).compactMap {
            calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now()))
        }
    }

    func previewWeek(_ setup: TrainingSetup) throws -> [TrainingDay] {
        let (_, plan) = try normalized(setup)
        return try dates().map { date in
            let id = plan.schedule.first { $0.day == iso(date) % 7 }?.routineId
            guard let routine = plan.routines.first(where: { $0.id == id }) else {
                return TrainingDay(date: date, name: "", exercises: [], cardioMinutes: 0, routineID: nil)
            }
            return try TrainingDay(
                date: date, name: routine.name, exercises: buildMoves(routine, setup),
                cardioMinutes: cardioLength(setup.cardioPreference), routineID: UUID(uuidString: routine.id)
            )
        }
    }

    func completeSetup(_ setup: TrainingSetup) throws {
        guard setup.pactSigned, ["mack", "roxie", "rocco", "vera"].contains(setup.coachID),
            ["chill", "drill", "savage"].contains(setup.tier), !setup.trainingDays.isEmpty,
            setup.bodyweightKg.map({ $0.isFinite && $0 > 0 }) ?? true
        else { throw TrainingError.incompleteSetup }
        let ctx = ModelContext(container)
        ctx.autosaveEnabled = false
        let user = try profile(ctx) ?? UserProfile()
        let isNew = user.modelContext == nil
        if isNew { ctx.insert(user) }
        let (row, old) = try program(ctx, user.id)
        var pr = old
        let (fields, plan) = try normalized(setup)
        user.coachID = setup.coachID
        user.tier = setup.tier
        user.languageCode = setup.languageCode == "es" ? "es" : "en-US"
        user.pactSignedAt = user.pactSignedAt ?? now()
        user.setUnits(setup.weightUnit == "lb" ? "lb" : "kg")
        user.focusAreas = setup.focusAreas
        user.venue = setup.venue
        user.experience = setup.experience
        user.addressMode = setup.addressMode
        user.equipment = fields.equipment
        user.machineKinds = fields.machines
        user.hasCardioEquipment = setup.hasCardioEquipment
        let previousDays = user.trainingDays
        user.trainingDays = Array(Set(setup.trainingDays)).sorted()
        if !isNew, let pact = user.pactSignedAt {
            recordNewPlanDays(old: previousDays, new: user.trainingDays, pact: pact, data: &pr)
        }
        user.cardioPreference = setup.cardioPreference
        pr.goal = setup.goal
        pr.remaining = setup.skippedSteps
        pr.skippedAt = setup.skippedSteps > 0 ? pr.skippedAt ?? now() : nil
        let previousSex = try ctx.fetch(FetchDescriptor<BodyCalibration>()).first?.sex
        var calibrationChanged = setup.sex.map { $0 != previousSex } ?? false
        if let sex = setup.sex {
            let calibration = try ctx.fetch(FetchDescriptor<BodyCalibration>()).first ?? BodyCalibration()
            if calibration.modelContext == nil { ctx.insert(calibration) }
            calibration.sex = sex
        }
        if let kg = setup.bodyweightKg {
            let latest = try ctx.fetch(
                FetchDescriptor<BodyweightEntry>(sortBy: [SortDescriptor(\.measuredAt, order: .reverse)])
            ).first
            if latest?.kg != kg {
                calibrationChanged = true
                let weight = BodyweightEntry()
                weight.kg = kg
                weight.measuredAt = now()
                ctx.insert(weight)
            }
        }
        let signature = [
            fields.equipment.sorted().joined(separator: ","),
            fields.machines.sorted().joined(separator: ","),
            user.trainingDays.map(String.init).joined(separator: ","),
            setup.focusAreas.sorted().joined(separator: ","),
            setup.languageCode, setup.venue, setup.cardioPreference, setup.experience, setup.goal,
            String(setup.skippedSteps),
        ].joined(separator: "|")
        if pr.fitSignature != signature || calibrationChanged {
            try fit(plan, setup: setup, in: ctx, state: &pr)
            pr.fitSignature = signature
        }
        try save(pr, to: row, in: ctx)
        try ctx.save()
        try refresh()
        try cards.refresh()
    }

    /// Keep already-started and historical routines intact. Only unstarted calendar slots are rebuilt.
    func fit(
        _ plan: StarterPlan, setup: TrainingSetup, in ctx: ModelContext,
        state: inout TrainingProgramData
    ) throws {
        let start = calendar.startOfDay(for: now())
        // Unstarted rows from today on, including those the day ledger re-labelled (shielded, moved, dropped).
        let future = try ctx.fetch(FetchDescriptor<PlannedWorkout>()).filter {
            $0.day >= start && ["planned", "shielded", "rescheduled", "cancelled"].contains($0.status)
                && $0.workoutID == nil
        }
        for old in future { ctx.delete(old) }
        var map: [String: UUID] = [:]
        for template in plan.routines {
            let r = Routine()
            r.name = template.name
            r.finisherMinutes = cardioLength(setup.cardioPreference)
            ctx.insert(r)
            map[template.id] = r.id
            for (index, move) in try buildMoves(template, setup).enumerated() {
                let slot = RoutineExercise()
                slot.position = index
                slot.exerciseID = move.id
                slot.targetReps = move.reps
                slot.targetSets = move.sets
                slot.targetKg = move.kg
                slot.routine = r
                ctx.insert(slot)
                if move.timed { state.timedSlots.insert(slot.id) }
            }
        }
        state.rotation = Dictionary(
            uniqueKeysWithValues: plan.schedule.compactMap { s in
                map[s.routineId].map { (s.day == 0 ? 7 : s.day, $0) }
            })
        try extendWeek(ctx, data: state)
    }

    /// Older backups contain individual routine/calendar rows, without a recurring programme record.
    /// Infer from those actual rows before creating future occurrences; preserve completed dates and routine identity.
    func restoredProgram(_ ctx: ModelContext, user: UserProfile) throws -> TrainingProgramData {
        let (record, stored) = try program(ctx, user.id)
        guard stored.rotation.isEmpty, user.pactSignedAt != nil, !user.trainingDays.isEmpty else { return stored }
        var result = stored
        let plans = try ctx.fetch(FetchDescriptor<PlannedWorkout>(sortBy: [SortDescriptor(\.day, order: .reverse)]))
        let routines = try ctx.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.name), SortDescriptor(\.id)]))
        let selectable = routines.filter { !($0.exercises ?? []).isEmpty }
        if !selectable.isEmpty {
            for (index, day) in user.trainingDays.sorted().enumerated() where (1...7).contains(day) {
                let actual = plans.first {
                    iso($0.day) == day && $0.routine != nil && !["cancelled", "rescheduled"].contains($0.status)
                }
                result.rotation[day] = actual?.routine?.id ?? selectable[index % selectable.count].id
            }
        } else {
            let setup = try existingSetup()
            let (_, plan) = try normalized(setup)
            try fit(plan, setup: setup, in: ctx, state: &result)
        }
        try save(result, to: record, in: ctx)
        return result
    }

    func extendWeek(_ ctx: ModelContext, data: TrainingProgramData) throws {
        guard !data.rotation.isEmpty else { return }
        let schedule = try ctx.fetch(FetchDescriptor<PlannedWorkout>())
        let routines = try ctx.fetch(FetchDescriptor<Routine>())
        for date in dates() {
            guard !schedule.contains(where: { calendar.isDate($0.day, inSameDayAs: date) }),
                let id = routineID(forTemplateDay: date, data), let routine = routines.first(where: { $0.id == id })
            else { continue }
            let planned = PlannedWorkout()
            planned.day = date
            planned.routine = routine
            ctx.insert(planned)
        }
    }

    func normalizedTarget(_ kg: Double, exerciseID: String, timed: Bool) -> Double {
        guard !timed, let movement = catalogue[exerciseID]?.movement else { return kg }
        return LoadableWeight.kilograms(kg, for: movement, unit: unit)
    }

    func days(_ ctx: ModelContext, program: TrainingProgramData) throws -> [TrainingDay] {
        let planned = try ctx.fetch(FetchDescriptor<PlannedWorkout>(sortBy: [SortDescriptor(\.day)]))
        return dates().map { date in
            let r = planned.first {
                calendar.isDate($0.day, inSameDayAs: date)
                    && !["rescheduled", "cancelled"].contains($0.status)
            }?.routine
            let moves = (r?.exercises ?? []).sorted { $0.position < $1.position }.map { slot in
                let timed = program.timedSlots.contains(slot.id)
                let base = normalizedTarget(slot.targetKg ?? 0, exerciseID: slot.exerciseID, timed: timed)
                let displayed = !timed ? catalogue[slot.exerciseID].map { lowSleep.target(base, for: $0.movement, unit: unit, day: date) } ?? base : base
                var move = TrainingMove(id: slot.exerciseID, sets: slot.targetSets, reps: slot.targetReps, kg: displayed, timed: timed, baselineKg: base)
                // b34: the slot's superset and finisher travel with it into the workout.
                move.superset = slot.supersetGroup
                move.supersetName = slot.supersetName
                move.supersetRest = slot.supersetRestSeconds
                move.supersetGap = slot.supersetGapSeconds
                move.finisherDrops = slot.finisherDrops
                move.finisherPercent = slot.finisherDropPercent
                return move
            }
            return TrainingDay(
                date: date, name: r?.name ?? "", exercises: moves, cardioMinutes: r?.finisherMinutes ?? 0,
                routineID: r?.id)
        }
    }
}
