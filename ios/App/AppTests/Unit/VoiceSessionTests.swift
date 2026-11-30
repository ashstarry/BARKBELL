// SPDX-License-Identifier: AGPL-3.0-only
import AVFAudio
import BarkbellData
import CardEngine
import CoachDirector
import UserNotifications
import XCTest
@testable import BARKBELL

/// The coach and the rest of the phone's audio (founder, 2026-11-26): the user's music or podcast is never stopped,
/// the session is always given back, the voice can be switched off for one workout, and a phone call always wins.
/// Everything runs against a fake audio session and a fake call gate; no clip is ever audible.
@MainActor final class VoiceSessionTests: XCTestCase {
    private var root: URL!
    private var library: VoiceLibrary!
    private var session: FakeSession!
    private var gate: FakeGate!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-session-" + UUID().uuidString, isDirectory: true)
        // The real built-in starter clips, an empty download folder.
        library = VoiceLibrary(starterRoot: try XCTUnwrap(VoiceLibrary.shared.starterRoot),
                               packsRoot: root.appendingPathComponent("library", isDirectory: true))
        session = FakeSession()
        gate = FakeGate()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func audio(lowerOthers: Bool = true) -> CoachAudio {
        CoachAudio(muted: true, session: session, gate: gate, library: library, lowerOthers: { lowerOthers })
    }

    /// A spoken low-sleep moment whose clip is in the starter set.
    private func spokenMoment(_ language: Language = .en) throws -> CoachMoment {
        var settings = CoachSettings()
        settings.coach = .mack
        settings.language = language
        let library = self.library!
        var director = CoachDirector(pack: try XCTUnwrap(LocalCoachState.pack), settings: settings, clock: Date.init,
                                     random: SeededCardGenerator(seed: 3), hasClip: { library.url(forStem: $0) != nil })
        let moment = try XCTUnwrap(director.handle(.sleepPrompt(minutes: 280)))
        XCTAssertNotNil(moment.audioStem)
        return moment
    }

    // MARK: never interrupt, always give the session back

    func testCoachNeverUsesAnInterruptingSession() async throws {
        for lower in [true, false] {
            let request = VoiceSessionRequest.coach(lowerOthers: lower)
            XCTAssertFalse(request.interruptsOthers)
            XCTAssertEqual(request.category, .playback)
            XCTAssertEqual(request.mode, .default)
            XCTAssertTrue(request.options.contains(.mixWithOthers))
            XCTAssertFalse(request.options.contains(.interruptSpokenAudioAndMixWithOthers))
            XCTAssertEqual(request.options.contains(.duckOthers), lower)
        }
        XCTAssertTrue(VoiceSessionRequest(category: .playback, mode: .default, options: []).interruptsOthers)
        XCTAssertTrue(VoiceSessionRequest(category: .playback, mode: .default,
                                          options: [.mixWithOthers, .interruptSpokenAudioAndMixWithOthers]).interruptsOthers)
        // What the player actually asks for, with "Lower my audio" on and off.
        let moment = try spokenMoment()
        for lower in [true, false] {
            let player = audio(lowerOthers: lower)
            player.play(moment)
            await player.waitForTransition()
            player.stop()
            await player.waitForTransition()
            let asked = try XCTUnwrap(session.requests.last)
            XCTAssertFalse(asked.interruptsOthers)
            XCTAssertEqual(asked.options.contains(.duckOthers), lower)
        }
        XCTAssertEqual(session.requests.count, 2)
        XCTAssertEqual(session.releases, 2)
    }

    func testSessionIsReleasedAfterEveryClipIncludingFailures() async throws {
        let moment = try spokenMoment()
        // 1. The clip plays to its end.
        var player = audio()
        player.play(moment)
        await player.waitForTransition()
        let playing = try XCTUnwrap(player.player)
        player.audioPlayerDidFinishPlaying(playing, successfully: true)
        try await waitFor { self.session.releases == 1 }
        // 2. Cut short (the next line, a dismissal).
        player.play(moment)
        await player.waitForTransition()
        player.stop()
        await player.waitForTransition()
        XCTAssertEqual(session.releases, 2)
        // 3. The app goes to the background mid-clip.
        player.play(moment)
        await player.waitForTransition()
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        await player.waitForTransition()
        try await waitFor { self.session.releases == 3 }
        XCTAssertNil(player.player)
        // 4. Activation fails.
        session.failActivation = true
        player.play(moment)
        await player.waitForTransition()
        try await waitFor { self.session.releases == 4 }
        session.failActivation = false
        // 5. The player refuses to start.
        session.startResult = false
        player.play(moment)
        await player.waitForTransition()
        try await waitFor { self.session.releases == 5 }
        session.startResult = true
        // 6. The file is not audio.
        let packs = root.appendingPathComponent("broken", isDirectory: true)
        let folder = packs.appendingPathComponent("mack-en", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = try XCTUnwrap(moment.audioStem)
        try Data("not audio".utf8).write(to: folder.appendingPathComponent((stem as NSString).lastPathComponent + ".m4a"))
        try Data("1".utf8).write(to: packs.appendingPathComponent("mack-en.ready"))
        player = CoachAudio(muted: true, session: session, gate: gate,
                            library: VoiceLibrary(starterRoot: nil, packsRoot: packs), lowerOthers: { true })
        player.play(moment)
        await player.waitForTransition()
        try await waitFor { self.session.releases == 6 }
        XCTAssertEqual(session.requests.count, 6, "every activation was given back")
        XCTAssertNil(player.player)
    }

    func testVoiceOffNeverTouchesTheAudioSession() async throws {
        let (coach, audio, time) = makeSession(voice: false)
        let shown = drive(coach, time, workout: "off", rests: 30)
        await audio.waitForTransition()
        XCTAssertGreaterThan(shown.count, 0, "the lines still show")
        XCTAssertTrue(shown.allSatisfy { $0.audioStem == nil && $0.voiceVolume == 0 && !$0.duckAudio })
        // Handing those moments (and the finish) straight to the player does not touch the session either.
        for moment in shown { audio.play(moment) }
        coach.playFinish(shown.last)
        await audio.waitForTransition()
        XCTAssertEqual(session.requests.count, 0)
        XCTAssertEqual(session.releases, 0)
    }

    // MARK: voice off for this workout

    func testMuteForThisWorkoutSilencesVoiceKeepsWords() async throws {
        let (coach, audio, time) = makeSession(voice: true)
        _ = coach.send(.workoutStarted(id: "muted"))
        var spoke: CoachMoment?
        for index in 0..<60 where spoke == nil {
            if let moment = rest(coach, time, index), moment.audioStem != nil { spoke = moment }
        }
        await audio.waitForTransition()
        XCTAssertNotNil(spoke, "a line spoke before the tap")
        XCTAssertTrue(coach.canMuteVoice)
        let shown = coach.current?.text
        coach.muteVoiceForThisWorkout()
        await audio.waitForTransition()
        XCTAssertTrue(coach.voiceMuted)
        XCTAssertTrue(coach.voiceMuteNotice)
        XCTAssertFalse(coach.canMuteVoice)
        XCTAssertEqual(coach.current?.text, shown, "the words stay")
        XCTAssertEqual(session.releases, session.requests.count, "the clip stopped and the session was given back")
        let before = session.requests.count
        var words = 0
        for index in 60..<120 {
            if let moment = rest(coach, time, index) {
                words += 1
                XCTAssertNil(moment.audioStem)
            }
        }
        await audio.waitForTransition()
        XCTAssertGreaterThan(words, 0)
        XCTAssertEqual(session.requests.count, before)
    }

    func testMuteEndsWithTheWorkout() async throws {
        let (coach, audio, time) = makeSession(voice: true)
        _ = coach.send(.workoutStarted(id: "first"))
        for index in 0..<60 where coach.current?.audioStem == nil { _ = rest(coach, time, index) }
        coach.muteVoiceForThisWorkout()
        _ = rest(coach, time, 61)
        time.seconds += 600
        let finish = coach.send(.workoutFinished(effectiveMinutes: 40))
        XCTAssertNil(finish?.audioStem, "the muted workout's own finish line stays silent")
        XCTAssertFalse(coach.voiceMuted)
        coach.endPresentation()
        await audio.waitForTransition()
        let before = session.requests.count
        // The next workout speaks again by itself.
        time.seconds += 86_400 * 4
        _ = coach.send(.workoutStarted(id: "second"))
        for index in 100..<200 where session.requests.count == before {
            _ = rest(coach, time, index)
            await quiet(audio)
        }
        XCTAssertGreaterThan(session.requests.count, before)
    }

    // MARK: the top bar's speaker key (this workout only, both ways)

    func testTopBarKeySwitchesTheVoiceBothWays() async throws {
        let (coach, audio, time) = makeSession(voice: true)
        _ = coach.send(.workoutStarted(id: "bar"))
        XCTAssertTrue(coach.voiceOnNow)
        coach.setVoiceForThisWorkout(false)
        XCTAssertFalse(coach.voiceOnNow)
        XCTAssertTrue(coach.voiceMuted)
        XCTAssertEqual(coach.voiceBarNotice, false)
        XCTAssertFalse(coach.voiceMuteNotice, "the balloon's notice belongs to the balloon's key")
        for index in 0..<40 { XCTAssertNil(rest(coach, time, index)?.audioStem) }
        await audio.waitForTransition()
        let before = session.requests.count
        coach.setVoiceForThisWorkout(true)
        XCTAssertTrue(coach.voiceOnNow)
        XCTAssertFalse(coach.voiceMuted)
        XCTAssertFalse(coach.voiceForced, "Settings already says on: nothing to force")
        XCTAssertEqual(coach.voiceBarNotice, true)
        for index in 40..<140 where session.requests.count == before {
            _ = rest(coach, time, index)
            await quiet(audio)
        }
        XCTAssertGreaterThan(session.requests.count, before, "the coach speaks again in the same workout")
    }

    func testTopBarKeyTurnsTheVoiceOnForOneWorkoutWhenSettingsSayOff() async throws {
        let (coach, audio, time) = makeSession(voice: false)
        _ = coach.send(.workoutStarted(id: "forced"))
        XCTAssertFalse(coach.voiceOnNow)
        coach.setVoiceForThisWorkout(true)
        XCTAssertTrue(coach.voiceOnNow)
        XCTAssertTrue(coach.voiceForced)
        for index in 0..<100 where session.requests.count == 0 {
            _ = rest(coach, time, index)
            await quiet(audio)
        }
        XCTAssertGreaterThan(session.requests.count, 0, "the coach speaks in this workout")
        coach.endPresentation()
        await audio.waitForTransition()
        // The next workout follows Settings again: silent.
        time.seconds += 86_400 * 4
        _ = coach.send(.workoutStarted(id: "after"))
        XCTAssertFalse(coach.voiceForced)
        XCTAssertFalse(coach.voiceOnNow)
        let before = session.requests.count
        for index in 200..<240 { XCTAssertNil(rest(coach, time, index)?.audioStem) }
        await audio.waitForTransition()
        XCTAssertEqual(session.requests.count, before)
    }

    // MARK: a phone call always wins

    func testInterruptionStopsTheClipAndNeverResumes() async throws {
        let player = audio()
        player.play(try spokenMoment())
        await player.waitForTransition()
        XCTAssertNotNil(player.player)
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
                                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        await player.waitForTransition()
        XCTAssertNil(player.player)
        XCTAssertEqual(session.releases, 1)
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
                                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                                                   AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue])
        try await Task.sleep(for: .milliseconds(300))
        await player.waitForTransition()
        XCTAssertNil(player.player, "a cut-off line is never resumed or replayed")
        XCTAssertEqual(session.requests.count, 1)
    }

    func testNoVoiceWhileACallIsActive() async throws {
        let (coach, audio, time) = makeSession(voice: true)
        gate.blocked = true
        _ = coach.send(.workoutStarted(id: "call"))
        var words = 0
        for index in 0..<80 {
            if let moment = rest(coach, time, index) {
                words += 1
                XCTAssertNil(moment.audioStem, "words only during the call")
                XCTAssertEqual(moment.voiceVolume, 0)
            }
        }
        await audio.waitForTransition()
        XCTAssertGreaterThan(words, 0)
        XCTAssertEqual(session.requests.count, 0)
        // A clip handed straight to the player during a call does not start either.
        let direct = self.audio()
        direct.play(try spokenMoment())
        await direct.waitForTransition()
        XCTAssertEqual(session.requests.count, 0)
    }

    func testVoiceReturnsAfterTheCall() async throws {
        let (coach, audio, time) = makeSession(voice: true)
        gate.blocked = true
        _ = coach.send(.workoutStarted(id: "after"))
        for index in 0..<30 { _ = rest(coach, time, index) }
        gate.blocked = false
        // Nothing queued up plays late.
        try await Task.sleep(for: .milliseconds(300))
        await audio.waitForTransition()
        XCTAssertEqual(session.requests.count, 0)
        // The budget was not spent during the call: the next lines speak normally.
        var spoken = 0
        for index in 30..<120 {
            if rest(coach, time, index)?.audioStem != nil { spoken += 1 }
            await quiet(audio)
        }
        XCTAssertGreaterThan(spoken, 0)
        XCTAssertEqual(session.requests.count, spoken)
    }

    // MARK: notifications with the voice off

    func testVoiceOffNudgesUseTheDefaultSound() async throws {
        let pack = try XCTUnwrap(LocalCoachState.pack)
        let plan = try XCTUnwrap(Task004Cases.rows("reminderPlan", ReminderPlanTests.Row.self).first).plan()
        for voice in [true, false] {
            let fake = ReminderSchedulerTests.Fake()
            let service = ReminderScheduler(centre: fake, calendar: Task004Cases.calendar, pack: pack,
                                            defaults: try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))) {
                NudgeInput(plan: plan, coach: .vera, tier: .drill, language: .es, address: .neutral, voice: voice)
            }
            await service.reschedule()
            XCTAssertFalse(fake.requests.isEmpty)
            for request in fake.requests.values {
                XCTAssertEqual(request.content.userInfo["soundName"] != nil, voice)
                if !voice { XCTAssertEqual(request.content.sound, .default) }
            }
        }
    }

    /// VOICE-003: the clip just asked for has started and (the fake reports it at once) ended: the coach is quiet
    /// again before the next event, as on a device where the line is over long before the next rest's end.
    private func quiet(_ audio: CoachAudio) async {
        await audio.waitForTransition()
        for _ in 0..<200 where audio.busy { try? await Task.sleep(for: .milliseconds(5)) }
        await audio.waitForTransition()
    }

    // MARK: helpers

    private final class Clock: @unchecked Sendable {
        let start = Date(timeIntervalSince1970: 1_796_300_000)
        var seconds: TimeInterval = 0
        var now: Date { start.addingTimeInterval(seconds) }
    }

    private func makeSession(voice: Bool) -> (CoachSession, CoachAudio, Clock) {
        let time = Clock()
        // VOICE-003: a started line always plays to its end: the fake reports each clip finished, and the host's
        // breathers run on the test's clock.
        session.autoFinish = true
        let audio = CoachAudio(muted: true, session: session, gate: gate, library: library, lowerOthers: { true },
                               clock: { time.now })
        let voices = VoicePackManager(index: nil, library: library, source: LocalVoicePackSource(roots: []), enabled: false)
        let coach = CoachSession(clock: { time.now }, seed: 77, persist: false, automaticDismissal: false,
                                 audio: audio, voices: voices)
        let profile = UserProfile()
        profile.coachID = "mack"
        profile.tier = "savage"
        profile.languageCode = "en-US"
        profile.voiceEnabled = voice
        coach.configure(profile)
        return (coach, audio, time)
    }

    /// One set and its rest, ending exactly at the rest deadline (where a pre-set cry may come).
    @discardableResult private func rest(_ coach: CoachSession, _ time: Clock, _ index: Int) -> CoachMoment? {
        time.seconds = Double(index) * 200
        _ = coach.send(.nextSetStarted)
        time.seconds += 40
        var last = coach.send(.restStarted(id: "r\(index)", duration: 90, heavy: false))
        if last != nil { coach.endPresentation() }
        time.seconds += 90
        if let moment = coach.send(.restEnded) { last = moment }
        return last
    }

    private func drive(_ coach: CoachSession, _ time: Clock, workout: String, rests: Int) -> [CoachMoment] {
        var shown: [CoachMoment] = []
        if let start = coach.send(.workoutStarted(id: workout)) { shown.append(start) }
        for index in 0..<rests { if let moment = rest(coach, time, index) { shown.append(moment) } }
        return shown
    }

    private func waitFor(_ condition: @escaping () -> Bool) async throws {
        let end = Date().addingTimeInterval(5)
        while !condition() {
            if Date() > end { XCTFail("timed out"); return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

/// Records what the coach asks of the audio session; never plays anything.
final class FakeSession: VoiceAudioSession, @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [VoiceSessionRequest] = []
    private var released = 0
    var failActivation = false
    var startResult = true
    var requests: [VoiceSessionRequest] { lock.withLock { asked } }
    var releases: Int { lock.withLock { released } }
    func activate(_ request: VoiceSessionRequest) async throws {
        lock.withLock { asked.append(request) }
        if failActivation { throw CocoaError(.featureUnsupported) }
    }
    func release() async { lock.withLock { released += 1 } }
    func start(_ player: AVAudioPlayer) async -> Bool {
        lock.withLock { players.append(player) }
        if autoFinish && startResult {
            // As a real player reports its end (through `CoachAudio`'s delegate method, the real gate).
            Task { @MainActor in player.delegate?.audioPlayerDidFinishPlaying?(player, successfully: true) }
        }
        return startResult
    }
    /// VOICE-003: every clip "finishes" right after it starts (tests that drive a whole workout); off by default
    /// (tests that look at a clip while it plays).
    var autoFinish = false
    private var players: [AVAudioPlayer] = []
    /// VOICE-003: the fake never plays, so its clips never end by themselves: this reports the last one finished, as
    /// the player would (through `CoachAudio`'s own delegate method, the real gate).
    @MainActor func finishPlaying() {
        guard let player = lock.withLock({ players.last }) else { return }
        player.delegate?.audioPlayerDidFinishPlaying?(player, successfully: true)
    }
}

/// A call or an interruption, switched by the test.
final class FakeGate: VoiceGate, @unchecked Sendable {
    var blocked = false
}
