// SPDX-License-Identifier: AGPL-3.0-only
import AVFAudio
import DesignSystem
import Foundation
import OSLog
import SwiftUI
import UIKit

/// The sound-effects engine (TASK-021, docs/02 §5.50): decides on the main actor whether a sound may play, and hands
/// the playing to `EffectPlayback` on the audio actor. The rules, each tested in `SoundEffectsTests`:
/// 1. The user's music or podcast never stops and is never lowered by an effect (`.ambient`, mixable, no ducking).
/// 2. The ring/silent switch silences effects (by construction of `.ambient`; there is no API to read the switch).
/// 3. Never over the coach, never during a call: a sound asked for while a coach clip plays or waits is dropped; a
///    clip asked for while a leading sound plays waits for it (`voiceClaim`); a call (or Siri, an alarm) drops all.
/// 4. Settings › Sound › "Sound effects" (`enabledKey`, default on): off = no effect anywhere; haptics unaffected.
/// 5. Each moment's haptic fires whether or not its sound does.
/// 6. A missing or unreadable file is silence, never a crash.
/// 7. No stacking: a cap on overlapping copies and a minimum gap per sound; the count-up ticks at most ~20 a second.
/// 8. Tests, UI-test launches, fixtures and the screenshot gallery play nothing (`silent`).
/// 9. TASK-023, Settings › Sound › "Headphones only" (`HeadphonesOnly`, default off): on, nothing plays while the
///    output is the phone's own speaker, and what is sounding stops when the headphones go away; haptics unaffected.
@MainActor final class SoundEffects {
    /// Settings › Sound › "Sound effects" (default on).
    nonisolated static let enabledKey = "sound.effects"
    /// The brand sting after the first door kick has been heard on this install.
    nonisolated static let brandStingKey = "sound.brandStingPlayed"
    /// The longest a coach clip waits for the effects in front of it (the legendary reveal: impact + 2 s sting).
    nonisolated static let maxLeadIn: TimeInterval = 2.5

    /// The app's engine. Silent in tests and UI-test launches (`silentByDefault`).
    static let shared = SoundEffects()
    /// An engine that never plays: the screen fixtures (launch argument and the admin browser) and previews.
    static let silent = SoundEffects(silent: true)

    /// Why a request did or did not sound.
    enum Outcome: String, Equatable, Sendable {
        case played, scheduled
        /// A test, a UI-test launch, a fixture or the gallery.
        case silenced
        /// Settings › Sound › "Sound effects" is off.
        case switchedOff
        /// Settings › Sound › "Headphones only" is on and the output is the phone's own speaker.
        case phoneSpeaker
        /// A phone call (or another audio interruption) is in progress.
        case call
        /// A coach clip is playing or about to.
        case coachSpeaking
        /// The app is not in the foreground.
        case background
        /// The file is not in this build (or is not audio).
        case missingFile
        /// Too soon after the same sound, or every allowed copy is already sounding.
        case rateLimited
    }

    /// What the admin panel shows: whether an effect could play right now, and why not.
    struct Status: Equatable {
        var silentBuild: Bool
        var switchOn: Bool
        var call: Bool
        var coachSpeaking: Bool
        var foreground: Bool
        /// "Headphones only" is on and the output is the phone's own speaker (TASK-023).
        var phoneSpeaker = false
        var allowed: Bool { !silentBuild && switchOn && !phoneSpeaker && !call && !coachSpeaking && foreground }
    }

    let silent: Bool
    private let playback: any EffectPlayback
    private let gate: any VoiceGate
    private let enabled: () -> Bool
    private let foreground: @MainActor () -> Bool
    private let uptime: () -> TimeInterval
    private let files: (SoundEffect) -> URL?
    private let haptics: @MainActor (MomentHaptic) -> Void
    private let sleep: (TimeInterval) async -> Void
    let floor: AudioFloor
    /// Settings › Sound › "Headphones only" (TASK-023).
    let headphonesOnly: HeadphonesOnly
    private let observers = TrainingObservers()

    /// Start times of the copies still sounding, per sound (pruned on every request).
    private var starts: [SoundEffect: [TimeInterval]] = [:]
    /// Lengths of the real files, once the playback has read them.
    private var lengths: [SoundEffect: TimeInterval] = [:]
    private var unreadable: Set<SoundEffect> = []
    /// The end of the last leading sound (playing or scheduled): a coach clip asked for before it waits until then.
    private var leadUntil: TimeInterval = 0
    /// The end of everything sounding or scheduled (the session is given back a little after).
    private var soundingUntil: TimeInterval = 0
    private var pending: [UUID: Task<Void, Never>] = [:]
    private var ticker: Task<Void, Never>?
    private var releaser: Task<Void, Never>?
    /// Coach clips asked for and not yet over (waiting, starting or playing), and those of them already sounding.
    private var claims = 0
    private var holds = 0
    /// The last decisions, newest last (admin panel and tests).
    private(set) var history: [(sound: SoundEffect, outcome: Outcome)] = []

    init(silent: Bool = SoundEffects.silentByDefault, playback: (any EffectPlayback)? = nil, gate: (any VoiceGate)? = nil,
         floor: AudioFloor = AudioFloor(),
         enabled: @escaping () -> Bool = { UserDefaults.standard.object(forKey: SoundEffects.enabledKey) as? Bool ?? true },
         foreground: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState != .background },
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         files: @escaping (SoundEffect) -> URL? = { SoundEffects.bundledFile($0) },
         haptics: @escaping @MainActor (MomentHaptic) -> Void = { $0.fire() },
         sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
         headphonesOnly: HeadphonesOnly = .system) {
        self.silent = silent
        self.headphonesOnly = headphonesOnly
        self.floor = floor
        self.playback = playback ?? SystemEffectPlayback(floor: floor)
        self.gate = gate ?? SystemVoiceGate.shared
        self.enabled = enabled
        self.foreground = foreground
        self.uptime = uptime
        self.files = files
        self.haptics = haptics
        self.sleep = sleep
        guard !silent else { return }
        observers.values.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, self.headphonesOnly.stopsPlaying(after: note) else { return }
                self.outputLost()
            }
        })
    }

    /// Nothing plays in a unit-test host, a UI-test launch (`-shell-testing`), a screen fixture or the gallery
    /// (`-ui-fixt…`, matched by prefix like `LiveWorkout`), or with `-voice-muted` / `-sfx-muted`. Release: never.
    nonisolated static var silentByDefault: Bool {
        #if DEBUG
        let info = ProcessInfo.processInfo
        return isSilent(arguments: info.arguments, environment: info.environment)
        #else
        return false
        #endif
    }

    nonisolated static func isSilent(arguments: [String], environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
            || arguments.contains { $0 == "-shell-testing" || $0 == "-voice-muted" || $0 == "-sfx-muted" || $0.hasPrefix("-ui-fixt") }
    }

    /// `Sounds/<name>.caf` in the app bundle, or nil (the folder is empty in a clean clone).
    nonisolated static func bundledFile(_ sound: SoundEffect, bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: sound.rawValue, withExtension: "caf", subdirectory: "Sounds")
    }

    // MARK: moments

    /// The moment's haptic (always) and its sound (when allowed). `delay`: the sound starts that much later and is
    /// counted in front of a coach clip asked for meanwhile; the haptic fires now (the delayed moments' haptics are
    /// their views' own).
    @discardableResult func cue(_ moment: SoundMoment, after delay: TimeInterval = 0) -> Outcome {
        haptics(moment.haptic)
        return play(moment.sound, after: delay)
    }

    /// The moment's haptic alone, for the few places that are felt and not heard (the scrub rail). TASK-031 replaced
    /// the 2026-11-27 rule (plain moving around felt, not heard): every key now clicks, through `key(_:)`.
    func touch(_ moment: SoundMoment) { haptics(moment.haptic) }

    /// TASK-031: a key of `level` was pressed (the shared key styles report it through `EnvironmentValues.bbKeyPress`,
    /// set by `soundEngine(_:)`). Its click and haptic; nothing for `.none`. Returns the outcome (nil for `.none`).
    @discardableResult func key(_ level: BBKeySound) -> Outcome? {
        guard let moment = Self.moment(for: level) else { return nil }
        #if DEBUG
        Self.keyLog.debug("key \(level.rawValue, privacy: .public)")
        #endif
        let outcome = cue(moment)
        if level == .smallFelt { haptics(.light) }
        return outcome
    }

    /// The moment of a key level: big → `stepForward`, choice → `choiceTapped`, back → `stepBack`, small (felt or
    /// not) → `smallKey`, none → nil.
    nonisolated static func moment(for level: BBKeySound) -> SoundMoment? {
        switch level {
        case .big: .stepForward
        case .choice: .choiceTapped
        case .back: .stepBack
        case .small, .smallFelt: .smallKey
        case .none: nil
        }
    }

    #if DEBUG
    /// Every key press, by level (Debug only): how the flick check reads presses on the silent simulator.
    private static let keyLog = Logger(subsystem: BuildIdentity.bundleID, category: "keys")
    #endif

    /// Plays a sound by name (the admin list, and `cue`).
    @discardableResult func play(_ sound: SoundEffect, after delay: TimeInterval = 0) -> Outcome {
        let now = uptime()
        let outcome = admit(sound, now: now)
        guard outcome == .played, let url = files(sound) else { return record(sound, outcome) }
        let start = now + max(0, delay)
        let end = start + length(sound)
        starts[sound, default: []].append(start)
        if sound.leadsCoach { leadUntil = max(leadUntil, end) }
        soundingUntil = max(soundingUntil, end)
        scheduleRelease()
        if delay <= 0 {
            begin(sound, url: url)
            return record(sound, .played)
        }
        let id = UUID()
        pending[id] = Task { [weak self] in
            await self?.sleep(delay)
            guard let self, !Task.isCancelled else { return }
            self.pending[id] = nil
            // The world may have changed meanwhile: the switch, a call, the coach (who cancels pending sounds).
            guard !self.silent, self.enabled(), !self.headphonesOnly.silencesNow, !self.gate.blocked,
                  self.holds == 0 || sound.overCoach
            else { return }
            self.begin(sound, url: url)
        }
        return record(sound, .scheduled)
    }

    /// Prepares sounds ahead of their moment (a screen that will need them appears), so the first one starts at once.
    func prepare(_ sounds: [SoundEffect]) {
        guard !silent, enabled() else { return }
        for sound in sounds where !unreadable.contains(sound) {
            guard let url = files(sound) else { continue }
            let playback = playback
            Task { [weak self] in
                let result = await playback.prepare(sound, url: url, copies: sound.maxCopies)
                self?.learn(sound, result)
            }
        }
    }

    /// The count-up's ticks for an animation of `duration` seconds (20 a second, each subject to the tick's own cap),
    /// replacing any ticks still running. Reduce Motion (the count-up is skipped): no ticks at all; the final stamp
    /// alone plays. Returns how many ticks were scheduled.
    @discardableResult func countUp(over duration: TimeInterval, reduceMotion: Bool) -> Int {
        ticker?.cancel()
        ticker = nil
        guard !reduceMotion, duration > 0 else { return 0 }
        let count = max(1, Int((duration * 20).rounded()))
        ticker = Task { [weak self] in
            for _ in 0..<count {
                guard let self, !Task.isCancelled else { return }
                self.play(.scoreTick)
                await self.sleep(0.05)
            }
        }
        return count
    }

    /// Stops the count-up's ticks (its animation ended or its screen went away).
    func stopCountUp() {
        ticker?.cancel()
        ticker = nil
        let playback = playback
        Task { await playback.stop(.scoreTick) }
    }

    /// Whether an effect could play right now, and why not.
    var status: Status {
        Status(silentBuild: silent, switchOn: enabled(), call: gate.blocked, coachSpeaking: claims > 0,
               foreground: foreground(), phoneSpeaker: headphonesOnly.silencesNow)
    }

    /// TASK-023: the headphones went away and "Headphones only" is on: what sounds fades out, what is scheduled
    /// (and the count-up's ticks) is dropped. The next sound is judged again when it asks to play.
    func outputLost() { silenceAll() }

    /// Which sounds this build lacks (no file in `Sounds`, or a file that is not audio).
    var missing: [SoundEffect] { SoundEffect.allCases.filter { files($0) == nil || unreadable.contains($0) } }

    // MARK: the coach (CoachAudio)

    /// A coach clip has been asked for. From now until `voiceDone` no new effect starts. Returns how long the clip
    /// should wait for the leading effects already playing or scheduled (at most `maxLeadIn`).
    func voiceClaim() -> TimeInterval {
        claims += 1
        return min(Self.maxLeadIn, max(0, leadUntil - uptime()))
    }

    /// The clip is about to take the session: whatever still sounds gives way (fades out), scheduled sounds are
    /// dropped, and the playback leaves the session alone until `voiceDone`.
    func voiceStarting() {
        holds += 1
        floor.hold()
        silenceAll()
    }

    /// Fades out whatever sounds and drops what is scheduled (the count-up's ticks included).
    private func silenceAll() {
        for task in pending.values { task.cancel() }
        pending = [:]
        ticker?.cancel()
        ticker = nil
        starts = [:]
        let now = uptime()
        leadUntil = min(leadUntil, now)
        soundingUntil = min(soundingUntil, now)
        let playback = playback
        Task { await playback.stopAll() }
    }

    /// The clip is over and the session given back (`started`: it had reached `voiceStarting`).
    func voiceDone(started: Bool) {
        claims = max(0, claims - 1)
        if started {
            holds = max(0, holds - 1)
            floor.release()
        }
    }

    // MARK: private

    private func admit(_ sound: SoundEffect, now: TimeInterval) -> Outcome {
        if silent { return .silenced }
        if !enabled() { return .switchedOff }
        if headphonesOnly.silencesNow { return .phoneSpeaker }
        if gate.blocked { return .call }
        if (claims > 0 || holds > 0) && !sound.overCoach { return .coachSpeaking }
        if !foreground() { return .background }
        if unreadable.contains(sound) || files(sound) == nil { return .missingFile }
        let length = length(sound)
        let live = (starts[sound] ?? []).filter { $0 + length > now }
        starts[sound] = live
        if let last = live.max(), now - last < sound.minimumGap { return .rateLimited }
        if live.count >= sound.maxCopies { return .rateLimited }
        return .played
    }

    private func length(_ sound: SoundEffect) -> TimeInterval { lengths[sound] ?? sound.nominalLength }

    private func begin(_ sound: SoundEffect, url: URL) {
        let playback = playback
        Task { [weak self] in
            let result = await playback.play(sound, url: url, copies: sound.maxCopies, volume: sound.gain)
            self?.learn(sound, result)
        }
    }

    private func learn(_ sound: SoundEffect, _ result: EffectStart) {
        if !result.readable { unreadable.insert(sound) }
        if let duration = result.duration, duration > 0 { lengths[sound] = duration }
    }

    private func scheduleRelease() {
        releaser?.cancel()
        let wait = max(0, soundingUntil - uptime()) + 2
        let playback = playback
        releaser = Task {
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await playback.releaseIfIdle()
        }
    }

    @discardableResult private func record(_ sound: SoundEffect, _ outcome: Outcome) -> Outcome {
        history.append((sound, outcome))
        if history.count > 60 { history.removeFirst(history.count - 60) }
        return outcome
    }
}

// MARK: - the coach's side

/// What a coach clip tells the sound effects (`CoachAudio`): it is coming (and how long it should wait for the
/// effect in front of it), it is starting, it is over.
@MainActor protocol VoiceFloor: AnyObject {
    func voiceClaim() -> TimeInterval
    func voiceStarting()
    func voiceDone(started: Bool)
}

extension SoundEffects: VoiceFloor {}

// MARK: - SwiftUI

private struct SoundEffectsKey: EnvironmentKey {
    static let defaultValue: SoundEffects? = nil
}

extension EnvironmentValues {
    /// The engine a view's moments go to; nil = `SoundEffects.shared`. Fixtures set `SoundEffects.silent`.
    var soundEffects: SoundEffects? {
        get { self[SoundEffectsKey.self] }
        set { self[SoundEffectsKey.self] = newValue }
    }
}

extension View {
    /// The sound engine of this subtree: its moments (`@SoundFX`) and the shared key styles' clicks (TASK-031) both go
    /// to `engine`. Set once at the app root (`.shared`) and by the fixtures (`.silent`).
    func soundEngine(_ engine: SoundEffects) -> some View {
        environment(\.soundEffects, engine)
            .environment(\.bbKeyPress, BBKeyPress { [weak engine] level in engine?.key(level) })
    }
}

/// The view's sound-effects engine: the environment's (fixtures: silent) or the app's.
@MainActor @propertyWrapper struct SoundFX: DynamicProperty {
    @Environment(\.soundEffects) private var injected
    var wrappedValue: SoundEffects { injected ?? .shared }
}
