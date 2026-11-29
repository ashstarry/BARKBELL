// SPDX-License-Identifier: AGPL-3.0-only
// openGym typo-check.js at e4a68a94.
import Foundation

/// A load and repetition count from a plain row or one side of a split row.
public struct LiftNumbers: Equatable, Sendable {
    /// Recorded or typed external load.
    public let weight: Mass
    /// Reps in the same working set.
    public let repetitions: Double

    /// Preserves the unit in which a working set was logged.
    public init(weight: Mass, repetitions: Double) {
        self.weight = weight
        self.repetitions = repetitions
    }

    /// Reads an existing row, including imported numeric strings and omitted values.
    public init(row: JSONValue, unit: MassUnit) {
        let w = row.cvNum("w")
        let r = row.cvNum("r")
        self.init(weight: Mass(w.isNaN ? 0 : w, unit: unit), repetitions: r.isNaN ? 0 : r)
    }
}

/// An unusual entered number together with the record that triggered a confirmation.
public enum TypoWarning: Equatable, Sendable {
    case weight(typed: Mass, reference: Mass, low: Bool)
    case repetitions(typed: Double, reference: Double, low: Bool)
}

/// Confirms large jumps relative to personal history before the set is logged.
public enum TypoCheck {
    /// Finds independent load and rep bests for an exercise across every entry, including both sides.
    public static func bests(for exerciseID: String, in history: TrainingHistory) -> LiftNumbers {
        var weight = 0.0
        var reps = 0.0
        for workout in history.record.cvRows("workouts") {
            for entry in workout.cvRows("entries") where entry["id"] == .string(exerciseID) {
                for row in entry.cvRows("sets") {
                    let candidates = WorkoutModel.isSideSet(row) ? ["L", "R"].compactMap { row["sides"]?[$0] } : [row]
                    for candidate in candidates {
                        let numbers = LiftNumbers(row: candidate, unit: history.unit)
                        weight = max(weight, numbers.weight.value(in: history.unit))
                        reps = max(reps, numbers.repetitions)
                    }
                }
            }
        }
        return LiftNumbers(weight: Mass(weight, unit: history.unit), repetitions: reps)
    }

    /// Matches the ordinal work set or warm-up from the last entry and selects the requested side.
    public static func previousRow(
        in last: [JSONValue], for rows: [JSONValue], at index: Int,
        side: WorkoutSide? = nil
    ) -> JSONValue? {
        guard rows.indices.contains(index) else { return nil }
        let phase = WorkoutModel.isWarmupRow(rows[index])
        let ordinal = rows.prefix(index).filter { WorkoutModel.isWarmupRow($0) == phase }.count
        let matches = last.filter { WorkoutModel.isWarmupRow($0) == phase }
        guard matches.indices.contains(ordinal) else { return nil }
        let row = matches[ordinal]
        if let side { return WorkoutModel.isSideSet(row) ? row["sides"]?[side.rawValue] : nil }
        return WorkoutModel.isSideSet(row) ? nil : row
    }

    /// Returns weight then rep warnings. Assistance weights are exempt. Gap thresholds follow
    /// the active logger unit even when a historical reference is supplied in the other unit.
    public static func warnings(
        for typed: LiftNumbers, best: LiftNumbers, last: LiftNumbers? = nil,
        assisted: Bool = false
    ) -> [TypoWarning] {
        let unit = typed.weight.unit
        let w = typed.weight.value(in: unit)
        let r = typed.repetitions
        let bw = best.weight.value(in: unit)
        let br = best.repetitions
        let lw = last?.weight.value(in: unit) ?? 0
        let lr = last?.repetitions ?? 0
        let gap = unit == .lb ? 20.0 : 10.0
        var result: [TypoWarning] = []
        if !assisted {
            if bw > 0 && w > 2 * bw && w - bw >= gap {
                result.append(.weight(typed: typed.weight, reference: Mass(bw, unit: unit), low: false))
            } else if lw > 0 && w < lw / 3 && lw - w >= gap {
                result.append(.weight(typed: typed.weight, reference: Mass(lw, unit: unit), low: true))
            }
        }
        if br > 0 && r > 2 * br && r - br >= 10 {
            result.append(.repetitions(typed: r, reference: br, low: false))
        } else if lr > 0 && r < lr / 3 && lr - r >= 5 {
            result.append(.repetitions(typed: r, reference: lr, low: true))
        }
        return result
    }
}
