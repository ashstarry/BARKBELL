// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import UserNotifications

/// The quick replies under a coach's text, worded as replies to a person (TASK-014 Part A).
enum CoachReply: String, CaseIterable, Sendable {
    /// Nudge: open the app straight on today's workout, ready to begin.
    case onMyWay = "barkbell.reply.onMyWay"
    /// Nudge: no more texts today (the day is not excused); the coach answers it the next time the app opens.
    case notToday = "barkbell.reply.notToday"
    /// Forgotten-workout notice: settle the workout from the notification, without opening the app.
    case finishIt = "barkbell.reply.finishIt"
    /// Rest-over alert: thirty more seconds of rest from the tap.
    case plus30 = "barkbell.reply.plus30"
    /// Rest-over alert: the rest is over, the next set starts now.
    case onIt = "barkbell.reply.onIt"

    /// Its label key in `Localizable.xcstrings` (English fixed by the task file; Spanish drafted).
    var titleKey: String {
        switch self {
        case .onMyWay: "coach.reply.onMyWay"
        case .notToday: "coach.reply.notToday"
        case .finishIt: "coach.reply.finishIt"
        case .plus30: "coach.reply.plus30"
        case .onIt: "coach.reply.onIt"
        }
    }
    /// Only "On my way" brings the app forward; every other reply is carried out in the background (from the lock
    /// screen, without unlocking).
    var opensApp: Bool { self == .onMyWay }
}

/// The notification categories of the coach's texts, in the app's language (not the phone's).
enum CoachReplies {
    /// The language the categories were last registered in (read at launch, before any profile is loaded).
    static let languageKey = "coach.replies.language"

    static func categories(language: String) -> Set<UNNotificationCategory> {
        let copy = TrainingCopy(locale: TrainingNumber.appLocale(for: language))
        return Set(CoachMessageKind.allCases.map { kind in
            UNNotificationCategory(
                identifier: kind.category,
                actions: kind.replies.map {
                    UNNotificationAction(identifier: $0.rawValue, title: copy.text($0.titleKey),
                                         options: $0.opensApp ? [.foreground] : [])
                },
                intentIdentifiers: [], options: [])
        })
    }

    /// Registers the categories; nil uses the language remembered from the last registration (or the phone's).
    static func register(language: String?, defaults: UserDefaults = .standard,
                         center: UNUserNotificationCenter = .current()) {
        let chosen = language ?? defaults.string(forKey: languageKey)
            ?? (Locale.preferredLanguages.first?.hasPrefix("es") == true ? "es" : "en")
        let lang = chosen.hasPrefix("es") ? "es" : "en"
        defaults.set(lang, forKey: languageKey)
        center.setNotificationCategories(categories(language: lang))
    }
}

/// "Not today": the day's texts stop, and the coach answers the reply the next time the app opens.
/// Stored in the app's defaults (so "Delete my data" clears it). Days are calendar days on the app's clock.
struct NudgeSilence {
    static let dayKey = "nudge.silencedDay"
    static let answerKey = "nudge.notToday.at"
    let defaults: UserDefaults
    var calendar: Calendar = .current

    private func key(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The reply arrived at `date`: that calendar day is silent, and an answer waits.
    func silence(at date: Date) {
        defaults.set(key(date), forKey: Self.dayKey)
        defaults.set(date, forKey: Self.answerKey)
    }

    /// No nudge on this day (any time of it).
    func isSilenced(_ date: Date) -> Bool { defaults.string(forKey: Self.dayKey) == key(date) }

    /// The coach's answer is due (once): a "Not today" from today or yesterday that has not been answered yet.
    // DECISION: an answer is only worth saying while the reply is fresh: on the day of the reply or the day after.
    // Later than that the coach lets it go (the app's usual greeting speaks instead).
    func takeAnswer(now: Date) -> Bool {
        guard let at = defaults.object(forKey: Self.answerKey) as? Date else { return false }
        defaults.removeObject(forKey: Self.answerKey)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: at),
                                           to: calendar.startOfDay(for: now)).day ?? 99
        return days >= 0 && days <= 1
    }

    /// The coach's dry answer to "Not today" (drafted lines; listed for the copy editor), two per coach in turn.
    static func answer(coach: String, language: String, defaults: UserDefaults) -> String {
        let name = ["mack", "roxie", "rocco", "vera"].contains(coach) ? coach : "mack"
        let turnKey = "nudge.notToday.turn." + name
        let turn = defaults.integer(forKey: turnKey) % 2 + 1
        defaults.set(turn, forKey: turnKey)
        return TrainingCopy(locale: TrainingNumber.appLocale(for: language)).text("coach.nottoday.\(name).\(turn)")
    }
}

/// Where "On my way" lands, given what is live.
enum CoachTodayRoute: Equatable {
    /// A workout is live: open it.
    case resume(UUID)
    /// A cardio session is live: open its workbench.
    case cardio(UUID)
    /// Nothing is live: the Train tab, today's workout on top with its Start key (one tap to begin).
    case train
}

/// Carries out a quick reply. Runs in the app's process (in the background for every reply but "On my way").
@MainActor enum CoachReplyCenter {
    /// "On my way" was tapped: the shell opens today's workout when it next appears (cold or warm).
    static let openTodayKey = "coach.reply.openToday"
    static let openToday = Notification.Name("barkbell.coach.reply.openToday")
    /// "Not today": the reminder plan is redrawn without today.
    static let silenced = Notification.Name("barkbell.coach.reply.silenced")

    enum Outcome: Equatable {
        case openToday
        case silenced(day: Date)
        case finished(UUID)
        case rest(seconds: Int)
        case nextSet
        /// The reply no longer matches anything (the workout ended, the rest is over).
        case nothing
    }

    /// The live workout's parts a reply reaches (`LiveWorkout.shared` in the app; a test's own in unit tests).
    static var workouts: () -> LiveWorkout = { LiveWorkout.intentTarget }

    static func handle(_ reply: CoachReply, userInfo: [AnyHashable: Any], defaults: UserDefaults = .standard,
                       now: Date = AppClock.now(), calendar: Calendar = .current) async -> Outcome {
        let workout = (userInfo["workoutID"] as? String).flatMap(UUID.init(uuidString:))
        switch reply {
        case .onMyWay:
            defaults.set(true, forKey: openTodayKey)
            NotificationCenter.default.post(name: openToday, object: nil)
            return .openToday
        case .notToday:
            NudgeSilence(defaults: defaults, calendar: calendar).silence(at: now)
            NotificationCenter.default.post(name: silenced, object: nil)
            return .silenced(day: calendar.startOfDay(for: now))
        case .finishIt:
            guard let workout, let id = try? await workouts().settleForgotten(workout) else { return .nothing }
            return .finished(id)
        case .plus30:
            guard let workout, let seconds = try? await workouts().restReply(more: true, workoutID: workout) else {
                return .nothing
            }
            return .rest(seconds: seconds)
        case .onIt:
            guard let workout, (try? await workouts().restReply(more: false, workoutID: workout)) != nil else {
                return .nothing
            }
            return .nextSet
        }
    }

    /// Where "On my way" opens, from what is live now.
    static func todayRoute(active: UUID?, cardio: Bool) -> CoachTodayRoute {
        guard let active else { return .train }
        return cardio ? .cardio(active) : .resume(active)
    }
}
