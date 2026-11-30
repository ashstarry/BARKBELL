// SPDX-License-Identifier: AGPL-3.0-only
import AVFAudio
import CoachDirector
import Foundation
import UIKit

/// What a coach clip asks of the audio session. The user's music or podcast never stops for the coach (founder,
/// 2026-11-26): every request mixes with other audio, ducking it or not, and never interrupts it.
struct VoiceSessionRequest: Equatable, Sendable {
    let category: AVAudioSession.Category
    let mode: AVAudioSession.Mode
    let options: AVAudioSession.CategoryOptions

    /// `.playback` so the clip plays with the ring/silent switch on (the user turned the voice on), mode `.default`,
    /// and `.mixWithOthers` (+ `.duckOthers` when "Lower my audio while the coach talks" is on).
    ///
    /// Apple's documentation, read 2026-11-26: clearing `.mixWithOthers` / `.duckOthers` "interrupts other audio
    /// sessions"; `.interruptSpokenAudioAndMixWithOthers` "interrupts (and stops) audio sessions that use the
    /// spokenAudio audio session mode" — i.e. pauses a podcast — so it is never set. Mode `.spokenAudio` only says
    /// that *our* audio pauses when another app plays a prompt; it does not pause others, but `.default` removes any
    /// doubt and costs nothing for one short clip.
    static func coach(lowerOthers: Bool) -> VoiceSessionRequest {
        VoiceSessionRequest(category: .playback, mode: .default,
                            options: lowerOthers ? [.mixWithOthers, .duckOthers] : [.mixWithOthers])
    }

    /// True when activating this request could pause or stop someone else's audio. `.ambient` always mixes with
    /// other apps' audio (the sound effects' session, `VoiceSessionRequest.effects`).
    var interruptsOthers: Bool {
        if options.contains(.interruptSpokenAudioAndMixWithOthers) { return true }
        if category == .ambient { return false }
        return !(options.contains(.mixWithOthers) || options.contains(.duckOthers))
    }
}

/// The audio session as the coach uses it (a fake in tests).
protocol VoiceAudioSession: AnyObject, Sendable {
    /// Sets the category and activates the session.
    func activate(_ request: VoiceSessionRequest) async throws
    /// Deactivates with `.notifyOthersOnDeactivation`, so other audio returns to full volume and resumes.
    func release() async
    /// Starts a prepared player (on the session's executor: route changes can block on the audio server).
    func start(_ player: AVAudioPlayer) async -> Bool
}

/// The system's shared audio session. Route changes can block on the audio server: serialized away from the UI, on the
/// same executor as the sound effects' session changes (`AudioSessionActor`), so the two never interleave.
@AudioSessionActor final class SystemVoiceSession: VoiceAudioSession {
    nonisolated init() {}
    /// This clip set `.duckOthers` on the session the workout music holds (`SharedPlaybackSession`).
    private var duckedOverMusic = false
    /// This clip holds the session (from the first activation attempt to its release).
    private var holds = false

    func activate(_ request: VoiceSessionRequest) async throws {
        precondition(!request.interruptsOthers, "the coach never interrupts other audio")
        let session = AVAudioSession.sharedInstance()
        holds = true
        SharedPlaybackSession.voice = true
        // 2026-11-29: the workout music holds the session (`.playback`, mixable, active). The clip plays on it as it
        // is: no category change under the music, no second activation. Only when someone else's audio plays right
        // now (the music is about to give way to it) does "Lower my audio" set `.duckOthers`, as without music.
        if SharedPlaybackSession.music {
            if request.lowersOthers, session.isOtherAudioPlaying {
                try session.setCategory(request.category, mode: request.mode, options: request.options)
                duckedOverMusic = true
            }
            return
        }
        try session.setCategory(request.category, mode: request.mode, options: request.options)
        if #available(iOS 27, *) {
            guard try await session.activate(options: []) else { throw CocoaError(.featureUnsupported) }
        } else {
            try session.setActive(true)
        }
    }

    func start(_ player: AVAudioPlayer) -> Bool { player.play() }

    func release() async {
        let session = AVAudioSession.sharedInstance()
        if holds {
            holds = false
            SharedPlaybackSession.voice = false
        }
        // The music still holds the session: it stays active (the music gives it back when it stops); a `.duckOthers`
        // left on it (this clip's, or one that was there before the music joined) is taken off again.
        if SharedPlaybackSession.music {
            if duckedOverMusic || session.categoryOptions.contains(.duckOthers) {
                let music = SharedPlaybackSession.musicRequest
                try? session.setCategory(music.category, mode: music.mode, options: music.options)
            }
            duckedOverMusic = false
            return
        }
        duckedOverMusic = false
        if #available(iOS 27, *) {
            _ = try? await session.deactivate(options: .notifyOthersOnDeactivation)
        } else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

/// Holds the audio session only for the lifetime of a playing voice clip, and always gives it back (clip ended,
/// cut short, interrupted, failed, or the app left the foreground). A moment without a clip (voice off, muted for
/// this workout, no clip on the device) never touches the session.
@MainActor
final class CoachAudio: NSObject, AVAudioPlayerDelegate {
    /// Settings › Sound › "Lower my audio while the coach talks" (default on).
    static let lowerOthersKey = "coach.lowerOthers"

    private(set) var player: AVAudioPlayer?
    /// TASK-034: the rest bell played through the coach's route before the call (the screen locked).
    private var bellPlayer: AVAudioPlayer?
    private let route: any VoiceAudioSession
    private let lowerOthers: () -> Bool
    /// A call or another interruption in progress: no clip starts.
    let gate: any VoiceGate
    /// Where clips are looked up (the director asks the same library through `CoachSession`).
    let library: VoiceLibrary
    private var generation = 0
    private var transition: Task<Void, Never>?
    private var sessionActive = false
    private var interruption: NSObjectProtocol?
    private var background: NSObjectProtocol?
    private var routeChange: NSObjectProtocol?
    /// TASK-023: Settings › Sound › "Headphones only". While it is on and the output is the phone's own speaker, no
    /// clip plays (the line shows as words only) and a playing clip stops when the headphones go away.
    let headphonesOnly: HeadphonesOnly
    /// The sound effects (TASK-021): a clip waits for the effect in front of it, and no effect starts over a clip.
    private let effects: any VoiceFloor
    /// 2026-11-29: the workout music, lowered under each clip (`WorkoutMusic`), and whether this clip told it.
    private let bed: any VoiceBed
    private var bedTold = false
    /// This clip has told `effects` it is coming / is sounding (each told once, given back in `stop`).
    private var claimed = false
    private var holding = false
    /// How long the clip last asked for waits for the effect in front of it (0 when none, or no clip).
    private(set) var leadIn: TimeInterval = 0
    /// TASK-032: the app is in the background (not merely inactive) right now.
    private let inBackground: () -> Bool
    /// TASK-032: the phone holds its workout session (`LockedVoice`): a clip may start and go on in the background.
    /// Without it (iOS 17 to 25, no workout, no Health access, the watch runs the workout) the coach speaks only on
    /// screen, exactly as before: no clip starts in the background and one playing stops when the app leaves.
    private let lockedVoice: () -> Bool
    /// What became of the last clip asked for (English, for the admin panel's locked-voice test).
    private(set) var lastOutcome = "nothing asked yet"

    /// The clip of a director stem on this device: the downloaded full pack, else the built-in starter, else nil
    /// (`VoiceLibrary`). The director asks this before it spends a voice, so a missing clip costs nothing.
    static func file(_ relativePath: String) -> URL? { VoiceLibrary.shared.url(forStem: relativePath) }

    /// Plays at volume zero: tests and UI-test runs never sound out loud on this Mac (the session still ducks, the
    /// player still runs, so everything else behaves as in the app).
    let muted: Bool

    init(muted: Bool = CoachAudio.silentByDefault, session: (any VoiceAudioSession)? = nil, gate: (any VoiceGate)? = nil,
         library: VoiceLibrary = .shared,
         lowerOthers: @escaping () -> Bool = { UserDefaults.standard.object(forKey: CoachAudio.lowerOthersKey) as? Bool ?? true },
         effects: (any VoiceFloor)? = nil, headphonesOnly: HeadphonesOnly = .system,
         inBackground: (() -> Bool)? = nil, lockedVoice: (() -> Bool)? = nil, bed: (any VoiceBed)? = nil,
         clock: (() -> Date)? = nil) {
        self.clock = clock ?? CoachAudio.uptime
        self.muted = muted
        self.bed = bed ?? WorkoutMusic.shared
        self.inBackground = inBackground ?? { UIApplication.shared.applicationState == .background }
        self.lockedVoice = lockedVoice ?? { LockedVoice.shared.holdsSession }
        self.headphonesOnly = headphonesOnly
        self.effects = effects ?? SoundEffects.shared
        self.route = session ?? SystemVoiceSession()
        self.gate = gate ?? SystemVoiceGate.shared
        self.library = library
        self.lowerOthers = lowerOthers
        super.init()
    }

    /// DEBUG: a unit-test host, a UI-test launch (`-shell-testing`) or `-voice-muted` play silently.
    nonisolated static var silentByDefault: Bool {
        #if DEBUG
        let info = ProcessInfo.processInfo
        return info.environment["XCTestConfigurationFilePath"] != nil
            || info.arguments.contains("-shell-testing") || info.arguments.contains("-voice-muted")
        #else
        return false
        #endif
    }

    /// The director's "is this clip playable now": on the device, no call or interruption in progress, and not
    /// held back by "Headphones only" on the phone's speaker. A clip that cannot play is never counted against the
    /// voice budget.
    nonisolated var canPlay: @Sendable (String) -> Bool {
        let gate = gate, library = library, headphonesOnly = headphonesOnly
        return { stem in !gate.blocked && library.url(forStem: stem) != nil && !headphonesOnly.silencesNow }
    }

    var playingURL: URL? { player?.isPlaying == true ? player?.url : nil }
    /// TASK-035: a clip was asked for and is not over yet (waiting for its effect, or sounding).
    var busy: Bool { claimed }

    /// `bell` (TASK-034, the screen locked): the rest bell first, through the same session, then the clip.
    /// `started` is told exactly once: true as soon as the bell or the clip sounds, false when neither will (not
    /// asked, refused, cut before it began). The rest-over notice's own sound is taken away only after a true.
    func play(_ moment: CoachMoment, bell: URL? = nil, started: ((Bool) -> Void)? = nil) {
        play(stem: moment.audioStem, volume: moment.voiceVolume, duck: moment.duckAudio, bell: bell, started: started)
    }

    /// `play(_:)` from its parts (the admin panel's locked-voice test plays a chosen line this way).
    func play(stem: String?, volume: Double, duck: Bool, bell: URL? = nil, started: ((Bool) -> Void)? = nil) {
        // VOICE-003: the host's queue starts a clip only when the coach is quiet (a started line is never cut); a
        // stop here only ends a clip of the coach picker's audition or the admin page.
        stop()
        leadIn = 0
        let heard = HeardOnce(started)
        // A phone call (or another interruption) wins: the line stays words only, and nothing plays later.
        // "Headphones only" on the phone's speaker: the same, decided at the moment of playing.
        // TASK-032: in the background only while the phone holds its workout session.
        guard let path = stem, volume > 0, !gate.blocked, !headphonesOnly.silencesNow,
              !inBackground() || lockedVoice(),
              let url = library.url(forStem: path) else {
            lastOutcome = stem == nil || volume <= 0 ? "not played: no clip asked (voice off or words only)"
                : gate.blocked ? "not played: a call or another audio interruption"
                : headphonesOnly.silencesNow ? "not played: Headphones only, no headphones"
                : inBackground() && !lockedVoice() ? "not played: in the background without the workout session"
                : "not played: the clip is not on this device"
            heard(false)
            return
        }
        lastOutcome = "asked: " + url.lastPathComponent
        let request = generation, previous = transition
        let wanted = VoiceSessionRequest.coach(lowerOthers: duck && lowerOthers())
        // The effect of the same moment (a set's clink, the rest bell, a reveal) plays first; the clip follows.
        claimed = true
        let leadIn = effects.voiceClaim()
        self.leadIn = leadIn
        // VOICE-003 watchdog: a clip asked for that never starts (an activation that hangs) gives the coach back.
        let deadline = leadIn + Self.bellWait + Self.startAllowance
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(deadline))
            if let self, request == self.generation, self.claimed, self.player == nil { self.stop() }
        }
        transition = Task {
            // Every way out that did not sound tells `started` false (a second call is ignored).
            defer { heard(false) }
            await previous?.value
            if leadIn > 0 { try? await Task.sleep(for: .seconds(leadIn)) }
            guard request == generation else { return }
            // The headphones may have gone during the lead-in: judged again before the session is touched.
            if headphonesOnly.silencesNow { stop(); return }
            holding = true
            effects.voiceStarting()
            // The workout music eases down as the clip (or its bell) starts, and back up after it (`stop`).
            if !bedTold { bedTold = true; bed.voiceStarted() }
            do {
                // Counted as active from the first attempt: a half-done activation is released too.
                sessionActive = true
                try await route.activate(wanted)
                guard request == generation else { return }
                observeInterruptions()
                // TASK-034: the bell on the coach's own session (`.playback`, the user's audio lowered once for both);
                // the clip waits for it to ring out.
                if let bell, let ring = try? AVAudioPlayer(contentsOf: bell) {
                    ring.volume = muted ? 0 : 1
                    bellPlayer = ring
                    if await route.start(ring) {
                        heard(true)
                        try? await Task.sleep(for: .seconds(min(ring.duration, Self.bellWait)))
                    }
                    guard request == generation else { return }
                }
                let voice = try AVAudioPlayer(contentsOf: url)
                voice.volume = muted ? 0 : Float(min(1, volume))
                voice.delegate = self
                player = voice
                if headphonesOnly.silencesNow { stop(); return }
                let started = await route.start(voice)
                guard request == generation else { voice.stop(); return }
                lastOutcome = started ? "playing: " + url.lastPathComponent : "not played: the player did not start"
                if started {
                    heard(true)
                    // VOICE-003 watchdog: the "finished" report may never come (a lost callback): the clip is
                    // over after its own length, so the coach is never left "speaking" for good.
                    let limit = voice.duration + Self.watchdogMargin
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(limit))
                        if let self, self.player === voice { self.stop() }
                    }
                } else { stop() }
            } catch {
                lastOutcome = "not played: the audio session refused (\(error.localizedDescription))"
                stop()
            }
        }
    }

    /// TASK-034: the longest the clip waits for the bell before it.
    static let bellWait: TimeInterval = 2.5
    /// VOICE-003: the soft exit of the user's own stops (leaving the workout's flow, ending or discarding the
    /// workout, voice off, mute): the line fades out over this long instead of stopping dead.
    static let exitFade: TimeInterval = 0.5

    private func observeInterruptions() {
        guard background == nil, interruption == nil, routeChange == nil else { return }
        // Without background audio the clip would go quiet in the background while still holding the session
        // (and the user's audio ducked): stop and give the session back. TASK-032: with the phone's workout session
        // held, the clip goes on with the screen locked (and still gives the session back when it ends).
        background = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.lockedVoice() else { return }
                self.stop()
            }
        }
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            MainActor.assumeIsolated { self?.stop() }
        }
        // TASK-023: the headphones went away mid-clip and "Headphones only" is on: the rest of the line is not said
        // out loud (with the switch off the clip carries on from the speaker, as intended).
        routeChange = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, self.headphonesOnly.stopsPlaying(after: note) else { return }
                self.stop()
            }
        }
    }

    func waitForTransition() async { await transition?.value }

    /// Stops the clip at once and gives the session back: the clip's own end, a call or another interruption, the
    /// app leaving the foreground without the workout session, "Headphones only" losing the headphones.
    func stop() { stop(fading: 0) }

    /// VOICE-003: the user's own stop: the line fades out over `exitFade`, then stops and the session is given back
    /// (a clip asked for after it waits for that). The player cannot take a low-pass filter (`AVAudioPlayer`): the
    /// fade alone is the soft exit.
    func softStop() { stop(fading: Self.exitFade) }

    /// When the last clip ended (the host's breather counts from here), on `clock`.
    private(set) var quietAt: Date?
    /// The clock the host's queue keeps its breathers on: the monotonic clock (`uptime`, never jumps with the wall
    /// clock); tests pass their own.
    let clock: () -> Date
    /// VOICE-003: the clip's length plus this, and the coach is free again even without the player's report.
    static let watchdogMargin: TimeInterval = 1
    /// How long a clip asked for may take to start (beyond its lead-in and bell) before it is given up.
    static let startAllowance: TimeInterval = 3
    /// The monotonic clock as a date (never jumps with the wall clock): the host's queue keeps its breathers on it.
    static func uptime() -> Date { Date(timeIntervalSinceReferenceDate: ProcessInfo.processInfo.systemUptime) }

    private func stop(fading: TimeInterval) {
        generation &+= 1
        for observer in [interruption, background, routeChange].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
        interruption = nil
        background = nil
        routeChange = nil
        let sounding = player
        player = nil
        let fade = fading > 0 && sessionActive && sounding?.isPlaying == true ? fading : 0
        if fade > 0 { sounding?.setVolume(0, fadeDuration: fade) } else { sounding?.stop() }
        bellPlayer?.stop()
        bellPlayer = nil
        if bedTold {
            bedTold = false
            bed.voiceEnded()
        }
        let claim = claimed, held = holding
        claimed = false
        holding = false
        if claim { quietAt = clock().addingTimeInterval(fade) }
        if sessionActive {
            sessionActive = false
            let previous = transition, effects = effects
            transition = Task {
                await previous?.value
                if fade > 0 {
                    try? await Task.sleep(for: .seconds(fade))
                    sounding?.stop()
                }
                await route.release()
                if claim { effects.voiceDone(started: held) }
            }
        } else if claim {
            effects.voiceDone(started: held)
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            if self?.player === player { self?.stop() }
        }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            if self?.player === player { self?.stop() }
        }
    }
}

/// TASK-034: tells a play's `started` once; later calls are ignored.
@MainActor private final class HeardOnce {
    private var tell: ((Bool) -> Void)?
    init(_ tell: ((Bool) -> Void)?) { self.tell = tell }
    func callAsFunction(_ heard: Bool) {
        guard let tell else { return }
        self.tell = nil
        tell(heard)
    }
}
