// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import HealthKit
import Observation
import SwiftData
import UIKit

/// TASK-032: the coach is heard in the headphones with the phone locked, during a workout only.
///
/// The mechanism (Apple's documentation, read 2026-11-28; the report of TASK-032 has the links): from iOS 26 an iPhone
/// app may run its own HealthKit workout session (`HKWorkoutSession(healthStore:configuration:)`, iOS 26.0+). While a
/// session is prepared or running the system is in "session mode" (HKWorkoutSession.h, `prepare`), which is what keeps
/// a workout app running while the phone is locked; the Audio background mode (`UIBackgroundModes` = `audio`, in
/// `Info.plist` / `InfoCloud.plist`) is what lets that running app start a clip from the background. Neither alone is
/// enough, and nothing plays silence to stay awake.
///
/// The phone holds a session exactly while a workout is live (START to its end, however it ends) and the coach may
/// speak aloud in it (voice on in Settings, volume above 0, not muted for this workout), on iOS 26 or later, with Health
/// on the device and BARKBELL allowed to save workouts there, and only while the Apple Watch is not running the
/// workout itself. Everywhere else, and on iOS 17 to 25, the coach speaks only on screen, as before TASK-032.
///
/// The session saves nothing to Health: its workout builder never begins collecting (no data source, no samples, no
/// events) and is discarded when the session ends, so `HealthWriter` stays the one writer of the one Health workout of
/// a session (only when the user turned "Save workouts" on), exactly as before.
@MainActor @Observable final class LockedVoice {
    /// The app's owner. Tests make their own with a fake runtime.
    static let shared = LockedVoice()

    /// Why the phone holds a session or not right now, in the order the rule checks it.
    enum Reason: String, Equatable, Sendable {
        case running = "running: the coach can speak with the screen locked"
        case noWorkout = "no workout is live"
        case voiceOff = "the coach's voice is off (Settings, volume 0, or muted for this workout)"
        case olderSystem = "needs iOS 26 or later: the coach speaks only on screen"
        case noHealth = "Health is not on this device"
        case wrist = "the Apple Watch runs this workout"
        case refused = "the system ended the session for this workout (another workout app?)"
        case notAllowed = "BARKBELL may not save workouts to Health (needed to run a workout session)"
        case waiting = "the last start failed: trying again when the app is next opened or in a minute"
    }

    /// Everything the rule reads, as one value (tests build it directly).
    struct Inputs: Equatable, Sendable {
        var workout: UUID?
        var voiceOn = true
        var systemSupports = true
        var healthAvailable = true
        var allowed = true
        var wristRuns = false
        var refusedFor: UUID?
        var retryBlocked = false
    }

    /// The rule. Pure.
    nonisolated static func decide(_ i: Inputs) -> Reason {
        guard let workout = i.workout else { return .noWorkout }
        guard i.voiceOn else { return .voiceOff }
        guard i.systemSupports else { return .olderSystem }
        guard i.healthAvailable else { return .noHealth }
        // The watch's own workout session carries the workout: never a second one on the phone.
        if i.wristRuns { return .wrist }
        // DECISION: a session the system ended while it ran (another workout app took over) is not started again for
        // this workout, so BARKBELL never fights the user's other workout app; the next workout tries again.
        if i.refusedFor == workout { return .refused }
        // DECISION: the mechanism never asks for Health access by itself (no new question at START); it runs once the
        // user allowed BARKBELL to save workouts (Settings › Apple Health). Where to ask is the lead's call.
        guard i.allowed else { return .notAllowed }
        if i.retryBlocked { return .waiting }
        return .running
    }

    /// The last decision (the admin panel shows it).
    private(set) var reason: Reason = .noWorkout
    /// The phone holds a workout session now: the coach's clips may start while the app is in the background.
    private(set) var holdsSession = false
    /// The last few things the mechanism did, newest last (English, for the admin panel; never shown to users).
    private(set) var events: [String] = []

    @ObservationIgnored private let runtime: any LockedVoiceRuntime
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private weak var store: TrainingStore?
    @ObservationIgnored private weak var coach: CoachSession?
    @ObservationIgnored private var read: () -> Inputs
    @ObservationIgnored private var heldFor: UUID?
    @ObservationIgnored private var refusedFor: UUID?
    @ObservationIgnored private var retryAfter: Date?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var recovered = false
    #if DEBUG || BARKBELL_ADMIN
    /// The admin panel's "Speak with the screen locked" stands in for a workout while no workout is live.
    @ObservationIgnored private(set) var testClaim: UUID?
    #endif

    init(runtime: (any LockedVoiceRuntime)? = nil, clock: @escaping () -> Date = { AppClock.real(AppClock.now()) },
         observeSystem: Bool = true) {
        self.runtime = runtime ?? SystemLockedVoiceRuntime()
        self.clock = clock
        read = { Inputs() }
        read = { [unowned self] in self.systemInputs() }
        self.runtime.ended = { [weak self] why, ran in self?.systemEnded(why, ran: ran) }
        guard observeSystem else { return }
        let centre = NotificationCenter.default
        // Coming to the foreground is the one moment a session can always start: a failed start is tried again.
        observers.append(centre.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.retryAfter = nil; self?.reconcile() }
        })
        // Saves carry the voice switch (the profile), the end of a workout from anywhere and the wrist joining.
        observers.append(centre.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile() }
        })
    }

    /// Follows this store's live workout and this coach's voice from now on (`ShellRoot.openStores`, and the lock
    /// screen's cold start in `LiveWorkout`). The first call also takes back a session that outlived a crash.
    func follow(_ store: TrainingStore, coach: CoachSession) {
        // Never in UI tests, screen fixtures, unit-test hosts or on an in-memory gym (the admin panel's iCloud scenes):
        // only the app's own gym on a real launch holds a workout session.
        guard !Self.inert, store.container.configurations.allSatisfy({ !$0.isStoredInMemoryOnly }) else { return }
        let changed = self.store !== store || self.coach !== coach
        self.store = store
        self.coach = coach
        if changed {
            track(store)
            track(coach)
        }
        guard !recovered else { return reconcile() }
        recovered = true
        Task { @MainActor in await recoverThenReconcile() }
    }

    /// First a session that outlived the app (a crash) is taken back, then the rule decides (keeps it for the live
    /// workout or ends it): never two sessions at once.
    func recoverThenReconcile() async {
        recovered = true
        if await runtime.recover() {
            note("took back the session that outlived the app")
            holdsSession = true
        }
        reconcile()
    }

    /// UI tests (`-shell-testing`), screen fixtures (`-ui-fixt…`, the gallery) and unit-test hosts.
    nonisolated static var inert: Bool {
        let info = ProcessInfo.processInfo
        return info.environment["XCTestConfigurationFilePath"] != nil || info.arguments.contains("-shell-testing")
            || info.arguments.contains { $0.hasPrefix("-ui-fixt") } || info.isFreshGalleryFixture
    }

    /// Tests: decide from these inputs instead of the app's store, coach and Health.
    func follow(inputs: @escaping () -> Inputs) {
        read = inputs
        reconcile()
    }

    /// Decides again and starts or ends the session only when the answer changed.
    func reconcile() {
        var inputs = read()
        // The mechanism's own memory: a session the system ended, a start that failed a moment ago.
        if let refusedFor { inputs.refusedFor = refusedFor }
        if let retryAfter, clock() < retryAfter { inputs.retryBlocked = true } else { retryAfter = nil }
        let decided = Self.decide(inputs)
        if reason != decided { reason = decided }
        if decided == .running {
            if !runtime.running { start(for: inputs.workout) }
            heldFor = inputs.workout
        } else if runtime.running || holdsSession {
            stop(because: decided)
        }
        if holdsSession != runtime.running { holdsSession = runtime.running }
    }

    #if DEBUG || BARKBELL_ADMIN
    /// The admin test: hold the session for `id` while no workout is live (a live workout wins and keeps it).
    func claimForTest(_ id: UUID?) {
        testClaim = id
        reconcile()
    }
    #endif

    // MARK: -

    private func start(for workout: UUID?) {
        do {
            try runtime.start(at: clock())
            note("session started")
        } catch {
            // DECISION: a start that fails (for example while the app is in the background) is tried again a minute
            // later or when the app comes to the foreground, never in a loop.
            retryAfter = clock().addingTimeInterval(60)
            reason = .waiting
            note("session did not start: \(error.localizedDescription)")
        }
    }

    private func stop(because reason: Reason) {
        runtime.stop()
        heldFor = nil
        holdsSession = false
        note("session ended: \(reason.rawValue)")
    }

    private func systemEnded(_ why: String, ran: Bool) {
        // Ended after it ran and nobody here asked: remember it for this workout (see `decide`). One that failed
        // before it ever ran (a start the system refused) is tried again like a failed start.
        if ran { refusedFor = heldFor ?? read().workout } else { retryAfter = clock().addingTimeInterval(60) }
        heldFor = nil
        holdsSession = false
        note("the system ended the session: \(why)")
        reconcile()
    }

    private func note(_ line: String) {
        let time = clock().formatted(date: .omitted, time: .standard)
        events.append(time + " " + line)
        if events.count > 30 { events.removeFirst(events.count - 30) }
    }

    /// The app's inputs: the followed store's live workout, the profile's voice switch with the coach's per-workout
    /// mute and volume, the system and Health, and the watch's part in the workout.
    private func systemInputs() -> Inputs {
        var i = Inputs()
        i.workout = store?.active?.id
        #if DEBUG || BARKBELL_ADMIN
        if i.workout == nil { i.workout = testClaim }
        #endif
        i.systemSupports = runtime.systemSupports
        i.healthAvailable = runtime.healthAvailable
        i.allowed = runtime.allowed
        guard let store, let id = i.workout else { return i }
        let context = ModelContext(store.container)
        let voiceEnabled = (try? store.profile(context))?.voiceEnabled ?? true
        i.voiceOn = voiceEnabled && !(coach?.voiceMuted ?? false) && (coach?.volume ?? 1) > 0
        if store.active?.id == id, let (_, rt) = try? store.watchRecord(id, in: context) {
            i.wristRuns = rt.watch?.joined == true
        }
        return i
    }

    private func track(_ store: TrainingStore) {
        withObservationTracking {
            _ = store.active?.id
        } onChange: { [weak self, weak store] in
            Task { @MainActor in
                guard let self, let store, self.store === store else { return }
                self.reconcile()
                self.track(store)
            }
        }
    }

    private func track(_ coach: CoachSession) {
        withObservationTracking {
            _ = coach.voiceMuted
            _ = coach.volume
        } onChange: { [weak self, weak coach] in
            Task { @MainActor in
                guard let self, let coach, self.coach === coach else { return }
                self.reconcile()
                self.track(coach)
            }
        }
    }
}

/// The workout session as `LockedVoice` uses it (a fake in tests).
@MainActor protocol LockedVoiceRuntime: AnyObject {
    /// iOS 26 or later (a workout session of the phone's own).
    var systemSupports: Bool { get }
    var healthAvailable: Bool { get }
    /// BARKBELL may save workouts to Health (required to run a workout session). Never asks.
    var allowed: Bool { get }
    /// A session is held now.
    var running: Bool { get }
    /// Called when the system ends or fails a held session nobody here asked to end: why, and whether it had run.
    var ended: ((String, Bool) -> Void)? { get set }
    func start(at date: Date) throws
    /// Ends the held session and discards its builder (nothing is saved).
    func stop()
    /// Takes back a session that outlived the app (a crash); true when one was found.
    func recover() async -> Bool
}

/// The real one: a HealthKit workout session of the phone's own (iOS 26+), never collecting, never saving.
@MainActor final class SystemLockedVoiceRuntime: NSObject, LockedVoiceRuntime, HKWorkoutSessionDelegate {
    private let health = HKHealthStore()
    private var session: HKWorkoutSession?
    /// The held session reached the running state.
    private var ran = false
    var ended: ((String, Bool) -> Void)?

    var systemSupports: Bool {
        if #available(iOS 26, *) { return true }
        return false
    }
    var healthAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    var allowed: Bool {
        healthAvailable && health.authorizationStatus(for: HKWorkoutType.workoutType()) == .sharingAuthorized
    }
    var running: Bool { session != nil }

    func start(at date: Date) throws {
        guard session == nil else { return }
        guard #available(iOS 26, *) else { throw CocoaError(.featureUnsupported) }
        let configuration = HKWorkoutConfiguration()
        // DECISION: one activity for every workout (strength and cardio): the session only keeps the app running and
        // saves nothing, so its type is never seen in Health.
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let live = try HKWorkoutSession(healthStore: health, configuration: configuration)
        live.delegate = self
        session = live
        ran = false
        // "A prepared session will put the system in session mode" (HKWorkoutSession.h); the builder is left alone:
        // no data source, no beginCollection, so nothing is ever collected or saved.
        live.prepare()
        live.startActivity(with: date)
    }

    func stop() {
        guard let live = session else { return }
        session = nil
        live.end()
        if #available(iOS 26, *) { live.associatedWorkoutBuilder().discardWorkout() }
    }

    func recover() async -> Bool {
        guard #available(iOS 26, *), session == nil, healthAvailable,
              let found = try? await health.recoverActiveWorkoutSession() else { return false }
        found.delegate = self
        session = found
        ran = true
        return true
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        let which = ObjectIdentifier(workoutSession)
        if toState == .running { Task { @MainActor in self.running(which) } }
        guard toState == .ended else { return }
        Task { @MainActor in self.lost(which, "it ended") }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let text = error.localizedDescription, which = ObjectIdentifier(workoutSession)
        Task { @MainActor in self.lost(which, text) }
    }

    private func running(_ which: ObjectIdentifier) {
        if let live = session, ObjectIdentifier(live) == which { ran = true }
    }

    /// The held session went away without `stop()` (that sets `session` to nil first).
    private func lost(_ which: ObjectIdentifier, _ why: String) {
        guard let live = session, ObjectIdentifier(live) == which else { return }
        session = nil
        if #available(iOS 26, *) { live.associatedWorkoutBuilder().discardWorkout() }
        ended?(why, ran)
    }
}
