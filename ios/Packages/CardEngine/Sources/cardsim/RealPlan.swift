import CardEngine
// SPDX-License-Identifier: AGPL-3.0-only
// Uses openGym starter.js, machine-kinds.js, strength-level.js and progression.js at e4a68a94.
import Foundation
import OpenGymCore

struct Lift {
  let move: ExerciseMovement
  let row: WorkoutSet
  let sets: Int
  let kg: Double
}
struct RealRoutine {
  let key: String
  let lifts: [Lift]
  let rows: [WorkoutSet]
}
final class RealPlan {
  let byDay: [Int: RealRoutine]
  let rules: TrainingRules
  private var increases: [String: [Double: Double]] = [:]
  init(profile: Profile) throws {
    let planner = try StarterPlanner()
    rules = try TrainingRules(catalogue: planner.catalogue)
    let kit = planner.equipmentRules.machineKinds.fields(
      equipment: [
        "dumbbell", "bench", "adjustable bench", "barbell", "kettlebell", "cable", "pull-up bar",
        "band",
      ],
      machines: [
        "smith", "leg-press", "hack-squat", "squat-machine", "belt-squat", "hip-thrust",
        "leg-extension", "leg-curl", "calf-raise", "hip-abduction", "glute-machine", "chest-press",
        "pec-deck", "shoulder-press", "lateral-raise", "triceps-machine", "lat-pulldown",
        "seated-row", "t-bar-row", "biceps-curl", "back-extension", "assisted-pullup", "ab-machine",
        "push-sled", "other",
      ])
    var serial = 0
    guard
      let week = planner.week(
        equipment: kit.equipment, machines: kit.machines, days: profile.weekdays.sorted(),
        makeID: {
          serial += 1
          return "routine-\(serial)"
        })
    else { throw ArgumentsError.usage }
    var templates: [String: RealRoutine] = [:]
    for routine in week.routines {
      var lifts: [Lift] = []
      var rows: [WorkoutSet] = []
      for rx in routine.ex {
        guard let m = planner.catalogue[rx.id]?.movement else { throw ArgumentsError.usage }
        var row = WorkoutSet.classified(
          id: m.id, name: m.name, bodyPart: m.bodyPart, equipment: m.equipment,
          machine: m.machineKind != nil)
        row.reps = rx.reps ?? 0
        row.metPlannedTarget = true
        let base =
          ["barbell", "olympic barbell", "smith machine"].contains(m.equipment)
          ? 20.0 : m.equipment == "dumbbell" ? 2.5 : 5.0
        var kg = base
        if let lift = try rules.standard(for: m.id) ?? (m.id == "0314" ? .dbBench : nil) {
          kg = max(
            base,
            Mass.pounds(165).kilograms * (try rules.thresholds(for: lift, sex: .male).first ?? 0)
              * 0.5)
        }
        if rx.sec != nil
          || ["body weight", "band", "resistance band", "rope", "assisted"].contains(m.equipment)
        {
          kg = 0
        } else {
          kg = LoadableWeight.kilograms(kg, for: m, unit: .lb)
        }
        lifts.append(Lift(move: m, row: row, sets: rx.sets, kg: kg))
        rows += Array(repeating: row, count: rx.sets)
      }
      templates[routine.id] = .init(key: routine.id, lifts: lifts, rows: rows)
    }
    byDay = Dictionary(
      uniqueKeysWithValues: week.schedule.map { ($0.day, templates[$0.routineId]!) })
  }

  // The first qualifying lift offer is accepted. Memoize identical OpenGymCore decisions by load and prescription.
  func next(_ lift: Lift, kg: Double) throws -> Double {
    let key = "\(lift.move.id)/\(lift.sets)/\(lift.row.reps)"
    if let n = increases[key]?[kg] { return n }
    let target = ProgressionTarget(
      exerciseID: lift.move.id, sets: lift.sets, reps: lift.row.reps, weight: .kilograms(kg))
    let date = Date(timeIntervalSince1970: 1_704_110_400)
    let row = WorkoutSetRecord(
      repetitions: lift.row.reps, load: .kilograms(kg), recordingUnit: .lb, completedAt: date)
    let entry = ActiveExerciseEntry(
      exerciseID: lift.move.id, sets: Array(repeating: row, count: lift.sets), target: target,
      recordingUnit: .lb)
    let session = ActiveExerciseSession(id: "completed", startedAt: date, entries: [entry])
    let rx = try rules.prescription(
      for: target, history: TrainingHistory(unit: .lb, workouts: [session.record]))
    let value =
      rx.kind == .up
      ? rx.weight.map { LoadableWeight.kilograms($0.kilograms, for: lift.move, unit: .lb) } ?? kg
      : kg
    increases[key, default: [:]][kg] = value
    return value
  }
}
