// SPDX-License-Identifier: AGPL-3.0-only
import CloudKit
import CoreData
import Foundation

/// Which build this is: the container comes from the `BARKBELL_ICLOUD_CONTAINER` build setting (git-ignored
/// `ios/Local.xcconfig`) through the Info.plist key `BarkbellICloudContainer`. Empty → the local build.
enum CloudConfiguration {
    static let infoKey = "BarkbellICloudContainer"

    /// The container in this build's Info.plist, if any.
    static var containerIdentifier: String? {
        let value = (Bundle.main.object(forInfoDictionaryKey: infoKey) as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        return value.isEmpty || value.hasPrefix("$(") ? nil : value
    }

    /// Unit-test hosts, UI tests and screenshot fixtures always run locally (they must never touch a real iCloud).
    static func mode(processInfo: ProcessInfo = .processInfo) -> CloudSync.Mode {
        if processInfo.environment["XCTestConfigurationFilePath"] != nil { return .local }
        #if DEBUG
        // UI tests and screenshot fixtures (Debug builds only; TASK-019 keeps test flags out of the normal Release app).
        if processInfo.arguments.contains("-shell-testing") || processInfo.isFreshGalleryFixture { return .local }
        #endif
        return containerIdentifier.map(CloudSync.Mode.cloud) ?? .local
    }
}

// MARK: - Account

/// What CloudKit says about the account (a fake in tests).
protocol CloudAccountProbe {
    func status() async -> CloudSync.Account
}

struct FixedAccount: CloudAccountProbe {
    let value: CloudSync.Account
    init(_ value: CloudSync.Account) { self.value = value }
    func status() async -> CloudSync.Account { value }
}

struct CloudKitAccountProbe: CloudAccountProbe {
    /// Posted when the device's iCloud account changes (sign in / out, the app's switch).
    static let changed = Notification.Name.CKAccountChanged
    let containerIdentifier: String

    func status() async -> CloudSync.Account {
        do {
            switch try await CKContainer(identifier: containerIdentifier).accountStatus() {
            case .available: return .available
            // DECISION: CloudKit reports "no account" both when nobody is signed in and when iCloud is switched off
            // for the app; an identity token means somebody is signed in, so the app's switch must be off.
            case .noAccount: return FileManager.default.ubiquityIdentityToken == nil ? .signedOut : .appOff
            case .restricted: return .appOff
            case .temporarilyUnavailable: return .unavailable
            case .couldNotDetermine: return .unknown
            @unknown default: return .unknown
            }
        } catch {
            return .unknown
        }
    }
}

// MARK: - Mirroring events

/// One SwiftData / Core Data mirroring event, reduced to what the service needs.
struct MirroringEvent: Equatable {
    enum Kind: Equatable { case setup, importing, exporting }
    var kind: Kind
    var finished: Bool
    var succeeded: Bool
}

/// Observes `NSPersistentCloudKitContainer.eventChangedNotification` (SwiftData's CloudKit store posts it) on the
/// main actor.
final class MirroringEvents {
    private var token: NSObjectProtocol?

    init(_ handler: @escaping @MainActor (MirroringEvent) -> Void) {
        token = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                as? NSPersistentCloudKitContainer.Event else { return }
            let kind: MirroringEvent.Kind
            switch event.type {
            case .setup: kind = .setup
            case .import: kind = .importing
            case .export: kind = .exporting
            @unknown default: return
            }
            let value = MirroringEvent(kind: kind, finished: event.endDate != nil, succeeded: event.succeeded)
            MainActor.assumeIsolated { handler(value) }
        }
    }

    deinit { if let token { NotificationCenter.default.removeObserver(token) } }
}

// MARK: - Cloud delete

/// Deletes the gym from the user's private iCloud database (a fake in tests).
protocol CloudGymErasing {
    /// True when nothing of the gym is left in iCloud (also when there never was anything).
    func erase() async -> Bool
}

struct FixedEraser: CloudGymErasing {
    var succeeds: Bool
    func erase() async -> Bool { succeeds }
}

/// Deletes every record in the zone SwiftData mirrors into. Other devices import the deletions like any other
/// change (deleting the zone instead would make them upload their copy again).
struct CloudKitGymEraser: CloudGymErasing {
    let containerIdentifier: String
    /// The zone Core Data / SwiftData mirroring uses in the private database.
    static let zone = CKRecordZone.ID(zoneName: "com.apple.coredata.cloudkit.zone", ownerName: CKCurrentUserDefaultName)

    func erase() async -> Bool {
        let database = CKContainer(identifier: containerIdentifier).privateCloudDatabase
        do {
            var ids: [CKRecord.ID] = []
            var token: CKServerChangeToken?
            var more = true
            while more {
                let changes = try await database.recordZoneChanges(inZoneWith: Self.zone, since: token, desiredKeys: [])
                ids.append(contentsOf: changes.modificationResultsByID.keys)
                token = changes.changeToken
                more = changes.moreComing
            }
            var start = 0
            while start < ids.count {
                let batch = Array(ids[start..<min(ids.count, start + 300)])
                let result = try await database.modifyRecords(saving: [], deleting: batch, savePolicy: .allKeys, atomically: false)
                for (_, outcome) in result.deleteResults {
                    if case .failure(let error) = outcome, (error as? CKError)?.code != .unknownItem { return false }
                }
                start += 300
            }
            return true
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            return true
        } catch {
            return false
        }
    }
}

// MARK: - Live workouts

/// The workouts this device started (device-only, `DeviceOnlyState`). In the cloud build a running workout that
/// arrived from another device is never resumed, auto-finished or taken over here; it shows up as history when the
/// other device ends it. The local build never enforces this (every workout is this device's).
enum LiveWorkoutClaims {
    static let key = "cloud.liveWorkouts.v1"
    /// Set by `CloudSync.start` in the cloud build.
    static var enforced = false
    static var defaults: UserDefaults = .standard

    /// This device started the workout (the hook in `TrainingStore`'s start).
    static func claim(_ id: UUID) {
        var ids = claimed
        guard ids.insert(id.uuidString).inserted else { return }
        defaults.set(Array(ids).sorted(), forKey: key)
    }

    /// Whether this device may treat the running workout as its own.
    static func isHere(_ id: UUID) -> Bool { !enforced || claimed.contains(id.uuidString) }

    /// Forget workouts that are no longer running.
    static func prune(running: Set<UUID>) {
        let keep = claimed.filter { running.contains(UUID(uuidString: $0) ?? UUID()) }
        if keep != claimed { defaults.set(Array(keep).sorted(), forKey: key) }
    }

    private static var claimed: Set<String> { Set(defaults.stringArray(forKey: key) ?? []) }
}

// MARK: - Device backup

/// Folders that must never eat the user's iCloud backup storage: downloaded voice packs and caches are fetched or
/// rebuilt again. (The device-only folders of `DeviceOnlyState` are excluded where they are created.)
enum BackupExclusions {
    /// The folder downloaded voice packs go in (TASK-013 copies each pack here).
    static var voicePacks: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoicePacks", isDirectory: true)
    }

    /// Mark the folders, creating the voice-pack folder if needed. Caches are never backed up by iOS; marked anyway.
    static func apply(fileManager: FileManager = .default) {
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        for var folder in [voicePacks, caches] {
            try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
        }
    }
}
