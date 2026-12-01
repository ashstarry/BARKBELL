// SPDX-License-Identifier: AGPL-3.0-only
// Default prescriptions read openGym starter.js templates (via `StarterPlanner.templates`) at e4a68a94.
import BarkbellData
import CardEngine
import Foundation
import OpenGymCore
import SwiftData

/// TASK-026 item 4: one workout of the current plan (a routine of the weekly rotation), as the library's ADD sheet and
/// the Plan tab's workout page list it.
struct PlanWorkout: Identifiable, Equatable {
    /// The routine's id.
    let id: UUID
    let name: String
    /// The weekdays it trains on in the current rotation (ISO: 1 = Monday … 7 = Sunday), Sunday first.
    let weekdays: [Int]
    /// Its moves in order.
    let moves: [PlanWorkoutMove]
    let cardioMinutes: Int

    func contains(_ exerciseID: String) -> Bool { moves.contains { $0.exerciseID == exerciseID } }
}

/// One move of a plan workout (a routine slot).
struct PlanWorkoutMove: Identifiable, Equatable {
    /// The slot's id.
    let id: UUID
    let exerciseID: String
    let sets: Int
    /// Reps, or seconds when `timed`.
    let amount: Int
    let timed: Bool
    let kg: Double
    /// b34: the superset this move is linked into (nil: none), the rest after each round (0: the profile's), the reset
    /// between its members, and the finisher's drops (0: none).
    var supersetGroup: String? = nil
    var supersetRest = 0
    var supersetGap = 0
    var finisherDrops = 0
}

/// Sets × reps (or × seconds) for a move added from the library.
struct PlanPrescription: Equatable {
    var sets: Int
    /// Reps, or seconds when `timed`.
    var amount: Int
    var timed: Bool
    /// A cardio move: one block whose length the sheet shows in minutes (`amount` stays in seconds).
    var cardio = false
}

/// Why a plan edit was refused.
enum PlanEditRefusal: Error, Equatable {
    case noPlan, unknownWorkout, unknownExercise, unknownMove
    /// The move is already in that workout: a move is never in a workout twice.
    case alreadyThere
}

/// A move taken out of a workout, with everything needed to put it back where it was (Undo).
struct PlanSlotSnapshot: Equatable {
    let routineID: UUID
    let slotID: UUID
    let exerciseID: String
    let position: Int
    let sets: Int
    let reps: Int
    let kg: Double?
    let timed: Bool
    /// b34: the slot's superset and finisher, put back with it.
    var supersetGroup: String? = nil
    var supersetName: String? = nil
    var supersetRest = 0
    var supersetGap = 0
    var finisherDrops = 0
    var finisherPercent = 20
    /// b34: every move's superset group before the removal (slot id → group), so Undo relinks the pair too.
    var groupsBefore: [UUID: String] = [:]
}

/// Editing the plan's workouts from the Plan tab (TASK-026 item 4).
///
/// Every edit changes the routine rows the weekly rotation points at (`TrainingProgramData.rotation`) inside one
/// `CardStore.transaction`, and the programme journal when a slot is timed: the same rows and journal the plan
/// builder, the day ledger and sync use. Because the rotation keeps pointing at the same routines, an edit holds for
/// every week, survives the weekly roll-over (`extendWeek` plants new days from the same routines), and leaves logged
/// workouts alone (a workout copies its moves when it starts; history, records, streaks and rewards never read
/// routines). A new plan from the setup flow builds new routines, so it starts from its own moves again.
extension TrainingStore {
    /// The workouts of the current rotation, ordered by their first weekday (Sunday first).
    func planWorkouts() throws -> [PlanWorkout] {
        let ctx = ModelContext(container)
        guard let user = try profile(ctx) else { return [] }
        let (_, data) = try program(ctx, user.id)
        let routines = try ctx.fetch(FetchDescriptor<Routine>())
        var days: [UUID: [Int]] = [:]
        for (weekday, id) in data.rotation { days[id, default: []].append(weekday) }
        return days.compactMap { id, weekdays -> PlanWorkout? in
            guard let routine = routines.first(where: { $0.id == id }) else { return nil }
            let moves = (routine.exercises ?? []).sorted(by: Self.slotOrder).map { slot in
                PlanWorkoutMove(id: slot.id, exerciseID: slot.exerciseID, sets: slot.targetSets, amount: slot.targetReps,
                                timed: data.timedSlots.contains(slot.id), kg: slot.targetKg ?? 0,
                                supersetGroup: slot.supersetGroup, supersetRest: slot.supersetRestSeconds,
                                supersetGap: slot.supersetGapSeconds, finisherDrops: slot.finisherDrops)
            }
            // Sunday first, as the Plan strip draws the week.
            return PlanWorkout(id: id, name: routine.name, weekdays: weekdays.sorted { $0 % 7 < $1 % 7 }, moves: moves,
                               cardioMinutes: routine.finisherMinutes)
        }
        .sorted { ($0.weekdays.first.map { $0 % 7 } ?? 7, $0.name) < ($1.weekdays.first.map { $0 % 7 } ?? 7, $1.name) }
    }

    /// What the plan builder would prescribe for a move: its line in the first starter template that has it (sets ×
    /// reps, or × seconds for a hold); otherwise the quick builder's 3 × 8.
    // DECISION: a move no template names gets 3 × 8 (the quick builder's default); an isometric one 3 × 30 s; a cardio
    // move one 10-minute block (shown in minutes, stored in seconds like a timed hold).
    func suggestedPrescription(for exerciseID: String) -> PlanPrescription {
        let movement = catalogue[exerciseID]?.movement
        if movement?.category == "cardio" { return PlanPrescription(sets: 1, amount: 600, timed: true, cardio: true) }
        for template in planner.templates {
            for routine in template.routines {
                if let line = routine.entries.first(where: { $0.id == exerciseID }) {
                    return PlanPrescription(sets: line.sets, amount: line.amount, timed: line.mode == "time")
                }
            }
        }
        if movement?.category == "isometric" { return PlanPrescription(sets: 3, amount: 30, timed: true) }
        return PlanPrescription(sets: 3, amount: 8, timed: false)
    }

    /// Adds a move to a workout of the plan, for every week: after its last strength move and before any cardio (a
    /// cardio move goes last). Returns the new slot's id.
    /// - Throws: `PlanEditRefusal` (`.alreadyThere` when the workout already has the move).
    @discardableResult func addMove(_ exerciseID: String, prescription: PlanPrescription, to routineID: UUID) throws -> UUID {
        guard let movement = catalogue[exerciseID]?.movement else { throw PlanEditRefusal.unknownExercise }
        let setup = try existingSetup()
        let id = try cards.transaction { tx -> UUID in
            let (routine, row, stored) = try planRoutine(routineID, tx)
            let slots = (routine.exercises ?? []).sorted(by: Self.slotOrder)
            if slots.contains(where: { $0.exerciseID == exerciseID }) { throw PlanEditRefusal.alreadyThere }
            let isCardio = { (slot: RoutineExercise) in self.catalogue[slot.exerciseID]?.movement.category == "cardio" }
            let index = movement.category == "cardio" ? slots.count : (slots.lastIndex { !isCardio($0) }.map { $0 + 1 } ?? 0)
            for (position, slot) in slots.enumerated() { slot.position = position < index ? position : position + 1 }
            let slot = RoutineExercise()
            slot.position = index
            slot.exerciseID = exerciseID
            slot.targetSets = max(1, prescription.sets)
            slot.targetReps = max(1, prescription.amount)
            slot.targetKg = prescription.timed ? 0 : try firstLoad(movement, setup: setup)
            slot.routine = routine
            tx.context.insert(slot)
            if prescription.timed {
                var data = stored
                data.timedSlots.insert(slot.id)
                try save(data, to: row, in: tx.context)
            }
            return slot.id
        }
        try refresh()
        return id
    }

    /// Takes a move out of a workout of the plan (every week). Returns what Undo needs to put it back.
    @discardableResult func removeMove(_ slotID: UUID, from routineID: UUID) throws -> PlanSlotSnapshot {
        let snapshot = try cards.transaction { tx -> PlanSlotSnapshot in
            let (routine, row, stored) = try planRoutine(routineID, tx)
            let slots = (routine.exercises ?? []).sorted(by: Self.slotOrder)
            guard let index = slots.firstIndex(where: { $0.id == slotID }) else { throw PlanEditRefusal.unknownMove }
            let slot = slots[index]
            let snapshot = PlanSlotSnapshot(
                routineID: routineID, slotID: slot.id, exerciseID: slot.exerciseID, position: index, sets: slot.targetSets,
                reps: slot.targetReps, kg: slot.targetKg, timed: stored.timedSlots.contains(slot.id),
                supersetGroup: slot.supersetGroup, supersetName: slot.supersetName, supersetRest: slot.supersetRestSeconds,
                supersetGap: slot.supersetGapSeconds, finisherDrops: slot.finisherDrops,
                finisherPercent: slot.finisherDropPercent,
                groupsBefore: Dictionary(uniqueKeysWithValues: slots.compactMap { s in s.supersetGroup.map { (s.id, $0) } }))
            tx.context.delete(slot)
            for (position, other) in slots.filter({ $0.id != slotID }).enumerated() { other.position = position }
            // b34: a superset left with one move is no superset (openGym `cleanupSg`).
            let rest = slots.filter { $0.id != slotID }
            let items = rest.map { SupersetGroups.Item(group: $0.supersetGroup, name: $0.supersetName,
                                                       rest: $0.supersetRestSeconds > 0 ? Double($0.supersetRestSeconds) : nil) }
            let clean = SupersetGroups.cleanup(items)
            if clean != items { applyGroups(clean, to: rest) }
            if snapshot.timed {
                var data = stored
                data.timedSlots.remove(slotID)
                try save(data, to: row, in: tx.context)
            }
            return snapshot
        }
        try refresh()
        return snapshot
    }

    /// Undo of `removeMove`: the same move, prescription and place (the slot keeps its id).
    func restoreMove(_ snapshot: PlanSlotSnapshot) throws {
        try cards.transaction { tx in
            let (routine, row, stored) = try planRoutine(snapshot.routineID, tx)
            let slots = (routine.exercises ?? []).sorted(by: Self.slotOrder)
            if slots.contains(where: { $0.id == snapshot.slotID || $0.exerciseID == snapshot.exerciseID }) {
                throw PlanEditRefusal.alreadyThere
            }
            let index = min(max(0, snapshot.position), slots.count)
            for (position, slot) in slots.enumerated() { slot.position = position < index ? position : position + 1 }
            let slot = RoutineExercise()
            slot.id = snapshot.slotID
            slot.position = index
            slot.exerciseID = snapshot.exerciseID
            slot.targetSets = snapshot.sets
            slot.targetReps = snapshot.reps
            slot.targetKg = snapshot.kg
            slot.supersetGroup = snapshot.supersetGroup
            slot.supersetName = snapshot.supersetName
            slot.supersetRestSeconds = snapshot.supersetRest
            slot.supersetGapSeconds = snapshot.supersetGap
            slot.finisherDrops = snapshot.finisherDrops
            slot.finisherDropPercent = snapshot.finisherPercent
            slot.routine = routine
            tx.context.insert(slot)
            for other in slots { if let group = snapshot.groupsBefore[other.id] { other.supersetGroup = group } }
            if snapshot.timed {
                var data = stored
                data.timedSlots.insert(snapshot.slotID)
                try save(data, to: row, in: tx.context)
            }
        }
        try refresh()
    }

    /// Puts a workout's moves in `order` (every slot id once). Returns the order before, for Undo.
    @discardableResult func reorderMoves(in routineID: UUID, to order: [UUID]) throws -> [UUID] {
        let before = try cards.transaction { tx -> [UUID] in
            let (routine, _, _) = try planRoutine(routineID, tx)
            let slots = (routine.exercises ?? []).sorted(by: Self.slotOrder)
            guard Set(order) == Set(slots.map(\.id)), order.count == slots.count else { throw PlanEditRefusal.unknownMove }
            for slot in slots { slot.position = order.firstIndex(of: slot.id) ?? slot.position }
            // b34: a link whose moves no longer sit next to each other goes (openGym `cleanupSg`).
            cleanupPlanGroups(routine)
            return slots.map(\.id)
        }
        try refresh()
        return before
    }

    /// TASK-026 item 5: for each day of the current week that holds a session, why it may not go to each other day
    /// of the week (`DayLedger.moveRefusal`; a day missing from the inner map is a day it may go to). One ledger.
    func moveRefusals(for days: [Date]) throws -> [Date: [Date: SessionMoveRefusal]] {
        guard let ledger = try dayLedger() else { return [:] }
        let started = try startedDays(ModelContext(container))
        var result: [Date: [Date: SessionMoveRefusal]] = [:]
        for from in days {
            var row: [Date: SessionMoveRefusal] = [:]
            for to in days { if let refusal = ledger.moveRefusal(from: from, to: to, started: started) { row[to] = refusal } }
            result[from] = row
        }
        return result
    }

    // MARK: Helpers

    /// A routine of the current rotation, with the programme journal (row and data) in the same transaction.
    private func planRoutine(_ id: UUID, _ tx: CardInventoryTransaction) throws
        -> (Routine, TrainingProgramJournal, TrainingProgramData)
    {
        guard let user = tx.profile else { throw PlanEditRefusal.noPlan }
        let (row, data) = try program(tx.context, user.id)
        guard data.rotation.values.contains(id) || data.nextRotation?.values.contains(id) == true,
              let routine = try tx.context.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })).first
        else { throw PlanEditRefusal.unknownWorkout }
        return (routine, row, data)
    }

    private static func slotOrder(_ a: RoutineExercise, _ b: RoutineExercise) -> Bool {
        a.position == b.position ? a.id.uuidString < b.id.uuidString : a.position < b.position
    }
}
