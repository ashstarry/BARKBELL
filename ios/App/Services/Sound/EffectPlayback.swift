// SPDX-License-Identifier: AGPL-3.0-only
import AVFAudio
import Foundation

/// The one serial executor for every change of the app's shared `AVAudioSession`: the coach's voice
/// (`SystemVoiceSession`) and the sound effects (`SystemEffectPlayback`). Category changes and activation can block
/// on the audio server, so none of it runs on the main thread, and the two never interleave a category change.
@globalActor actor AudioSessionActor {
    static let shared = AudioSessionActor()
}

/// Who holds the shared session right now, readable from any thread (a short lock, no audio work under it). The
/// main actor writes it (`SoundEffects`); the effect playback reads it before it touches the session, so an effect
/// never changes the category under a playing coach clip.
final class AudioFloor: @unchecked Sendable {
    private let lock = NSLock()
    private var holds = 0
    private var era = 0

    /// A coach clip is starting or playing.
    var voiceHeld: Bool { lock.withLock { holds > 0 } }
    /// Grows each time the coach takes the session (the effects must set their category again afterwards).
    var epoch: Int { lock.withLock { era } }

    func hold() { lock.withLock { holds += 1; era += 1 } }
    func release() { lock.withLock { holds = max(0, holds - 1) } }
}

extension VoiceSessionRequest {
    /// The effects' session: `.ambient`, mode `.default`, no options. Ambient audio always mixes with other apps
    /// (never interrupts, never ducks: the user's music plays on at its own volume), is silenced by the ring/silent
    /// switch (and the Action button's silent mode) and by screen lock, and plays at the media volume, through
    /// headphones when they are connected. There is no API to read the switch: this category honours it by
    /// construction. Apple, AVAudioSession.Category.ambient (read 2026-11-27).
    static let effects = VoiceSessionRequest(category: .ambient, mode: .default, options: [])

    /// True when activating this request lowers someone else's audio.
    var lowersOthers: Bool { options.contains(.duckOthers) }
}

/// What one request to the playback did.
struct EffectStart: Equatable, Sendable {
    /// A copy started sounding.
    var started: Bool
    /// The file could be read as audio (false: it never will be; the engine stops asking).
    var readable: Bool
    /// The file's own length, once read.
    var duration: TimeInterval?
}

/// Where effects are played (a fake in tests). Every call may block on the audio server: never on the main thread.
protocol EffectPlayback: AnyObject, Sendable {
    /// Reads the file and prepares `copies` players, without sounding (first-use latency). Sets the effects'
    /// category first (only while no coach clip holds the session), never activates.
    func prepare(_ sound: SoundEffect, url: URL, copies: Int) async -> EffectStart
    /// Starts a free copy at `volume`, activating the effects' session if needed. Starts nothing while a coach clip
    /// holds the session (`AudioFloor.voiceHeld`) or when every copy is busy.
    func play(_ sound: SoundEffect, url: URL, copies: Int, volume: Float) async -> EffectStart
    /// Fades out and stops every copy that is sounding.
    func stopAll() async
    /// Stops the copies of one sound (the count-up's tick when its animation ends).
    func stop(_ sound: SoundEffect) async
    /// Gives the session back when nothing sounds and the coach does not hold it.
    func releaseIfIdle() async
}

/// The real playback: prepared `AVAudioPlayer`s on the `.ambient` session, all on `AudioSessionActor`.
@AudioSessionActor final class SystemEffectPlayback: EffectPlayback {
    nonisolated let floor: AudioFloor
    private var players: [SoundEffect: [AVAudioPlayer]] = [:]
    private var unreadable: Set<SoundEffect> = []
    private var active = false
    private var activeEpoch = -1

    nonisolated init(floor: AudioFloor) { self.floor = floor }

    func prepare(_ sound: SoundEffect, url: URL, copies: Int) async -> EffectStart {
        if unreadable.contains(sound) { return EffectStart(started: false, readable: false, duration: nil) }
        if let ready = players[sound]?.first { return EffectStart(started: false, readable: true, duration: ready.duration) }
        // An AVAudioPlayer may take the audio hardware with whatever category is set (at launch the non-mixable
        // `.soloAmbient`; after a coach clip `.playback` with ducking): the effects' category goes first, and nothing
        // is prepared while the coach holds the session.
        guard !floor.voiceHeld, setCategory() else { return EffectStart(started: false, readable: true, duration: nil) }
        var made: [AVAudioPlayer] = []
        for _ in 0..<max(1, copies) {
            guard let player = try? AVAudioPlayer(contentsOf: url), player.duration > 0 else {
                // Not audio (or empty): silence from now on, never a crash.
                unreadable.insert(sound)
                return EffectStart(started: false, readable: false, duration: nil)
            }
            player.prepareToPlay()
            made.append(player)
        }
        players[sound] = made
        return EffectStart(started: false, readable: true, duration: made.first?.duration)
    }

    func play(_ sound: SoundEffect, url: URL, copies: Int, volume: Float) async -> EffectStart {
        let ready = await prepare(sound, url: url, copies: copies)
        guard ready.readable, ready.duration != nil else { return ready }
        guard !floor.voiceHeld, await activate(), !floor.voiceHeld,
              let player = players[sound]?.first(where: { !$0.isPlaying }) else { return ready }
        player.currentTime = 0
        player.volume = max(0, min(1, volume))
        var started = player.play()
        if !started {
            // The session was taken away (an interruption, the coach's release): once more on a fresh activation.
            active = false
            if await activate(), !floor.voiceHeld { started = player.play() }
        }
        return EffectStart(started: started, readable: true, duration: player.duration)
    }

    func stopAll() async {
        let sounding = players.values.joined().filter(\.isPlaying)
        guard !sounding.isEmpty else { return }
        // A sound that has to give way breathes out; it is never cut dead (the founder, 2026-11-27).
        for player in sounding { player.setVolume(0, fadeDuration: 0.12) }
        try? await Task.sleep(for: .milliseconds(130))
        for player in sounding { player.stop(); player.currentTime = 0 }
    }

    func stop(_ sound: SoundEffect) async {
        for player in players[sound] ?? [] where player.isPlaying { player.stop(); player.currentTime = 0 }
    }

    func releaseIfIdle() async {
        guard active else { return }
        // 2026-11-29: the workout music holds the session: it gives it back itself when it stops.
        guard !SharedPlaybackSession.music else { active = false; return }
        // The coach took the session since (its own release gives it back): nothing of ours to release.
        guard floor.epoch == activeEpoch, !floor.voiceHeld else { active = false; return }
        guard !players.values.joined().contains(where: \.isPlaying) else { return }
        active = false
        let session = AVAudioSession.sharedInstance()
        if #available(iOS 27, *) {
            _ = try? await session.deactivate(options: .notifyOthersOnDeactivation)
        } else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func setCategory() -> Bool {
        // 2026-11-29: while the workout music holds the session (`.playback`, mixable, active) the effects play on it as
        // it is: switching to `.ambient` would make the music follow the silent switch and the screen lock. The music
        // plays in headphones only, so in that time an effect is heard in the headphones even with the switch on silent.
        if SharedPlaybackSession.music { return true }
        let request = VoiceSessionRequest.effects
        precondition(!request.interruptsOthers && !request.lowersOthers, "an effect never stops or lowers other audio")
        let session = AVAudioSession.sharedInstance()
        if session.category == request.category, session.categoryOptions == request.options { return true }
        do {
            try session.setCategory(request.category, mode: request.mode, options: request.options)
            return true
        } catch { return false }
    }

    private func activate() async -> Bool {
        let epoch = floor.epoch
        let session = AVAudioSession.sharedInstance()
        if SharedPlaybackSession.music {
            active = true
            activeEpoch = epoch
            return true
        }
        if active, activeEpoch == epoch, session.category == .ambient { return true }
        guard setCategory() else { return false }
        do {
            if #available(iOS 27, *) {
                guard try await session.activate(options: []) else { return false }
            } else {
                try session.setActive(true)
            }
        } catch { active = false; return false }
        active = true
        activeEpoch = epoch
        return true
    }
}
