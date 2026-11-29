// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import XCTest
@testable import BARKBELL

/// TASK-013: the full voice packs — triggers, order, verification, back-off, removal, resume. Every test runs on
/// small fake packs in its own temporary folders through `LocalVoicePackSource`; nothing plays.
@MainActor final class VoicePackManagerTests: XCTestCase {
    private var root: URL!
    private var source: LocalVoicePackSource!
    private var library: VoiceLibrary!
    private var index: VoicePackIndex!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("voicepacks-" + UUID().uuidString, isDirectory: true)
        let delivered = root.appendingPathComponent("delivered", isDirectory: true)
        var packs: [VoicePackIndex.Pack] = []
        for coach in ["mack", "roxie", "rocco", "vera"] {
            for language in ["en", "es"] {
                let id = VoicePackID(coach: coach, language: language)
                let folder = delivered.appendingPathComponent(id.folder, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var files: [VoicePackIndex.File] = []
                for n in 1...3 {
                    let name = "\(coach).drill.cry.10\(n).\(language).m4a"
                    let bytes = 1_000 * n
                    try Data(repeating: UInt8(n), count: bytes).write(to: folder.appendingPathComponent(name))
                    files.append(.init(name: name, bytes: Int64(bytes)))
                }
                packs.append(.init(tag: id.tag, coach: coach, language: language, folder: id.folder, bytes: 6_000, files: files))
            }
        }
        index = VoicePackIndex(version: 1, starter: .init(bytes: 0, files: 0, dropped: []), packs: packs)
        let starter = root.appendingPathComponent("starter/mack/en", isDirectory: true)
        try FileManager.default.createDirectory(at: starter, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: starter.appendingPathComponent("mack.drill.cry.001.en.m4a"))
        library = VoiceLibrary(starterRoot: root.appendingPathComponent("starter", isDirectory: true),
                               packsRoot: root.appendingPathComponent("library", isDirectory: true))
        source = LocalVoicePackSource(roots: [delivered])
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func manager(sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) -> VoicePackManager {
        VoicePackManager(index: index, library: library, source: source, sleep: sleep)
    }

    private func pack(_ coach: String, _ language: String = "en") -> VoicePackIndex.Pack {
        index.pack(VoicePackID(coach: coach, language: language))!
    }

    private func wait(_ what: String = "condition", timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { XCTFail("timed out waiting for \(what)"); return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testFetchOnCoachConfirm() async throws {
        let voices = manager()
        XCTAssertEqual(voices.status(VoicePackID(coach: "mack", language: "en")), .basics)
        // What onboarding's "Go with Mack" calls (`OnboardingScreen`, step coach → pact).
        voices.choose(coach: "mack", language: "en-US")
        XCTAssertEqual(voices.current, VoicePackID(coach: "mack", language: "en"))
        try await wait("Mack's pack") { voices.status(VoicePackID(coach: "mack", language: "en")) == .ready }
        XCTAssertTrue(library.isComplete(pack("mack")))
        XCTAssertEqual(source.started, ["voice-mack-en"])
        // The shell calls it again on every profile change: nothing is fetched twice.
        voices.choose(coach: "mack", language: "en")
        voices.resume(launch: false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(source.started, ["voice-mack-en"])

        // The other trigger path: `CoachSession.configure` with a profile (app start, Settings coach change).
        let session = CoachSession(persist: false, automaticDismissal: false, audio: CoachAudio(muted: true), voices: voices)
        let profile = UserProfile()
        profile.coachID = "vera"
        profile.languageCode = "en-US"
        session.configure(profile)
        try await wait("Vera's pack") { voices.status(VoicePackID(coach: "vera", language: "en")) == .ready }
        XCTAssertEqual(source.started, ["voice-mack-en", "voice-vera-en"])
    }

    func testCurrentCoachFirst() async throws {
        source.bytesPerSecond = 6_000   // one second per pack, in twenty steps
        let voices = manager()
        let mack = VoicePackID(coach: "mack", language: "en"), roxie = VoicePackID(coach: "roxie", language: "en")
        voices.choose(coach: "mack", language: "en")
        try await wait("Mack downloading") { if case .downloading(let f) = voices.status(mack), f > 0 { true } else { false } }
        // The coach changes in Settings mid-download: Roxie goes first, Mack waits right behind.
        voices.choose(coach: "roxie", language: "en")
        try await wait("Roxie downloading") { if case .downloading = voices.status(roxie) { true } else { false } }
        XCTAssertEqual(voices.status(mack), .queued)
        try await wait("Roxie ready") { voices.status(roxie) == .ready }
        XCTAssertNotEqual(voices.status(mack), .ready)
        try await wait("Mack ready after") { voices.status(mack) == .ready }
        XCTAssertEqual(source.started, ["voice-mack-en", "voice-roxie-en", "voice-mack-en"])
        XCTAssertEqual(source.mostAtOnce, 1, "one download at a time")
        XCTAssertTrue(library.isComplete(pack("mack")) && library.isComplete(pack("roxie")))
    }

    func testVerifyRejectsShortPack() async throws {
        let gate = Gate()
        let waits = Recorder()
        source.failNext = [.short]
        let voices = manager(sleep: { delay in await waits.add(delay); await gate.wait() })
        let mack = VoicePackID(coach: "mack", language: "en")
        voices.choose(coach: "mack", language: "en")
        try await wait("first back-off") { waits.count == 1 }
        // The short delivery was thrown away: not ready, nothing in the library, no staging left behind.
        XCTAssertEqual(voices.status(mack), .basics)
        XCTAssertFalse(library.isMarkedReady(mack))
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.folder(mack).path))
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: library.packsRoot.path)) ?? []
        XCTAssertEqual(leftovers, [])
        XCTAssertNil(library.url(forStem: "audio/mack/en/mack.drill.cry.103.en"))
        await gate.open()
        try await wait("refetched") { voices.status(mack) == .ready }
        XCTAssertEqual(source.started, ["voice-mack-en", "voice-mack-en"])
        XCTAssertEqual(waits.values, [.seconds(60)])
        XCTAssertTrue(library.isComplete(pack("mack")))
        XCTAssertEqual(library.url(forStem: "audio/mack/en/mack.drill.cry.103.en")?.path,
                       library.folder(mack).appendingPathComponent("mack.drill.cry.103.en.m4a").path)
    }

    func testBackOffAfterFailure() async throws {
        let waits = Recorder()
        source.failNext = [.broken, .broken, .broken]
        let voices = manager(sleep: { delay in await waits.add(delay) })
        let mack = VoicePackID(coach: "mack", language: "en")
        voices.choose(coach: "mack", language: "en")
        try await wait("three tries") { source.started.count == 3 && voices.status(mack) == .basics }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(source.started.count, 3, "after 1 min and 5 min the next try waits for the next launch")
        XCTAssertEqual(waits.values, [.seconds(60), .seconds(300)])
        voices.resume(launch: false)            // foreground: still waiting for the next launch
        voices.choose(coach: "mack", language: "en")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(source.started.count, 3)
        voices.resume(launch: true)             // the next launch
        try await wait("fetched at launch") { voices.status(mack) == .ready }
        XCTAssertEqual(source.started.count, 4)

        // No network: the row waits for a connection (the back-off is held here), and a returning connection
        // tries again at once.
        source.failNext = [.offline]
        let held = manager(sleep: { _ in await Gate().wait() })
        let roxie = VoicePackID(coach: "roxie", language: "en")
        held.choose(coach: "roxie", language: "en")
        try await wait("waiting") { held.status(roxie) == .waiting }
        held.connectionReturned()
        try await wait("back online") { held.status(roxie) == .ready }
    }

    func testRemovePackKeepsStarter() async throws {
        let voices = manager()
        let mack = VoicePackID(coach: "mack", language: "en"), roxie = VoicePackID(coach: "roxie", language: "en")
        voices.choose(coach: "mack", language: "en")
        try await wait { voices.status(mack) == .ready }
        voices.choose(coach: "roxie", language: "en")
        try await wait { voices.status(roxie) == .ready }
        voices.remove(mack)
        XCTAssertEqual(voices.status(mack), .basics)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.folder(mack).path))
        XCTAssertNil(library.url(forStem: "audio/mack/en/mack.drill.cry.101.en"))
        // The built-in starter clip still plays.
        XCTAssertEqual(library.url(forStem: "audio/mack/en/mack.drill.cry.001.en")?.lastPathComponent, "mack.drill.cry.001.en.m4a")
        // The current coach's pack cannot be removed.
        voices.remove(roxie)
        XCTAssertEqual(voices.status(roxie), .ready)
        XCTAssertTrue(library.isComplete(pack("roxie")))
        // Picking Mack again brings it back by itself.
        voices.choose(coach: "mack", language: "en")
        try await wait { voices.status(mack) == .ready }
        XCTAssertEqual(source.started, ["voice-mack-en", "voice-roxie-en", "voice-mack-en"])
    }

    func testResumeAtLaunchWhenIncomplete() async throws {
        let first = manager()
        let mack = VoicePackID(coach: "mack", language: "en")
        first.choose(coach: "mack", language: "en")
        try await wait { first.status(mack) == .ready }
        // A file goes missing on the device: back in the foreground the pack is fetched again.
        try FileManager.default.removeItem(at: library.folder(mack).appendingPathComponent("mack.drill.cry.102.en.m4a"))
        first.resume(launch: false)
        try await wait("foreground refetch") { first.status(mack) == .ready && library.isComplete(pack("mack")) }
        XCTAssertEqual(source.started, ["voice-mack-en", "voice-mack-en"])
        // The next launch (a new manager on the same library) finds it incomplete again and fetches it.
        try FileManager.default.removeItem(at: library.folder(mack).appendingPathComponent("mack.drill.cry.101.en.m4a"))
        let next = manager()
        next.choose(coach: "mack", language: "en")
        try await wait("launch refetch") { next.status(mack) == .ready && library.isComplete(pack("mack")) }
        XCTAssertEqual(source.started.count, 3)
        // A complete pack is not fetched at launch.
        let third = manager()
        third.choose(coach: "mack", language: "en")
        third.resume(launch: true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(source.started.count, 3)
        XCTAssertEqual(third.status(mack), .ready)
    }

    func testLanguageChangeFetchesNewPack() async throws {
        let voices = manager()
        let session = CoachSession(persist: false, automaticDismissal: false, audio: CoachAudio(muted: true), voices: voices)
        let profile = UserProfile()
        profile.coachID = "rocco"
        profile.languageCode = "en-US"
        session.configure(profile)
        try await wait { voices.status(VoicePackID(coach: "rocco", language: "en")) == .ready }
        // Settings → language → Español.
        profile.languageCode = "es"
        session.configure(profile)
        XCTAssertEqual(voices.current, VoicePackID(coach: "rocco", language: "es"))
        try await wait { voices.status(VoicePackID(coach: "rocco", language: "es")) == .ready }
        XCTAssertEqual(source.started, ["voice-rocco-en", "voice-rocco-es"])
        // The English pack stays until it is removed.
        XCTAssertEqual(voices.status(VoicePackID(coach: "rocco", language: "en")), .ready)
        let rows = VoiceRow.rows(voices, currentCoach: "rocco", language: "es")
        XCTAssertEqual(rows.map(\.coachID), ["rocco", "mack", "roxie", "vera"])
        XCTAssertEqual(rows.first?.state, .full(bytes: 6_000))
        XCTAssertFalse(rows[0].removable)
        XCTAssertEqual(rows[1].state, .basics)
    }
}

/// Holds a back-off until the test opens it.
private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting.removeAll()
    }
}

/// The back-off waits the manager asked for.
private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Duration] = []
    func add(_ value: Duration) async { lock.withLock { stored.append(value) } }
    var values: [Duration] { lock.withLock { stored } }
    var count: Int { values.count }
}
