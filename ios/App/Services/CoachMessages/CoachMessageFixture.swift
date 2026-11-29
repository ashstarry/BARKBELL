// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG
import CoachDirector
import Foundation
import UserNotifications

/// DEBUG: one text from the coach, a few seconds after launch, built by the real `CoachMessenger` from the delivered
/// line packs, so the lock-screen look (and its quick replies) can be screenshotted without waiting for a training day.
/// `-coach-message early|late|last|forgotten|restOver|overtime` with `-coach-message-coach mack|roxie|rocco|vera`,
/// `-coach-message-tier chill|drill|savage`, `-coach-message-lang en|es`, `-coach-message-delay <seconds>` (default 6).
/// Silent (no sound), and every delivered BARKBELL notification is cleared first so each shot shows one message.
enum CoachMessageFixture {
    static func startIfAsked() {
        let args = ProcessInfo.processInfo.arguments
        func value(_ flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        }
        guard let kind = value("-coach-message") else { return }
        let coach = value("-coach-message-coach") ?? "mack", tier = value("-coach-message-tier") ?? "drill"
        let language = value("-coach-message-lang") ?? "en"
        let delay = Double(value("-coach-message-delay") ?? "") ?? 6
        Task { @MainActor in await send(kind, coach: coach, tier: tier, language: language, delay: delay) }
    }

    @MainActor static func send(_ kind: String, coach: String, tier: String, language: String, delay: Double) async {
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        CoachReplies.register(language: language)
        guard let pack = LocalCoachState.pack, let message = message(kind, coach: coach, tier: tier, language: language, pack: pack)
        else { return }
        var info: [AnyHashable: Any] = ["fixture": kind]
        if message.kind != .nudge { info["workoutID"] = UUID().uuidString }
        let built = await CoachMessenger().content(message, thread: message.kind == .nudge ? "barkbell.nudge" : nil,
                                                   userInfo: info, sound: nil)
        try? await center.add(UNNotificationRequest(identifier: "barkbell.fixture.message", content: built.content,
                                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)))
        // `-coach-message-again <seconds>`: the same text once more (a banner to pull open on the home screen).
        if let again = Double(ProcessInfo.processInfo.arguments.firstIndex(of: "-coach-message-again")
            .flatMap { ProcessInfo.processInfo.arguments.indices.contains($0 + 1) ? ProcessInfo.processInfo.arguments[$0 + 1] : nil } ?? "") {
            let twin = await CoachMessenger().content(message, thread: message.kind == .nudge ? "barkbell.nudge" : nil,
                                                      userInfo: info, sound: nil)
            try? await center.add(UNNotificationRequest(identifier: "barkbell.fixture.message.again", content: twin.content,
                                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay + again, repeats: false)))
        }
    }

    static func message(_ kind: String, coach: String, tier: String, language: String, pack: LinePack) -> CoachMessage? {
        let lang: Language = language.hasPrefix("es") ? .es : .en
        func line(_ scenario: Scenario) -> String? {
            pack.lines.filter { $0.coach.rawValue == coach && $0.tier.rawValue == tier && $0.scenario == scenario }
                .map { $0.text[lang].resolve(.neutral).replacingOccurrences(of: "{days}", with: "3")
                    .replacingOccurrences(of: "{overtime}", with: "45").replacingOccurrences(of: "{seconds}", with: "45") }
                .first { !$0.contains("{") }
        }
        switch kind {
        case "early", "late", "last":
            let index = kind == "early" ? 0 : kind == "late" ? 1 : 2
            let scenario: Scenario = kind == "early" ? .notifyEarly : kind == "late" ? .notifyLate : .notifyLast
            return line(scenario).map {
                CoachMessage(kind: .nudge, coach: coach, line: $0, mood: .nudge(index: index, level: kind, tier: tier),
                             language: language)
            }
        case "forgotten":
            return line(.forgotten).map { RestNotifications.message(.forgotten, coach: coach, tier: tier, language: language, line: $0) }
        case "restOver", "overtime":
            return line(.backgroundOver).map {
                RestNotifications.message(kind == "overtime" ? .overtime : .timer, coach: coach, tier: tier, language: language, line: $0)
            }
        default:
            return nil
        }
    }
}
#endif
