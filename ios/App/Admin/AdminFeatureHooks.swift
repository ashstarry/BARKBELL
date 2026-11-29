// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// The admin panel's doors into two features built beside it (TASK-019 connection points): the courtesy moments
/// (TASK-017) and the coach voice packs (TASK-013). Registered by `ShellRoot` in the admin build.

/// Courtesy moments on the real queue and host: each one can be put on screen at once, whatever the rules say.
@MainActor final class AdminCourtesyHook: AdminFeatureHook {
    private weak var queue: CourtesyQueue?
    init(queue: CourtesyQueue) { self.queue = queue }

    private var moments: [(name: String, moment: CourtesyMoment)] {
        [("rating", .rating), ("whatsNew", .whatsNew(version: queue?.version ?? "0.1"))]
            + CourtesyMilestone.allCases.map { ("milestone." + $0.rawValue, .milestone($0)) }
            + CourtesyHint.allCases.map { ("hint." + $0.rawValue, .hint($0)) }
            // TASK-014 Part C: the icon-unlock moment for every earned icon (it also clears that icon's "new" sticker).
            + AppIconChoice.allCases.filter(\.earned).map { ("iconUnlock." + $0.rawValue, .iconUnlock($0.rawValue)) }
    }

    var states: [String] { moments.map(\.name) }

    func show(_ state: String) -> String {
        guard let queue else { return "Courtesy is not running." }
        guard let moment = moments.first(where: { $0.name == state })?.moment else { return "No moment \(state)." }
        queue.close()
        queue.present(moment, CourtesyFacts(now: AppClock.now()))
        return "\(state) is on screen under this panel: close the panel to see it. It counts as shown today."
    }

    func reset() -> String {
        guard let queue else { return "Courtesy is not running." }
        queue.close()
        queue.replaceState(CourtesyState())
        return "Courtesy state reset: nothing shown, nothing declined, milestones start again."
    }
}

/// Voice packs: what is on the device, removing the other coaches' packs, fetching the current coach's again.
@MainActor final class AdminVoiceHook: AdminFeatureHook {
    private let voices: VoicePackManager
    init(voices: VoicePackManager) { self.voices = voices }

    var states: [String] { ["status", "remove the other coaches' packs"] }

    private var profile: (coach: String, language: String) {
        let profile = try? AdminCenter.shared.actions?.profile()
        return (profile?.coachID ?? "mack", profile?.languageCode ?? "en")
    }
    private func ids(_ language: String) -> [VoicePackID] {
        ["mack", "roxie", "rocco", "vera"].map { VoicePackID(coach: $0, language: language) }
    }

    func show(_ state: String) -> String {
        let (coach, language) = profile
        if state == "status" {
            return ids(language).map { "\($0): \(String(describing: voices.status($0)))" }.joined(separator: " · ")
        }
        for id in ids(language) where id.coach != coach { voices.remove(id) }
        return "Removed the other coaches' packs; \(coach) keeps its voice. Pick a coach to fetch theirs again."
    }

    func reset() -> String {
        let (coach, language) = profile
        voices.choose(coach: coach, language: language)
        return "Asked for \(coach)'s full voice again (Settings → Sound → Voices shows the progress)."
    }
}
