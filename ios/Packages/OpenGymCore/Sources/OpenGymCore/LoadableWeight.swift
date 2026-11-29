// SPDX-License-Identifier: AGPL-3.0-only
// Adapts openGym plates.js and weight-step.js at e4a68a94.
import Foundation

/// Rounds proposed training loads in the athlete's selected unit before storage in kg.
public enum LoadableWeight {
    public static func barbell(_ raw: Double, unit: MassUnit) -> Double {
        let bar = unit == .lb ? 45.0 : 20.0
        let step = unit == .lb ? 5.0 : 2.5
        return bar + max(0, ((raw - bar) / step).rounded()) * step
    }

    public static func kilograms(_ raw: Double, for exercise: ExerciseMovement, unit: MassUnit) -> Double {
        let value = Mass.kilograms(raw).value(in: unit)
        let snapped: Double
        if ["barbell", "olympic barbell"].contains(exercise.equipment) {
            snapped = barbell(value, unit: unit)
        } else {
            let profile = LoadingProfile(record: ["unit": .string(unit.rawValue)])
            let grid = profile.grid(for: exercise)
            switch grid {
            case .step(let increment):
                let step = increment?.value(in: unit) ?? (unit == .lb ? 5 : 2.5)
                snapped = max(value > 0 ? step : 0, (value / step).rounded() * step)
            default:
                snapped = grid.snapDown(Mass(value, unit: unit)).value(in: unit)
            }
        }
        return Mass(snapped, unit: unit).kilograms
    }
}
