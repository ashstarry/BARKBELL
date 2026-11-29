// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Intents
import UIKit
import UserNotifications

// TASK-014 Part A (`docs/02` §5.38): the coach is a person, and every notification the coach already sends — the
// training-day nudge, the forgotten-workout notice, the rest-over alert — is a text from that person.
//
// Two looks, one content:
// - Message style (the build carries Communication Notifications, `BARKBELL_COACH_MESSAGES = YES`): an incoming
//   `INSendMessageIntent` from the coach is donated and applied to the content (`updating(from:)`), so the lock screen
//   shows the coach's face as the sender's avatar (with the small app badge), the coach's name and the bare line.
// - Fallback (no capability, or applying the intent failed): an ordinary notification that still reads like the coach
//   texting — title = the coach's name, body = the bare line, the mood picture attached, nothing else around it.
// The quick replies are plain notification actions (`CoachReplies`), so they work in both looks.

/// The coach's face on a message (`ios/tools/coach_avatars.py` crops one per coach and mood).
enum CoachMood: String, CaseIterable, Sendable {
    case impatient, shout, waiting, care

    /// A training-day nudge: the first of a round checks the time, the second shouts, the "last call" waits.
    // DECISION: on the gentle tier (chill) the second nudge wears the care face instead of the shout — the gentle tier
    // never shouts (as on the widget) and its lines for that nudge are the soft ones.
    static func nudge(index: Int, level: String, tier: String) -> CoachMood {
        if level == "last" { return .waiting }
        if index == 0 { return .impatient }
        return tier == "chill" ? .care : .shout
    }

    /// The rest-over alert checks the time; the overtime alert two minutes later shouts (gentle tier: still the time).
    static func restOver(overtime: Bool, tier: String) -> CoachMood {
        overtime && tier != "chill" ? .shout : .impatient
    }

    // DECISION: the forgotten-workout notice is a care moment (the coach saved the workout for you): the care face.
    static let forgotten = CoachMood.care
}

/// What a message is about: decides its replies (the notification category).
enum CoachMessageKind: String, CaseIterable, Sendable {
    case nudge = "barkbell.coach.nudge"
    case forgotten = "barkbell.coach.forgotten"
    case restOver = "barkbell.coach.restOver"

    var category: String { rawValue }
    var replies: [CoachReply] {
        switch self {
        case .nudge: [.onMyWay, .notToday]
        case .forgotten: [.finishIt]
        case .restOver: [.plus30, .onIt]
        }
    }
}

/// One text from the coach.
struct CoachMessage: Equatable, Sendable {
    var kind: CoachMessageKind
    /// `mack`, `roxie`, `rocco` or `vera`.
    var coach: String
    /// The bare line, already resolved (tier, language, address, `{days}`).
    var line: String
    var mood: CoachMood
    /// `en` or `es` (the app's own language).
    var language: String = "en"

    /// The sender's name: the coach's first name, as everywhere else ("Mack").
    var sender: String { coach.capitalized }
    /// The asset with the coach's face in this mood (`App/Resources/CoachMessages.xcassets`).
    var avatarName: String { "msg_\(coach)_\(mood.rawValue)" }
    /// One conversation per coach: every text from the same coach lands in the same thread.
    var conversation: String { "barkbell.coach." + coach }
}

/// Builds the notification content of a coach message in the best look the build allows.
@MainActor struct CoachMessenger {
    enum Style: String, Equatable { case message, plain }
    struct Built {
        let content: UNNotificationContent
        let style: Style
        /// The intent the message style used (or tried); nil when the build has no capability.
        let intent: INSendMessageIntent?
    }

    /// The build carries Communication Notifications (`BarkbellCoachMessages` in Info.plist; see `project.yml`).
    var capability: Bool = CoachMessenger.buildCarriesCapability
    /// Donates the interaction and applies the intent (a seam for tests).
    var apply: @MainActor (UNMutableNotificationContent, INSendMessageIntent) async throws -> UNNotificationContent
        = CoachMessenger.systemApply
    /// PNG data of an avatar asset (a seam for tests).
    var avatar: @MainActor (String) -> Data? = CoachMessenger.bundledAvatar
    /// Where attachment copies are written (iOS moves each attached file into its own store).
    var attachments = FileManager.default.temporaryDirectory.appendingPathComponent("coach-messages", isDirectory: true)

    /// The app was launched by a UI test or for a screenshot (`-shell-testing`, `-ui-fixture…`): notifications it
    /// schedules carry no sound. A unit-test host is not quiet, so tests still see the sound a real launch gets.
    var quiet: Bool = CoachMessenger.quietLaunch
    static let quietLaunch: Bool = {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-shell-testing") || arguments.contains { $0.hasPrefix("-ui-fixt") }
    }()

    static var buildCarriesCapability: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "BarkbellCoachMessages") as? String) == "Messages"
    }

    /// The content for `message`, with the caller's thread, user info and sound kept in both looks.
    func content(_ message: CoachMessage, thread: String? = nil, userInfo: [AnyHashable: Any] = [:],
                 sound: UNNotificationSound? = .default) async -> Built {
        let base = UNMutableNotificationContent()
        base.title = message.sender
        base.body = message.line
        base.categoryIdentifier = message.kind.category
        if let thread { base.threadIdentifier = thread }
        var info = userInfo
        info["coach"] = message.coach
        info["mood"] = message.mood.rawValue
        base.userInfo = info
        // A test or screenshot launch never makes a sound: the simulator plays notification sounds through the
        // Mac's speakers, whatever the simulator's own volume says.
        base.sound = quiet ? nil : sound
        guard capability else { return Built(content: plain(base, message), style: .plain, intent: nil) }
        let intent = Self.intent(for: message, image: avatar(message.avatarName).map { INImage(imageData: $0) })
        do {
            let updated = try await apply(base, intent)
            return Built(content: updated, style: .message, intent: intent)
        } catch {
            return Built(content: plain(base, message), style: .plain, intent: intent)
        }
    }

    /// The ordinary look: the mood picture attached to the coach's name and line.
    private func plain(_ base: UNMutableNotificationContent, _ message: CoachMessage) -> UNNotificationContent {
        guard let content = base.mutableCopy() as? UNMutableNotificationContent else { return base }
        if let attachment = attachment(message) { content.attachments = [attachment] }
        return content
    }

    private func attachment(_ message: CoachMessage) -> UNNotificationAttachment? {
        guard let data = avatar(message.avatarName) else { return nil }
        do {
            try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
            let file = attachments.appendingPathComponent(message.avatarName + "-" + UUID().uuidString + ".png")
            try data.write(to: file)
            return try UNNotificationAttachment(identifier: "coach", url: file,
                                                options: [UNNotificationAttachmentOptionsTypeHintKey: "public.png"])
        } catch { return nil }
    }

    /// An incoming text from the coach to the athlete, one conversation per coach.
    static func intent(for message: CoachMessage, image: INImage?) -> INSendMessageIntent {
        let handle = INPersonHandle(value: message.conversation, type: .unknown)
        let coach = INPerson(personHandle: handle, nameComponents: nil, displayName: message.sender, image: image,
                             contactIdentifier: nil, customIdentifier: message.conversation, isMe: false,
                             suggestionType: .none)
        let intent = INSendMessageIntent(recipients: nil, outgoingMessageType: .outgoingMessageText, content: message.line,
                                         speakableGroupName: nil, conversationIdentifier: message.conversation,
                                         serviceName: nil, sender: coach, attachments: nil)
        if let image { intent.setImage(image, forParameterNamed: \.sender) }
        return intent
    }

    static func systemApply(_ content: UNMutableNotificationContent, _ intent: INSendMessageIntent) async throws
        -> UNNotificationContent {
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        try await interaction.donate()
        return try content.updating(from: intent)
    }

    static func bundledAvatar(_ name: String) -> Data? { UIImage(named: name)?.pngData() }
}
