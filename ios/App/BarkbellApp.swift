// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import DesignSystem
import SwiftData
import SwiftUI
import UserNotifications

@main
struct BarkbellApp: App {
    @UIApplicationDelegateAdaptor(TrainingAppDelegate.self) private var delegate
    private let store: Result<ModelContainer, Error>

    private let systemServices: WorkoutSystemServices?
    private let widgetSnapshots: WidgetSnapshotWriter?
    /// TASK-018: private iCloud sync (inert in the local build, test hosts, UI tests and fixtures).
    private let cloud: CloudSync

    init() {
        // DECISION: UI verification uses an isolated in-memory gym.
        #if DEBUG
        let ephemeral = ProcessInfo.processInfo.arguments.contains("-shell-testing")
        if ephemeral && ProcessInfo.processInfo.arguments.contains("-training-fresh") {
            if ProcessInfo.processInfo.arguments.contains("-training-system-rest") {
                // A previous debug nudge can group the next alert into the same SpringBoard cell.
                // Begin this isolated deadline test with no delivered BARKBELL alerts.
                UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            }
            try? SetupDraft.clear()
            UserDefaults.standard.removeObject(forKey: "training.starterPending")
            UserDefaults.standard.removeObject(forKey: "training.rest.system.v1")
        }
        #else
        let ephemeral = false
        #endif
        #if DEBUG
        let cloudFixture = CloudFixture.requested
        let cloud = cloudFixture == nil ? CloudSync.launch() : CloudFixture.service()
        #else
        let cloud = CloudSync.launch()
        #endif
        self.cloud = cloud
        #if DEBUG
        // One-time CloudKit setup (2026-11-30): `-init-cloudkit-schema` writes every synced record type to the
        // development environment, then the schema is deployed to production in the CloudKit console.
        if ProcessInfo.processInfo.arguments.contains("-init-cloudkit-schema"), let id = cloud.storeContainerIdentifier {
            do {
                try BarkbellStore.initializeCloudKitSchema(containerIdentifier: id)
                print("CLOUDKIT_SCHEMA: done for \(id)")
            } catch {
                print("CLOUDKIT_SCHEMA: failed \(error)")
            }
        }
        #endif
        store = Result {
            let container = try BarkbellStore.makeContainer(
                inMemory: ephemeral, cloudContainerIdentifier: ephemeral ? nil : cloud.storeContainerIdentifier)
            #if DEBUG
            // Reset only the explicit ephemeral UI-test fixture before starting a fresh-install journey.
            if ephemeral && ProcessInfo.processInfo.arguments.contains("-training-fresh") {
                try BarkbellStore.reset(container)
            }
            #endif
            return container
        }
        // An ephemeral test gym must not inherit permission to export its sample history.
        #if DEBUG
        let systemDefaults = ephemeral ? UserDefaults(suiteName: UUID().uuidString)! : .standard
        #else
        let systemDefaults = UserDefaults.standard
        #endif
        systemServices = (try? store.get()).map { WorkoutSystemServices(container:$0,defaults:systemDefaults) }
        widgetSnapshots = WidgetSnapshotWriter.start(container: try? store.get(), ephemeral: ephemeral)
        LiveWorkout.shared.boot(container: try? store.get())
        // WATCH-002: the Apple Watch link starts at launch (also a background launch the watch caused); it opens the
        // training store the shell then uses. Never in UI tests, screenshot fixtures or a unit-test host.
        // TASK-018: on a new phone it waits until the search for the gym in iCloud is over (at once otherwise).
        if let container = try? store.get() {
            cloud.start(container: container)
            if !ephemeral { BackupExclusions.apply() }
            #if DEBUG
            if let cloudFixture { CloudFixture.deliver(cloudFixture, into: container, service: cloud) }
            #endif
            #if BARKBELL_ADMIN
            // TASK-019: the admin panel's system services and iCloud service.
            AdminCenter.shared.systemServices = systemServices
            AdminCenter.shared.cloud = cloud
            #endif
            let health = systemServices?.healthWriter
            cloud.whenReady {
                PhoneWatchService.launch(container: container)
                PhoneWatchService.shared?.health = health
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch store {
                case .success(let container):
                    ShellRoot().modelContainer(container).environment(systemServices).environment(cloud)
                        .overlay { CloudNewsOverlay().environment(cloud) }
                case .failure:
                    ContentUnavailableView("Couldn’t open your gym", systemImage: "externaldrive",
                                           description: Text("Close BARKBELL and try again."))
                }
            }
            .bbFoilMotionScope()
            // TASK-031: every shared key style clicks through the app's engine.
            .soundEngine(.shared)
            .preferredColorScheme(.dark)
            .tint(BBColor.lime)
        }
    }
}
