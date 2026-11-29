// SPDX-License-Identifier: AGPL-3.0-only
import ActivityKit
import BarkbellData
import Foundation
import SwiftData
import UserNotifications

/// The notification centre as the wipe needs it (a fake in tests).
protocol WipeNotificationCentre {
    func removeAllPendingNotificationRequests()
    func removeAllDeliveredNotifications()
}
extension UNUserNotificationCenter: WipeNotificationCentre {}

/// Settings → Data → "Delete my data": erases everything BARKBELL keeps on this iPhone and leaves the app as on its
/// first launch (the shell then shows the first onboarding screen because no profile exists).
///
/// What goes: every SwiftData record in both stores (workouts, plans, the programme and active-workout journals,
/// cards, packs, deck, scores, streak, coach history, trades, body and Health-derived records — `BarkbellStore.reset`),
/// the device-only files (coach director state, sleep diary, unfinished setup draft, downloaded coach voices), every preference in the app's
/// defaults (reminder switch, Health switches, voice volume, balloon mode, rest timer state…), every pending and
/// delivered notification, the rest Live Activity, and the alternate app icon. Workouts already saved to Apple Health
/// stay in Apple Health (the user removes them there).
///
/// In the iCloud build the local delete reaches iCloud through mirroring, and the gym is also deleted from the
/// user's private iCloud database directly (`CloudSync.eraseCloudGym`), so it does not come back; if iCloud cannot
/// be reached the local wipe still happens and the cloud delete is retried at the next launch before anything is
/// imported (TASK-018).
@MainActor struct DataWipe {
    let container: ModelContainer
    let defaults: UserDefaults
    /// The defaults domain to remove (the bundle identifier for `.standard`, the suite name in tests).
    let defaultsDomain: String
    /// Application Support folders that hold device-only state.
    let folders: [URL]
    let notifications: any WipeNotificationCentre
    let endLiveActivities: @MainActor () async -> Void
    let resetIcon: @MainActor () async -> Void
    /// The iCloud copy (last, after the defaults are gone, so its retry flag survives). Nil in the local build.
    var eraseCloud: (@MainActor () async -> Void)? = nil

    /// The app's own stores.
    static func live(container: ModelContainer) -> DataWipe {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return DataWipe(
            container: container, defaults: .standard, defaultsDomain: Bundle.main.bundleIdentifier ?? BuildIdentity.bundleID,
            // "VoicePacks": the downloaded full coach voices (TASK-013); the built-in starter voice stays in the app.
            folders: ["DeviceCoach", "DeviceSleep", "TrainingSetupDraft", "VoicePacks"].map { support.appendingPathComponent($0, isDirectory: true) },
            notifications: UNUserNotificationCenter.current(),
            endLiveActivities: {
                for activity in Activity<BarkbellRestAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            },
            resetIcon: { try? await AppIconSwitcher.set(.main) },
            eraseCloud: cloudErase)
    }

    /// The cloud step of the live wipe: nil in the local build.
    private static var cloudErase: (@MainActor () async -> Void)? {
        guard let cloud = CloudSync.shared, cloud.isCloudBuild else { return nil }
        return { await cloud.eraseCloudGym() }
    }

    func run() async throws {
        // System surfaces first, so nothing fires from a workout that no longer exists.
        notifications.removeAllPendingNotificationRequests()
        notifications.removeAllDeliveredNotifications()
        await endLiveActivities()
        try BarkbellStore.reset(container)
        let files = FileManager.default
        for folder in folders where files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }
        defaults.removePersistentDomain(forName: defaultsDomain)
        await resetIcon()
        await eraseCloud?()
    }
}
