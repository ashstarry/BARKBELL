// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Network
import Observation
import OSLog
import UIKit

/// The eight full voice packs (`docs/02` §5.38, TASK-013): which ones are on this device, which one is coming, and
/// fetching the current coach's pack quietly in the background. Never asks the user, never shows an error.
///
/// Triggers: `choose` when the coach is confirmed in onboarding and whenever `CoachSession.configure` sees the
/// profile (app start, coach or language changed in Settings); `resume` when the app comes back to the foreground.
/// One download at a time; the current coach's pack first, then packs chosen earlier in this run that are still
/// missing. A delivered pack is copied into Application Support, checked against the bundled index (file count and
/// sizes), marked ready, and only then is the system's copy released. A failed pack is fetched again after 1 min,
/// then 5 min, then at the next launch (a returning network connection retries a waiting pack at once).
@MainActor @Observable
final class VoicePackManager {
    /// `log stream --predicate 'subsystem == "<the app's bundle id>" AND category == "voice"'` (no user data).
    nonisolated static let log = Logger(subsystem: BuildIdentity.bundleID, category: "voice")

    /// What a Settings row shows for a pack.
    enum Status: Equatable {
        /// Only the built-in starter clips ("Basics built in").
        case basics
        /// Next in line ("Downloading 0 %").
        case queued
        /// 0…1.
        case downloading(Double)
        /// The last try found no network ("Waiting for a connection").
        case waiting
        /// Downloaded and verified ("Full voice · 18 MB").
        case ready
    }

    /// The pack of the coach and language in use.
    private(set) var current: VoicePackID?
    private var live: [VoicePackID: Status] = [:]
    /// Bumped when a pack lands on or leaves the disk, so views reading `status` redraw.
    private var revision = 0

    @ObservationIgnored let index: VoicePackIndex?
    @ObservationIgnored let library: VoiceLibrary
    @ObservationIgnored let source: any VoicePackSource
    /// Off in a unit-test host, so tests own every download they see.
    @ObservationIgnored let enabled: Bool
    /// The waits after the first and the second failure; after that, the next launch.
    @ObservationIgnored let backoff: [Duration]
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var queue: [VoicePackID] = []
    @ObservationIgnored private var running: (id: VoicePackID, task: Task<Void, Never>)?
    @ObservationIgnored private var failures: [VoicePackID: Int] = [:]
    /// Packs waiting out a back-off, or parked until the next launch.
    @ObservationIgnored private var holding: Set<VoicePackID> = []
    @ObservationIgnored private var retries: [VoicePackID: Task<Void, Never>] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var online: Bool?

    init(index: VoicePackIndex?, library: VoiceLibrary, source: any VoicePackSource, enabled: Bool = true,
         backoff: [Duration] = [.seconds(60), .seconds(300)],
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.index = index
        self.library = library
        self.source = source
        self.enabled = enabled
        self.backoff = backoff
        self.sleep = sleep
    }

    /// The app's manager: the App Store's On-Demand Resources in Release, the packs embedded in the app in Debug.
    static let shared: VoicePackManager = {
        let manager = live()
        manager.observeSystem()
        return manager
    }()

    private static func live() -> VoicePackManager {
        #if DEBUG
        let info = ProcessInfo.processInfo
        // A unit-test host must not download behind the tests' backs.
        let enabled = info.environment["XCTestConfigurationFilePath"] == nil
        let args = info.arguments
        func value(_ name: String) -> String? {
            args.firstIndex(of: name).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        }
        if args.contains("-voice-reset") { try? FileManager.default.removeItem(at: VoiceLibrary.shared.packsRoot) }
        let source: any VoicePackSource
        if value("-voice-source") == "system" {
            source = SystemVoicePackSource()
        } else {
            // DECISION: Debug serves the embedded asset packs through the local source, so speed and failure can be
            // chosen (`-voice-bytes-per-second 400000`, `-voice-fail offline|short|broken`); `-voice-source system`
            // runs the On-Demand Resources code against the same embedded packs.
            source = LocalVoicePackSource(roots: LocalVoicePackSource.embeddedRoots(),
                                          bytesPerSecond: value("-voice-bytes-per-second").flatMap(Double.init),
                                          always: value("-voice-fail").flatMap(LocalVoicePackSource.Failure.init))
        }
        return VoicePackManager(index: .bundled, library: .shared, source: source, enabled: enabled)
        #else
        // A build installed by hand (the founder's device builds, `tools/release/install_device.sh`) carries the asset
        // packs inside the app and has no App Store to ask: read them straight from the bundle. A store build has
        // no such folder and uses On-Demand Resources.
        let embedded = LocalVoicePackSource.embeddedRoots().dropLast()
        if !embedded.isEmpty {
            return VoicePackManager(index: .bundled, library: .shared, source: LocalVoicePackSource(roots: Array(embedded)))
        }
        return VoicePackManager(index: .bundled, library: .shared, source: SystemVoicePackSource())
        #endif
    }

    // MARK: what the screens read

    /// The row status of a pack.
    func status(_ id: VoicePackID) -> Status {
        _ = revision
        if let status = live[id] { return status }
        return library.isMarkedReady(id) ? .ready : .basics
    }

    /// The pack's download size from the bundled index.
    func bytes(_ id: VoicePackID) -> Int64? { index?.pack(id)?.bytes }

    // MARK: triggers

    /// The coach and language in use. A new pair becomes the current pack and is fetched first unless it is
    /// already complete on the device. Calling again with the same pair only refetches a pack that disappeared.
    func choose(coach: String, language: String) {
        let id = VoicePackID(coach: coach, language: language)
        let changed = current != id
        current = id
        guard enabled, index?.pack(id) != nil else { return }
        if changed {
            failures[id] = nil
            release(id)
            want(id)
        } else if !library.isMarkedReady(id), running?.id != id, !queue.contains(id), !holding.contains(id) {
            // Same pair, but its pack is gone (e.g. "Delete my data") and nothing is fetching it.
            want(id)
        }
    }

    /// App start (`launch`) or back in the foreground: fetch the current pack if it is missing or incomplete. A
    /// launch also forgets earlier failures; the foreground waits out a running back-off.
    func resume(launch: Bool) {
        guard enabled, let id = current else { return }
        if launch {
            failures.removeAll()
            for held in holding { release(held) }
        }
        if holding.contains(id) { return }
        want(id)
    }

    /// Removes a downloaded (or coming) pack that is not the current one. It comes back by itself when that coach
    /// is picked again.
    func remove(_ id: VoicePackID) {
        guard id != current else { return }
        queue.removeAll { $0 == id }
        if running?.id == id { running?.task.cancel() }
        release(id)
        failures[id] = nil
        live[id] = nil
        library.remove(id)
        revision += 1
    }

    // MARK: the queue

    private func want(_ id: VoicePackID) {
        guard let pack = index?.pack(id) else { return }
        if library.isComplete(pack) {
            queue.removeAll { $0 == id }
            live[id] = nil
            return
        }
        if library.isMarkedReady(id) {
            // Incomplete on disk (a file went missing): discard and fetch again.
            library.remove(id)
            revision += 1
        }
        queue.removeAll { $0 == id }
        queue.insert(id, at: id == current ? 0 : min(1, queue.count))
        if running?.id == id { return }
        if live[id] == nil || live[id] == .basics { live[id] = .queued }
        if let other = running, other.id != current, id == current {
            // The current coach goes first: stop the other download; it stays in line right behind.
            other.task.cancel()
        }
        pump()
    }

    private func pump() {
        guard enabled, running == nil, let next = queue.first(where: { !holding.contains($0) }),
              let pack = index?.pack(next) else { return }
        if live[next] != .waiting { live[next] = .downloading(0) }
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.run(pack)
        }
        running = (id: next, task: task)
    }

    private func run(_ pack: VoicePackIndex.Pack) async {
        let id = pack.id
        Self.log.info("fetch \(pack.tag, privacy: .public)")
        do {
            let report: @MainActor (Double) -> Void = { [weak self] fraction in self?.progressed(id, fraction) }
            let delivery = try await source.fetch(pack, progress: report)
            do {
                let library = self.library
                try await Task.detached { try library.install(from: delivery.folder, pack: pack) }.value
                delivery.release()
                // Removed (or replaced by another coach) while it was being copied: do not keep it.
                if Task.isCancelled, !queue.contains(id) {
                    library.remove(id)
                    throw CancellationError()
                }
            } catch {
                delivery.release()
                throw error
            }
            Self.log.info("ready \(pack.tag, privacy: .public)")
            finished(id)
        } catch is CancellationError {
            if running?.id == id { running = nil }
            live[id] = queue.contains(id) ? .queued : nil
        } catch {
            Self.log.error("failed \(pack.tag, privacy: .public): \(String(describing: error), privacy: .public)")
            if running?.id == id { running = nil }
            failed(id, offline: (error as? VoicePackSourceError) == .offline)
        }
        pump()
    }

    private func progressed(_ id: VoicePackID, _ fraction: Double) {
        guard running?.id == id else { return }
        let next = Status.downloading(min(1, max(0, fraction)))
        if case .downloading(let old) = live[id], Int(old * 100) == Int(fraction * 100) { return }
        live[id] = next
    }

    private func finished(_ id: VoicePackID) {
        if running?.id == id { running = nil }
        queue.removeAll { $0 == id }
        failures[id] = nil
        live[id] = nil
        revision += 1
    }

    private func failed(_ id: VoicePackID, offline: Bool) {
        let count = (failures[id] ?? 0) + 1
        failures[id] = count
        live[id] = offline ? .waiting : .basics
        holding.insert(id)
        guard count <= backoff.count else { return }   // parked until the next launch (or a returning network)
        let delay = backoff[count - 1]
        retries[id] = Task { [weak self, sleep] in
            do { try await sleep(delay) } catch { return }
            self?.retryDue(id)
        }
    }

    private func retryDue(_ id: VoicePackID) {
        guard holding.contains(id) else { return }
        release(id)
        if live[id] == .basics { live[id] = .queued }
        pump()
    }

    private func release(_ id: VoicePackID) {
        holding.remove(id)
        retries.removeValue(forKey: id)?.cancel()
    }

    /// The network came back: a pack waiting for a connection tries again now.
    func connectionReturned() {
        for id in holding where live[id] == .waiting { release(id) }
        pump()
    }

    private func observeSystem() {
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resume(launch: false) }
        })
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let now = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let before = self.online
                self.online = now
                if now, before == false { self.connectionReturned() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "app.barkbell.voice.network"))
        self.monitor = monitor
    }
}
