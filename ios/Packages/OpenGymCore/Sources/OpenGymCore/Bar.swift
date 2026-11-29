// SPDX-License-Identifier: AGPL-3.0-only
// openGym frontend/src/lib/bar.js @ e4a68a94

/// Bar markings and overrides for one profile. An exercise override of zero represents a counterbalanced bar.
public struct BarSettings: Sendable {
    /// Unit used by the workout log.
    public let unit: MassUnit
    /// Bar markings saved per unit and equipment name.
    public private(set) var defaults: [String: [String: Double]]
    /// Bar weights saved per exercise, expressed in the profile unit.
    public private(set) var overrides: [String: Double]

    /// Opens the bar fields of an existing profile.
    public init(unit: MassUnit, defaults: [String: [String: Double]] = [:], overrides: [String: Double] = [:]) {
        self.unit = unit
        self.defaults = defaults
        self.overrides = overrides
    }

    /// Equipment types in editor order.
    public static let types = ["barbell", "olympic barbell", "ez barbell", "trap bar", "smith machine"]
    /// Typical gym markings for this unit including the short bar.
    public var quickPicks: [Mass] {
        (unit == .kg ? [20, 15, 10, 7.5] : [45, 35, 25, 15]).map { Mass($0, unit: unit) }
    }

    /// A built-in bar weight, if this equipment uses a bar.
    public func standard(_ equipment: String) -> Mass? {
        guard let index = Self.types.firstIndex(of: equipment) else { return nil }
        let values: [Double] = unit == .kg ? [20, 20, 10, 25, 9] : [45, 45, 25, 55, 20]
        return Mass(values[index], unit: unit)
    }

    /// The configured weight for a type, before an exercise-specific override.
    public func typeWeight(_ equipment: String) -> Mass? {
        guard let standard = standard(equipment) else { return nil }
        return ownDefault(equipment) ?? standard
    }

    /// The user's positive, finite override for a recognized bar type.
    public func ownDefault(_ equipment: String) -> Mass? {
        guard Self.types.contains(equipment), let n = defaults[unit.rawValue]?[equipment],
            n.isFinite, n > 0
        else { return nil }
        return Mass(n, unit: unit)
    }

    /// True for an explicit per-exercise bar, including a zero-weight carriage.
    public func hasOverride(_ exerciseID: String) -> Bool { (overrides[exerciseID] ?? -1) >= 0 }

    /// True when the profile explicitly records a counterbalanced or absent bar.
    public func hasNoBar(_ exerciseID: String) -> Bool { overrides[exerciseID] == 0 }

    /// Stores a bar weight for all exercises of this type. Nil restores the built-in marking.
    public mutating func setDefault(_ weight: Mass?, equipment: String) {
        let n = jsRound((weight?.value(in: unit) ?? 0) * 100) / 100
        var mine = defaults[unit.rawValue] ?? [:]
        mine[equipment] = n > 0 && n != standard(equipment)?.value(in: unit) ? n : nil
        defaults[unit.rawValue] = mine.isEmpty ? nil : mine
    }

    /// Restores standard bar markings for the active unit.
    public mutating func restoreDefaults() {
        for equipment in Self.types { setDefault(nil, equipment: equipment) }
    }

    /// Records the bar used on one exercise. Zero means no bar and nil removes the override.
    public mutating func setOverride(_ weight: Mass?, exerciseID: String) {
        overrides[exerciseID] = weight?.value(in: unit)
    }

    /// Effective bar weight for a bar exercise.
    public func weight(for id: String, equipment: String) -> Mass? {
        guard let base = typeWeight(equipment) else { return nil }
        if let w = overrides[id], w >= 0 { return Mass(w, unit: unit) }
        return base
    }

    /// Base load before plates, including overrides for sleds and other non-bar equipment.
    public func base(for id: String, equipment: String) -> Mass {
        if let w = overrides[id], w >= 0 { return Mass(w, unit: unit) }
        return typeWeight(equipment) ?? Mass(0, unit: unit)
    }

    /// Plates per side in the total's unit, rounded to two places. Nil at or below the bar.
    public static func split(total: Mass, bar: Mass?) -> Mass? {
        let w = total.value(in: total.unit)
        guard let b = bar?.value(in: total.unit), b >= 0, w > b else { return nil }
        return Mass(jsRound((w - b) / 2 * 100) / 100, unit: total.unit)
    }
}

// Math.round chooses positive infinity on a tie. Avoid adding 0.5 before flooring,
// which would move a value immediately below a half onto the wrong side of it.
func jsRound(_ x: Double) -> Double {
    let lower = x.rounded(.down)
    return x - lower >= 0.5 ? lower + 1 : lower
}
