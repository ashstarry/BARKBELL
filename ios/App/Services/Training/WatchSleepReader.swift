// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import HealthKit

/// Read-only. The screen calls requestAccess only after the athlete accepts the sleep pre-prompt.
struct WatchSleepReader {
    private let store = HKHealthStore()
    private let sleep = HKCategoryType(.sleepAnalysis)
    private let heartRate = HKQuantityType(.heartRate)

    func assessment(at date: Date, zone: TimeZone) async throws -> SleepAssessment {
        let window = SleepAssessment.window(at: date, zone: zone)
        let sleepPredicate = HKQuery.predicateForSamples(withStart: window.start, end: window.end)
        // The wear check can extend an hour earlier than the sleep window.
        let heartPredicate = HKQuery.predicateForSamples(withStart: window.start.addingTimeInterval(-3600), end: window.end)
        async let categories = HKSampleQueryDescriptor(predicates: [.categorySample(type: sleep, predicate: sleepPredicate)], sortDescriptors: []).result(for: store)
        async let quantities = HKSampleQueryDescriptor(predicates: [.quantitySample(type: heartRate, predicate: heartPredicate)], sortDescriptors: []).result(for: store)
        let intervals = try await categories.compactMap { sample -> SleepInterval? in
            let kind: SleepKind
            switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
            case .inBed: kind = .inBed
            case .awake: kind = .awake
            case .asleepCore: kind = .asleepCore
            case .asleepDeep: kind = .asleepDeep
            case .asleepREM: kind = .asleepREM
            case .asleepUnspecified: kind = .asleepUnspecified
            default: return nil
            }
            return SleepInterval(start: sample.startDate, end: sample.endDate, kind: kind)
        }
        let times = try await quantities.filter(HealthAccess.fromWatch).map(\.startDate)
        return SleepAssessment.evaluate(samples: intervals, watchHeartRates: times, at: date, zone: zone)
    }
}
