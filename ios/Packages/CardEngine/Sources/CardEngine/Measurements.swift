// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

extension WorkoutSummary {
    var cardioBase: Double {
        let steady = cardio.filter { !$0.intervals }.reduce(0) { $0 + max(0, $1.minutes) }
        let intervals = cardio.filter(\.intervals).reduce(0) { $0 + max(0, $1.minutes) }
        return min(60, steady) * 150 + min(20, intervals) * 300
    }

    var effortFactor: Double { (allPlannedSetsCompleted ?? full) ? 1.2 : 1 }
    var effort: Double {
        guard eligible else { return 0 }
        let matched = Set(work.filter(\.matchedPrevious).map(\.exerciseID)).count
        let prs = work.filter(\.personalRecord).count
        let setsScore = work.count * 400 + (sets.count - work.count) * 100
        return (Double(setsScore + min(matched, 6) * 600 + min(prs, 2) * 1200) + cardioBase) * effortFactor
    }

    private func volume(_ sets: [WorkoutSet]) -> Double {
        sets.reduce(0) { $0 + max(0, $1.weightKg) * Double(max(0, $1.reps)) + max(0, $1.extraVolumeKg ?? 0) }
    }

    func measure(_ metric: Metric) -> Double? {
        switch metric {
        case .sets(let filter): return Double(sets.filter(filter.matches).count)
        case .distinctExercises(let filter): return Double(Set(sets.filter(filter.matches).map(\.exerciseID)).count)
        case .trailingWorkSets(let filter):
            return Double(work.filter(\.planned).reversed().prefix(while: filter.matches).count)
        case .cardioMinutes(let filters):
            return cardio.filter { segment in filters.isEmpty || filters.contains { $0.matches(segment) } }
                .reduce(0) { $0 + max(0, $1.minutes) }
        case .continuousCardioMinutes(let filters):
            var longest = 0.0
            var current = 0.0
            for segment in cardio {
                if !segment.continuousWithPrevious { current = 0 }
                if filters.isEmpty || filters.contains(where: { $0.matches(segment) }) {
                    current += max(0, segment.minutes)
                } else {
                    current = 0
                }
                longest = max(longest, current)
            }
            return longest
        case .fact(let fact): return measureFact(fact)
        }
    }

    package func measureFact(_ fact: WorkoutFact) -> Double? {
        func flag(_ value: Bool) -> Double { value ? 1 : 0 }
        func minute(_ date: Date) -> Double {
            Double(calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date))
        }
        switch fact {
        case .always: return 1
        case .full: return flag(full)
        case .allPlannedSets: return flag(allPlannedSetsCompleted ?? full)
        case .streakDays: return Double(streakDays)
        case .zeroOvertime, .firstThreeClean:
            let sample = fact == .zeroOvertime ? sets : Array(work.prefix(3))
            let offsets = sample.compactMap(\.restOffsetSeconds)
            // DECISION: A clean timer needs measured rest. The 15-second grace applies;
            // early starts earn no punctual ticks.
            guard !offsets.isEmpty else { return nil }
            return flag((fact != .firstThreeClean || sample.count == 3) && offsets.allSatisfy { $0 <= 15 })
        case .punctual: return Double(sets.compactMap(\.restOffsetSeconds).filter { (0...15).contains($0) }.count)
        case .volumeSteps:
            guard let averageVolumeKg, averageVolumeKg > 0 else { return nil }
            return floor((volume(work) - averageVolumeKg) / (averageVolumeKg * 0.05) + 1e-10)
        case .upperAboveAverage:
            guard let averageUpperVolumeKg, averageUpperVolumeKg > 0 else { return nil }
            return flag(volume(work.filter { $0.region == .upper }) > averageUpperVolumeKg)
        case .startMinute: return minute(start)
        case .endMinute: return minute(end)
        case .endWeekday: return Double(calendar.component(.weekday, from: end))
        case .durationPercent:
            guard let plannedMinutes, plannedMinutes > 0, end >= start else { return nil }
            return end.timeIntervalSince(start) * 100 / (plannedMinutes * 60)
        case .warmThenTarget:
            var warmups = 0
            for set in sets {
                if set.warmup {
                    warmups += 1
                } else if warmups >= 2 && (set.personalRecord || set.metPlannedTarget || set.progressionReady) {
                    return 1
                }
            }
            return 0
        case .sleepHours: return sleepHours
        case .firstWorkoutAfterShieldDays: return firstWorkoutAfterShieldDays.map(Double.init)
        case .daysSinceShieldBonus: return Double(daysSinceShieldBonus ?? Int.max)
        case .usedSubstitute: return flag(usedSubstitute)
        case .outdoorSyncThisWeek: return flag(outdoorSyncThisWeek)
        case .strengthCompletedThisWeek: return flag(strengthCompletedThisWeek || (full && !work.isEmpty))
        case .perfectWeekEnd: return flag(lastPlannedWorkoutOfPerfectWeek)
        case .sharedPlan: return flag(sharedPlanThisMonth)
        case .traded: return flag(tradedThisMonth)
        case .posted: return flag(postedThisMonth)
        case .note: return flag(planContainsNote)
        case .headphones: return flag(headphonesEnabledThroughout)
        }
    }
}
