// SPDX-License-Identifier: AGPL-3.0-only
import AVFAudio
import CardEngine
import CoachDirector
import XCTest
@testable import BARKBELL

/// TASK-021, the sound effects: the moment → sound → haptic table, and the rules (music never stopped or lowered,
/// never over the coach or a call, one switch, missing files are silence, no stacking, silent tests and fixtures).
/// Everything runs against a fake playback; the one test on the real session plays at volume zero.
@MainActor final class SoundEffectsTests: XCTestCase {
    private var playback: FakePlayback!
    private var gate: FakeGate!
    private var clock: ManualClock!
    private var haptics: [MomentHaptic] = []
    private var on = true
    private var file: URL!

    override func setUp() async throws {
        playback = FakePlayback()
        gate = FakeGate()
        clock = ManualClock()
        haptics = []
        on = true
        file = FileManager.default.temporaryDirectory.appendingPathComponent("sfx-\(UUID().uuidString).caf")
    }

    /// An engine on the fakes. `files`: every sound has `file` (the fake never reads it) unless told otherwise.
    private func engine(files: ((SoundEffect) -> URL?)? = nil, realTime: Bool = false) -> SoundEffects {
        let clock = clock!, url = file!
        return SoundEffects(silent: false, playback: playback, gate: gate,
                            enabled: { [unowned self] in on }, foreground: { true },
                            uptime: realTime ? { ProcessInfo.processInfo.systemUptime } : { clock.now },
                            files: files ?? { _ in url },
                            haptics: { [unowned self] in haptics.append($0) },
                            sleep: realTime ? { try? await Task.sleep(for: .seconds($0)) } : { clock.now += $0; await Task.yield() })
    }

    // MARK: the table

    func testEveryMomentHasItsSoundAndHaptic() {
        let table: [SoundMoment: (String, MomentHaptic)] = [
            .doorKicked: ("door_kick", .heavy), .brandSting: ("logo_sting", .none), .pactSealed: ("stamp", .existing),
            .setLogged: ("set_log", .light), .personalRecord: ("pr_hit", .success), .restOver: ("rest_bell", .heavy),
            .scoreTick: ("score_tick", .none), .resultStamp: ("stamp", .heavy), .packTorn: ("pack_rip", .medium),
            .cardTurned: ("card_flip", .none), .revealCommon: ("reveal_common", .existing),
            .revealRare: ("reveal_rare", .existing), .revealEpic: ("reveal_legend", .existing),
            .revealLegendary: ("logo_sting", .existing), .starUp: ("star_up", .existing),
            .milestone: ("fanfare", .existing), .iconUnlocked: ("fanfare", .success), .shieldOn: ("shield_on", .rigid),
            .choiceTapped: ("ui_tap", .light), .stepForward: ("ui_next", .medium), .stepBack: ("ui_back", .light),
            .smallKey: ("ui_small", .none),
            .planBuilt: ("plan_built", .success), .workoutStarted: ("workout_start", .heavy),
            .workoutFinished: ("workout_finish", .success), .packDropped: ("pack_drop", .medium),
            .panelWipe: ("whoosh", .none),
        ]
        XCTAssertEqual(Set(table.keys), Set(SoundMoment.allCases))
        for (moment, (file, haptic)) in table {
            XCTAssertEqual(moment.sound.rawValue, file, moment.rawValue)
            XCTAssertEqual(moment.haptic, haptic, moment.rawValue)
        }
        // Every file is used by some moment, and the names and lengths are the task's.
        XCTAssertEqual(Set(SoundMoment.allCases.map(\.sound)), Set(SoundEffect.allCases))
        let lengths: [String: TimeInterval] = [
            "door_kick": 0.8, "logo_sting": 2.0, "stamp": 0.5, "set_log": 0.2, "rest_bell": 1.2, "pr_hit": 0.8,
            "score_tick": 0.03, "pack_rip": 0.7, "card_flip": 0.25, "reveal_common": 0.5, "reveal_rare": 0.8,
            "reveal_legend": 1.5, "star_up": 1.2, "fanfare": 1.2, "shield_on": 0.6,
            "ui_tap": 0.06, "ui_next": 0.25, "ui_back": 0.15, "ui_small": 0.05, "plan_built": 1.4, "workout_start": 1.2,
            "workout_finish": 1.4, "pack_drop": 0.5, "whoosh": 0.35,
        ]
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: SoundEffect.allCases.map { ($0.rawValue, $0.nominalLength) }), lengths)
        XCTAssertEqual(SoundEffect.setLog.fileName, "set_log.caf")
        // Rarities: three reveal steps; a legendary card plays the brand sting instead of reveal_legend.
        XCTAssertEqual(Rarity.allCases.map { SoundMoment.reveal($0).sound },
                       [.revealCommon, .revealRare, .revealLegend, .logoSting])
    }

    // MARK: rule 1 — the user's music never stops and is never lowered

    func testEffectsSessionMixesAndNeverLowersOthers() {
        let request = VoiceSessionRequest.effects
        XCTAssertEqual(request.category, .ambient)
        XCTAssertEqual(request.mode, .default)
        XCTAssertFalse(request.interruptsOthers)
        XCTAssertFalse(request.lowersOthers)
        XCTAssertFalse(request.options.contains(.duckOthers))
        XCTAssertFalse(request.options.contains(.interruptSpokenAudioAndMixWithOthers))
        // The guard still catches the categories that do interrupt (the same test as the coach's).
        XCTAssertTrue(VoiceSessionRequest(category: .soloAmbient, mode: .default, options: []).interruptsOthers)
        XCTAssertTrue(VoiceSessionRequest(category: .playback, mode: .default, options: []).interruptsOthers)
        XCTAssertTrue(VoiceSessionRequest(category: .ambient, mode: .default,
                                          options: [.interruptSpokenAudioAndMixWithOthers]).interruptsOthers)
        XCTAssertTrue(VoiceSessionRequest.coach(lowerOthers: true).lowersOthers, "only the coach ducks")
    }

    /// The real playback on the simulator's session (volume zero): it takes the ambient category without ducking,
    /// and a file that is not audio is silence, not a crash.
    func testRealPlaybackUsesTheAmbientSessionAndSurvivesBrokenFiles() async throws {
        try writeTone(to: file, seconds: 0.1)
        let real = SystemEffectPlayback(floor: AudioFloor())
        let result = await real.play(.setLog, url: file, copies: 2, volume: 0)
        XCTAssertTrue(result.readable)
        XCTAssertEqual(result.duration ?? 0, 0.1, accuracy: 0.01)
        let session = AVAudioSession.sharedInstance()
        XCTAssertEqual(session.category, .ambient)
        XCTAssertFalse(session.categoryOptions.contains(.duckOthers))
        await real.stopAll()
        await real.releaseIfIdle()
        // Not audio, and empty.
        let broken = file.deletingPathExtension().appendingPathExtension("broken.caf")
        try Data("not audio".utf8).write(to: broken)
        let empty = file.deletingPathExtension().appendingPathExtension("empty.caf")
        try Data().write(to: empty)
        defer { try? FileManager.default.removeItem(at: broken); try? FileManager.default.removeItem(at: empty) }
        let bad = await real.play(.stamp, url: broken, copies: 1, volume: 0)
        XCTAssertEqual(bad, EffectStart(started: false, readable: false, duration: nil))
        let none = await real.play(.shieldOn, url: empty, copies: 1, volume: 0)
        XCTAssertFalse(none.readable)
        // While the coach holds the session the playback changes nothing.
        let floor = AudioFloor()
        floor.hold()
        let held = await SystemEffectPlayback(floor: floor).play(.setLog, url: file, copies: 1, volume: 0)
        XCTAssertFalse(held.started)
        try? FileManager.default.removeItem(at: file)
    }

    // MARK: rule 3 — never over the coach, never during a call

    func testNothingPlaysDuringACallButTheHapticFires() async {
        let effects = engine()
        gate.blocked = true
        XCTAssertEqual(effects.cue(.setLogged), .call)
        XCTAssertEqual(effects.cue(.shieldOn), .call)
        XCTAssertEqual(haptics, [.light, .rigid])
        XCTAssertFalse(effects.status.allowed)
        gate.blocked = false
        XCTAssertEqual(effects.cue(.setLogged), .played)
        await waitFor { self.playback.played == [.setLog] }
    }

    func testAnEffectNeverStartsWhileTheCoachSpeaksOrWaits() async {
        let effects = engine()
        _ = effects.voiceClaim()
        XCTAssertEqual(effects.play(.packRip), .coachSpeaking, "the clip is waiting for its lead-in")
        // VOICE-003: instant tap feedback (the set's clink, the keys' clicks) plays over the coach.
        XCTAssertEqual(effects.play(.setLog), .played)
        effects.voiceStarting()
        XCTAssertEqual(effects.play(.uiTap), .played)
        XCTAssertTrue(effects.floor.voiceHeld)
        XCTAssertEqual(effects.play(.restBell), .coachSpeaking)
        XCTAssertEqual(effects.cue(.personalRecord), .coachSpeaking)
        XCTAssertEqual(haptics, [.success], "the haptic still fires")
        effects.voiceDone(started: true)
        XCTAssertFalse(effects.floor.voiceHeld)
        XCTAssertEqual(effects.play(.setLog), .played)
        // The clink over the clip's lead-in, the click over the clip, the clink after it; never the others.
        await waitFor { self.playback.played.filter { $0 == .setLog }.count == 2 && self.playback.played.contains(.uiTap) }
        XCTAssertFalse(playback.played.contains { [.packRip, .restBell, .prHit].contains($0) })
    }

    func testTheClipWaitsForTheEffectOfItsMoment() {
        let effects = engine()
        XCTAssertEqual(effects.voiceClaim(), 0, "nothing in front")
        effects.voiceDone(started: false)
        effects.cue(.setLogged)
        XCTAssertEqual(effects.voiceClaim(), 0.2, accuracy: 0.001)
        effects.voiceDone(started: false)
        clock.now += 1
        effects.cue(.restOver)
        clock.now += 0.2
        XCTAssertEqual(effects.voiceClaim(), 1.0, accuracy: 0.001)
        effects.voiceDone(started: false)
        // A legendary reveal: the turn, then the brand sting at the slap; capped at maxLeadIn.
        clock.now += 5
        effects.cue(.cardTurned)
        XCTAssertEqual(effects.cue(.revealLegendary, after: 0.26), .scheduled)
        XCTAssertEqual(effects.voiceClaim(), 2.26, accuracy: 0.001)
        effects.voiceDone(started: false)
        clock.now += 10
        effects.play(.fanfare, after: 2)
        XCTAssertEqual(effects.voiceClaim(), SoundEffects.maxLeadIn)
        effects.voiceDone(started: false)
        // The count-up's tick gives way instead of leading.
        clock.now += 10
        effects.play(.scoreTick)
        XCTAssertEqual(effects.voiceClaim(), 0)
    }

    func testTheCoachStartingSilencesEffectsAndDropsScheduledOnes() async {
        let effects = engine(realTime: true)
        XCTAssertEqual(effects.play(.revealRare, after: 0.15), .scheduled)
        effects.play(.packRip)
        effects.voiceStarting()
        try? await Task.sleep(for: .milliseconds(350))
        await waitFor { self.playback.stopAlls == 1 }
        XCTAssertEqual(playback.played, [.packRip], "the scheduled sting was dropped")
        effects.voiceDone(started: true)
    }

    /// The real coach player waits for the effect in front of it, and holds the floor while it speaks.
    func testCoachAudioFollowsTheEffectAndBlocksNewOnes() async throws {
        let effects = engine(realTime: true)
        let library = VoiceLibrary(starterRoot: try XCTUnwrap(VoiceLibrary.shared.starterRoot),
                                   packsRoot: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let session = FakeSession()
        let audio = CoachAudio(muted: true, session: session, gate: gate, library: library, lowerOthers: { true },
                               effects: effects)
        var settings = CoachSettings()
        settings.coach = .mack
        var director = CoachDirector(pack: try XCTUnwrap(LocalCoachState.pack), settings: settings, clock: Date.init,
                                     random: SeededCardGenerator(seed: 3), hasClip: { library.url(forStem: $0) != nil })
        let moment = try XCTUnwrap(director.handle(.sleepPrompt(minutes: 280)))
        XCTAssertNotNil(moment.audioStem)

        let asked = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(effects.cue(.restOver), .played)
        audio.play(moment)
        XCTAssertEqual(effects.play(.stamp), .coachSpeaking, "nothing new once the clip is asked for")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(session.requests.isEmpty, "the clip waits for the bell (1.2 s)")
        await audio.waitForTransition()
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - asked, 1.15)
        XCTAssertEqual(session.requests.count, 1)
        XCTAssertTrue(effects.floor.voiceHeld)
        audio.stop()
        await audio.waitForTransition()
        XCTAssertEqual(session.releases, 1)
        XCTAssertFalse(effects.floor.voiceHeld)
        XCTAssertEqual(effects.play(.stamp), .played, "the clip is over")
    }

    // MARK: rule 4 — one switch

    func testTheSwitchSilencesEveryMomentAndKeepsHaptics() async {
        let effects = engine()
        on = false
        for moment in SoundMoment.allCases { XCTAssertEqual(effects.cue(moment), .switchedOff, moment.rawValue) }
        effects.prepare(SoundEffect.allCases)
        XCTAssertEqual(effects.countUp(over: 1, reduceMotion: false), 20)
        await settle()
        XCTAssertEqual(playback.played, [])
        XCTAssertEqual(playback.prepared, [])
        XCTAssertEqual(haptics, SoundMoment.allCases.map(\.haptic))
        XCTAssertFalse(effects.status.allowed)
        // A sound scheduled while on is dropped when the switch goes off before it starts.
        on = true
        let later = engine(realTime: true)
        XCTAssertEqual(later.play(.revealCommon, after: 0.1), .scheduled)
        on = false
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(playback.played, [])
    }

    func testTheSwitchIsOnByDefault() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: SoundEffects.enabledKey)
        defer { defaults.set(saved, forKey: SoundEffects.enabledKey) }
        defaults.removeObject(forKey: SoundEffects.enabledKey)
        let effects = SoundEffects(silent: false, playback: playback, gate: gate, foreground: { true })
        XCTAssertTrue(effects.status.switchOn)
        defaults.set(false, forKey: SoundEffects.enabledKey)
        XCTAssertFalse(effects.status.switchOn)
        XCTAssertEqual(effects.play(.stamp), .switchedOff)
    }

    // MARK: rule 6 — a missing file is silence

    func testMissingAndUnreadableFilesAreSilence() async {
        let effects = engine(files: { $0 == .doorKick ? nil : self.file })
        XCTAssertEqual(effects.cue(.doorKicked), .missingFile)
        XCTAssertEqual(haptics, [.heavy])
        XCTAssertEqual(effects.missing, [.doorKick])
        // The playback finds the file is not audio: never asked again.
        playback.unreadable = [.stamp]
        XCTAssertEqual(effects.play(.stamp), .played)
        await waitFor { self.playback.played == [.stamp] }
        try? await Task.sleep(for: .milliseconds(20))
        clock.now += 5
        XCTAssertEqual(effects.play(.stamp), .missingFile)
        XCTAssertEqual(Set(effects.missing), [.doorKick, .stamp])
        // In a clean clone the bundle's Sounds folder is empty (the test bundle has none at all).
        XCTAssertNil(SoundEffects.bundledFile(.doorKick, bundle: Bundle(for: Self.self)))
    }

    // MARK: rule 7 — no stacking

    func testFastSoundsAreCappedNotStacked() {
        let effects = engine()
        // set_log: two copies at most, 80 ms apart at least.
        XCTAssertEqual(effects.play(.setLog), .played)
        clock.now += 0.05
        XCTAssertEqual(effects.play(.setLog), .rateLimited, "too soon")
        clock.now += 0.05
        XCTAssertEqual(effects.play(.setLog), .played)
        clock.now += 0.09
        XCTAssertEqual(effects.play(.setLog), .rateLimited, "two still sounding")
        clock.now += 0.02
        XCTAssertEqual(effects.play(.setLog), .played, "the first has ended")
        // score_tick: one at a time, 45 ms apart.
        XCTAssertEqual(effects.play(.scoreTick), .played)
        clock.now += 0.02
        XCTAssertEqual(effects.play(.scoreTick), .rateLimited)
        clock.now += 0.03
        XCTAssertEqual(effects.play(.scoreTick), .played)
        // A one-copy sound is not restarted over itself.
        XCTAssertEqual(effects.play(.fanfare), .played)
        clock.now += 0.5
        XCTAssertEqual(effects.play(.fanfare), .rateLimited)
    }

    func testTheCountUpTicksTwentyASecondAndNotUnderReduceMotion() async {
        let effects = engine()
        XCTAssertEqual(effects.countUp(over: 0, reduceMotion: false), 0)
        XCTAssertEqual(effects.countUp(over: 0.6, reduceMotion: true), 0, "Reduce Motion: no ticks")
        await settle()
        XCTAssertEqual(playback.played, [])
        XCTAssertEqual(effects.countUp(over: 1, reduceMotion: false), 20)
        await waitFor { self.playback.played.count == 20 }
        XCTAssertEqual(Set(playback.played), [.scoreTick])
        // A new leg replaces the running one; stopping ends it at once.
        let real = engine(realTime: true)
        playback.reset()
        real.countUp(over: 2, reduceMotion: false)
        try? await Task.sleep(for: .milliseconds(160))
        real.stopCountUp()
        // A tick already handed to the playback when the stop came may still land: let it, then count.
        try? await Task.sleep(for: .milliseconds(60))
        let heard = playback.played.count
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(playback.played.count, heard, "no tick after the animation ended")
        XCTAssertGreaterThan(heard, 0)
        XCTAssertLessThan(heard, 8)
        await waitFor { self.playback.stoppedTicks >= 1 }
    }

    // MARK: rule 8 — tests and screenshots are silent

    func testTestsFixturesAndTheGalleryPlayNothing() async {
        XCTAssertTrue(SoundEffects.shared.silent, "a unit-test host")
        XCTAssertTrue(SoundEffects.silent.silent)
        XCTAssertTrue(SoundEffects.isSilent(arguments: ["app"], environment: ["XCTestConfigurationFilePath": "/x"]))
        XCTAssertTrue(SoundEffects.isSilent(arguments: ["app", "-shell-testing"], environment: [:]))
        XCTAssertTrue(SoundEffects.isSilent(arguments: ["app", "-ui-fixture", "packs.reveal"], environment: [:]))
        XCTAssertTrue(SoundEffects.isSilent(arguments: ["app", "-ui-fixture-corner", "2"], environment: [:]))
        XCTAssertTrue(SoundEffects.isSilent(arguments: ["app", "-sfx-muted"], environment: [:]))
        XCTAssertFalse(SoundEffects.isSilent(arguments: ["app"], environment: [:]))
        let quiet = SoundEffects(silent: true, playback: playback, gate: gate, foreground: { true },
                                 haptics: { [unowned self] in haptics.append($0) })
        for moment in SoundMoment.allCases { XCTAssertEqual(quiet.cue(moment), .silenced) }
        quiet.prepare(SoundEffect.allCases)
        quiet.countUp(over: 1, reduceMotion: false)
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(playback.played, [])
        XCTAssertEqual(playback.prepared, [])
        XCTAssertFalse(quiet.status.allowed)
    }

    // MARK: call sites

    func testTheBellRingsAtZeroOnlyWhileItIsNews() async {
        let effects = engine()
        let rest = RestSession(coach: CoachSession(persist: false, automaticDismissal: false), effects: effects)
        defer { rest.stop() }
        let deadline = Date().addingTimeInterval(60)
        rest.start(workoutID: UUID(), deadline: deadline, heavy: false)
        rest.tick(at: deadline.addingTimeInterval(-1))
        rest.tick(at: deadline.addingTimeInterval(0.4))
        rest.tick(at: deadline.addingTimeInterval(1.4))
        // TASK-027: the last second of the rest is one dry tick (`.choiceTapped`), then the bell at zero.
        XCTAssertEqual(haptics, [.light, .heavy])
        await waitFor { self.playback.played == [.uiTap, .restBell] }
        // Back in the app long after the deadline: no bell.
        let late = Date().addingTimeInterval(60)
        rest.start(workoutID: UUID(), deadline: late, heavy: false)
        rest.tick(at: late.addingTimeInterval(40))
        await settle()
        XCTAssertEqual(playback.played, [.uiTap, .restBell])
    }

    // MARK: helpers

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(30))
    }

    private func waitFor(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let end = ProcessInfo.processInfo.systemUptime + 5
        while !condition() {
            if ProcessInfo.processInfo.systemUptime > end { XCTFail("timed out", file: file, line: line); return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// A 16-bit mono sine as a CAF file.
    private func writeTone(to url: URL, seconds: Double) throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100, channels: 1, interleaved: true))
        let frames = AVAudioFrameCount(seconds * 44_100)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.int16ChannelData)[0]
        for i in 0..<Int(frames) { samples[i] = Int16(8000 * sin(Double(i) * 2 * .pi * 440 / 44_100)) }
        let out = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        try out.write(from: buffer)
    }
}

/// A monotonic clock moved by the test.
final class ManualClock: @unchecked Sendable {
    var now: TimeInterval = 1_000
}

/// Records what the engine asks of the playback; never plays anything.
final class FakePlayback: EffectPlayback, @unchecked Sendable {
    private let lock = NSLock()
    private var plays: [SoundEffect] = []
    private var prepares: [SoundEffect] = []
    private var stops = 0
    private var ticks = 0
    var unreadable: Set<SoundEffect> = []
    var played: [SoundEffect] { lock.withLock { plays } }
    var prepared: [SoundEffect] { lock.withLock { prepares } }
    var stopAlls: Int { lock.withLock { stops } }
    var stoppedTicks: Int { lock.withLock { ticks } }
    func reset() { lock.withLock { plays = []; prepares = []; stops = 0; ticks = 0 } }

    func prepare(_ sound: SoundEffect, url: URL, copies: Int) async -> EffectStart {
        lock.withLock { prepares.append(sound) }
        return EffectStart(started: false, readable: !unreadable.contains(sound), duration: nil)
    }
    func play(_ sound: SoundEffect, url: URL, copies: Int, volume: Float) async -> EffectStart {
        lock.withLock { plays.append(sound) }
        let readable = !unreadable.contains(sound)
        return EffectStart(started: readable, readable: readable, duration: nil)
    }
    func stopAll() async { lock.withLock { stops += 1 } }
    func stop(_ sound: SoundEffect) async { if sound == .scoreTick { lock.withLock { ticks += 1 } } }
    func releaseIfIdle() async {}
}
