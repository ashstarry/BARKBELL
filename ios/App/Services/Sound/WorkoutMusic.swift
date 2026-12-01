// SPDX-License-Identifier: AGPL-3.0-only
import AVFAudio
import Foundation
import Observation
import SwiftUI
import UIKit

// The workout music (founder, 2026-11-29; listening preview `b27_bgm_preview.html`, mix C). A faint bed under the
// coach, during a live workout only, and never over the user's own audio. It goes wherever the coach's voice goes
// (founder, 2026-11-29: someone training at home has no headphones on, and the coach talks out loud anyway): out of
// the phone's speaker too, unless Settings › Sound › Headphones only is on. The rules are pure
// (`MusicRule`, `MusicMix`, `SoundKey`) and tested in `WorkoutMusicTests`; `WorkoutMusic` follows the live workout and
// drives a `MusicPlayback` (the real one plays on the coach's `.playback` session, mixable, never ducking).

/// Whether the music may sound right now. Pure.
enum MusicRule {
    /// Settings › Sound › "Background music" (default on).
    static let settingKey = "sound.music"

    /// Everything the rule reads.
    struct Inputs: Equatable, Sendable {
        /// A workout is live and its logger or cardio workbench is up (the result and pack pages are not).
        var workoutOnScreen = false
        var paused = false
        var settingOn = true
        /// The speaker key switched the music off for this workout.
        var offThisWorkout = false
        /// The music gave way to the user's own audio or to an interruption and has not come back yet (`yields`).
        var yielded = false
        /// The output is the phone's own speaker or receiver AND "Headphones only" is on in Settings.
        var phoneSpeaker = false
        /// A phone call or another audio interruption is in progress.
        var call = false
        /// This build holds at least one track.
        var hasTrack = true
        /// Tests, UI-test launches, fixtures and the gallery: never any music.
        var silentBuild = false
    }

    /// Why the music plays or not, in the order the rule checks it (English, for the admin panel).
    enum Verdict: String, Equatable, Sendable {
        case play = "playing"
        case silentBuild = "silent build (tests, fixtures)"
        case noTrack = "no track in this build"
        case settingOff = "off in Settings"
        case noWorkout = "no workout on screen"
        case phoneSpeaker = "the phone's speaker, and Headphones only is on"
        case call = "a call or another interruption"
        case otherAudio = "giving way to the user's own audio"
        case offThisWorkout = "off for this workout (speaker key)"
        case paused = "the workout is paused"
    }

    static func decide(_ i: Inputs) -> Verdict {
        if i.silentBuild { return .silentBuild }
        if !i.hasTrack { return .noTrack }
        if !i.settingOn { return .settingOff }
        if !i.workoutOnScreen { return .noWorkout }
        if i.phoneSpeaker { return .phoneSpeaker }
        if i.call { return .call }
        if i.yielded { return .otherAudio }
        if i.offThisWorkout { return .offThisWorkout }
        if i.paused { return .paused }
        return .play
    }

    /// The music is "in play" (the speaker key has three states): it would play now but for this workout's own
    /// choice or a pause. Not in play: off in Settings, the user's own audio, the phone's speaker, a call, no track.
    static func inPlay(_ i: Inputs) -> Bool {
        !i.silentBuild && i.hasTrack && i.settingOn && !i.phoneSpeaker && !i.call && !i.yielded
    }

    /// What moved the music to look again.
    enum Moment: Equatable, Sendable {
        /// A check at any time (the system's hint, a route change, the poll while playing).
        case check
        /// A natural moment: the workout starts or resumes, a set is logged, the next set or exercise begins.
        case natural
    }

    /// The give-way latch. Once the user's own audio (or an interruption) has been heard the music stays out, and it
    /// comes back only at a natural moment when nothing else plays: never popping in mid-silence. `immediate` (the
    /// cardio workbench: one long stretch with no sets, so no natural moments) lets it come back, fading in, as soon
    /// as the other audio stops.
    static func yields(previous: Bool, otherAudio: Bool, at moment: Moment, immediate: Bool = false) -> Bool {
        if immediate { return otherAudio }
        return switch moment {
        case .check: previous || otherAudio
        case .natural: otherAudio
        }
    }
}

/// The music's level and its ramps (mix C). Pure. Voice clips sit at about -16 LUFS; the track at -18 LUFS.
enum MusicMix {
    /// Normal: about 13 dB under the voice (-11 dB of player gain on the -18 LUFS file).
    static let normalDb = -11.0
    /// Under a coach clip: a further 9 dB down, never silent.
    static let underVoiceDb = -20.0
    static let fadeIn: TimeInterval = 1.5
    static let fadeOut: TimeInterval = 2.0
    static let duckDown: TimeInterval = 0.4
    static let duckUp: TimeInterval = 1.2
    /// The headphones went away: out of the phone's speaker as fast as a fade allows.
    static let routeLost: TimeInterval = 0.3

    /// Linear amplitude of a gain in dB.
    static func gain(_ db: Double) -> Float { Float(pow(10, db / 20)) }

    /// The level the music rests at, with or without a coach clip sounding.
    static func level(voice: Bool) -> Float { gain(voice ? underVoiceDb : normalDb) }

    /// What changes the level.
    enum Change: Equatable, Sendable { case start, stop, routeLost, voiceStarted, voiceEnded }

    /// The target and the length of the ramp for a change (`voice`: a coach clip sounds after the change).
    static func ramp(_ change: Change, voice: Bool) -> (gain: Float, seconds: TimeInterval) {
        switch change {
        case .start: (level(voice: voice), fadeIn)
        case .stop: (0, fadeOut)
        case .routeLost: (0, routeLost)
        case .voiceStarted: (level(voice: true), duckDown)
        case .voiceEnded: (level(voice: voice), duckUp)
        }
    }
}

/// The logger's speaker key (founder, 2026-11-29): three states for this workout while the music is in play,
/// everything on → music off (the coach still talks) → everything off (words only) → everything on; the two states
/// of before (voice on / off) while it is not. Pure.
enum SoundKey: Equatable, Sendable {
    case voiceOn, voiceOff
    case everything, musicOff, silent
    /// The coach muted from a coach moment's own key while the music plays on (that key mutes the voice only).
    case musicOnly

    /// The coach's line after a press (words only, never spoken).
    enum Notice: String, Equatable, Sendable {
        case musicOff, allOff, allOn
        /// The two-state key (no music in play): the coach's own voice off, and back.
        case voiceOff, voiceOn
        var copyKey: String { "logger.sound.said." + rawValue }
    }

    static func state(inPlay: Bool, voiceOn: Bool, musicOn: Bool) -> SoundKey {
        guard inPlay else { return voiceOn ? .voiceOn : .voiceOff }
        switch (voiceOn, musicOn) {
        case (true, true): return .everything
        case (true, false): return .musicOff
        case (false, false): return .silent
        case (false, true): return .musicOnly
        }
    }

    /// Where a press leads: the voice and this workout's music after it, and the coach's line in the balloon (every
    /// state has one: founder, 2026-11-29, no more strip under the key).
    var next: (voiceOn: Bool, musicOn: Bool?, notice: Notice?) {
        switch self {
        case .voiceOn: (false, nil, .voiceOff)
        case .voiceOff: (true, nil, .voiceOn)
        case .everything: (true, false, .musicOff)
        case .musicOff: (false, false, .allOff)
        case .silent, .musicOnly: (true, true, .allOn)
        }
    }

    var threeState: Bool { ![.voiceOn, .voiceOff].contains(self) }
    var music: Bool { [.everything, .musicOnly].contains(self) }
    var voice: Bool { [.voiceOn, .everything, .musicOff].contains(self) }
}

// MARK: - The system's facts

/// What the music asks the system (a fake in tests).
@MainActor protocol MusicSystem: AnyObject {
    /// Anything else plays: `isOtherAudioPlaying` (any other audio, ambient included) or
    /// `secondaryAudioShouldBeSilencedHint` (another app's non-mixable audio).
    var otherAudioPlaying: Bool { get }
    var phoneSpeaker: Bool { get }
    var callOrInterruption: Bool { get }
}

@MainActor final class SystemMusicFacts: MusicSystem {
    var otherAudioPlaying: Bool {
        let session = AVAudioSession.sharedInstance()
        return session.isOtherAudioPlaying || session.secondaryAudioShouldBeSilencedHint
    }
    var phoneSpeaker: Bool { SystemAudioRoute().phoneSpeaker() }
    var callOrInterruption: Bool { SystemVoiceGate.shared.blocked }
}

/// Where the music plays (a fake in tests). Every call may block on the audio server: never on the main thread.
protocol MusicPlayback: AnyObject, Sendable {
    /// Takes the session (mixable, never ducking) if needed and fades `url` in to `gain` over `fadeIn`, looping,
    /// carrying on from where it was paused when it is the same track. False when it could not start.
    func start(_ url: URL, gain: Float, fadeIn: TimeInterval) async -> Bool
    /// Moves the level while it plays.
    func ramp(to gain: Float, over seconds: TimeInterval) async
    /// Fades out, pauses (back to the start with `rewind`) and gives the session back.
    func stop(fadeOut seconds: TimeInterval, rewind: Bool) async
}

/// The `.playback` session as the coach's voice and the music share it (`AudioSessionActor`): who holds it now. The
/// music holds it for as long as it sounds; a coach clip in that time plays on it without a category change and
/// without deactivating it after; the sound effects play on it without switching to `.ambient`. Whoever lets go last
/// deactivates (with `.notifyOthersOnDeactivation`).
@AudioSessionActor enum SharedPlaybackSession {
    static var music = false
    static var voice = false
    /// The music's request: the coach's own category and mode, mixing, never lowering others.
    nonisolated static let musicRequest = VoiceSessionRequest.coach(lowerOthers: false)

    static func deactivate() async {
        let session = AVAudioSession.sharedInstance()
        if #available(iOS 27, *) {
            _ = try? await session.deactivate(options: .notifyOthersOnDeactivation)
        } else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

/// The real playback: one looping `AVAudioPlayer` (the file is loop-clean: its end leads into its start), levels by
/// `setVolume(_:fadeDuration:)`, all on `AudioSessionActor`.
@AudioSessionActor final class SystemMusicPlayback: MusicPlayback {
    private var player: AVAudioPlayer?
    private var generation = 0
    private var holding = false
    let muted: Bool

    nonisolated init(muted: Bool = false) { self.muted = muted }

    func start(_ url: URL, gain: Float, fadeIn: TimeInterval) async -> Bool {
        generation &+= 1
        let mine = generation
        if player?.url != url {
            player?.stop()
            guard let made = try? AVAudioPlayer(contentsOf: url), made.duration > 0 else { player = nil; return false }
            made.numberOfLoops = -1
            made.prepareToPlay()
            player = made
        }
        guard let player else { return false }
        if !holding {
            holding = true
            SharedPlaybackSession.music = true
            // A coach clip holds the session already: it is `.playback` and mixable; nothing to change.
            if !SharedPlaybackSession.voice {
                let request = SharedPlaybackSession.musicRequest
                precondition(!request.interruptsOthers && !request.lowersOthers, "the music never stops or lowers other audio")
                let session = AVAudioSession.sharedInstance()
                do {
                    try session.setCategory(request.category, mode: request.mode, options: request.options)
                    if #available(iOS 27, *) {
                        guard try await session.activate(options: []) else { throw CocoaError(.featureUnsupported) }
                    } else {
                        try session.setActive(true)
                    }
                } catch {
                    await release()
                    return false
                }
            }
        }
        guard mine == generation else { return false }
        if !player.isPlaying {
            player.volume = 0
            guard player.play() else { await release(); return false }
        }
        player.setVolume(muted ? 0 : gain, fadeDuration: fadeIn)
        return true
    }

    func ramp(to gain: Float, over seconds: TimeInterval) async {
        guard let player, player.isPlaying else { return }
        player.setVolume(muted ? 0 : gain, fadeDuration: seconds)
    }

    func stop(fadeOut seconds: TimeInterval, rewind: Bool) async {
        generation &+= 1
        let mine = generation
        if let player, player.isPlaying, seconds > 0 {
            player.setVolume(0, fadeDuration: seconds)
            try? await Task.sleep(for: .seconds(seconds + 0.05))
            // Started again during the fade: it carries on from here.
            guard mine == generation else { return }
        }
        player?.pause()
        if rewind { player?.currentTime = 0 }
        await release()
    }

    private func release() async {
        guard holding else { return }
        holding = false
        SharedPlaybackSession.music = false
        // A coach clip still sounds: it gives the session back when it ends.
        guard !SharedPlaybackSession.voice else { return }
        await SharedPlaybackSession.deactivate()
    }
}

/// What a coach clip tells the music (`CoachAudio`): it starts sounding, it is over.
@MainActor protocol VoiceBed: AnyObject {
    func voiceStarted()
    func voiceEnded()
}

// MARK: - The controller

/// Follows the live workout and plays the music by `MusicRule`, at `MusicMix`'s levels. The app's one owner is
/// `shared` (`ShellRoot.openStores` points it at the stores; the logger and the cardio workbench say when they are
/// up); it is inert in tests, UI-test launches, fixtures and the gallery.
@MainActor @Observable final class WorkoutMusic: VoiceBed {
    static let shared = WorkoutMusic()

    /// The rule's answer now.
    private(set) var verdict: MusicRule.Verdict = .noWorkout
    /// The speaker key has three states (`MusicRule.inPlay`).
    private(set) var inPlay = false
    /// The music sounds (or is fading in).
    private(set) var playing = false

    @ObservationIgnored let inert: Bool
    @ObservationIgnored private let system: any MusicSystem
    @ObservationIgnored private let playback: any MusicPlayback
    @ObservationIgnored private let tracks: [URL]
    @ObservationIgnored private let setting: () -> Bool
    /// Settings › Sound › Headphones only (the coach's voice follows it too).
    @ObservationIgnored private let headphonesOnly: () -> Bool
    @ObservationIgnored private weak var store: TrainingStore?
    @ObservationIgnored private weak var coach: CoachSession?
    /// Tests: the workout facts without a store.
    @ObservationIgnored private var workoutFacts: (() -> (live: UUID?, paused: Bool, offThisWorkout: Bool))?
    @ObservationIgnored private var screens: Set<String> = []
    @ObservationIgnored private var yielded = false
    @ObservationIgnored private var heldForSpeaker = false
    @ObservationIgnored private var voices = 0
    @ObservationIgnored private var track: URL?
    @ObservationIgnored private var workout: UUID?
    @ObservationIgnored private var wasPaused = false
    @ObservationIgnored private var transition: Task<Void, Never>?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private let pollEvery: Duration
    @ObservationIgnored private let observers = TrainingObservers()

    init(inert: Bool = WorkoutMusic.silentByDefault, system: (any MusicSystem)? = nil,
         playback: (any MusicPlayback)? = nil, tracks: [URL]? = nil,
         setting: @escaping () -> Bool = { UserDefaults.standard.object(forKey: MusicRule.settingKey) as? Bool ?? true },
         headphonesOnly: @escaping () -> Bool = { UserDefaults.standard.bool(forKey: HeadphonesOnly.key) },
         pollEvery: Duration = .seconds(1.5), observeSystem: Bool = true) {
        self.inert = inert
        self.system = system ?? SystemMusicFacts()
        self.playback = playback ?? SystemMusicPlayback()
        self.tracks = tracks ?? Self.bundledTracks()
        self.setting = setting
        self.headphonesOnly = headphonesOnly
        self.pollEvery = pollEvery
        guard observeSystem, !inert else { return }
        let centre = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        // The user's own audio started or stopped (sent only while we are in the foreground with an active session).
        observers.values.append(centre.addObserver(forName: AVAudioSession.silenceSecondaryAudioHintNotification,
                                                   object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile(.check) }
        })
        observers.values.append(centre.addObserver(forName: AVAudioSession.routeChangeNotification, object: session,
                                                   queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let lost = raw.flatMap(AVAudioSession.RouteChangeReason.init) == .oldDeviceUnavailable
            MainActor.assumeIsolated { self?.reconcile(.check, routeLost: lost) }
        })
        observers.values.append(centre.addObserver(forName: AVAudioSession.interruptionNotification, object: session,
                                                   queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began = raw.flatMap(AVAudioSession.InterruptionType.init) == .began
            MainActor.assumeIsolated { self?.interrupted(began: began) }
        })
        observers.values.append(centre.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile(.check) }
        })
        // Settings › Sound › "Background music": defaults change often; only a change of this switch counts.
        lastSetting = setting()
        observers.values.append(centre.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.setting() != self.lastSetting else { return }
                self.lastSetting = self.setting()
                self.reconcile(.check)
            }
        })
    }

    @ObservationIgnored private var lastSetting = true

    /// Tests, UI-test launches, fixtures, the gallery and `-music-muted` (`SoundEffects.isSilent`). Release: never.
    nonisolated static var silentByDefault: Bool {
        #if DEBUG
        let info = ProcessInfo.processInfo
        return SoundEffects.isSilent(arguments: info.arguments, environment: info.environment)
            || info.arguments.contains("-music-muted")
        #else
        return false
        #endif
    }

    /// The tracks in this build: `Content/music/*.m4a` (`sync_content.py`), by name.
    nonisolated static func bundledTracks(bundle: Bundle = .main) -> [URL] {
        (bundle.urls(forResourcesWithExtension: "m4a", subdirectory: "Content/music") ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The track for a workout. One for every coach for now; a list per coach later only changes this.
    nonisolated static func pick(_ tracks: [URL], coach: String?, using random: inout some RandomNumberGenerator) -> URL? {
        tracks.randomElement(using: &random)
    }

    // MARK: wiring

    /// Follows this store's live workout and this coach's per-workout music switch (`ShellRoot.openStores`).
    func follow(_ store: TrainingStore, coach: CoachSession) {
        guard !inert else { return }
        let changed = self.store !== store || self.coach !== coach
        self.store = store
        self.coach = coach
        if changed { trackWorkout() }
        reconcile(.check)
    }

    /// Tests: the workout facts from here instead of a store.
    func follow(facts: @escaping () -> (live: UUID?, paused: Bool, offThisWorkout: Bool)) {
        workoutFacts = facts
        reconcile(.check)
    }

    /// The logger or the cardio workbench came up or went away.
    func screen(_ id: String, shown: Bool) {
        guard !inert else { return }
        if shown { screens.insert(id) } else { screens.remove(id) }
        reconcile(.check)
    }

    /// A natural moment of the workout (`CoachSession`: a set logged, the next set or exercise, the start).
    func naturalMoment() { reconcile(.natural) }

    // MARK: the coach (CoachAudio)

    func voiceStarted() {
        voices += 1
        guard voices == 1, playing else { return }
        ramp(.voiceStarted)
    }

    func voiceEnded() {
        guard voices > 0 else { return }
        voices -= 1
        guard voices == 0, playing else { return }
        ramp(.voiceEnded)
    }

    // MARK: the rule

    private func facts() -> (live: UUID?, paused: Bool, offThisWorkout: Bool) {
        if let workoutFacts { return workoutFacts() }
        let active = store?.active
        return (active?.id, active?.pausedAt != nil, coach?.musicOff ?? false)
    }

    /// Reads everything, moves the give-way latch, decides, and starts or stops only when the answer changed.
    func reconcile(_ moment: MusicRule.Moment, routeLost: Bool = false) {
        let now = facts()
        var moment = moment
        // A new workout starts, or the paused one resumes: both are natural moments.
        if now.live != workout {
            workout = now.live
            track = nil
            if now.live != nil { moment = .natural }
        }
        if wasPaused && !now.paused { moment = .natural }
        wasPaused = now.paused
        var i = MusicRule.Inputs()
        i.silentBuild = inert
        i.hasTrack = !tracks.isEmpty
        i.settingOn = setting()
        i.workoutOnScreen = now.live != nil && !screens.isEmpty
        i.paused = now.paused
        i.offThisWorkout = now.offThisWorkout
        if !inert, i.workoutOnScreen {
            let speaker = system.phoneSpeaker
            i.phoneSpeaker = speaker && headphonesOnly()
            i.call = system.callOrInterruption
            // Cardio holds a pulled-headphones silence until headphones are back (or a natural moment); only the
            // user's own audio comes and goes on its own there.
            if !speaker || moment == .natural { heldForSpeaker = false }
            yielded = MusicRule.yields(previous: yielded, otherAudio: system.otherAudioPlaying, at: moment,
                                       immediate: cardio) || (cardio && heldForSpeaker)
            // Headphones pulled out mid-workout with the speaker allowed: the music does not jump out of the speaker;
            // it gives way like it does to the user's own audio and comes back at the next natural moment.
            if routeLost, speaker { yielded = true; heldForSpeaker = true }
        } else if now.live == nil {
            yielded = false
            heldForSpeaker = false
        }
        i.yielded = yielded
        let decided = MusicRule.decide(i)
        if verdict != decided { verdict = decided }
        let play = MusicRule.inPlay(i)
        if inPlay != play { inPlay = play }
        if decided == .play, !playing {
            begin()
        } else if decided != .play, playing {
            end(routeLost ? .routeLost : .stop, rewind: now.live == nil)
        }
        // Cardio waits on no natural moment: while it has given way, keep looking so it comes back when the other
        // audio stops (the system's hint reaches only a foreground app).
        if !playing {
            if cardio, yielded, now.live != nil { startPolling() } else { stopPolling() }
        }
    }

    /// The cardio workbench is up (and the strength logger is not, which keeps its natural moments).
    private var cardio: Bool { screens.contains("cardio") && !screens.contains("logger") }

    private func begin() {
        if track == nil {
            var random = SystemRandomNumberGenerator()
            track = Self.pick(tracks, coach: nil, using: &random)
        }
        guard let url = track else { return }
        playing = true
        let (gain, seconds) = MusicMix.ramp(.start, voice: voices > 0)
        let previous = transition, playback = playback
        transition = Task { [weak self] in
            await previous?.value
            let started = await playback.start(url, gain: gain, fadeIn: seconds)
            guard let self, !started, self.playing else { return }
            // The session or the player refused: silence, judged again at the next check.
            self.playing = false
        }
        startPolling()
    }

    private func end(_ change: MusicMix.Change, rewind: Bool) {
        playing = false
        let seconds = MusicMix.ramp(change, voice: false).seconds
        let previous = transition, playback = playback
        transition = Task {
            await previous?.value
            await playback.stop(fadeOut: seconds, rewind: rewind)
        }
        // Not sounding: nothing to hear over. The next natural moment (or the system's own notices) looks again.
        stopPolling()
    }

    private func ramp(_ change: MusicMix.Change) {
        let (gain, seconds) = MusicMix.ramp(change, voice: voices > 0)
        let previous = transition, playback = playback
        transition = Task {
            await previous?.value
            await playback.ramp(to: gain, over: seconds)
        }
    }

    private func interrupted(began: Bool) {
        // A call took the audio (the system already paused the player): silent, and back only at a natural moment.
        if began { yielded = true }
        reconcile(.check)
    }

    /// Tests: waits for the playback calls asked for so far.
    func settle() async { await transition?.value }

    /// The hint notification reaches only a foreground app: while the music plays (the screen locked included) the
    /// facts are read every `pollEvery`, so the user's own audio started from another app or the lock screen is
    /// heard within a moment.
    private func startPolling() {
        guard poll == nil, !inert else { return }
        let every = pollEvery
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: every)
                guard let self, !Task.isCancelled else { return }
                self.reconcile(.check)
            }
        }
    }

    private func stopPolling() {
        poll?.cancel()
        poll = nil
    }

    private func trackWorkout() {
        guard let store else { return }
        withObservationTracking {
            _ = store.active?.id
            _ = store.active?.pausedAt
            _ = coach?.musicOff
        } onChange: { [weak self, weak store] in
            Task { @MainActor in
                guard let self, let store, self.store === store else { return }
                self.reconcile(.check)
                self.trackWorkout()
            }
        }
    }
}

extension View {
    /// The workout music plays while a view marked so is up (the logger, the cardio workbench) and a workout is live.
    func workoutMusicScreen(_ id: String) -> some View {
        onAppear { WorkoutMusic.shared.screen(id, shown: true) }
            .onDisappear { WorkoutMusic.shared.screen(id, shown: false) }
    }
}
