// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import XCTest
@testable import BARKBELL

/// The workout music (founder, 2026-11-29): when it may play, how loud it sits under the coach, and the logger's
/// three-state speaker key. Fakes only: nothing is ever heard.
@MainActor final class WorkoutMusicTests: XCTestCase {

    // MARK: when it may play

    func testRuleMatrix() {
        let free = MusicRule.Inputs(workoutOnScreen: true)
        XCTAssertEqual(MusicRule.decide(free), .play)
        XCTAssertTrue(MusicRule.inPlay(free))
        let cases: [(WritableKeyPath<MusicRule.Inputs, Bool>, Bool, MusicRule.Verdict, Bool)] = [
            (\.silentBuild, true, .silentBuild, false),
            (\.hasTrack, false, .noTrack, false),
            (\.settingOn, false, .settingOff, false),
            (\.workoutOnScreen, false, .noWorkout, true),
            (\.phoneSpeaker, true, .phoneSpeaker, false),
            (\.call, true, .call, false),
            (\.yielded, true, .otherAudio, false),
            // This workout's own choice and a pause keep the key's three states.
            (\.offThisWorkout, true, .offThisWorkout, true),
            (\.paused, true, .paused, true),
        ]
        for (path, value, verdict, inPlay) in cases {
            var i = free
            i[keyPath: path] = value
            XCTAssertEqual(MusicRule.decide(i), verdict, "\(path)")
            XCTAssertEqual(MusicRule.inPlay(i), inPlay, "\(path)")
        }
        // The user's own audio wins over this workout's choice in what the key shows.
        var both = free
        both.yielded = true
        both.offThisWorkout = true
        XCTAssertEqual(MusicRule.decide(both), .otherAudio)
        XCTAssertFalse(MusicRule.inPlay(both))
    }

    func testGiveWayComesBackOnlyAtANaturalMoment() {
        // Heard once, it stays out through every check, even after the other audio stopped.
        XCTAssertTrue(MusicRule.yields(previous: false, otherAudio: true, at: .check))
        XCTAssertTrue(MusicRule.yields(previous: true, otherAudio: false, at: .check))
        XCTAssertFalse(MusicRule.yields(previous: false, otherAudio: false, at: .check))
        // At a natural moment: back when nothing else plays, still out when it does.
        XCTAssertFalse(MusicRule.yields(previous: true, otherAudio: false, at: .natural))
        XCTAssertTrue(MusicRule.yields(previous: true, otherAudio: true, at: .natural))
        XCTAssertTrue(MusicRule.yields(previous: false, otherAudio: true, at: .natural))
        // The coach's events that count as natural moments.
        XCTAssertTrue(CoachSession.natural(.nextSetStarted))
        XCTAssertTrue(CoachSession.natural(.workoutStarted(id: "w")))
        XCTAssertTrue(CoachSession.natural(.setFailed))
        XCTAssertFalse(CoachSession.natural(.restPulse))
        XCTAssertFalse(CoachSession.natural(.presentationEnded))
    }

    // MARK: how loud

    func testGainRule() {
        XCTAssertEqual(MusicMix.level(voice: false), 0.2818, accuracy: 0.0005, "-11 dB: about 13 dB under the voice")
        XCTAssertEqual(MusicMix.level(voice: true), 0.1, accuracy: 0.0005, "a further 9 dB down under a clip")
        XCTAssertGreaterThan(MusicMix.level(voice: true), 0, "never silent under the voice")
        func check(_ change: MusicMix.Change, voice: Bool, _ gain: Float, _ seconds: TimeInterval) {
            let ramp = MusicMix.ramp(change, voice: voice)
            XCTAssertEqual(ramp.gain, gain, accuracy: 0.0005, "\(change)")
            XCTAssertEqual(ramp.seconds, seconds, accuracy: 0.001, "\(change)")
        }
        check(.start, voice: false, MusicMix.level(voice: false), 1.5)
        check(.start, voice: true, MusicMix.level(voice: true), 1.5)
        check(.voiceStarted, voice: true, MusicMix.level(voice: true), 0.4)
        check(.voiceEnded, voice: false, MusicMix.level(voice: false), 1.2)
        // Another clip still sounds: the music stays down.
        check(.voiceEnded, voice: true, MusicMix.level(voice: true), 1.2)
        check(.stop, voice: false, 0, 2.0)
        check(.routeLost, voice: false, 0, 0.3)
    }

    // MARK: the speaker key

    func testThreeStateCycleAndItsTwoStateFallback() {
        var key = SoundKey.state(inPlay: true, voiceOn: true, musicOn: true)
        XCTAssertEqual(key, .everything)
        var said: [SoundKey.Notice] = []
        for _ in 0..<3 {
            let next = key.next
            said.append(try! XCTUnwrap(next.notice))
            key = SoundKey.state(inPlay: true, voiceOn: next.voiceOn, musicOn: next.musicOn ?? key.music)
        }
        XCTAssertEqual(key, .everything, "three presses come back round")
        XCTAssertEqual(said, [.musicOff, .allOff, .allOn])
        XCTAssertEqual(SoundKey.everything.next.musicOn, false)
        XCTAssertEqual(SoundKey.musicOff.next.voiceOn, false)
        // A coach moment's own key muted the voice while the music plays on: one press brings everything back.
        XCTAssertEqual(SoundKey.state(inPlay: true, voiceOn: false, musicOn: true), .musicOnly)
        XCTAssertTrue(SoundKey.musicOnly.next == (voiceOn: true, musicOn: true, notice: .allOn))
        // Not in play: the two states of before, whatever this workout's music says; the coach answers those too.
        for music in [true, false] {
            XCTAssertEqual(SoundKey.state(inPlay: false, voiceOn: true, musicOn: music), .voiceOn)
            XCTAssertEqual(SoundKey.state(inPlay: false, voiceOn: false, musicOn: music), .voiceOff)
        }
        XCTAssertTrue(SoundKey.voiceOn.next == (voiceOn: false, musicOn: nil, notice: .voiceOff))
        XCTAssertTrue(SoundKey.voiceOff.next == (voiceOn: true, musicOn: nil, notice: .voiceOn))
        XCTAssertEqual(SoundKey.Notice.allOff.copyKey, "logger.sound.said.allOff")
    }

    func testCoachSessionCyclesTheKeyWithoutTouchingTheDirector() throws {
        let (coach, music) = makeCoach()
        _ = coach.send(.workoutStarted(id: "music"))
        music.screen("logger", shown: true)
        XCTAssertTrue(music.inPlay)
        XCTAssertEqual(coach.soundKey, .everything)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let before = try encoder.encode(try XCTUnwrap(coach.directorState))
        let shown = coach.current?.line.id
        coach.pressSoundKey()
        XCTAssertEqual(coach.soundKey, .musicOff)
        XCTAssertTrue(coach.musicOff)
        XCTAssertTrue(coach.voiceOnNow, "the coach still talks")
        XCTAssertEqual(coach.keyLine?.notice, .musicOff)
        XCTAssertNil(coach.voiceBarNotice, "the three-state key speaks through the balloon, not the lime strip")
        coach.pressSoundKey()
        XCTAssertEqual(coach.soundKey, .silent)
        XCTAssertFalse(coach.voiceOnNow)
        XCTAssertEqual(coach.keyLine?.notice, .allOff)
        coach.pressSoundKey()
        XCTAssertEqual(coach.soundKey, .everything)
        XCTAssertEqual(coach.keyLine?.notice, .allOn)
        // The key's lines are not the director's: decks, cooldowns and the voice budget are untouched (the voice
        // switch itself lives in the settings, not the state).
        XCTAssertEqual(try encoder.encode(try XCTUnwrap(coach.directorState)), before)
        XCTAssertEqual(coach.current?.line.id, shown, "no coach line was dealt or replaced")
        // The next workout starts with everything on again.
        coach.pressSoundKey()
        XCTAssertTrue(coach.musicOff)
        _ = coach.send(.workoutStarted(id: "next"))
        XCTAssertFalse(coach.musicOff)
    }

    func testKeyFallsBackToTwoStatesWhenTheMusicIsNotInPlay() {
        let (coach, music) = makeCoach(setting: false)
        _ = coach.send(.workoutStarted(id: "plain"))
        music.screen("logger", shown: true)
        XCTAssertFalse(music.inPlay)
        XCTAssertEqual(coach.soundKey, .voiceOn)
        coach.pressSoundKey()
        XCTAssertEqual(coach.soundKey, .voiceOff)
        XCTAssertNil(coach.voiceBarNotice, "every press is answered in the balloon")
        XCTAssertEqual(coach.keyLine?.notice, .voiceOff)
        coach.pressSoundKey()
        XCTAssertEqual(coach.soundKey, .voiceOn)
        XCTAssertEqual(coach.keyLine?.notice, .voiceOn)
        XCTAssertFalse(coach.musicOff)
    }

    // MARK: the controller

    /// Founder, 2026-11-29: the music goes wherever the coach's voice goes. Out of the phone's own speaker too (someone
    /// training at home), unless Settings › Sound › Headphones only is on.
    func testThePhonesSpeakerPlaysUnlessHeadphonesOnlyIsOn() async {
        var only = false
        let (music, system, playback, facts) = makeMusic(headphonesOnly: { only })
        system.phoneSpeaker = true
        facts.live = UUID()
        music.screen("logger", shown: true)
        music.reconcile(.natural)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .start(MusicMix.level(voice: false), 1.5))
        XCTAssertTrue(music.inPlay, "the key keeps its three states on the speaker")
        only = true
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .stop(2.0, rewind: false))
        XCTAssertEqual(music.verdict, .phoneSpeaker)
        XCTAssertFalse(music.inPlay)
    }

    func testPlaysOnlyWithTheWorkoutOnScreenAndDucksUnderTheCoach() async {
        let (music, system, playback, facts) = makeMusic()
        facts.live = UUID()
        music.reconcile(.check)
        await music.settle()
        XCTAssertTrue(playback.calls.isEmpty, "a live workout without its logger: nothing")
        music.screen("logger", shown: true)
        await music.settle()
        XCTAssertEqual(playback.calls, [.start(MusicMix.level(voice: false), 1.5)])
        music.voiceStarted()
        music.voiceStarted()
        music.voiceEnded()
        await music.settle()
        XCTAssertEqual(playback.calls.dropFirst(), [.ramp(MusicMix.level(voice: true), 0.4)], "one duck for overlapping clips")
        music.voiceEnded()
        await music.settle()
        XCTAssertEqual(playback.calls.last, .ramp(MusicMix.level(voice: false), 1.2))
        // Pause: out, kept where it was; resume: back in.
        facts.paused = true
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .stop(2.0, rewind: false))
        facts.paused = false
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .start(MusicMix.level(voice: false), 1.5))
        // A clip already sounding when the music comes in: it starts at the lower level.
        music.voiceStarted()
        system.phoneSpeaker = true
        music.reconcile(.check, routeLost: true)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .stop(0.3, rewind: false), "headphones gone: out fast, not out of the speaker")
        XCTAssertFalse(music.inPlay)
        // The speaker is allowed (Headphones only is off): the music comes back at the next natural moment.
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .stop(0.3, rewind: false))
        music.reconcile(.natural)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .start(MusicMix.level(voice: true), 1.5))
        music.voiceEnded()
        // The workout ends: out, and the next one starts from the top.
        facts.live = nil
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .stop(2.0, rewind: true))
        XCTAssertEqual(music.verdict, .noWorkout)
    }

    func testGivesWayToTheUsersOwnAudio() async {
        let (music, system, playback, facts) = makeMusic()
        music.screen("logger", shown: true)
        // Something plays when the workout starts: silent, and the key has two states.
        system.other = true
        facts.live = UUID()
        music.reconcile(.check)
        await music.settle()
        XCTAssertTrue(playback.calls.isEmpty)
        XCTAssertEqual(music.verdict, .otherAudio)
        XCTAssertFalse(music.inPlay)
        // It stops: nothing pops in mid-silence.
        system.other = false
        music.reconcile(.check)
        await music.settle()
        XCTAssertTrue(playback.calls.isEmpty)
        // The next set: in it comes.
        music.naturalMoment()
        await music.settle()
        XCTAssertEqual(playback.calls, [.start(MusicMix.level(voice: false), 1.5)])
        // The user starts their own audio mid-workout: ours fades out.
        system.other = true
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .stop(2.0, rewind: false))
        // Still playing at the next set: stays out.
        music.naturalMoment()
        await music.settle()
        XCTAssertEqual(playback.calls.count, 2)
        // A call: out until a natural moment after it.
        system.other = false
        music.naturalMoment()
        await music.settle()
        XCTAssertEqual(playback.calls.count, 3)
        system.call = true
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .stop(2.0, rewind: false))
        XCTAssertEqual(music.verdict, .call)
    }

    func testCardioComesBackAsSoonAsTheOtherAudioStops() async {
        let (music, system, playback, facts) = makeMusic()
        music.screen("cardio", shown: true)
        facts.live = UUID()
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls, [.start(MusicMix.level(voice: false), 1.5)])
        // The user's own audio mid-run: ours fades out.
        system.other = true
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .stop(2.0, rewind: false))
        XCTAssertEqual(music.verdict, .otherAudio)
        // It stops: no set to wait for on a treadmill, so back in at once, fading in.
        system.other = false
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .start(MusicMix.level(voice: false), 1.5))
        XCTAssertEqual(music.verdict, .play)
        // Headphones pulled out: silent, and it stays silent on the speaker.
        system.phoneSpeaker = true
        music.reconcile(.check, routeLost: true)
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .stop(MusicMix.ramp(.routeLost, voice: false).seconds, rewind: false))
        XCTAssertEqual(playback.calls.count, 4)
        // Headphones back: in it comes.
        system.phoneSpeaker = false
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.count, 5)
        XCTAssertEqual(music.verdict, .play)
    }

    func testSettingAndThisWorkoutsChoice() async {
        var setting = true
        let (music, _, playback, facts) = makeMusic(setting: { setting })
        music.screen("cardio", shown: true)
        facts.live = UUID()
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.count, 1)
        facts.off = true
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.last, .stop(2.0, rewind: false))
        XCTAssertTrue(music.inPlay, "off for this workout: the key keeps its three states")
        facts.off = false
        setting = false
        music.reconcile(.check)
        await music.settle()
        XCTAssertEqual(playback.calls.count, 2, "off in Settings: it never starts")
        XCTAssertFalse(music.inPlay)
        XCTAssertEqual(music.verdict, .settingOff)
    }

    func testInertMusicNeverPlays() async {
        let playback = FakeMusicPlayback()
        let music = WorkoutMusic(inert: true, system: FakeMusicSystem(), playback: playback,
                                 tracks: [URL(fileURLWithPath: "/x.m4a")], observeSystem: false)
        music.follow(facts: { (UUID(), false, false) })
        music.screen("logger", shown: true)
        music.naturalMoment()
        await music.settle()
        XCTAssertTrue(playback.calls.isEmpty)
        XCTAssertFalse(music.inPlay)
        XCTAssertEqual(music.verdict, .silentBuild)
    }

    // MARK: helpers

    private final class Facts {
        var live: UUID?
        var paused = false
        var off = false
    }

    private func makeMusic(setting: @escaping () -> Bool = { true }, headphonesOnly: @escaping () -> Bool = { false })
        -> (WorkoutMusic, FakeMusicSystem, FakeMusicPlayback, Facts) {
        let system = FakeMusicSystem(), playback = FakeMusicPlayback(), facts = Facts()
        let music = WorkoutMusic(inert: false, system: system, playback: playback,
                                 tracks: [URL(fileURLWithPath: "/music/one.m4a")], setting: setting,
                                 headphonesOnly: headphonesOnly,
                                 pollEvery: .seconds(3600), observeSystem: false)
        music.follow(facts: { (facts.live, facts.paused, facts.off) })
        return (music, system, playback, facts)
    }

    private func makeCoach(setting: Bool = true) -> (CoachSession, WorkoutMusic) {
        let music = WorkoutMusic(inert: false, system: FakeMusicSystem(), playback: FakeMusicPlayback(),
                                 tracks: [URL(fileURLWithPath: "/music/one.m4a")], setting: { setting },
                                 pollEvery: .seconds(3600), observeSystem: false)
        let voices = VoicePackManager(index: nil, library: VoiceLibrary.shared, source: LocalVoicePackSource(roots: []),
                                      enabled: false)
        let coach = CoachSession(seed: 5, persist: false, automaticDismissal: false, audio: CoachAudio(muted: true),
                                 voices: voices, music: music)
        let profile = UserProfile()
        profile.coachID = "mack"
        profile.languageCode = "en-US"
        profile.voiceEnabled = true
        coach.configure(profile)
        let id = UUID()
        music.follow(facts: { [weak coach] in (coach?.workoutID == nil ? nil : id, false, coach?.musicOff ?? false) })
        return (coach, music)
    }
}

@MainActor final class FakeMusicSystem: MusicSystem {
    var other = false
    var phoneSpeaker = false
    var call = false
    var otherAudioPlaying: Bool { other }
    var callOrInterruption: Bool { call }
}

final class FakeMusicPlayback: MusicPlayback, @unchecked Sendable {
    enum Call: Equatable {
        case start(Float, TimeInterval)
        case ramp(Float, TimeInterval)
        case stop(TimeInterval, rewind: Bool)

        static func == (a: Call, b: Call) -> Bool {
            switch (a, b) {
            case let (.start(g1, s1), .start(g2, s2)), let (.ramp(g1, s1), .ramp(g2, s2)):
                abs(g1 - g2) < 0.0005 && abs(s1 - s2) < 0.001
            case let (.stop(s1, r1), .stop(s2, r2)): abs(s1 - s2) < 0.001 && r1 == r2
            default: false
            }
        }
    }
    private let lock = NSLock()
    private var made: [Call] = []
    var calls: [Call] { lock.withLock { made } }
    func start(_ url: URL, gain: Float, fadeIn: TimeInterval) async -> Bool {
        lock.withLock { made.append(.start(gain, fadeIn)) }
        return true
    }
    func ramp(to gain: Float, over seconds: TimeInterval) async { lock.withLock { made.append(.ramp(gain, seconds)) } }
    func stop(fadeOut seconds: TimeInterval, rewind: Bool) async {
        lock.withLock { made.append(.stop(seconds, rewind: rewind)) }
    }
}
