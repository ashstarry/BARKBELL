// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A pack handed over by a source: a folder holding the pack's files, valid until `release` is called.
struct VoicePackDelivery {
    let folder: URL
    let release: @MainActor () -> Void
}

enum VoicePackSourceError: Error, Equatable {
    /// No network: the row says "Waiting for a connection".
    case offline
    /// Anything else (out of space, unknown tag, a broken delivery): retried quietly later.
    case failed
}

/// Where full voice packs come from (TASK-013 point 8). The manager asks for one pack at a time.
@MainActor protocol VoicePackSource: AnyObject {
    /// Makes the pack's files available, reporting progress 0…1. Throws `VoicePackSourceError` or
    /// `CancellationError` (the task was cancelled: the pack is not wanted right now).
    func fetch(_ pack: VoicePackIndex.Pack, progress: @escaping @MainActor (Double) -> Void) async throws -> VoicePackDelivery
}

// MARK: - App Store (On-Demand Resources)

/// The real source: Apple's On-Demand Resources, one tag per pack (`voice-<coach>-<lang>`, `project.yml`). The App
/// Store hosts the asset packs; a Debug build embeds them in the app (`EMBED_ASSET_PACKS_IN_PRODUCT_BUNDLE`), so
/// this same code also runs in the simulator.
@MainActor final class SystemVoicePackSource: VoicePackSource {
    func fetch(_ pack: VoicePackIndex.Pack, progress: @escaping @MainActor (Double) -> Void) async throws -> VoicePackDelivery {
        let request = NSBundleResourceRequest(tags: [pack.tag])
        if await request.conditionallyBeginAccessingResources() == false {
            let observation = request.progress.observe(\.fractionCompleted, options: [.new]) { value, _ in
                let fraction = value.fractionCompleted
                Task { @MainActor in progress(fraction) }
            }
            defer { observation.invalidate() }
            do {
                try await withTaskCancellationHandler {
                    try await request.beginAccessingResources()
                } onCancel: {
                    request.progress.cancel()
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                VoicePackManager.log.error("odr \(pack.tag, privacy: .public): \(String(describing: error), privacy: .public)")
                throw Self.classify(error)
            }
        }
        guard let folder = request.bundle.url(forResource: pack.folder, withExtension: nil) else {
            VoicePackManager.log.error("odr \(pack.tag, privacy: .public): folder not in the bundle")
            request.endAccessingResources()
            throw VoicePackSourceError.failed
        }
        return VoicePackDelivery(folder: folder, release: { request.endAccessingResources() })
    }

    /// A URL-loading error anywhere in the chain means the device is offline (or the connection dropped).
    nonisolated static func classify(_ error: Error) -> VoicePackSourceError {
        var current: NSError? = error as NSError
        while let error = current {
            if error.domain == NSURLErrorDomain { return .offline }
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return .failed
    }
}

// MARK: - Local folder (Debug builds and tests)

/// Serves packs from a folder of `<coach>-<lang>/` folders at a chosen speed, failing on request, so every state of
/// the Settings rows can be shown and tested in the simulator. In a Debug build the folder is the asset packs the
/// build embedded (`OnDemandResources/` inside the app); tests give it their own folder.
@MainActor final class LocalVoicePackSource: VoicePackSource {
    enum Failure: String, Equatable {
        /// Throws `.offline`.
        case offline
        /// Delivers the pack without its last file (verification must reject it).
        case short
        /// Throws `.failed`.
        case broken
    }
    /// Folders to look in for `<coach>-<lang>/`, first match wins.
    var roots: [URL]
    /// nil: at once. Otherwise the download takes `pack.bytes / bytesPerSecond` seconds, in twenty steps.
    var bytesPerSecond: Double?
    /// Consumed one per fetch, before `always`.
    var failNext: [Failure] = []
    /// Applied to every fetch (Debug launch argument `-voice-fail <failure>`).
    var always: Failure?
    /// Tags in the order fetches started (tests).
    private(set) var started: [String] = []
    /// Most fetches in flight at once (tests: the manager runs one at a time).
    private(set) var mostAtOnce = 0
    private var inFlight = 0

    init(roots: [URL], bytesPerSecond: Double? = nil, always: Failure? = nil) {
        self.roots = roots
        self.bytesPerSecond = bytesPerSecond
        self.always = always
    }

    func fetch(_ pack: VoicePackIndex.Pack, progress: @escaping @MainActor (Double) -> Void) async throws -> VoicePackDelivery {
        started.append(pack.tag)
        inFlight += 1
        mostAtOnce = max(mostAtOnce, inFlight)
        defer { inFlight -= 1 }
        let failure = failNext.isEmpty ? always : failNext.removeFirst()
        if let speed = bytesPerSecond, speed > 0 {
            let step = Double(pack.bytes) / speed / 20
            for index in 1...20 {
                try await Task.sleep(for: .seconds(step))
                if failure == .offline && index == 6 { throw VoicePackSourceError.offline }
                progress(Double(index) / 20)
            }
        } else {
            try Task.checkCancellation()
            progress(1)
        }
        switch failure {
        case .offline: throw VoicePackSourceError.offline
        case .broken: throw VoicePackSourceError.failed
        default: break
        }
        guard let folder = roots.lazy.map({ $0.appendingPathComponent(pack.folder, isDirectory: true) })
            .first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { throw VoicePackSourceError.failed }
        guard failure == .short else { return VoicePackDelivery(folder: folder, release: {}) }
        // A short delivery: the same files minus the last one, in a scratch folder.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("short-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        for file in pack.files.dropLast() {
            try FileManager.default.copyItem(at: folder.appendingPathComponent(file.name), to: scratch.appendingPathComponent(file.name))
        }
        return VoicePackDelivery(folder: scratch, release: { try? FileManager.default.removeItem(at: scratch) })
    }

    /// The asset packs a Debug build embeds (`<app>/OnDemandResources/*.assetpack`) and, for a pack folder built
    /// straight into the bundle, the bundle itself.
    static func embeddedRoots(in bundle: Bundle = .main) -> [URL] {
        let odr = bundle.bundleURL.appendingPathComponent("OnDemandResources", isDirectory: true)
        let packs = (try? FileManager.default.contentsOfDirectory(at: odr, includingPropertiesForKeys: nil)) ?? []
        return packs.filter { $0.pathExtension == "assetpack" }.sorted { $0.path < $1.path } + [bundle.bundleURL]
    }
}
