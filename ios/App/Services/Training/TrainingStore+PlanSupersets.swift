// SPDX-License-Identifier: AGPL-3.0-only
// Adapts openGym history.js (pairAdjacent, unpairSuperset, cleanupSg), superset-meta.js and the drop-set intensifier
// (`{ type: 'dropset', on: 'last', count, pct }`) at e4a68a94 to the plan's TUNE IT sheet (b34, `docs/02` §5.57).
import BarkbellData
import CardEngine
import Foundation
import OpenGymCore
import SwiftData

/// Everything a move's TUNE IT sheet shows and changes (b34): sets × reps, the optional finisher (drop set on the last
/// set) and the optional pair (superset with the next move), with the pair's risk and a safer partner.
struct PlanMoveTuning: Equatable {
    let slotID: UUID
    let routineID: UUID
    let exerciseID: String
    var sets: Int
    /// Reps, or seconds when `timed`.
    var amount: Int
    let timed: Bool
    let cardio: Bool
    /// The finisher: drops after the last set (0: off) and how much lighter each is.
    var finisherDrops: Int
    var finisherPercent: Int
    /// The planned load and the drops below it (kilograms), for "100 → 80 → 65 lb".
    let mainKg: Double
    let dropKg: [Double]
    /// The move after this one (the pair's partner), nil for the last move or a cardio move on either side.
    let nextExerciseID: String?
    /// Linked with the next move.
    var paired: Bool
    /// The rest after each round in seconds (the pair's own, else the profile's rest).
    var restSeconds: Int
    /// The pair keeps its own rest (false: it follows the profile's rest).
    var ownRest: Bool
    /// The reset between the two moves, seconds (0: none).
    var gapSeconds: Int
    /// Why the pair (this move with the next) is risky, nil for a calm pair.
    let risk: SupersetRisk?
    /// A safer partner for this move (SWAP IN replaces the next move with it), nil when none fits.
    let saferExerciseID: String?
    /// The superset explainer was shown once already (it then opens only from the (i)).
    let explained: Bool
}

extension TrainingStore {
    /// The rest choices the pair's dashed time steps through on a tap (seconds).
    static let supersetRestChoices = [45, 60, 75, 90, 120, 150, 180]
    /// The reset choices of a risky pair (seconds; 0 = none).
    static let supersetGapChoices = [30, 15, 0, 45, 60]

    /// The TUNE IT sheet's model for one move of a plan workout.
    func planMoveTuning(slotID: UUID, routineID: UUID) throws -> PlanMoveTuning {
        let ctx = ModelContext(container)
        guard let user = try profile(ctx) else { throw PlanEditRefusal.noPlan }
        let (_, data) = try program(ctx, user.id)
        guard let routine = try ctx.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.id == routineID })).first
        else { throw PlanEditRefusal.unknownWorkout }
        let slots = (routine.exercises ?? []).sorted(by: Self.planSlotOrder)
        guard let index = slots.firstIndex(where: { $0.id == slotID }) else { throw PlanEditRefusal.unknownMove }
        let slot = slots[index]
        let movement = catalogue[slot.exerciseID]?.movement
        let cardio = movement?.category == "cardio"
        let timed = data.timedSlots.contains(slot.id)
        let next = index + 1 < slots.count ? slots[index + 1] : nil
        let nextMovement = next.flatMap { catalogue[$0.exerciseID]?.movement }
        let partnerOK = next != nil && !cardio && nextMovement?.category != "cardio"
        let paired = partnerOK && slot.supersetGroup != nil && slot.supersetGroup == next?.supersetGroup
        let risk = partnerOK ? movement.flatMap { a in nextMovement.flatMap { SupersetRisk.assess(a, $0) } } : nil
        let base = normalizedTarget(slot.targetKg ?? 0, exerciseID: slot.exerciseID, timed: timed)
        let drops = plannedDrops(kg: base, reps: slot.targetReps, count: max(1, slot.finisherDrops),
                                 percent: slot.finisherDropPercent).map(\.kg)
        let profileRest = user.restSeconds
        return PlanMoveTuning(
            slotID: slot.id, routineID: routineID, exerciseID: slot.exerciseID, sets: slot.targetSets,
            amount: slot.targetReps, timed: timed, cardio: cardio, finisherDrops: slot.finisherDrops,
            finisherPercent: slot.finisherDropPercent, mainKg: base,
            dropKg: Array(drops.prefix(max(1, slot.finisherDrops))),
            nextExerciseID: partnerOK ? next?.exerciseID : nil, paired: paired,
            restSeconds: slot.supersetRestSeconds > 0 ? slot.supersetRestSeconds : profileRest,
            ownRest: slot.supersetRestSeconds > 0, gapSeconds: slot.supersetGapSeconds, risk: risk,
            saferExerciseID: risk == nil ? nil : saferPartner(for: slot, in: slots, user: user),
            explained: data.supersetExplained == true)
    }

    /// Sets and reps (or seconds) of a plan move, for every week.
    func setMoveTargets(slotID: UUID, routineID: UUID, sets: Int, amount: Int) throws {
        try planSlotEdit(slotID, routineID) { slot, _, _ in
            slot.targetSets = min(10, max(1, sets))
            slot.targetReps = max(1, amount)
        }
    }

    /// The finisher of a plan move: `drops` (0: off, at most `dropLimit`) after its last set, each `percent` lighter.
    func setFinisher(slotID: UUID, routineID: UUID, drops: Int, percent: Int) throws {
        try planSlotEdit(slotID, routineID) { slot, _, _ in
            slot.finisherDrops = min(Self.dropLimit, max(0, drops))
            slot.finisherDropPercent = min(50, max(5, percent))
        }
    }

    /// Links (or unlinks) a plan move with the move after it (openGym `pairAdjacent` / unpair). Linking a risky pair
    /// keeps 0:30 between them; the rest after each round follows the profile's. Returns true when this was the first
    /// superset the user ever linked (the explainer opens under the switch); remembers the user has used supersets.
    @discardableResult func setSuperset(slotID: UUID, routineID: UUID, linked: Bool) throws -> Bool {
        var first = false
        try planSlotEdit(slotID, routineID) { slot, slots, data in
            guard let index = slots.firstIndex(where: { $0.id == slotID }), index + 1 < slots.count else {
                throw PlanEditRefusal.unknownMove
            }
            var items = slots.map {
                SupersetGroups.Item(group: $0.supersetGroup, name: $0.supersetName,
                                    rest: $0.supersetRestSeconds > 0 ? Double($0.supersetRestSeconds) : nil)
            }
            if linked {
                items = try SupersetGroups.pairAdjacent(items, index, index + 1,
                                                        group: slots[index].supersetGroup ?? slots[index + 1].supersetGroup
                                                            ?? "sg-" + slotID.uuidString.prefix(8).lowercased())
                if let a = self.catalogue[slots[index].exerciseID]?.movement,
                   let b = self.catalogue[slots[index + 1].exerciseID]?.movement, SupersetRisk.assess(a, b) != nil,
                   slots[index].supersetGapSeconds == 0 {
                    slots[index].supersetGapSeconds = SupersetRisk.defaultGapSeconds
                    slots[index + 1].supersetGapSeconds = SupersetRisk.defaultGapSeconds
                }
                first = data.supersetExplained != true
                data.usedSupersets = true
                data.supersetExplained = true
            } else if let group = items[index].group, items[index + 1].group == group {
                // Split at this joint: the moves after it get a group of their own (or none when alone).
                let tail = Array((index + 1)..<items.count).prefix { items[$0].group == group }
                let id = group + "-" + String(index + 1)
                for i in tail { items[i].group = tail.count > 1 ? id : nil }
                items = SupersetGroups.cleanup(items)
            }
            self.applyGroups(items, to: slots)
        }
        return first
    }

    /// The rest after each round of the pair holding `slotID` (seconds; 0 = the profile's rest).
    func setSupersetRest(slotID: UUID, routineID: UUID, seconds: Int) throws {
        try planSlotEdit(slotID, routineID) { slot, slots, _ in
            guard let group = slot.supersetGroup else { return }
            for other in slots where other.supersetGroup == group { other.supersetRestSeconds = max(0, seconds) }
        }
    }

    /// The reset between the pair's moves (seconds; 0 = straight on).
    func setSupersetGap(slotID: UUID, routineID: UUID, seconds: Int) throws {
        try planSlotEdit(slotID, routineID) { slot, slots, _ in
            guard let group = slot.supersetGroup else { return }
            for other in slots where other.supersetGroup == group { other.supersetGapSeconds = max(0, seconds) }
        }
    }

    /// SWAP IN: the move after `slotID` (its risky partner) becomes `exerciseID`, keeping its place, sets, reps and
    /// the link; the reset goes back to none (a calm pair).
    func swapInPartner(slotID: UUID, routineID: UUID, exerciseID: String) throws {
        guard let movement = catalogue[exerciseID]?.movement else { throw PlanEditRefusal.unknownExercise }
        let setup = try existingSetup()
        try planSlotEdit(slotID, routineID) { slot, slots, _ in
            guard let index = slots.firstIndex(where: { $0.id == slotID }), index + 1 < slots.count else {
                throw PlanEditRefusal.unknownMove
            }
            if slots.contains(where: { $0.exerciseID == exerciseID }) { throw PlanEditRefusal.alreadyThere }
            let partner = slots[index + 1]
            partner.exerciseID = exerciseID
            partner.targetKg = try self.firstLoad(movement, setup: setup)
            if let a = self.catalogue[slot.exerciseID]?.movement, SupersetRisk.assess(a, movement) == nil,
               let group = slot.supersetGroup {
                for other in slots where other.supersetGroup == group { other.supersetGapSeconds = 0 }
            }
        }
    }

    /// A calm partner for `slot`: a move the user's gym has, not in the workout, not a heavy barbell lift, not risky
    /// with `slot`; another body part first, then machines and cables, then the roster's order.
    // DECISION: the safer partner is the best-scoring roster move (another body part +4, machine or cable +2, a back /
    // lats pull +1 each beside a non-back move); ties keep the roster's order.
    func saferPartner(for slot: RoutineExercise, in slots: [RoutineExercise], user: UserProfile) -> String? {
        guard let a = catalogue[slot.exerciseID]?.movement else { return nil }
        let taken = Set(slots.map(\.exerciseID))
        var best: (score: Int, id: String)?
        for option in catalogue.exercises {
            let m = option.movement
            guard !taken.contains(m.id), m.category == "strength", !SupersetRisk.heavy(m),
                  SupersetRisk.assess(a, m) == nil,
                  planner.equipmentRules.available(m, equipment: user.equipment, machines: user.machineKinds)
            else { continue }
            var score = m.bodyPart != a.bodyPart ? 4 : 0
            if ["cable", "leverage machine"].contains(m.equipment) { score += 2 }
            // Opposites first: a back (pull) move beside anything that is not a back move, as the mockup's
            // "Squat + Lat pulldown".
            if m.bodyPart == "back" && a.bodyPart != "back" { score += 1 }
            if m.target == "lats" && a.bodyPart != "back" { score += 1 }
            if best == nil || score > best!.score { best = (score, m.id) }
        }
        return best?.id
    }

    /// Superset badges, rounds and risks of a plan workout's moves, in order (for the list's chain joint).
    func planSupersets(_ moves: [PlanWorkoutMove]) -> [SupersetBadge?] {
        supersetBadges(ids: moves.map(\.exerciseID), groups: moves.map(\.supersetGroup))
    }

    /// b34: the coach may invite a drop set now: only a user who has logged a drop before, at most once a week.
    func dropInviteDue() -> Bool {
        guard let data = try? programData(), data.usedDropSets == true else { return false }
        guard let last = data.dropInviteAt else { return true }
        return now().timeIntervalSince(last) >= 7 * 86_400
    }

    /// b34: the coach just invited a drop set (the weekly limit counts from now).
    func noteDropInvite() throws {
        try cards.transaction { tx in
            guard let user = tx.profile else { return }
            let (row, stored) = try program(tx.context, user.id)
            var data = stored
            data.dropInviteAt = now()
            try save(data, to: row, in: tx.context)
        }
    }

    /// The programme journal as stored (the opt-in flags live there).
    func programData() throws -> TrainingProgramData {
        let ctx = ModelContext(container)
        guard let user = try profile(ctx) else { return TrainingProgramData() }
        return try program(ctx, user.id).1
    }

    // MARK: Helpers

    /// Writes groups (and their names and rests, openGym `syncSupersetMeta`) back onto the slots, in order.
    func applyGroups(_ items: [SupersetGroups.Item], to slots: [RoutineExercise]) {
        for (slot, item) in zip(slots, items) {
            slot.supersetGroup = item.group
            slot.supersetName = item.name
            slot.supersetRestSeconds = item.rest.map { Int($0) } ?? (item.group == nil ? 0 : slot.supersetRestSeconds)
            if item.group == nil { slot.supersetGapSeconds = 0 }
        }
    }

    /// After a move was removed or the moves reordered: links without a neighbour go (openGym `cleanupSg`).
    func cleanupPlanGroups(_ routine: Routine) {
        let slots = (routine.exercises ?? []).sorted(by: Self.planSlotOrder)
        let items = slots.map {
            SupersetGroups.Item(group: $0.supersetGroup, name: $0.supersetName,
                                rest: $0.supersetRestSeconds > 0 ? Double($0.supersetRestSeconds) : nil)
        }
        let clean = SupersetGroups.cleanup(items)
        if clean != items { applyGroups(clean, to: slots) }
    }

    private func planSlotEdit(
        _ slotID: UUID, _ routineID: UUID,
        _ edit: @escaping (RoutineExercise, [RoutineExercise], inout TrainingProgramData) throws -> Void
    ) throws {
        try cards.transaction { tx in
            guard let user = tx.profile else { throw PlanEditRefusal.noPlan }
            let (row, stored) = try program(tx.context, user.id)
            guard stored.rotation.values.contains(routineID) || stored.nextRotation?.values.contains(routineID) == true,
                  let routine = try tx.context.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.id == routineID })).first
            else { throw PlanEditRefusal.unknownWorkout }
            let slots = (routine.exercises ?? []).sorted(by: Self.planSlotOrder)
            guard let slot = slots.first(where: { $0.id == slotID }) else { throw PlanEditRefusal.unknownMove }
            var data = stored
            try edit(slot, slots, &data)
            if data != stored { try save(data, to: row, in: tx.context) }
        }
        try refresh()
    }

    static func planSlotOrder(_ a: RoutineExercise, _ b: RoutineExercise) -> Bool {
        a.position == b.position ? a.id.uuidString < b.id.uuidString : a.position < b.position
    }
}
