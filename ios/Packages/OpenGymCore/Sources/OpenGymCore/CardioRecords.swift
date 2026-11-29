// SPDX-License-Identifier: AGPL-3.0-only
// Shared decoding for openGym vitals, cardio-goals, heart-rate and forgotten-workout at e4a68a94.
import Foundation

extension JSONValue {
    var cvObject: [String: Self] {
        if case .object(let value) = self { return value }
        return [:]
    }
    var cvArray: [Self] {
        if case .array(let value) = self { return value }
        return []
    }
    var cvText: String? {
        if case .string(let value) = self { return value }
        return nil
    }
    var cvNumber: Double {
        switch self {
        case .number(let value): return value
        case .string(let text):
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? 0 : (Double(cleaned) ?? .nan)
        case .null: return 0
        case .bool(let value): return value ? 1 : 0
        default: return .nan
        }
    }
    var cvTruthy: Bool {
        switch self {
        case .null: return false
        case .bool(let flag): return flag
        case .string(let text): return !text.isEmpty
        case .number(let n): return n != 0 && !n.isNaN
        default: return true
        }
    }
    func cvNum(_ key: String) -> Double { self[key]?.cvNumber ?? .nan }
    func cvRows(_ key: String) -> [Self] { self[key]?.cvArray ?? [] }
}

func cvRound(_ x: Double) -> Double {
    let lower = floor(x)
    return x - lower < 0.5 ? lower : ceil(x)
}
func cvISO(_ date: Date, _ calendar: Calendar) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}
func cvNoon(_ day: String, _ calendar: Calendar) -> Date? {
    let a = day.split(separator: "-").compactMap { Int($0) }
    guard a.count == 3 else { return nil }
    return calendar.date(from: DateComponents(year: a[0], month: a[1], day: a[2], hour: 12))
}
func cvCalendar(_ zone: TimeZone) -> Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = zone
    return cal
}

/// Cardio classification by historical exercise ID, including legacy aliases on imported workouts.
struct CardioIndex {
    private let cardio: Set<String>
    private let kinds: [String: String]
    init() throws {
        let url = Bundle.module.url(forResource: "CardioIndex", withExtension: "json")
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        let groups = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: url))
        var cardio = Set<String>()
        var kinds = [String: String]()
        for (group, ids) in groups {
            let parts = group.components(separatedBy: "/")
            if parts.first == "cardio" { cardio.formUnion(ids) }
            if let kind = parts.last, !kind.isEmpty { for id in ids { kinds[id] = kind } }
        }
        self.cardio = cardio
        self.kinds = kinds
    }
    func isCardio(_ id: JSONValue?) -> Bool { cardio.contains(id?.cvText ?? "") }
    func kind(_ id: JSONValue?) -> String? { kinds[id?.cvText ?? ""] }
}

extension JSONValue {
    func cvInt(_ key: String) -> Int {
        let n = cvNum(key)
        return n.isFinite && abs(n) <= 9_007_199_254_740_991 ? Int(n) : 0
    }
    func cvWith(_ patch: [String: Self]) -> Self { .object(cvObject.merging(patch) { _, new in new }) }
    func cvOptional(_ key: String) -> Self? {
        guard let value = self[key], value != .null else { return Optional.none }
        return value
    }
    func cvFlag(_ key: String) -> Bool { self[key]?.cvTruthy ?? false }
}
