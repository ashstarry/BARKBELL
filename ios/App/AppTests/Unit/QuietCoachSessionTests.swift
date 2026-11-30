// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import XCTest
@testable import BARKBELL

/// The device report of 2026-11-28: START rang the bell and the coach said nothing. The home deals its line from the
/// director every time it appears and ended it at once, so the clip was never heard, yet it counted as the last clip:
/// a START within 45 s found the voice still "busy" and opened in silence. Runs against the full Mack pack (as a device
/// install carries it) and a fake audio session; nothing is audible.
@MainActor final class QuietCoachSessionTests: XCTestCase {
    private var root: URL!
    private var library: VoiceLibrary!
    private var session: FakeSession!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("quiet-coach-" + UUID().uuidString, isDirectory: true)
        library = VoiceLibrary(starterRoot: try XCTUnwrap(VoiceLibrary.shared.starterRoot),
                               packsRoot: root.appendingPathComponent("library", isDirectory: true))
        let id = VoicePackID(coach: "mack", language: "en")
        let pack = try XCTUnwrap(VoicePackIndex.bundled?.pack(id))
        let folder = try XCTUnwrap(LocalVoicePackSource.embeddedRoots().lazy
            .map { $0.appendingPathComponent(id.folder, isDirectory: true) }
            .first { FileManager.default.fileExists(atPath: $0.path) }, "the test host embeds the voice packs")
        try library.install(from: folder, pack: pack)
        session = FakeSession()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private final class Clock: @unchecked Sendable {
        // Wednesday 2026-12-02, 15:00 in Los Angeles (the test runner's zone): the plain "start" greeting window.
        var now = Date(timeIntervalSince1970: 1_796_252_400)
    }

    private func coach(_ time: Clock) -> (CoachSession, CoachAudio) {
        // VOICE-003: each clip reports its end; the host's breathers run on the test's clock.
        session.autoFinish = true
        let audio = CoachAudio(muted: true, session: session, gate: FakeGate(), library: library, lowerOthers: { true },
                               clock: { time.now })
        let voices = VoicePackManager(index: nil, library: library, source: LocalVoicePackSource(roots: []), enabled: false)
        let coach = CoachSession(clock: { time.now }, seed: 5, persist: false, automaticDismissal: false,
                                 audio: audio, voices: voices)
        let profile = UserProfile()
        profile.coachID = "mack"
        profile.tier = "drill"
        profile.languageCode = "en-US"
        profile.voiceEnabled = true
        coach.configure(profile)
        return (coach, audio)
    }

    /// What `TrainScreen.load` does when the home appears.
    private func home(_ coach: CoachSession, voice: Bool) -> String? {
        let line = coach.send([.shieldChanged(false), .appOpened(idleDays: 0, plannedRest: false)], voice: voice)?.text
        if line != nil { coach.endPresentation() }
        return line
    }

    func testStartRightAfterTheHomeOpensWithTheCoachsVoice() async throws {
        let time = Clock()
        let (coach, audio) = coach(time)
        XCTAssertNotNil(home(coach, voice: false), "the home shows its line")
        await audio.waitForTransition()
        XCTAssertEqual(session.requests.count, 0, "the home's line is words only")
        time.now += 10
        let hello = try XCTUnwrap(coach.send(.workoutStarted(id: "fresh")), "START has a line")
        XCTAssertNotNil(hello.audioStem, "START right after the home opens in silence")
        await audio.waitForTransition()
        XCTAssertEqual(session.requests.count, 1, "the greeting's clip took the audio session")
        // The home appearing again (back from a sheet) does not cut the voice budget of the workout either.
        XCTAssertEqual(coach.directorState?.voiceCount, 1)
    }

    /// The old call (the home's line dealt with its voice, then ended at once) is what silenced a START within 45 s;
    /// the director no longer lets a clip from before START take the opener's voice.
    func testAHomeLineDealtWithItsVoiceNoLongerSilencesTheNextStart() throws {
        let time = Clock()
        let (coach, _) = coach(time)
        XCTAssertNotNil(home(coach, voice: true))
        XCTAssertNotNil(coach.directorState?.lastVoiceAt, "the old home call spent a clip")
        time.now += 10
        XCTAssertNotNil(coach.send(.workoutStarted(id: "fresh"))?.audioStem)
    }

    /// The opener's balloon stays until its clip is over: the logger and the workbench ended every balloon after 6 s,
    /// which stopped the voice of any opener longer than about 5 s (the shipped openers run 3 to 8 s after the bell).
    func testTheBalloonOutlastsItsClip() throws {
        let time = Clock()
        let (coach, audio) = coach(time)
        let hello = try XCTUnwrap(coach.send(.workoutStarted(id: "long")))
        let seconds = try XCTUnwrap(hello.line.audioSeconds)
        XCTAssertNotNil(hello.audioStem)
        XCTAssertEqual(coach.showTime(hello), max(6, seconds + audio.leadIn), accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(coach.showTime(hello), seconds + audio.leadIn)
        // A line without a clip keeps the six seconds to read.
        coach.endPresentation()
        let words = try XCTUnwrap(coach.send([.workoutStarted(id: "quiet")], voice: false))
        XCTAssertNil(words.audioStem)
        XCTAssertEqual(coach.showTime(words), 6)
    }

    /// The home appears many times a day; START still opens with a spoken line once its window's lines were all
    /// shown on the home within the no-repeat days.
    func testStartAfterManyHomeVisitsStillSpeaks() async throws {
        let time = Clock()
        let (coach, _) = coach(time)
        for _ in 0..<8 {
            _ = home(coach, voice: false)
            time.now += 60
        }
        let hello = try XCTUnwrap(coach.send(.workoutStarted(id: "after-visits")), "START opened without a line")
        XCTAssertNotNil(hello.audioStem)
    }
}
