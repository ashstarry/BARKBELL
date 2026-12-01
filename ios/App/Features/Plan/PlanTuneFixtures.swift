// SPDX-License-Identifier: AGPL-3.0-only
// TASK-019: screen fixtures exist only in Debug and in the admin build (never in the normal Release app).
#if DEBUG || BARKBELL_ADMIN
import BarkbellData
import DesignSystem
import SwiftData
import SwiftUI

/// b34 fixtures `plan.tune.*` (`b34_superset_dropset_v4` C0–C4, R3, PL1c): the sample gym's first workout ("Lower
/// body · Mon, Sat": barbell squat and barbell hip thrust) rebuilt through the real plan edits into the mockup's
/// moves, then the real workout page, its TUNE IT sheet open where the state asks for it.
///
/// SEAM: the moves, the pound unit, the leg extension's 100 lb and the pair's 1:30 rest are fixture data.
struct PlanTuneFixture: View {
    let state: PlanFixture.State
    @Environment(TrainingStore.self) private var store
    @Environment(\.modelContext) private var context
    @State private var page: (routine: UUID, name: String, open: UUID?)?
    @State private var failed = false

    var body: some View {
        if let page {
            PlanWorkoutSheet(routineID: page.routine, fallbackName: page.name, openTune: page.open,
                             openExplainer: state == .tuneC2)
        } else {
            BBColor.background.task {
                do { page = try seed() } catch { failed = true }
            }
            .overlay { if failed { Text(verbatim: "fixture: seeding failed").foregroundStyle(BBColor.red) } }
        }
    }

    private func seed() throws -> (UUID, String, UUID?) {
        guard let workout = try store.planWorkouts().first,
              let squat = workout.moves.first(where: { $0.exerciseID == "3593" }),
              let thrust = workout.moves.first(where: { $0.exerciseID == "1060" }) else { throw PlanEditRefusal.noPlan }
        let id = workout.id
        if let profile = try context.fetch(FetchDescriptor<UserProfile>()).first {
            profile.weightUnit = "lb"
            try context.save()
        }
        try store.refresh()
        if state == .tuneR3 {
            try store.setMoveTargets(slotID: thrust.id, routineID: id, sets: 4, amount: 10)
            try store.setSuperset(slotID: squat.id, routineID: id, linked: true)
            try store.setSupersetRest(slotID: squat.id, routineID: id, seconds: 90)
            return (id, workout.name, nil)
        }
        try store.removeMove(thrust.id, from: id)
        let reps = state == .tuneFinisher ? 8 : 12
        let extensionSlot = try store.addMove("0585", prescription: PlanPrescription(sets: 3, amount: reps, timed: false), to: id)
        try store.addMove("0586", prescription: PlanPrescription(sets: 3, amount: 12, timed: false), to: id)
        switch state {
        case .tuneFinisher:
            let slot = extensionSlot
            if let row = try context.fetch(FetchDescriptor<RoutineExercise>(predicate: #Predicate { $0.id == slot })).first {
                row.targetKg = 100 * 0.453_592_37
                try context.save()
            }
            try store.refresh()
            try store.setFinisher(slotID: extensionSlot, routineID: id, drops: 2, percent: 20)
        case .tuneC2, .tuneC3, .tuneC4:
            try store.setSuperset(slotID: extensionSlot, routineID: id, linked: true)
            try store.setSupersetRest(slotID: extensionSlot, routineID: id, seconds: 90)
        default: break
        }
        let open: UUID? = [.tuneC1, .tuneC2, .tuneC4, .tuneFinisher].contains(state) ? extensionSlot : nil
        return (id, workout.name, open)
    }
}
#endif
