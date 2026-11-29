// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

enum SleepKind { case inBed, awake, asleepCore, asleepDeep, asleepREM, asleepUnspecified }
struct SleepInterval {
    let start, end: Date
    let kind: SleepKind
}
enum SleepDecision: Equatable, Codable {
    case noData, ok(Int), low(Int)
}
struct SleepAssessment: Codable, Equatable {
    let minutes: Int
    let largestHeartRateGap: TimeInterval?
    let decision: SleepDecision

    static func window(at date: Date, zone: TimeZone) -> DateInterval {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let today = calendar.startOfDay(for: date)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        return DateInterval(start: calendar.date(bySettingHour: 18, minute: 0, second: 0, of: yesterday)!,
                            end: calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today)!)
    }

    static func evaluate(samples: [SleepInterval], watchHeartRates: [Date], at date: Date, zone: TimeZone) -> Self {
        let night = window(at: date, zone: zone)
        let asleep = samples.compactMap { sample -> DateInterval? in
            let start = max(night.start, sample.start), end = min(night.end, sample.end)
            guard sample.kind != .inBed && sample.kind != .awake, start < end else { return nil }
            return DateInterval(start: start, end: end)
        }.sorted { $0.start < $1.start }
        guard let first = asleep.first else { return Self(minutes: 0, largestHeartRateGap: nil, decision: .noData) }
        var end = first.end, duration = first.duration
        for interval in asleep.dropFirst() where interval.end > end {
            duration += interval.end.timeIntervalSince(max(end, interval.start))
            end = interval.end
        }
        let start = first.start.addingTimeInterval(-3600)
        let times = [start] + watchHeartRates.filter { $0 >= start && $0 <= end }.sorted() + [end]
        let gap = zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }.max() ?? 0
        let minutes = Int(duration / 60)
        return Self(minutes: minutes, largestHeartRateGap: gap,
                    decision: gap > 1800 ? .noData : duration < 21600 ? .low(minutes) : .ok(minutes))
    }
}
