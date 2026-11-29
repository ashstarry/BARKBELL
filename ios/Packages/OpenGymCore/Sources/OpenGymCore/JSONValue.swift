// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Lossless representation of the JSON field shapes in stored workout records.
/// A missing dictionary key and an explicitly null field remain distinct.
public enum JSONValue: Equatable, Sendable, Codable {
    /// A dictionary of named fields.
    case object([String: JSONValue])
    /// An ordered list.
    case array([JSONValue])
    /// An IEEE double as used by the workout engine.
    case number(Double)
    /// A text field.
    case string(String)
    /// A logical flag.
    case bool(Bool)
    /// An explicitly empty field.
    case null

    /// Looks up an object field.
    public subscript(_ key: String) -> JSONValue? {
        guard case .object(let fields) = self else { return nil }
        return fields[key]
    }

    /// Decodes a JSON primitive, array or object.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    /// Writes the original JSON shape.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        }
    }
}
extension JSONValue: ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByStringLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral
{
    /// Constructs a numeric field.
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    /// Constructs a decimal field.
    public init(floatLiteral value: Double) { self = .number(value) }
    /// Constructs a string field.
    public init(stringLiteral value: String) { self = .string(value) }
    /// Constructs a Boolean field.
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    /// Constructs an array.
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    /// Constructs an object.
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
    }
}
