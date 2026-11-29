// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CoachDirector

struct TrainingReminder: Equatable {
    let at: Date
    let level: ReminderLevel
    let days: Int
}

func fireMinute(now: Date, starts: [Date], calendar: Calendar = .current) -> Int {
    usualReminderTime(now: now, starts: starts, calendar: calendar).minute
}

/// The minute of the day the nudges are planned for, and whether it comes from the athlete's own history
/// (at least 3 workouts in the last 60 days) or from the 6 PM default.
struct ReminderTime: Equatable {
    let minute: Int
    let learned: Bool
}

func usualReminderTime(now: Date, starts: [Date], calendar: Calendar = .current) -> ReminderTime {
    let cutoff = calendar.date(byAdding: .day, value: -60, to: now)!
    let recent = starts.filter { $0 >= cutoff && $0 <= now }.sorted(by: >).prefix(10)
    let minutes = recent.map { calendar.component(.hour,from:$0)*60 + calendar.component(.minute,from:$0) }.sorted()
    let usual = minutes.count < 3 ? 1080 : minutes[(minutes.count-1)/2]
    return ReminderTime(minute: min(1260,max(420,(usual-30)/5*5)), learned: minutes.count >= 3)
}

func reminderPlan(now: Date, calendar: Calendar, trainingDays: Set<Int>, missed: Int,
                  completedToday: Bool, shieldUntil: Date?, notifications: Bool, restDays: Set<Date>,
                  fireMinute: Int) -> [TrainingReminder] {
    guard notifications, !trainingDays.isEmpty else { return [] }
    let today = calendar.startOfDay(for: now)
    var result: [TrainingReminder] = [], pending = missed
    for offset in 0..<14 {
        guard let day = calendar.date(byAdding:.day,value:offset,to:today),
              trainingDays.contains((calendar.component(.weekday,from:day)+5)%7+1),
              shieldUntil.map({ day > calendar.startOfDay(for:$0) }) ?? true,
              !restDays.contains(day), !(offset == 0 && completedToday),
              let fire = calendar.date(bySettingHour:fireMinute/60,minute:fireMinute%60,second:0,of:day) else { continue }
        if fire > now {
            result.append(.init(at:fire,level:result.count == 2 ? .last : pending >= 2 ? .late : .early,days:pending))
            if result.count == 3 { break }
        }
        pending += 1
    }
    return result
}
