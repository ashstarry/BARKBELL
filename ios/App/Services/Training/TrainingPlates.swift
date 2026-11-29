// SPDX-License-Identifier: AGPL-3.0-only
// Uses openGym plates.js / bar.js / weight-step.js at e4a68a94 through OpenGymCore (PlateInventory, PlateLoading,
// BarSettings, LoadingProfile); the "next loadable weight" search over the user's own rack is BARKBELL's.
import BarkbellData
import Foundation
import OpenGymCore
import SwiftData

/// The user's plate sets and the weights they can load (FIXLIST-001 items 4 and 5).
///
/// The kilogram set lives on `UserProfile.plateSizesKg` (as before). The pound set lives in the programme journal
/// (`TrainingProgramData.plateSizesLb`, optional): nil — every journal saved before this change — reads as the
/// standard pound rack 45 · 35 · 25 · 10 · 5 · 2.5, which is exactly what the calculator used for pounds before.
// DECISION: the pound set is stored in the programme journal, not as a new `UserProfile` field: a new profile field
// would need schema V7 with a frozen copy of `UserProfile` in all six earlier schemas, for one small optional list
// (the lead's rule: prefer the existing journals for small optional state). It is backed up and synced with the
// journal, one per profile, like the kg set's profile.
extension TrainingStore {
    /// The pound plates a new user has (denominations, heaviest first).
    static let defaultPoundPlates: [Double] = [45, 35, 25, 10, 5, 2.5]
    /// The kilogram plates a new user has (`UserProfile.plateSizesKg`'s default).
    static let defaultKilogramPlates: [Double] = [20, 15, 10, 5, 2.5, 1.25]
    /// Pairs assumed per enabled denomination (the profile saves denominations, not counts; openGym's six pairs).
    static let pairsPerPlate = 6

    /// The user's pound plate denominations, heaviest first (the default rack when never changed).
    func poundPlateSizes() throws -> [Double] {
        let ctx = ModelContext(container)
        guard let user = try profile(ctx) else { return Self.defaultPoundPlates }
        return try program(ctx, user.id).1.plateSizesLb ?? Self.defaultPoundPlates
    }

    /// Store the user's pound plate denominations (the Settings plate picker in lb). Sizes are kept heaviest first,
    /// without duplicates; an empty set means "bar only". Throws `TrainingError.invalidInput` for a size openGym's
    /// rack editor would refuse (not positive, 100 or more, or not a multiple of 0.25) and `.noProfile` before setup.
    func setPoundPlateSizes(_ sizes: [Double]) throws {
        guard sizes.allSatisfy({ $0.isFinite && PlateInventory.accepts(.pounds($0)) }) else {
            throw TrainingError.invalidInput
        }
        let clean = Array(Set(sizes)).sorted(by: >)
        try cards.transaction { tx in
            guard let user = tx.profile else { throw TrainingError.noProfile }
            let (row, stored) = try program(tx.context, user.id)
            var data = stored
            guard data.plateSizesLb ?? Self.defaultPoundPlates != clean else { return }
            data.plateSizesLb = clean
            try save(data, to: row, in: tx.context)
        }
    }

    /// The rack the plate calculator and the loadable-weight search use, in the workout's display unit: the user's
    /// kilogram set in kg, the user's pound set in lb, six pairs of each.
    func plateInventory(_ profile: UserProfile, _ ctx: ModelContext) throws -> PlateInventory {
        let unit: MassUnit = profile.weightUnit == "lb" ? .lb : .kg
        let sizes = unit == .lb ? try program(ctx, profile.id).1.plateSizesLb ?? Self.defaultPoundPlates : profile.plateSizesKg
        var rack: [String: JSONValue] = [unit == .lb ? "2.5" : "1.25": .number(0)]
        for weight in sizes where weight.isFinite && weight > 0 {
            rack[String(weight)] = .number(Double(Self.pairsPerPlate))
        }
        return PlateInventory(unit, lists: [unit.rawValue: rack])
    }

    /// The empty bar of a plate-loaded exercise. The user's own bar weight (`UserProfile.barKg`; 20 = "the standard
    /// bar of the unit") applies to a standard barbell only (`barbell`, `olympic barbell`). EZ, trap and Smith bars
    /// keep their own standard weight (openGym `BarSettings.standard`), whatever the Settings bar says.
    func barMass(_ profile: UserProfile, exercise: ExerciseMovement) -> Mass {
        let unit: MassUnit = profile.weightUnit == "lb" ? .lb : .kg
        if Self.standardBars.contains(exercise.equipment), profile.barKg != 20 { return .kilograms(profile.barKg) }
        return BarSettings(unit: unit).weight(for: exercise.id, equipment: exercise.equipment) ?? .kilograms(profile.barKg)
    }

    /// Equipment that takes the Settings bar weight.
    static let standardBars: Set<String> = ["barbell", "olympic barbell"]

    /// The next weight heavier (`up`) or lighter than `kg` that this exercise can actually be loaded to, in kg:
    /// for a plate-loaded exercise (bars, sleds, weighted) the bar or sled plus plates from the user's own set (six
    /// pairs of each; pairs split over both sides of a bar); otherwise the exercise's own step in the user's unit
    /// (the grid `LoadableWeight` rounds planned targets to). Nil when nothing heavier (or lighter) can be made, or
    /// the exercise or profile is unknown. Bodyweight exercises without a loading method return nil.
    func nextLoadableWeight(from kg: Double, exerciseID: String, up: Bool = true) throws -> Double? {
        let ctx = ModelContext(container)
        guard kg.isFinite, let ex = catalogue[exerciseID]?.movement, let p = try profile(ctx) else { return nil }
        let unit: MassUnit = p.weightUnit == "lb" ? .lb : .kg
        let current = Mass.kilograms(max(0, kg)).value(in: unit)
        let kind = PlateLoading.resolve(equipment: ex.equipment)
        if kind != .none {
            let base = kind == .pairs ? barMass(p, exercise: ex).value(in: unit) : 0
            let next = TrainingPlateMath.next(
                from: current, up: up, base: base, pairs: try plateInventory(p, ctx).pairs, kind: kind)
            return next.map { Mass($0, unit: unit).kilograms }
        }
        switch LoadingProfile(record: ["unit": .string(unit.rawValue)]).grid(for: ex) {
        case .owned(let list):
            let values = list.map { $0.value(in: unit) }.sorted()
            let next = up ? values.first { $0 > current + 1e-6 } : values.last { $0 < current - 1e-6 }
            return next.map { Mass($0, unit: unit).kilograms }
        case .step(let increment):
            let step = increment?.value(in: unit) ?? (unit == .lb ? 5 : 2.5)
            guard step > 0 else { return nil }
            let snapped = (current / step).rounded() * step
            let next =
                up
                ? (snapped > current + 1e-6 ? snapped : snapped + step)
                : (snapped < current - 1e-6 ? snapped : snapped - step)
            guard next > 1e-6 else { return nil }
            return Mass(next, unit: unit).kilograms
        default:
            return nil
        }
    }
}

/// Which totals a rack can make. Pure; weights in one unit.
enum TrainingPlateMath {
    /// Every per-stack load the plates can make, in quarter units (openGym's plate tick), ascending, 0 included.
    /// `pairs` maps a denomination to its pair count; on a bar each pair gives one plate per side (`kind == .pairs`),
    /// on a single post or sled both plates of a pair go on the one stack (`.single`).
    static func stackLoads(pairs: [Double: Int], kind: PlateLoading) -> [Int] {
        let plates = pairs.filter { $0.key > 0 && $0.value > 0 }
            .map { (ticks: Int((($0.key * 4)).rounded()), count: $0.value * (kind == .single ? 2 : 1)) }
            .filter { $0.ticks > 0 }
        let capacity = plates.reduce(0) { $0 + $1.ticks * $1.count }
        var reachable = [Bool](repeating: false, count: capacity + 1)
        reachable[0] = true
        for plate in plates {
            for _ in 0..<plate.count {
                for sum in stride(from: capacity - plate.ticks, through: 0, by: -1) where reachable[sum] {
                    reachable[sum + plate.ticks] = true
                }
            }
        }
        return reachable.indices.filter { reachable[$0] }
    }

    /// The next total above (`up`) or below `current` that `base` plus plates can make (`.pairs`: base + 2 × side).
    /// Going down it never goes under the empty bar or sled; nil when nothing qualifies.
    static func next(from current: Double, up: Bool, base: Double, pairs: [Double: Int], kind: PlateLoading) -> Double? {
        let sides = kind == .pairs ? 2.0 : 1.0
        let totals = stackLoads(pairs: pairs, kind: kind).map { base + sides * Double($0) / 4 }
        return up ? totals.first { $0 > current + 1e-6 } : totals.last { $0 < current - 1e-6 }
    }
}
