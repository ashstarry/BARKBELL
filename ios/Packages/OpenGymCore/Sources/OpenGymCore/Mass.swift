// SPDX-License-Identifier: AGPL-3.0-only
// openGym warmup-ramp.js, bar.js and plates.js @ e4a68a94

/// Unit stamped on the profile's logged loads and equipment.
public enum MassUnit: String, Sendable, Codable, CaseIterable {
    /// Kilograms.
    case kg
    /// Pounds.
    case lb
}

/// A weight with its unit. Plate and bar markings are selected by profile unit.
public enum Mass: Sendable, Codable, Equatable {
    /// A load measured in kilograms.
    case kilograms(Double)
    /// A load measured in pounds.
    case pounds(Double)

    /// Labels a recorded number with the unit in which it was logged.
    public init(_ value: Double, unit: MassUnit) {
        self = unit == .kg ? .kilograms(value) : .pounds(value)
    }

    /// The unit of the original measurement.
    public var unit: MassUnit {
        if case .kilograms = self { return .kg }
        return .lb
    }

    /// Load in kilograms, for thresholds expressed in kg.
    public var kilograms: Double { value(in: .kg) }

    /// Converts the measurement to the requested unit.
    public func value(in unit: MassUnit) -> Double {
        switch self {
        case .kilograms(let value): return unit == .kg ? value : value / 0.45359237
        case .pounds(let value): return unit == .lb ? value : value * 0.45359237
        }
    }
}
