// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation
import UIKit

/// TASK-034: the workout's one-second loop, owned outside any view so it keeps running while the screen is locked.
///
/// Before TASK-034 the loop was a SwiftUI `.task(id: scenePhase)` in `ShellRoot` that returned at once unless the phase
/// was `.active` and was cancelled at every phase change: with the phone locked nothing ticked (no rest chatter, no set
/// talk, no rest end). Now it runs:
/// - while the app is active (`screen`): the rest clock, the set talk, and the shell's foreground part (a result
///   finished on the wrist, a forgotten workout), exactly as before;
/// - while the app is not active and the phone holds its workout session (`LockedVoice.holdsSession`, `locked`): the
///   rest clock and the set talk only (rest chatter, set talk, the rest's end and the change to red through
///   `LockedRestEnd`), nothing that presents anything;
/// - otherwise not at all (`stopped`): no session, so nothing could be heard, and the app may be suspended anyway.
///
/// One loop at 1 Hz (locked, it wakes at the exact moment of a rest's end or the change to red when one falls inside
/// the next second). The session ending or being refused stops it, and everything falls back to the notices.
@MainActor @Observable final class WorkoutLoop {
    static let shared = WorkoutLoop()

    enum Mode: String, Equatable, Sendable {
        case stopped = "stopped"
        case screen = "running (on screen)"
        case locked = "running (screen locked)"
    }

    /// The rule. Pure.
    nonisolated static func mode(attached: Bool, appActive: Bool, holdsSession: Bool) -> Mode {
        guard attached else { return .stopped }
        if appActive { return .screen }
        return holdsSession ? .locked : .stopped
    }

    private(set) var mode: Mode = .stopped
    /// The last turn of the loop (real time).
    private(set) var lastTick: Date?
    /// The last turn while the screen was locked.
    private(set) var lastLockedTick: Date?
    /// What the last locked rest end did, and the last locked change to red (English, for the admin panel).
    private(set) var lastRestEnd = "none since the app opened"
    private(set) var lastRed = "none since the app opened"

    @ObservationIgnored private weak var training: TrainingStore?
    @ObservationIgnored private weak var rest: RestSession?
    @ObservationIgnored private weak var coach: CoachSession?
    /// The shell's part, on screen only (`ShellRoot`).
    @ObservationIgnored private var foreground: (@MainActor () -> Void)?
    @ObservationIgnored private let appActive: @MainActor () -> Bool
    @ObservationIgnored private let holdsSession: @MainActor () -> Bool
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// The last active / not active the system announced (nil: none yet, `appActive` decides).
    @ObservationIgnored private var sceneActive: Bool?

    init(appActive: (@MainActor () -> Bool)? = nil, holdsSession: (@MainActor () -> Bool)? = nil,
         clock: @escaping () -> Date = { AppClock.real(AppClock.now()) }, observeSystem: Bool = true) {
        self.appActive = appActive ?? { UIApplication.shared.applicationState == .active }
        self.holdsSession = holdsSession ?? { LockedVoice.shared.holdsSession }
        self.clock = clock
        guard observeSystem else { return }
        let centre = NotificationCenter.default
        // The state the notification announces (at "will resign active" the application still reads active).
        let names: [(Notification.Name, Bool)] = [(UIApplication.didBecomeActiveNotification, true),
                                                  (UIApplication.willResignActiveNotification, false),
                                                  (UIApplication.didEnterBackgroundNotification, false)]
        for (name, active) in names {
            observers.append(centre.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.sceneActive = active
                    self?.reconcile()
                }
            })
        }
        trackSession()
    }

    /// The parts the loop drives (`ShellRoot` once its stores are open, and a lock-screen key's cold start in
    /// `LiveWorkout`). `foreground`: the shell's on-screen part (nil keeps the one given before).
    func attach(training: TrainingStore, rest: RestSession, coach: CoachSession,
                foreground: (@MainActor () -> Void)? = nil) {
        if self.rest !== rest { self.rest?.lockedReport = nil }
        self.training = training
        self.rest = rest
        self.coach = coach
        if let foreground { self.foreground = foreground }
        rest.lockedReport = { [weak self] moment, line in self?.report(moment, line) }
        reconcile()
    }

    /// Starts or stops the loop when the answer changed.
    func reconcile() {
        let now = Self.mode(attached: rest != nil && training != nil, appActive: sceneActive ?? appActive(),
                            holdsSession: holdsSession())
        let was = mode
        if now != was { mode = now }
        if was == .locked && now != .locked { rest?.lockedLoopStopped() }
        if now == .stopped {
            task?.cancel()
            task = nil
        } else if task == nil {
            task = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    let wait = self?.wait() ?? 1
                    try? await Task.sleep(for: .seconds(wait))
                    guard !Task.isCancelled, let self else { return }
                    self.turn()
                }
            }
        }
    }

    /// One turn: the rest clock, the set talk, and on screen the shell's part. Tests call it directly.
    func turn() {
        reconcile()
        guard mode != .stopped, let rest, let training, let coach else { return }
        let now = clock()
        let since = lastTick.map { now.timeIntervalSince($0) }
        lastTick = now
        let onScreen = mode == .screen
        if !onScreen { lastLockedTick = now }
        rest.tick(at: now, onScreen: onScreen,
                  alive: LockedRestEnd.alive(held: holdsSession(), sinceLastTick: since))
        // TASK-033: the set under way, for the coach's set talk.
        if let live = training.active,
           let set = SetTalkPulse.make(live, catalogue: { training.catalogue[$0] }, now: AppClock.now()) {
            coach.pulse(set)
        }
        if onScreen { foreground?() }
    }

    /// Seconds to the next turn: one, or less when the screen is locked and a rest's end or the change to red falls
    /// inside the next second (then exactly at it).
    private func wait() -> TimeInterval {
        guard mode == .locked, let next = rest?.nextMoment(after: clock()) else { return 1 }
        let gap = next.timeIntervalSince(clock())
        return gap > 0 && gap < 1 ? gap + 0.02 : 1
    }

    private func report(_ moment: RestSession.LockedMoment, _ line: String) {
        var line = line
        // Why the app was not alive, when it is because no session was held (voice off, no Health access, ...).
        if line.hasSuffix("app was not alive"), !holdsSession() { line += " (no workout session: \(LockedVoice.shared.reason.rawValue))" }
        let stamped = clock().formatted(date: .omitted, time: .standard) + " " + line
        switch moment {
        case .restEnd: lastRestEnd = stamped
        case .red: lastRed = stamped
        }
    }

    private func trackSession() {
        withObservationTracking {
            _ = LockedVoice.shared.holdsSession
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.reconcile()
                self.trackSession()
            }
        }
    }
}
