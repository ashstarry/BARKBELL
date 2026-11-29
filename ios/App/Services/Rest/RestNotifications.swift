// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import UIKit
import UserNotifications

enum RestNotifications {
    enum Kind: String { case timer = "barkbell.rest", overtime = "barkbell.rest.overtime", forgotten = "barkbell.forgotten" }

    static func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert,.sound])
    }

    /// The rest an end-of-rest notice belongs to, so the watch recognises the phone's mirrored notice
    /// (`BarkbellWatch.userNotificationCenter(_:willPresent:)` reads `session`, `restGeneration`, `deadline`).
    struct RestIdentity: Equatable {
        let workoutID: UUID
        /// The store's rest generation (`WorkoutState.restGeneration`); nil when the store does not hold this deadline.
        let generation: UInt64?
        let deadline: Date
        /// One identifier per rest: workout and generation (the deadline's second when the generation is unknown).
        var identifier: String {
            "barkbell.rest.timer.\(workoutID.uuidString)."
                + (generation.map { "g\($0)" } ?? "d\(Int(deadline.timeIntervalSince1970.rounded()))")
        }
    }
    /// The per-rest identifier of the last end-of-rest notice scheduled, so it can be withdrawn.
    private static let lastTimerKey = "training.rest.timer.identifier"

    /// The message a notice of this kind is (TASK-014: the rest-over alerts and the forgotten notice are texts from
    /// the coach, with their quick replies).
    static func message(_ kind: Kind, coach: String, tier: String, language: String, line: String) -> CoachMessage {
        switch kind {
        case .timer, .overtime:
            CoachMessage(kind: .restOver, coach: coach, line: line,
                         mood: .restOver(overtime: kind == .overtime, tier: tier), language: language)
        case .forgotten:
            CoachMessage(kind: .forgotten, coach: coach, line: line, mood: CoachMood.forgotten, language: language)
        }
    }

    @MainActor
    static func schedule(_ kind: Kind, at date: Date, coach: String, tier: String, language: String, line: String,
                         sound: String? = nil, workoutID: UUID? = nil, rest: RestIdentity? = nil) async {
        let center = UNUserNotificationCenter.current()
        let stale = identifiers(kind)
        center.removePendingNotificationRequests(withIdentifiers: stale)
        center.removeDeliveredNotifications(withIdentifiers: stale)
        let interval = date.timeIntervalSinceNow
        guard interval > 0 else { return }
        var info: [String: Any] = [:]
        if let workoutID { info["workoutID"] = workoutID.uuidString }
        if kind == .timer, let rest {
            info["session"] = rest.workoutID.uuidString
            if let generation = rest.generation { info["restGeneration"] = generation }
            info["deadline"] = rest.deadline.timeIntervalSince1970
        }
        // A custom notification sound must be in the bundle or the app's Library/Sounds.
        let tone: UNNotificationSound = sound.flatMap(notificationSound).map { UNNotificationSound(named: .init(rawValue: $0)) }
            ?? .default
        let content = await CoachMessenger().content(
            message(kind, coach: coach, tier: tier, language: language, line: line), userInfo: info, sound: tone).content
        // Building the content may take a moment (the avatar, the message style): the trigger counts from now.
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        let identifier = kind == .timer ? rest?.identifier ?? kind.rawValue : kind.rawValue
        if kind == .timer { UserDefaults.standard.set(identifier, forKey: lastTimerKey) }
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }
    static func cancel(_ kind: Kind) {
        let center = UNUserNotificationCenter.current()
        let ids = identifiers(kind)
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
    /// Every identifier a notice of this kind may carry: the fixed one, and for the timer the last per-rest one; each
    /// with its TASK-034 copies (the backup, the silent one, the one rung at once).
    private static func identifiers(_ kind: Kind) -> [String] {
        bases(kind).flatMap { base in [base] + Copy.allCases.map { base + $0.rawValue } }
    }
    /// The identifiers `schedule` gives a notice of this kind (no copies).
    private static func bases(_ kind: Kind) -> [String] {
        guard kind == .timer, let last = UserDefaults.standard.string(forKey: lastTimerKey), last != kind.rawValue
        else { return [kind.rawValue] }
        return [kind.rawValue, last]
    }

    // MARK: TASK-034: the coach in place of the notice's sound (the screen locked)

    /// The copies of a notice the locked hand-over makes, by identifier suffix.
    enum Copy: String, CaseIterable {
        /// The notice moved a few seconds past its moment: it rings if the app goes before the moment.
        case backup = ".backup"
        /// The coach was heard: the same notice without sound, shown at once (the lock screen lights, the line shows).
        case quiet = ".quiet"
        /// The coach was not heard: the notice rings at once.
        case rang = ".rang"
    }

    /// Moves the pending notice of `kind` to `seconds` after its moment, as its backup copy. The backup is added
    /// before the original is withdrawn, so an app suspended in between leaves two notices, never none. Returns the
    /// original's moment when it was pending and is withdrawn now; nil when there was none (nothing to move: the wrist
    /// rings this rest, notifications are off) or the backup could not be added (the original is then left alone).
    @MainActor static func postpone(_ kind: Kind, by seconds: TimeInterval) async -> Date? {
        let center = UNUserNotificationCenter.current()
        let ids = Set(bases(kind))
        guard let original = await center.pendingNotificationRequests().first(where: { ids.contains($0.identifier) }),
              let moment = (original.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate() else { return nil }
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(1, moment.addingTimeInterval(seconds).timeIntervalSinceNow), repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: original.identifier + Copy.backup.rawValue,
                                                       content: original.content, trigger: trigger))
        } catch { return nil }
        center.removePendingNotificationRequests(withIdentifiers: [original.identifier])
        return moment
    }

    /// What becomes of the backup of `kind` (none pending: nothing happens; it already rang or was withdrawn).
    enum Settle: String {
        /// The coach was heard: the backup goes, its silent copy shows at once.
        case quiet
        /// The coach was not heard: the backup rings at once (its ringing copy is added before it is withdrawn).
        case ringNow
        /// Back to the original moment (the locked loop stopped before it): added before the backup is withdrawn.
        case restore
        /// The screen rang it (the app came back before the moment): the backup goes.
        case withdraw
    }

    @MainActor static func settle(_ kind: Kind, _ how: Settle, at moment: Date? = nil) async {
        let center = UNUserNotificationCenter.current()
        let ids = Set(bases(kind).map { $0 + Copy.backup.rawValue })
        guard let backup = await center.pendingNotificationRequests().first(where: { ids.contains($0.identifier) })
        else { return }
        let base = String(backup.identifier.dropLast(Copy.backup.rawValue.count))
        switch how {
        case .withdraw:
            center.removePendingNotificationRequests(withIdentifiers: [backup.identifier])
        case .quiet:
            // The coach has been heard: the sound is withdrawn first (two sounds are what this avoids).
            center.removePendingNotificationRequests(withIdentifiers: [backup.identifier])
            guard let silent = backup.content.mutableCopy() as? UNMutableNotificationContent else { return }
            silent.sound = nil
            try? await center.add(UNNotificationRequest(identifier: base + Copy.quiet.rawValue, content: silent, trigger: nil))
        case .ringNow:
            try? await center.add(UNNotificationRequest(identifier: base + Copy.rang.rawValue, content: backup.content,
                                                        trigger: nil))
            center.removePendingNotificationRequests(withIdentifiers: [backup.identifier])
        case .restore:
            let at = moment.map { max(1, $0.timeIntervalSinceNow) } ?? 1
            try? await center.add(UNNotificationRequest(
                identifier: base, content: backup.content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: at, repeats: false)))
            center.removePendingNotificationRequests(withIdentifiers: [backup.identifier])
        }
    }
    static func nextSound(coach: String, key: String, language: String, defaults: UserDefaults = .standard, slot: Int? = nil) -> String? {
        let lang = language.hasPrefix("es") ? "es" : "en"
        let counter = "rest.sound." + [coach, key, lang].joined(separator: ".") + (slot.map { ".slot.\($0)" } ?? "")
        let prior = defaults.object(forKey: counter) == nil ? (slot ?? 0) : defaults.integer(forKey: counter)
        let take = prior % 3 + 1
        let name = "\(coach).\(key).\(take).\(lang).caf"
        guard notificationSound(name) != nil else { return nil }
        defaults.set(take, forKey: counter)
        return name
    }

    static func notificationSound(_ name: String) -> String? {
        guard name == (name as NSString).lastPathComponent,
              let root = Bundle.main.resourceURL,
              let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return nil }
        let src = root.appendingPathComponent("Content/notify").appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: src.path) else { return nil }
        let sounds = library.appendingPathComponent("Sounds", isDirectory: true)
        let dst = sounds.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: sounds, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: dst.path) { try FileManager.default.copyItem(at: src, to: dst) }
            return name
        } catch { return nil }
    }
}


/// Delivers a tapped alert to the same open workout or saved receipt after either a warm or cold launch.
final class TrainingAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static let tapped = Notification.Name("barkbell.training.notification")
    static let pendingKey = "training.notification.workout"

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // TASK-014: the quick replies under the coach's texts, in the app's language last seen (the shell registers
        // them again in the profile's language once it is loaded).
        CoachReplies.register(language: nil)
        #if DEBUG
        CoachMessageFixture.startIfAsked()
        #endif
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        let content = notification.request.content
        let nudge = content.threadIdentifier == "barkbell.nudge" || content.categoryIdentifier == CoachMessageKind.nudge.category
        completion(nudge ? [.banner,.sound] : [])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        // TASK-014: a quick reply to the coach (in the background for all but "On my way").
        if let reply = CoachReply(rawValue: response.actionIdentifier) {
            let info = response.notification.request.content.userInfo
            Task { @MainActor in
                _ = await CoachReplyCenter.handle(reply, userInfo: info)
                completionHandler()
            }
            return
        }
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let value = response.notification.request.content.userInfo["workoutID"] as? String,
           let id = UUID(uuidString: value) {
            UserDefaults.standard.set(id.uuidString, forKey: Self.pendingKey)
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.tapped, object: id) }
        }
        completionHandler()
    }
}
