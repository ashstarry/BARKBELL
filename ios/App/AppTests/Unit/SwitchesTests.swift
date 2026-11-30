// SPDX-License-Identifier: AGPL-3.0-only
import AVFAudio
import BarkbellData
import CardEngine
import CoachDirector
import SwiftUI
import XCTest
@testable import BARKBELL

/// TASK-023, two switches (docs/02 §5.51): "Keep screen on while training" (the idle-timer flag's one owner) and
/// "Headphones only" (nothing from the phone's own speaker: neither the coach nor the effects). Everything runs on
/// fakes: no flag reaches the simulator's screen, no clip or effect is audible.
@MainActor final class SwitchesTests: XCTestCase {

    // MARK: - Keep screen on while training

    func testKeepAwakeRuleMatrix() {
        for on in [false, true] {
            for live in [false, true] {
                for phase in [ScenePhase.active, .inactive, .background] {
                    XCTAssertEqual(ScreenAwake.keepsAwake(switchOn: on, workoutLive: live, phase: phase),
                                   on && live && phase == .active, "switch \(on) live \(live) phase \(phase)")
                }
            }
        }
    }

    /// The owner writes the flag only when its answer changes, and follows the switch, the workout and the scene.
    func testOwnerWritesTheFlagExactlyWhileLiveAndActive() {
        var on = false, live = false
        var writes: [Bool] = []
        let owner = ScreenAwake(switchOn: { on }, apply: { writes.append($0) }, inert: false, watchDefaults: false)
        owner.follow(live: { live })
        owner.scene(.active)
        XCTAssertEqual(writes, [], "no workout, switch off: the system's auto-lock")
        live = true
        owner.refresh()
        XCTAssertEqual(writes, [], "switch off (the default): nothing changes during a workout")
        on = true
        owner.refresh()
        XCTAssertEqual(writes, [true])
        XCTAssertTrue(owner.holding)
        owner.refresh()
        XCTAssertEqual(writes, [true], "an unchanged answer is not written again")
        owner.scene(.inactive)
        XCTAssertEqual(writes, [true, false], "leaving the foreground (Control Centre, the app switcher)")
        owner.scene(.background)
        XCTAssertEqual(writes, [true, false])
        owner.scene(.active)
        XCTAssertEqual(writes, [true, false, true], "back in the app with the workout still live")
        live = false
        owner.refresh()
        XCTAssertEqual(writes, [true, false, true, false], "the workout ended")
        live = true
        owner.refresh()
        on = false
        owner.refresh()
        XCTAssertEqual(writes, [true, false, true, false, true, false], "the switch went off mid-workout")
        XCTAssertFalse(owner.holding)
    }

    /// Every way a workout ends clears the flag at once: finished, abandoned, the forgotten-workout save on return,
    /// and "Finish it" from the forgotten-workout notice (outside the app's screens). Cardio counts as a workout.
    func testOwnerFollowsTheStoreThroughEveryEnd() async throws {
        let gym = try RulesGym()
        try gym.at(4, 18)
        var writes: [Bool] = []
        let owner = ScreenAwake(switchOn: { true }, apply: { writes.append($0) }, inert: false, watchDefaults: false)
        owner.scene(.active)
        owner.follow(gym.store)
        XCTAssertEqual(writes, [])

        func expect(_ value: Bool, _ message: String) async {
            for _ in 0..<20 where owner.holding != value {
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertEqual(owner.holding, value, message)
            XCTAssertEqual(writes.last, value, message)
        }

        try gym.store.startQuick(minutes: 20)
        await expect(true, "a strength workout started")
        try gym.store.finish(.completed)
        await expect(false, "finished")

        try gym.store.startQuick(minutes: 20)
        await expect(true, "started again")
        try gym.store.finish(.abandoned)
        await expect(false, "abandoned")

        try gym.store.startCardio()
        await expect(true, "a cardio workout started")
        try gym.store.finish(.unwell)
        await expect(false, "ended feeling unwell")

        try gym.store.startQuick(minutes: 20)
        await expect(true, "started again")
        let row = try XCTUnwrap(gym.store.active?.entries.first?.rows.first { !$0.isWarmup })
        _ = try gym.store.logSet(row.id, kg: row.kg, reps: row.reps)
        gym.clock.date.addTimeInterval(45 * 60)
        XCTAssertNotNil(try gym.store.recoverForgotten())
        await expect(false, "the forgotten-workout save")

        gym.clock.date.addTimeInterval(3600)
        let id = try gym.store.startQuick(minutes: 20)
        await expect(true, "started once more")
        let coach = CoachSession(clock: { gym.clock.date }, seed: 7, persist: false)
        let hub = LiveWorkout(container: gym.db, sink: RecordingLockSink(), now: { gym.clock.date })
        hub.attach(store: gym.store, rest: RestSession(coach: coach), coach: coach)
        defer { UserDefaults.standard.removeObject(forKey: TrainingAppDelegate.pendingKey) }
        let settled = try await hub.settleForgotten(id)
        XCTAssertNotNil(settled)
        await expect(false, "\"Finish it\" from the notice")
        XCTAssertEqual(writes, [true, false, true, false, true, false, true, false, true, false])
    }

    func testKeepAwakeIsOffByDefaultAndFixturesNeverTouchTheFlag() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: ScreenAwake.key)
        defer { defaults.set(saved, forKey: ScreenAwake.key) }
        defaults.removeObject(forKey: ScreenAwake.key)
        var writes: [Bool] = []
        let owner = ScreenAwake(apply: { writes.append($0) }, inert: false, watchDefaults: false)
        owner.follow(live: { true })
        owner.scene(.active)
        XCTAssertFalse(owner.switchOn)
        XCTAssertEqual(writes, [])
        // The stored switch is read where Settings writes it.
        defaults.set(true, forKey: ScreenAwake.key)
        owner.refresh()
        XCTAssertEqual(writes, [true])
        // A fixture launch freezes a sample workout: its owner never writes.
        let fixture = ScreenAwake(switchOn: { true }, apply: { _ in XCTFail("a fixture wrote the flag") }, inert: true,
                                  watchDefaults: false)
        fixture.follow(live: { true })
        fixture.scene(.active)
        owner.follow(live: { false })
    }

    /// The flag has one owner: no other file in the app writes it.
    func testNothingElseWritesTheIdleTimerFlag() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let roots = [app, app.deletingLastPathComponent().appendingPathComponent("Shared")]
        var writers: [String] = []
        for root in roots {
            let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" && !$0.path.contains("/AppTests/") } ?? []
            for file in files where try String(contentsOf: file, encoding: .utf8).contains("isIdleTimerDisabled") {
                writers.append(file.lastPathComponent)
            }
        }
        XCTAssertEqual(writers, ["ScreenAwake.swift"])
    }

    // MARK: - Headphones only: the route

    func testWhatCountsAsThePhonesOwnSpeaker() {
        let phone: [[AVAudioSession.Port]] = [[.builtInSpeaker], [.builtInReceiver], [.builtInSpeaker, .builtInReceiver], []]
        for outputs in phone { XCTAssertTrue(SystemAudioRoute.isPhoneSpeaker(outputs), "\(outputs)") }
        let elsewhere: [[AVAudioSession.Port]] = [
            [.headphones], [.bluetoothA2DP], [.bluetoothHFP], [.bluetoothLE], [.airPlay], [.carAudio], [.usbAudio],
            [.HDMI], [.lineOut], [.builtInSpeaker, .airPlay],
        ]
        for outputs in elsewhere { XCTAssertFalse(SystemAudioRoute.isPhoneSpeaker(outputs), "\(outputs)") }
        // Card #058's question is unchanged by the move, and a probe that only knows headphones answers both.
        XCTAssertEqual(SystemAudioRoute.ports, [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE])
        let fake = FakeAudioRoute()
        XCTAssertTrue(fake.phoneSpeaker())
        fake.connected = true
        XCTAssertFalse(fake.phoneSpeaker())
    }

    func testHeadphonesOnlyRuleMatrix() {
        for on in [false, true] {
            for speaker in [false, true] {
                XCTAssertEqual(HeadphonesOnly.silences(switchOn: on, phoneSpeaker: speaker), on && speaker)
                for reason in [AVAudioSession.RouteChangeReason.oldDeviceUnavailable, .newDeviceAvailable, .categoryChange,
                               .override, .routeConfigurationChange, .unknown] {
                    XCTAssertEqual(HeadphonesOnly.stopsPlaying(reason: reason, switchOn: on, phoneSpeaker: speaker),
                                   on && speaker && reason == .oldDeviceUnavailable, "\(on) \(speaker) \(reason.rawValue)")
                }
            }
        }
    }

    func testHeadphonesOnlyIsOffByDefaultAndTheRouteIsNotReadWhileOff() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: HeadphonesOnly.key)
        defer { defaults.set(saved, forKey: HeadphonesOnly.key) }
        defaults.removeObject(forKey: HeadphonesOnly.key)
        XCTAssertFalse(HeadphonesOnly.system.switchOn())
        XCTAssertFalse(HeadphonesOnly.system.silencesNow)
        let reads = Counter()
        let rule = HeadphonesOnly(switchOn: { false }, phoneSpeaker: { reads.add(); return true })
        XCTAssertFalse(rule.silencesNow)
        XCTAssertFalse(rule.stopsPlaying(after: routeChange(.oldDeviceUnavailable)))
        XCTAssertEqual(reads.value, 0)
        defaults.set(true, forKey: HeadphonesOnly.key)
        XCTAssertTrue(HeadphonesOnly.system.switchOn())
    }

    // MARK: - Headphones only: the coach

    func testCoachClipMatrix() async throws {
        let moment = try spokenMoment()
        for on in [false, true] {
            for speaker in [false, true] {
                let session = FakeSession()
                let audio = coachAudio(session, rule: HeadphonesOnly(switchOn: { on }, phoneSpeaker: { speaker }))
                let silenced = on && speaker
                XCTAssertEqual(audio.canPlay(try XCTUnwrap(moment.audioStem)), !silenced, "\(on) \(speaker)")
                audio.play(moment)
                await audio.waitForTransition()
                XCTAssertEqual(session.requests.count, silenced ? 0 : 1, "switch \(on) speaker \(speaker)")
                XCTAssertEqual(audio.player == nil, silenced)
                audio.stop()
                await audio.waitForTransition()
                XCTAssertEqual(session.releases, session.requests.count, "the session is always given back")
            }
        }
    }

    /// On the phone's speaker the director gets "no clip": the balloons come as words only, no voice budget is spent,
    /// the session is never touched, and with headphones back the next lines speak by themselves.
    func testCoachShowsWordsOnlyOnTheSpeakerAndSpeaksAgainInHeadphones() async throws {
        let speaker = Flag(true)
        let session = FakeSession()
        // VOICE-003: each clip reports its end (a started line always finishes); breathers on the test's clock.
        session.autoFinish = true
        let time = Clock()
        let audio = coachAudio(session, rule: HeadphonesOnly(switchOn: { true }, phoneSpeaker: { speaker.value }), time: time)
        let (coach, _) = coachSession(audio, time: time)
        _ = coach.send(.workoutStarted(id: "speaker"))
        var words = 0
        for index in 0..<80 {
            if let moment = rest(coach, time, index) {
                words += 1
                XCTAssertNil(moment.audioStem, "words only on the phone's speaker")
            }
        }
        await audio.waitForTransition()
        XCTAssertGreaterThan(words, 0, "the balloons still show")
        XCTAssertEqual(session.requests.count, 0)
        XCTAssertFalse(coach.canMuteVoice, "no extra hint, no speaker key on a silent line")
        speaker.value = false
        var spoken = 0
        for index in 80..<180 {
            if rest(coach, time, index)?.audioStem != nil { spoken += 1 }
            await quiet(audio)
        }
        XCTAssertGreaterThan(spoken, 0)
        XCTAssertEqual(session.requests.count, spoken)
    }

    /// Headphones unplugged mid-clip: with the switch on the clip stops and the session is given back; a route change
    /// for another reason, or the switch off (the coach carries on from the speaker, as intended), leaves it playing.
    func testAPlayingClipStopsWhenTheHeadphonesGo() async throws {
        let moment = try spokenMoment()
        let on = Flag(true), speaker = Flag(false)
        let session = FakeSession()
        let audio = coachAudio(session, rule: HeadphonesOnly(switchOn: { on.value }, phoneSpeaker: { speaker.value }))
        audio.play(moment)
        await audio.waitForTransition()
        XCTAssertNotNil(audio.player)
        speaker.value = true
        post(routeChange(.newDeviceAvailable))
        await audio.waitForTransition()
        XCTAssertNotNil(audio.player, "only the old device going away stops the clip")
        post(routeChange(.oldDeviceUnavailable))
        await audio.waitForTransition()
        XCTAssertNil(audio.player)
        XCTAssertEqual(session.releases, 1)
        // The switch off: the clip plays on from the speaker.
        on.value = false
        speaker.value = false
        audio.play(moment)
        await audio.waitForTransition()
        speaker.value = true
        post(routeChange(.oldDeviceUnavailable))
        await audio.waitForTransition()
        XCTAssertNotNil(audio.player, "headphones only off: the speaker is the style")
        audio.stop()
        await audio.waitForTransition()
        XCTAssertEqual(session.releases, 2)
    }

    /// The headphones go while the clip waits for its moment's effect: it never starts.
    func testAClipWaitingForItsLeadInIsJudgedAgain() async throws {
        let effects = SoundEffects(silent: false, playback: FakePlayback(), gate: FakeGate(), enabled: { true },
                                   foreground: { true }, files: { _ in URL(fileURLWithPath: "/dev/null") }, haptics: { _ in },
                                   headphonesOnly: HeadphonesOnly(switchOn: { false }, phoneSpeaker: { false }))
        let speaker = Flag(false)
        let session = FakeSession()
        let audio = CoachAudio(muted: true, session: session, gate: FakeGate(), library: try library(),
                               lowerOthers: { true }, effects: effects,
                               headphonesOnly: HeadphonesOnly(switchOn: { true }, phoneSpeaker: { speaker.value }))
        XCTAssertEqual(effects.play(.setLog), .played)
        audio.play(try spokenMoment())
        XCTAssertGreaterThan(audio.leadIn, 0)
        speaker.value = true
        await audio.waitForTransition()
        XCTAssertEqual(session.requests.count, 0)
        XCTAssertNil(audio.player)
        XCTAssertEqual(effects.play(.stamp), .played, "the claim was given back")
    }

    // MARK: - Headphones only: the sound effects

    func testEffectsMatrixKeepsHaptics() async {
        for on in [false, true] {
            for speaker in [false, true] {
                let playback = FakePlayback()
                var felt: [MomentHaptic] = []
                let effects = effectsEngine(playback, rule: HeadphonesOnly(switchOn: { on }, phoneSpeaker: { speaker }),
                                            haptics: { felt.append($0) })
                let silenced = on && speaker
                XCTAssertEqual(effects.cue(.setLogged), silenced ? .phoneSpeaker : .played, "\(on) \(speaker)")
                XCTAssertEqual(felt, [.light], "the haptic fires either way")
                XCTAssertEqual(effects.status.phoneSpeaker, silenced)
                XCTAssertEqual(effects.status.allowed, !silenced)
                await settle()
                XCTAssertEqual(playback.played, silenced ? [] : [.setLog])
            }
        }
    }

    func testEffectsStopWhenTheHeadphonesGoAndScheduledOnesAreDropped() async {
        let playback = FakePlayback()
        let speaker = Flag(false)
        let effects = effectsEngine(playback, rule: HeadphonesOnly(switchOn: { true }, phoneSpeaker: { speaker.value }),
                                    realTime: true)
        XCTAssertEqual(effects.play(.restBell), .played)
        XCTAssertEqual(effects.play(.fanfare, after: 0.15), .scheduled)
        await settle()
        speaker.value = true
        post(routeChange(.categoryChange))
        await settle()
        XCTAssertEqual(playback.stopAlls, 0, "another reason leaves the bell alone")
        post(routeChange(.oldDeviceUnavailable))
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(playback.stopAlls, 1)
        XCTAssertEqual(playback.played, [.restBell], "the scheduled fanfare was dropped")
        // A sound scheduled with headphones on is dropped when the output is the speaker by the time it is due.
        speaker.value = false
        XCTAssertEqual(effects.play(.revealCommon, after: 0.1), .scheduled)
        speaker.value = true
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(playback.played, [.restBell])
        XCTAssertEqual(effects.play(.stamp), .phoneSpeaker)
        speaker.value = false
        XCTAssertEqual(effects.play(.stamp), .played, "headphones back: effects play again by themselves")
    }

    // MARK: - helpers

    private final class Flag: @unchecked Sendable {
        var value: Bool
        init(_ value: Bool) { self.value = value }
    }
    private final class Counter: @unchecked Sendable {
        private(set) var value = 0
        func add() { value += 1 }
    }
    private final class Clock: @unchecked Sendable {
        let start = Date(timeIntervalSince1970: 1_796_300_000)
        var seconds: TimeInterval = 0
        var now: Date { start.addingTimeInterval(seconds) }
    }

    private var root: URL?

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func library() throws -> VoiceLibrary {
        let folder = root ?? FileManager.default.temporaryDirectory.appendingPathComponent("switches-" + UUID().uuidString)
        root = folder
        return VoiceLibrary(starterRoot: try XCTUnwrap(VoiceLibrary.shared.starterRoot),
                            packsRoot: folder.appendingPathComponent("library", isDirectory: true))
    }

    /// VOICE-003: the clip just asked for has started and (the fake reports it at once) ended: the coach is quiet
    /// again before the next event, as on a device where the line is over long before the next rest's end.
    private func quiet(_ audio: CoachAudio) async {
        await audio.waitForTransition()
        for _ in 0..<200 where audio.busy { try? await Task.sleep(for: .milliseconds(5)) }
        await audio.waitForTransition()
    }

    private func coachAudio(_ session: FakeSession, rule: HeadphonesOnly, time: Clock? = nil) -> CoachAudio {
        // A fresh effects engine on fakes: no lead-in from anything the app's own engine did.
        let effects = effectsEngine(FakePlayback(), rule: HeadphonesOnly(switchOn: { false }, phoneSpeaker: { false }))
        return CoachAudio(muted: true, session: session, gate: FakeGate(), library: try! library(), lowerOthers: { true },
                          effects: effects, headphonesOnly: rule, clock: time.map { t in { t.now } })
    }

    private func effectsEngine(_ playback: FakePlayback, rule: HeadphonesOnly, realTime: Bool = false,
                               haptics: @escaping @MainActor (MomentHaptic) -> Void = { _ in }) -> SoundEffects {
        let clock = ManualClock()
        return SoundEffects(silent: false, playback: playback, gate: FakeGate(), enabled: { true }, foreground: { true },
                            uptime: realTime ? { ProcessInfo.processInfo.systemUptime } : { clock.now },
                            files: { _ in URL(fileURLWithPath: "/dev/null") }, haptics: haptics,
                            sleep: realTime ? { try? await Task.sleep(for: .seconds($0)) } : { clock.now += $0; await Task.yield() },
                            headphonesOnly: rule)
    }

    /// A spoken low-sleep moment whose clip is in the starter set.
    private func spokenMoment() throws -> CoachMoment {
        var settings = CoachSettings()
        settings.coach = .mack
        let library = try library()
        var director = CoachDirector(pack: try XCTUnwrap(LocalCoachState.pack), settings: settings, clock: Date.init,
                                     random: SeededCardGenerator(seed: 3), hasClip: { library.url(forStem: $0) != nil })
        let moment = try XCTUnwrap(director.handle(.sleepPrompt(minutes: 280)))
        XCTAssertNotNil(moment.audioStem)
        return moment
    }

    private func coachSession(_ audio: CoachAudio, time: Clock = Clock()) -> (CoachSession, Clock) {
        let voices = VoicePackManager(index: nil, library: audio.library, source: LocalVoicePackSource(roots: []), enabled: false)
        let coach = CoachSession(clock: { time.now }, seed: 77, persist: false, automaticDismissal: false,
                                 audio: audio, voices: voices)
        let profile = UserProfile()
        profile.coachID = "mack"
        profile.tier = "savage"
        profile.languageCode = "en-US"
        profile.voiceEnabled = true
        coach.configure(profile)
        return (coach, time)
    }

    /// One set and its rest, ending exactly at the rest deadline (as in `VoiceSessionTests`).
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

    private func routeChange(_ reason: AVAudioSession.RouteChangeReason) -> Notification {
        Notification(name: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(),
                     userInfo: [AVAudioSessionRouteChangeReasonKey: reason.rawValue])
    }

    private func post(_ note: Notification) { NotificationCenter.default.post(note) }

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(30))
    }
}
