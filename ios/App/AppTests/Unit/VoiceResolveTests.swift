// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import CoachDirector
import XCTest
@testable import BARKBELL

/// TASK-013 point 6: which clip plays. The downloaded pack wins, else the built-in starter; a line whose clip is
/// missing gives way to a starter line of the same scenario and tier; with none, words only and no voice spent.
@MainActor final class VoiceResolveTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-resolve-" + UUID().uuidString, isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// The real bundled starter set with an empty (or given) download folder.
    private func bundledStarter() throws -> VoiceLibrary {
        let starter = try XCTUnwrap(VoiceLibrary.shared.starterRoot)
        XCTAssertTrue(FileManager.default.fileExists(atPath: starter.path), "synced content with Content/starter")
        return VoiceLibrary(starterRoot: starter, packsRoot: root.appendingPathComponent("library", isDirectory: true))
    }

    private func director(_ coach: Coach, _ tier: Tier, _ language: Language, library: VoiceLibrary?, seed: UInt64 = 5,
                          clock: @escaping () -> Date) throws -> CoachDirector<SeededCardGenerator> {
        var settings = CoachSettings()
        settings.coach = coach
        settings.tier = tier
        settings.language = language
        return CoachDirector(pack: try XCTUnwrap(LocalCoachState.pack), settings: settings, clock: clock,
                             random: SeededCardGenerator(seed: seed),
                             hasClip: { stem in library.map { $0.url(forStem: stem) != nil } ?? true })
    }

    func testDownloadedClipWins() throws {
        let starter = root.appendingPathComponent("starter/vera/es", isDirectory: true)
        let packs = root.appendingPathComponent("library", isDirectory: true)
        let pack = packs.appendingPathComponent("vera-es", isDirectory: true)
        try FileManager.default.createDirectory(at: starter, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pack, withIntermediateDirectories: true)
        let name = "vera.chill.cry.001.es.m4a"
        try Data([1]).write(to: starter.appendingPathComponent(name))
        try Data([2]).write(to: pack.appendingPathComponent(name))
        let library = VoiceLibrary(starterRoot: root.appendingPathComponent("starter", isDirectory: true), packsRoot: packs)
        // Not marked ready (a copy in progress or one that failed verification): the starter plays.
        XCTAssertEqual(library.url(forStem: "audio/vera/es/vera.chill.cry.001.es")?.path, starter.appendingPathComponent(name).path)
        try Data("1".utf8).write(to: packs.appendingPathComponent("vera-es.ready"))
        XCTAssertEqual(library.url(forStem: "audio/vera/es/vera.chill.cry.001.es")?.path, pack.appendingPathComponent(name).path)
        XCTAssertEqual(library.url(forStem: "audio/vera/es/vera.chill.cry.001.es.m4a")?.path, pack.appendingPathComponent(name).path)
        XCTAssertNil(library.url(forStem: "audio/vera/es/vera.chill.cry.002.es"))
        XCTAssertNil(library.url(forStem: "audio/vera/es/../es/vera.chill.cry.001.es"))

        // In the app: a real downloaded pack's clip resolves into Application Support, a starter clip into the app.
        let real = try bundledStarter()
        XCTAssertTrue(try XCTUnwrap(real.url(forStem: "audio/mack/en/mack.chill.cry.001.en")).path
            .hasSuffix("Content/starter/mack/en/mack.chill.cry.001.en.m4a"))
        XCTAssertNil(real.url(forStem: "audio/mack/en/mack.chill.cry.003.en"), "not in the starter, not downloaded")
    }

    func testFallsBackToStarterOfSameScenarioAndTier() throws {
        let library = try bundledStarter()
        // A Tuesday 10:00. Each round is a fresh director pair with the same seed: one sees only the starter set,
        // the other every clip, so both deal the same first card.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10)))
        var replaced = 0, kept = 0
        for round in UInt64(0)..<40 {
            var withStarter = try director(.roxie, .drill, .en, library: library, seed: round, clock: { day })
            var withEverything = try director(.roxie, .drill, .en, library: nil, seed: round, clock: { day })
            let moment = try XCTUnwrap(withStarter.handle(.workoutStarted(id: "w\(round)")))
            let dealt = try XCTUnwrap(withEverything.handle(.workoutStarted(id: "w\(round)")))
            XCTAssertEqual(moment.line.scenario, dealt.line.scenario)
            let dealtStem = try XCTUnwrap(dealt.line.clipStem(language: .en, address: .neutral))
            if library.url(forStem: dealtStem) != nil {
                // The dealt line's clip is built in: nothing changes.
                XCTAssertEqual(moment.line.id, dealt.line.id)
                XCTAssertNotNil(moment.audioStem)
                kept += 1
            } else if let stem = moment.audioStem {
                // Not on the device: a starter line of the same scenario and tier speaks instead.
                replaced += 1
                XCTAssertNotEqual(moment.line.id, dealt.line.id)
                XCTAssertEqual(moment.line.tier, .drill)
                XCTAssertEqual(moment.line.coach, .roxie)
                let file = try XCTUnwrap(library.url(forStem: stem))
                XCTAssertTrue(file.path.contains("/Content/starter/roxie/en/"), file.path)
                XCTAssertEqual(withStarter.state.voiceCount, 1, "the starter clip plays, so one voice is spent")
            } else {
                // No starter clip of this scenario and tier: the dealt line shows its words, silent.
                XCTAssertEqual(moment.line.id, dealt.line.id)
                XCTAssertEqual(moment.voiceVolume, 0)
            }
        }
        XCTAssertGreaterThan(replaced, 0, "a dealt line outside the starter set gives way to a starter line")
        XCTAssertGreaterThan(kept, 0)

        // Two starter cries per cell: the replacement is never the most recent one twice in a row.
        let start = Date(timeIntervalSince1970: 1_796_000_000)
        var seconds: TimeInterval = 0
        var cries = try director(.mack, .chill, .en, library: library, clock: { start.addingTimeInterval(seconds) })
        _ = cries.handle(.workoutStarted(id: "cries"))
        var spoken: [String] = []
        for index in 0..<40 where spoken.count < 2 {
            seconds = Double(index) * 200
            _ = cries.handle(.restStarted(id: "r\(index)", duration: 60, heavy: false))
            seconds += 60   // the zero crossing (a late callback stays silent)
            if let moment = cries.handle(.restEnded), moment.line.scenario == .cry, moment.audioStem != nil {
                XCTAssertNotNil(library.url(forStem: moment.audioStem!))
                spoken.append(moment.line.id)
            }
            _ = cries.handle(.presentationEnded)
            _ = cries.handle(.nextSetStarted)
        }
        XCTAssertEqual(spoken.count, 2, "two cries spoke: \(spoken)")
        XCTAssertEqual(Set(spoken).count, spoken.count, "a starter cry does not repeat while another is unused: \(spoken)")
    }

    func testNoClipMeansWordsOnlyAndNoBudgetSpent() throws {
        let library = try bundledStarter()
        let start = Date(timeIntervalSince1970: 1_796_100_000)
        var seconds: TimeInterval = 0
        // Rest Shield has no starter clip: words only, nothing spent.
        var starterOnly = try director(.vera, .savage, .en, library: library, clock: { start.addingTimeInterval(seconds) })
        var full = try director(.vera, .savage, .en, library: nil, clock: { start.addingTimeInterval(seconds) })
        _ = starterOnly.handle(.workoutStarted(id: "shield"))
        _ = full.handle(.workoutStarted(id: "shield"))
        seconds = 120   // past the 45-second gap after the greeting
        let before = starterOnly.state.voiceCount
        let moment = try XCTUnwrap(starterOnly.handle(.shieldChanged(true)))
        XCTAssertEqual(moment.line.scenario, .shield)
        XCTAssertNil(moment.audioStem)
        XCTAssertEqual(moment.voiceVolume, 0)
        XCTAssertFalse(moment.duckAudio)
        XCTAssertFalse(moment.text.isEmpty)
        XCTAssertEqual(starterOnly.state.voiceCount, before)
        // The same moment with the clip on the device spends one voice.
        let fullBefore = full.state.voiceCount
        let spoken = try XCTUnwrap(full.handle(.shieldChanged(true)))
        XCTAssertEqual(spoken.line.scenario, .shield)
        XCTAssertNotNil(spoken.audioStem)
        XCTAssertEqual(full.state.voiceCount, fullBefore + 1)

        // The session never shows an error and never starts the player for a missing clip.
        let audio = CoachAudio(muted: true)
        audio.play(moment)
        XCTAssertNil(audio.playingURL)
    }

    func testNeverPlaysAnotherCoachsClip() throws {
        // Mack's pack is on the device and someone planted a Roxie file name in it.
        let packs = root.appendingPathComponent("library", isDirectory: true)
        let mack = packs.appendingPathComponent("mack-en", isDirectory: true)
        try FileManager.default.createDirectory(at: mack, withIntermediateDirectories: true)
        try Data([1]).write(to: mack.appendingPathComponent("roxie.drill.cry.003.en.m4a"))
        try Data([1]).write(to: mack.appendingPathComponent("mack.drill.cry.003.en.m4a"))
        try Data("1".utf8).write(to: packs.appendingPathComponent("mack-en.ready"))
        let library = VoiceLibrary(starterRoot: try XCTUnwrap(VoiceLibrary.shared.starterRoot), packsRoot: packs)
        XCTAssertNil(library.url(forStem: "audio/roxie/en/roxie.drill.cry.003.en"))
        XCTAssertNil(library.url(forStem: "audio/mack/en/roxie.drill.cry.003.en"))
        XCTAssertNil(library.url(forStem: "audio/roxie/es/roxie.drill.cry.001.en"))
        XCTAssertNotNil(library.url(forStem: "audio/mack/en/mack.drill.cry.003.en"))

        // A whole Roxie workout on a device holding Mack's pack: every clip is Roxie's, in English.
        let start = Date(timeIntervalSince1970: 1_796_200_000)
        var seconds: TimeInterval = 0
        var roxie = try director(.roxie, .drill, .en, library: library, clock: { start.addingTimeInterval(seconds) })
        var clips = 0
        func check(_ moment: CoachMoment?) throws {
            guard let moment, let stem = moment.audioStem else { return }
            clips += 1
            let file = try XCTUnwrap(library.url(forStem: stem))
            XCTAssertTrue(file.lastPathComponent.hasPrefix("roxie."), file.path)
            XCTAssertTrue(file.path.contains("/roxie/en/"), file.path)
            XCTAssertEqual(moment.line.coach, .roxie)
        }
        try check(roxie.handle(.workoutStarted(id: "roxie")))
        for index in 0..<15 {
            seconds = Double(index) * 240 + 5
            _ = roxie.handle(.nextSetStarted)
            seconds += 40
            try check(roxie.handle(.restStarted(id: "r\(index)", duration: 90, heavy: false)))
            seconds += 91
            try check(roxie.handle(.restEnded))
            _ = roxie.handle(.presentationEnded)
        }
        seconds += 600
        try check(roxie.handle(.workoutFinished(effectiveMinutes: 60)))
        XCTAssertGreaterThan(clips, 0)
    }
}
