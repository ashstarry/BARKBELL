// SPDX-License-Identifier: AGPL-3.0-only
// openGym frontend/src/lib/warmup-snap.js, dumbbells.js and plates.js @ e4a68a94

/// The loads available to an exercise. Snap calculations use the recorded work weight's unit.
public enum LoadGrid: Sendable {
    /// A gym-specific load selector, receiving and returning explicitly unit-tagged weights.
    case custom(@Sendable (Mass) -> Mass)
    /// Uniform increments. A missing or nonpositive step uses 2.5 in the profile's unit.
    case step(Mass?)
    /// Available bells or machine settings in ascending order.
    case owned([Mass])
    /// Both the loading method and the weight of the empty machine or bar.
    case plates(PlateCalculator, PlateLoading, base: Mass)

    /// Resolves a drop-set grid from configured rack weights, plate inventory and weight increment.
    /// Supply effective bell weights in the exercise's logging convention (each or combined).
    public static func forExercise(
        owned: [Mass]?, plates: PlateCalculator, kind: PlateLoading,
        base: Mass, increment: Mass
    ) -> Self {
        if let owned, !owned.isEmpty { return .owned(owned) }
        if plates.inventory.isCustom && kind != .none { return .plates(plates, kind, base: base) }
        return .step(increment)
    }

    /// Resolves a drop-set's callable grid. Nil means use the exercise's numeric step.
    /// A rack or a sled can bottom out at its lightest load even when the requested drop is zero.
    public func dropLoad(at target: Mass) -> Mass? {
        switch self {
        case .step: return nil
        case .owned(let weights):
            let unit = target.unit
            let x = target.value(in: target.unit)
            return weights.last(where: { $0.value(in: unit) <= x + 1e-6 }) ?? weights.first ?? Mass(0, unit: unit)
        case .plates(let rack, let kind, let base): return rack.dropLoad(target, kind: kind, base: base)
        case .custom(let snap): return snap(target)
        }
    }

    /// Rounds down to a load the equipment can carry. A list bottoms out at its lightest weight.
    public func snapDown(_ weight: Mass) -> Mass {
        let unit = weight.unit
        let x = weight.value(in: weight.unit)
        guard x > 0 else { return Mass(0, unit: unit) }
        let result: Double
        switch self {
        case .step(let step):
            let raw = step?.value(in: unit) ?? 0
            let increment = raw > 0 ? raw : 2.5
            result = (x / increment + 1e-9).rounded(.down) * increment
        case .owned, .plates, .custom:
            result = dropLoad(at: weight)!.value(in: unit)
        }
        return Mass(jsRound(result * 1000) / 1000, unit: unit)
    }
}

/// A warm-up rung's original prescription. The bare bar stays the bare bar when a work weight changes.
public struct WarmupRung: Equatable, Sendable {
    /// Nil denotes the bare bar. Zero denotes body weight alone.
    public let percent: Double?
    /// Target reps per side on a unilateral lift.
    public let reps: Int
    /// Creates a percentage rung, or a bare-bar rung with nil.
    public init(percent: Double?, reps: Int) {
        self.percent = percent
        self.reps = reps
    }

    /// Computes the rung's weight inside the base and working-load bounds.
    public func weight(work: Mass, grid: LoadGrid, base: Mass? = nil) -> Mass {
        let unit = work.unit
        let w = work.value(in: work.unit)
        let floor = max(0, base?.value(in: unit) ?? 0)
        guard w > 0 else { return Mass(0, unit: unit) }
        guard let percent else { return Mass(min(w, floor), unit: unit) }
        guard percent > 0 else { return Mass(0, unit: unit) }
        let snapped = grid.snapDown(Mass(w * percent / 100, unit: unit)).value(in: unit)
        return Mass(min(w, max(floor, snapped)), unit: unit)
    }

    /// Whether an imported row carries a rung prescription.
    public static func isMarked(_ row: JSONValue) -> Bool {
        if row["wb"] == true { return true }
        if case .number(let n) = row["wp"] { return n.isFinite }
        return false
    }
}
