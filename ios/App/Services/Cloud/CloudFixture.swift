// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG
import BarkbellData
import Foundation
import SwiftData

/// `-shell-testing -cloud-fixture <welcome | late | none>`: the new-phone flow without iCloud (TASK-018 "Do" 5).
/// A second in-memory store holds a sample gym ("the other phone"); the `CloudRemoteSimulator` delivers it into the
/// app's in-memory store as an import after 2 s (`welcome`: inside the 8-second search), after 11 s (`late`: onboarding
/// is already up, the gym takes over with one coach line), or never (`none`: onboarding after 8 s).
@MainActor enum CloudFixture {
    enum Kind: String { case welcome, late, none }

    static var requested: Kind? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-cloud-fixture"), args.indices.contains(i + 1) else { return nil }
        return Kind(rawValue: args[i + 1])
    }

    private static var keep: [AnyObject] = []

    /// A cloud-mode service with a signed-in account and a fake delete; nothing reaches CloudKit.
    static func service() -> CloudSync {
        let suite = UserDefaults(suiteName: "cloud.fixture." + UUID().uuidString)!
        let service = CloudSync(mode: .cloud("iCloud.fixture"), defaults: suite, probe: FixedAccount(.available),
                                eraser: FixedEraser(succeeds: true))
        CloudSync.install(service)
        return service
    }

    /// Schedule the delivery into `container` (call after `service.start`).
    static func deliver(_ kind: Kind, into container: ModelContainer, service: CloudSync) {
        guard kind != .none else { return }
        do {
            let remote = try BarkbellStore.makeContainer(inMemory: true)
            try DemoSeed.populate(in: remote, endingAt: .now)
            let simulator = CloudRemoteSimulator()
            let other = simulator.device(remote)
            try simulator.push(other)
            let here = simulator.device(container)
            keep = [simulator, other, here, remote]
            let delay: Duration = kind == .welcome ? .seconds(2) : .seconds(11)
            Task { @MainActor in
                try? await Task.sleep(for: delay)
                try? simulator.pull(here)
                service.handle(MirroringEvent(kind: .importing, finished: true, succeeded: true))
            }
        } catch {
            assertionFailure("cloud fixture: \(error)")
        }
    }
}
#endif
