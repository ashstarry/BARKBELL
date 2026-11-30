// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CoachDirector

struct TrainingReminder: Equatable {
    let at: Date
    let level: ReminderLevel
    let days: Int
}

func fireMinute(now: Date, starts: [Date], chosen: Int? = nil, calendar: Calendar = .current) -> Int {
    usualReminderTime(now: now, starts: starts, chosen: chosen, calendar: calendar).minute
}

/// The minute of the day the nudges are planned for, and where it comes from: the athlete's own pick (`chosen`), their
/// history (`learned`: at least 3 workouts in the last 60 days) or the 6 PM default.
struct ReminderTime: Equatable {
    let minute: Int
    let learned: Bool
    var chosen = false
}

/// The reminder time the athlete picked (the starter guide's "I call you" key or Settings › Reminders), stored with the
/// other reminder preferences. Once picked it is used everywhere and the estimate stops.
enum ReminderChoice {
    static let key = "training.reminders.minute"

    /// The four one-tap slots of the "When do I call?" paper: Morning, Lunch, After work, Night.
    static let slots: [(key: String, minute: Int)] = [
        ("reminder.slot.morning", 420), ("reminder.slot.lunch", 690), ("reminder.slot.afterWork", 1050), ("reminder.slot.night", 1200),
    ]

    /// A stored minute of the day, or nil when none was ever picked (or the stored value is not a minute of a day).
    static func minute(in defaults: UserDefaults) -> Int? {
        valid((defaults.object(forKey: key) as? NSNumber)?.intValue)
    }

    static func store(_ minute: Int?, in defaults: UserDefaults) {
        if let minute = valid(minute) { defaults.set(minute, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    /// DECISION: a picked time is the athlete's word and is kept as picked (any minute of the day, no 7:00–21:00 clamp,
    /// no rounding); only a value that is not a minute of a day is ignored, and the estimate stands.
    static func valid(_ minute: Int?) -> Int? {
        guard let minute, (0..<1440).contains(minute) else { return nil }
        return minute
    }
}

func usualReminderTime(now: Date, starts: [Date], chosen: Int? = nil, calendar: Calendar = .current) -> ReminderTime {
    if let picked = ReminderChoice.valid(chosen) { return ReminderTime(minute: picked, learned: false, chosen: true) }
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
