// SPDX-License-Identifier: AGPL-3.0-only
// Uses openGym progression.js at e4a68a94 through OpenGymCore.TrainingRules.
import BarkbellData
import CardEngine
import DesignSystem
import OpenGymCore
import SwiftData
import SwiftUI

private struct NextPrescription {
    let slotID: UUID
    let exercise: CatalogueExercise
    let fromKg: Double
    let toKg: Double
    let unit: MassUnit
}

/// A weight change is a separate choice from taking the workout's earned cards.
struct NextLoadChoice: View {
    let workoutID: UUID
    @Environment(\.modelContext) private var context
    @Environment(\.locale) private var locale
    @Environment(CardStore.self) private var cards
    @State private var offer: NextPrescription?
    @State private var saveFailed = false

    private var decisionKey: String { "barkbell.result.load." + workoutID.uuidString }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let offer {
                let name = offer.exercise.text(locale.language.languageCode?.identifier == "es" ? .spanish : .english).name.sentenceCased(locale)
                let delta = Mass.kilograms(offer.toKg - offer.fromKg).value(in: offer.unit)
                ResultAskCard(model: .init(
                    exercise: name, delta: rewardNumber(delta, locale, decimals: 1) + " " + offer.unit.rawValue,
                    to: rewardNumber(Mass.kilograms(offer.toKg).value(in: offer.unit), locale, decimals: 1),
                    from: rewardNumber(Mass.kilograms(offer.fromKg).value(in: offer.unit), locale, decimals: 1)),
                    accept: { accept(offer) }, keep: resolve)
            }
        }
        .task(id: workoutID) {
            guard !UserDefaults.standard.bool(forKey: decisionKey) else { return }
            offer = try? recommendation()
        }
        .alert("Couldn't save the new target.", isPresented: $saveFailed) { Button("Close") {} }
    }

    private func accept(_ value: NextPrescription) {
        do {
            let writer = ModelContext(context.container)
            writer.autosaveEnabled = false
            let id = value.slotID
            var query = FetchDescriptor<RoutineExercise>(predicate: #Predicate { $0.id == id })
            query.fetchLimit = 1
            if let target = try writer.fetch(query).first, target.targetKg == value.fromKg {
                target.targetKg = value.toKg
                try writer.save()
            }
            resolve()
        } catch { saveFailed = true }
    }

    private func resolve() {
        UserDefaults.standard.set(true, forKey: decisionKey)
        offer = nil
    }

    private func recommendation() throws -> NextPrescription? {
        let id = workoutID
        var query = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })
        query.fetchLimit = 1
        guard let workout = try context.fetch(query).first, let routineID = workout.routineID,
              let end = workout.endedAt, LowSleepDay().choice(on: workout.startedAt) != .trainLighter, workout.completionFraction >= 1,
              !["unwell","automatic","autoSaved","abandoned"].contains(workout.outcome) else { return nil }
        var routineQuery = FetchDescriptor<Routine>(predicate: #Predicate { $0.id == routineID })
        routineQuery.fetchLimit = 1
        guard let routine = try context.fetch(routineQuery).first else { return nil }
        let newer = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.routineID == routineID && $0.startedAt > end })
        guard try context.fetchCount(newer) == 0 else { return nil }
        let unit = try context.fetch(FetchDescriptor<UserProfile>()).first?.weightUnit == "lb" ? MassUnit.lb : .kg
        let rules = try TrainingRules(catalogue: cards.exercises)
        // DECISION: offer the first eligible prescribed lift, in routine order. The athlete opts in once per workout.
        for slot in (routine.exercises ?? []).sorted(by: { $0.position < $1.position }) {
            guard let weight = slot.targetKg, weight > 0, slot.targetSets > 0,
                  let movement = cards.exercises[slot.exerciseID],
                  let entry = workout.entries?.first(where: { $0.exerciseID == slot.exerciseID && $0.position == slot.position })
            else { continue }
            let work = (entry.sets ?? []).filter { !$0.isWarmup }.sorted { $0.position < $1.position }
            guard work.count >= slot.targetSets,
                  // A set filled in from the plan at the finish is never the basis for a weight increase (docs/06 §5.4).
                  work.allSatisfy({ $0.completedAt != nil && !$0.isFailed && !$0.isFilledFromPlan && ($0.rpe ?? 0) < 10
                      && $0.reps >= slot.targetReps })
            else { continue }
            let target = ProgressionTarget(exerciseID: slot.exerciseID, sets: slot.targetSets, reps: slot.targetReps, weight: .kilograms(weight))
            let rows = work.map { WorkoutSetRecord(repetitions: $0.reps, load: .kilograms($0.kg), recordingUnit: unit, completedAt: $0.completedAt) }
            let live = ActiveExerciseEntry(exerciseID: slot.exerciseID, sets: rows, target: target, recordingUnit: unit)
            let session = ActiveExerciseSession(id: workoutID.uuidString, startedAt: workout.startedAt, entries: [live])
            let prescription = try rules.prescription(for: target, history: TrainingHistory(unit: unit, workouts: [session.record]))
            if prescription.kind == .up, let next = prescription.weight.map({ LoadableWeight.kilograms($0.kilograms, for: movement.movement, unit: unit) }), next.isFinite, next > weight {
                return NextPrescription(slotID: slot.id, exercise: movement, fromKg: weight, toKg: next, unit: unit)
            }
        }
        return nil
    }
}

/// `.ask`: the training decision on beat 1 — 2 pt dashed `#3D5200` on `#12160A`, radius 16, padding 14 12 16;
/// the question Barlow 700 18 / 1.15 centred with the lime change; two keys (1.15fr / 1fr, gap 10, 10 below):
/// `.btn` 52 / 20 / radius 13 with a 0 4 drop, and the ghost 52 / 16.
struct ResultAskCard: View {
    struct Model { let exercise: String; let delta: String; let to: String; let from: String }
    let model: Model
    let accept: () -> Void
    let keep: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 10) {
            question
            BBFrColumnsWeighted(weights: [1.15, 1], spacing: 10) {
                Button(action: accept) { Text(verbatim: rewardText("Yes, %@", locale, model.to)) }
                    .buttonStyle(BBActionButtonStyle(height: 52, fontSize: 20, radius: 13, drop: 4, arrow: nil, ring: false))
                    .accessibilityIdentifier("reward.progression.accept")
                Button(action: keep) { Text(verbatim: rewardText("Stay at %@", locale, model.from)) }
                    // DECISION: "Stay at" declines the suggestion, like "Not now": the back click.
                    .buttonStyle(BBButtonStyle(ghost: .init(height: 52, fontSize: 16, radius: 13))).bbKeySound(.back)
                    .accessibilityIdentifier("reward.progression.keep")
            }
        }
        .padding(.top, 14 + 2).padding(.horizontal, 12 + 2).padding(.bottom, 16 + 2)
        .bbBox(16, fill: BBColor.limeWell, border: BBColor.limeLine, width: 2, dash: [6, 6])
    }

    /// "%1$@ goal hit. %2$@ next time?" with %2$@ = "Add %@" in lime (BBParagraph keeps the 1.15 line height).
    private var question: some View {
        let template = rewardText("%1$@ goal hit. %2$@ next time?", locale)
        let lime = rewardText("Add %@", locale, model.delta)
        let parts = template.replacingOccurrences(of: "%1$@", with: model.exercise).components(separatedBy: "%2$@")
        var runs: [BBRun] = []
        for (i, part) in parts.enumerated() {
            runs.append(BBRun(part, .barlow(700), 18, color: BBColor.text))
            if i < parts.count - 1 { runs.append(BBRun(lime, .barlow(700), 18, color: BBColor.lime)) }
        }
        return BBParagraph(runs, lineHeight: 1.15, alignment: .center).frame(maxWidth: .infinity)
    }
}
