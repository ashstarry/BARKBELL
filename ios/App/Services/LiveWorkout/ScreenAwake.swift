// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation
import SwiftUI
import UIKit

/// Settings › Training › "Keep screen on while training" (TASK-023, docs/02 §5.51). Default off: most people train
/// with the phone in a pocket (founder), so the system's auto-lock applies. On: the idle timer is off exactly while a
/// workout (strength or cardio) is live AND the app is in the foreground and active; it is back on the moment the
/// workout ends however it ends (in the app, abandoned, from the lock screen, from the watch, the forgotten-workout
/// save, "Delete my data"), the app leaves the foreground, or the switch goes off.
///
/// The one owner of `UIApplication.isIdleTimerDisabled`: nothing else in the app writes it. It follows the training
/// store's live workout (`TrainingStore.active`, which every one of those paths clears), the scene phase (from
/// `ShellRoot`) and the switch (any change of the app's defaults), and writes the flag only when the decision changes.
@MainActor @Observable final class ScreenAwake {
    /// The stored switch (UserDefaults, default off).
    nonisolated static let key = "training.keepScreenOn"
    /// The app's owner. Tests make their own.
    static let shared = ScreenAwake()

    /// The rule: the screen is kept on only with the switch on, a workout live, and the app active.
    nonisolated static func keepsAwake(switchOn: Bool, workoutLive: Bool, phase: ScenePhase) -> Bool {
        switchOn && workoutLive && phase == .active
    }

    /// What the idle-timer flag holds because of this owner right now (the admin panel's row).
    private(set) var holding = false
    /// The last scene phase reported.
    private(set) var phase: ScenePhase = .background
    /// A workout is live in the store followed (as of the last decision).
    private(set) var workoutLive = false
    /// The switch (as of the last decision).
    private(set) var switchOn = false

    @ObservationIgnored private let readSwitch: () -> Bool
    @ObservationIgnored private let apply: (Bool) -> Void
    @ObservationIgnored private var live: () -> Bool = { false }
    @ObservationIgnored private weak var store: TrainingStore?
    @ObservationIgnored private let observers = TrainingObservers()

    /// - Parameters:
    ///   - switchOn: the stored switch (default: `key` in the app's defaults, off when never set).
    ///   - apply: writes the flag (default: `UIApplication.shared.isIdleTimerDisabled`).
    ///   - inert: never writes the flag (screen fixtures and the gallery freeze sample workouts; matched by the
    ///     `-ui-fixt` prefix like `LiveWorkout`).
    init(switchOn: @escaping () -> Bool = { UserDefaults.standard.bool(forKey: ScreenAwake.key) },
         apply: ((Bool) -> Void)? = nil,
         inert: Bool = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-ui-fixt") },
         watchDefaults: Bool = true) {
        readSwitch = switchOn
        if inert {
            self.apply = { _ in }
        } else {
            self.apply = apply ?? { UIApplication.shared.isIdleTimerDisabled = $0 }
        }
        guard watchDefaults else { return }
        // The switch (Settings, the admin panel): any change of the app's defaults re-decides; cheap and idempotent.
        observers.values.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
    }

    /// Follows this store's live workout from now on (`ShellRoot.openStores`).
    func follow(_ store: TrainingStore) {
        guard self.store !== store else { return }
        self.store = store
        live = { [weak store] in store?.active != nil }
        track(store)
        refresh()
    }

    /// Follows a live-workout reading without a store (tests).
    func follow(live: @escaping () -> Bool) {
        store = nil
        self.live = live
        refresh()
    }

    /// The scene phase changed (`ShellRoot`).
    func scene(_ phase: ScenePhase) {
        self.phase = phase
        refresh()
    }

    /// Decides again from the current switch, workout and phase, and writes the flag only when the answer changed.
    func refresh() {
        let on = readSwitch(), workout = live()
        if switchOn != on { switchOn = on }
        if workoutLive != workout { workoutLive = workout }
        let wanted = Self.keepsAwake(switchOn: on, workoutLive: workout, phase: phase)
        guard wanted != holding else { return }
        holding = wanted
        apply(wanted)
    }

    private func track(_ store: TrainingStore) {
        withObservationTracking {
            _ = store.active?.id
        } onChange: { [weak self, weak store] in
            Task { @MainActor in
                guard let self, let store, self.store === store else { return }
                self.refresh()
                self.track(store)
            }
        }
    }
}
