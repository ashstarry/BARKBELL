// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

// TASK-014 Part C: icon unlocks are a moment. When an unlock rule of the icon picker (`AppIconChoice.unlocked(by:)`:
// longest streak 7 / 30 / 100 / 365, a perfect month, a legendary card) becomes true, the courtesy arbiter shows one
// small celebration (`CourtesyIconUnlock`) the next time the app lands on the Train tab with no workout live. Once per
// icon, ever: showing it marks the icon seen in `AppIconSeen`, the same set the Settings picker's "new" sticker reads.

extension AppIconChoice {
    /// Earned by a rule (not one of the free icons).
    var earned: Bool { streakDays != nil || self == .perfectMonth || self == .legendary }
}

enum AppIconUnlocks {
    /// The earned icon to celebrate now, in picker order, or nil. The first look ever (nothing recorded as seen yet,
    /// e.g. the update that brings this) records what is already earned without celebrating it, so nobody who arrives
    /// with a 40-day streak gets two parties at once.
    // DECISION: two icons earned at once (e.g. a 7-day and a perfect month) are celebrated one per day, in picker
    // order: the arbiter shows at most one moment a day.
    static func due(_ facts: AppIconFacts, seen: AppIconSeen) -> AppIconChoice? {
        let unlocked = AppIconChoice.allCases.filter { $0.unlocked(by: facts) }
        guard let known = seen.seen else {
            seen.markSeen(unlocked)
            return nil
        }
        return unlocked.first { $0.earned && !known.contains($0.rawValue) }
    }
}
