// SPDX-License-Identifier: AGPL-3.0-only

/// Fractions of a workout that award a standard pack. A nil progress milestone pays no pack.
/// The reason identifiers and the 60 percent lock are independent of this schedule.
public struct WorkoutPackSchedule: Codable, Equatable, Sendable {
    public let firstProgress: Double?
    public let secondProgress: Double?
    public let completion: Double

    public init(firstProgress: Double?, secondProgress: Double?, completion: Double = 1) {
        let fractions = [firstProgress, secondProgress, completion].compactMap { $0 }
        precondition(fractions.allSatisfy { $0 > 0 && $0 <= 1 } &&
                     zip(fractions, fractions.dropFirst()).allSatisfy { $0 < $1 })
        self.firstProgress = firstProgress
        self.secondProgress = secondProgress
        self.completion = completion
    }

    /// Founder, 2026-11-30: 20 % lights the first card, 60 % the second (and locks the pack), 80 % the third.
    public static let standard = Self(firstProgress: 0.20, secondProgress: 0.60, completion: 0.80)

    func earned(at fraction: Double) -> [PackReason] {
        var result: [PackReason] = []
        if let firstProgress, fraction >= firstProgress { result.append(.quarter) }
        if let secondProgress, fraction >= secondProgress { result.append(.sixtyPercent) }
        if fraction >= completion { result.append(.complete) }
        return result
    }
}

/// Cumulative settled copies needed for each star level.
public struct StarThresholds: Codable, Equatable, Sendable {
    public let one, two, three: Int

    public init(one: Int = 1, two: Int, three: Int) {
        precondition(one > 0 && one < two && two < three)
        self.one = one
        self.two = two
        self.three = three
    }

    public static let standard = Self(two: 3, three: 6)
}
