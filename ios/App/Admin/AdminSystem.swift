// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import ActivityKit
import BarkbellData
import CoachDirector
import Foundation
import SwiftData
import UIKit
import UserNotifications
#if BARKBELL_ADMIN
import WatchConnectivity
#endif

/// TASK-019: the panel's "Outside the app" section — notifications, widgets, icons, the watch's presence — and the
/// connection points for features that are being built elsewhere right now.
@MainActor enum AdminSystem {
    /// A reminder of `level` in 5 s, written by the coach director exactly as the reminder plan writes it.
    static func reminder(_ level: ReminderLevel, profile: UserProfile?) async -> String {
        guard await SystemNudgeCentre().permitted() else { return "Notifications are not allowed for this app." }
        guard let pack = LocalCoachState.pack else { return "No line pack in this build." }
        var settings = profile.map(LocalCoachState.settings(for:)) ?? CoachSettings()
        settings.notifications = true
        var director = CoachDirector(pack: pack, settings: settings, clock: AppClock.now, random: SystemRandomNumberGenerator())
        guard let moment = director.reminder(level: level, days: level == .early ? 1 : 3) else {
            return "No \(level.rawValue) reminder line for this coach and tier."
        }
        // TASK-014: the same text from the coach as the reminder plan sends (message style or its fallback, with the
        // quick replies); the face follows the level as it would in a round (early first, late second, last call).
        let message = CoachMessage(kind: .nudge, coach: settings.coach.rawValue, line: moment.text,
                                   mood: .nudge(index: level == .early ? 0 : 1, level: level.rawValue, tier: settings.tier.rawValue),
                                   language: settings.language.rawValue)
        let built = await CoachMessenger().content(message, thread: "barkbell.nudge",
                                                   userInfo: ["lineID": moment.line.id, "level": level.rawValue])
        let content = built.content
        let request = UNNotificationRequest(identifier: "barkbell.nudge.admin." + level.rawValue, content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false))
        do { try await UNUserNotificationCenter.current().add(request) } catch { return error.localizedDescription }
        return "In 5 s (\(level.rawValue), \(built.style.rawValue) style, \(message.mood.rawValue) face): \(moment.text)"
    }

    /// The forgotten-workout notice in 5 s (the rest session's own scheduling, with its coach line).
    static func forgotten(rest: RestSession?) -> String {
        guard let rest else { return "The shell is not open yet." }
        rest.scheduleForgotten(Date().addingTimeInterval(5))
        return "Forgotten-workout notice in 5 s (leave the app to see it)."
    }

    /// The rest-over alert in 5 s: a 5-second rest on the running workout (or a stand-in one), as a logged set starts it.
    static func restOver(rest: RestSession?, workoutID: UUID?) -> String {
        guard let rest else { return "The shell is not open yet." }
        rest.start(workoutID: workoutID ?? UUID(), deadline: Date().addingTimeInterval(5), heavy: false)
        return "A 5-second rest started; the alert comes when it ends (leave the app to see it)."
    }

    /// Put the home-screen widget in one state (the app writes its real state again on the next change).
    static func widget(_ kind: String, profile: UserProfile?) -> String {
        let arguments = ["-widget-fixture", kind, "-widget-coach", profile?.coachID ?? "mack",
                         "-widget-tier", profile?.tier ?? "drill",
                         "-widget-language", (profile?.languageCode ?? "en").hasPrefix("es") ? "es" : "en"]
        return WidgetSnapshotWriter.writeFixture(arguments: arguments)
            ? "Widget shows \(kind) (until the app writes its real state again)." : "Could not write the widget state."
    }

    /// Force the Apple Watch presence the phone believes in (the next real report from the link replaces it).
    static func presence(_ state: WatchPresence.State) -> String {
        guard let presence = PhoneWatchService.shared?.presence else { return "The watch link is not running." }
        var session = WatchPresence.Session(isSupported: state != .none, isActivated: state != .none,
                                            isPaired: state != .none)
        session.isWatchAppInstalled = [.installed, .connected, .following].contains(state)
        session.isReachable = [.connected, .following].contains(state)
        presence.update(session)
        if state == .following {
            // The phone and the wrist report the same live workout: what the link sees when the wrist follows.
            let id = UUID()
            presence.phone(workout: id, revision: 1)
            presence.wrist(session: id, revision: 1)
        } else {
            presence.phone(workout: nil, revision: nil)
        }
        return "Watch presence: \(state.rawValue) (until the link reports again)."
    }
}

/// App-icon unlocks forced by the panel ("cheat"); nil = the real rules. Read by `AppIconFacts.read`.
enum AdminOverrides {
    static let iconKey = "admin.icons.unlocked"
    static var iconUnlock: Bool? {
        get { UserDefaults.standard.object(forKey: iconKey) as? Bool }
        set { UserDefaults.standard.set(newValue, forKey: iconKey) }
    }
}

// MARK: connection points for features built elsewhere (TASK-019)

/// A feature the panel can drive whose code is not in this tree yet (the lock-screen workout, courtesy moments, voice
/// packs). Its owner registers a conformer in `AdminHooks` at merge; until then the panel says "not in this build".
@MainActor protocol AdminFeatureHook {
    /// Each state or moment the panel lists, by a short name.
    var states: [String] { get }
    /// Show (or force) one state; returns the panel's one line.
    func show(_ state: String) -> String
    /// Back to the feature's real state; returns the panel's one line.
    func reset() -> String
}

@MainActor enum AdminHooks {
    /// The lock-screen workout logger's Live Activity states (`ios/App/Services/LiveWorkout`, its `-lock-fixture`).
    static var lockScreenWorkout: (any AdminFeatureHook)? = AdminLockScreenStates()
    /// The courtesy moments: what's new, milestones, icon unlocks, hints (`ios/App/Services/Courtesy`).
    static var courtesy: (any AdminFeatureHook)?
    /// The voice-pack states: basics / downloading / ready (`ios/App/Services/Coaching`, Settings → Sound).
    static var voicePacks: (any AdminFeatureHook)?
}

/// The lock-screen logger's fixture states on the real lock screen and island (its `LockLoggerFixture`), in the
/// profile's coach, language and tier.
@MainActor struct AdminLockScreenStates: AdminFeatureHook {
    var states: [String] { LockLoggerFixture.State.allCases.map(\.rawValue) }
    func show(_ state: String) -> String {
        guard let value = LockLoggerFixture.State(rawValue: state) else { return "No state \(state)." }
        let profile = try? AdminCenter.shared.actions?.profile()
        LockLoggerFixture.start(value, coach: profile?.coachID ?? "mack",
                                language: (profile?.languageCode ?? "en").hasPrefix("es") ? "es" : "en",
                                tier: profile?.tier ?? "drill")
        return "Lock screen shows \(state) (lock the phone to see it; a tap changes nothing)."
    }
    func reset() -> String {
        Task {
            for activity in Activity<BarkbellWorkoutAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        return "Lock-screen activity ended; the next workout starts the real one."
    }
}

#if BARKBELL_ADMIN
/// Adds one key to the application context the watch link sends (never replaces what the link put there).
@MainActor enum AdminWatchMirrorSession {
    static func merge(key: String, value: Double) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        var context = session.applicationContext
        context[key] = value
        try? session.updateApplicationContext(context)
    }
}
#endif
#endif
