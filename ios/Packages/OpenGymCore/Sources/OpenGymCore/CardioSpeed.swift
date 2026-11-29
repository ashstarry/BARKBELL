// SPDX-License-Identifier: AGPL-3.0-only
// openGym speed.js and format.js at e4a68a94.
import Foundation

/// Unit for typing and displaying cardio speed. Persisted speed is always in km/h.
public enum SpeedUnit: String, Codable, Sendable {
    case kmh, mph

    /// Resolves an explicit preference or follows the profile's mass unit.
    public init(preference: String?, massUnit: MassUnit = .kg) {
        self = preference.flatMap(Self.init(rawValue:)) ?? (massUnit == .lb ? .mph : .kmh)
    }

    /// Short unit label following a speed value.
    public var label: String { self == .mph ? "mph" : "km/h" }
}

/// Converts between a cardio set's stored speed and the digits on a treadmill.
public enum CardioSpeed {
    /// Kilometres in one international mile.
    public static let kilometresPerMile = 1.609344

    /// Reads a stored speed in the user's unit. Missing input stays missing.
    public static func display(_ kilometresPerHour: Double?, in unit: SpeedUnit) -> Double? {
        guard unit == .mph, let value = kilometresPerHour, value.isFinite else { return kilometresPerHour }
        return jsRound(value / kilometresPerMile * 100) / 100
    }

    /// Converts a typed speed to km/h for storage, rounding converted mph to hundredths.
    public static func stored(_ value: Double?, from unit: SpeedUnit) -> Double? {
        guard unit == .mph, let value, value.isFinite else { return value }
        return jsRound(value * kilometresPerMile * 100) / 100
    }

    /// Converts an editable field for display, preserving an empty or invalid field verbatim.
    public static func display(field: JSONValue, in unit: SpeedUnit) -> JSONValue {
        guard unit == .mph, field != .null, field != "", field.cvNumber.isFinite else { return field }
        return display(field.cvNumber, in: unit).map(JSONValue.number) ?? field
    }

    /// Converts an editable field for storage without turning a cleared field into zero.
    public static func stored(field: JSONValue, from unit: SpeedUnit) -> JSONValue {
        guard unit == .mph, field != .null, field != "", field.cvNumber.isFinite else { return field }
        return stored(field.cvNumber, from: unit).map(JSONValue.number) ?? field
    }

    /// Formats a speed in the chosen locale with one or two fractional digits as needed.
    public static func formatted(
        _ kilometresPerHour: Double?, in unit: SpeedUnit,
        decimals: Int = 1, locale: Locale = Locale(identifier: "en_US")
    ) -> String {
        let places = decimals == 2 ? 2 : 1
        let factor = places == 2 ? 100.0 : 10.0
        let input = kilometresPerHour.flatMap { $0.isNaN ? nil : $0 }
        let speed = display(input, in: unit) ?? 0
        let rounded = jsRound(speed * factor) / factor + 0
        let number = rounded.formatted(.number.locale(locale).precision(.fractionLength(0...places)))
        return number + " " + unit.label
    }
}
