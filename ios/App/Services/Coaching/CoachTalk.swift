// SPDX-License-Identifier: AGPL-3.0-only
import CoachDirector
import Foundation

/// TASK-033: Settings › Sound › "Coach talk" (Quiet / Normal / Chatty), on this device only.
enum CoachTalk {
    static let key = "coach.talk"

    /// The stored choice (default Normal).
    static var current: CoachSettings.Talk { read(.standard) }

    /// The stored choice. Before TASK-033 the row was "Speech balloons": a stored "Key ones" or "None" kept the small
    /// talk away, so it reads as Quiet until the row is set again.
    static func read(_ defaults: UserDefaults) -> CoachSettings.Talk {
        if let raw = defaults.string(forKey: key), let talk = CoachSettings.Talk(rawValue: raw) { return talk }
        switch defaults.string(forKey: SoundPanel.balloonsKey) {
        case "important", "hidden": return .quiet
        default: return .normal
        }
    }
}
