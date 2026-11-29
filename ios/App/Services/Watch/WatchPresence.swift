// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

/// What the phone's screens may say about an Apple Watch (WATCH-002 addendum). Facts only; the screens decide how.
///
/// Kept current by `PhoneWatchService` from the `WCSession` the watch link already activates (nothing extra is
/// activated, no polling): after activation, on reachability changes, when the app becomes active (an install,
/// removal or unpairing done elsewhere is read then), and from key-value observation of the session's flags where the
/// system offers it. `isPaired` / `isWatchAppInstalled` come from the session, so they are right even if the watch app
/// was never launched.
///
/// `isFollowingLiveWorkout`: a workout is live on the phone, the watch is reachable, and within the last
/// `heartbeatWindow` seconds the wrist sent a heartbeat naming the phone's current workout at the phone's current
/// revision. Right after a phone-side change the wrist can only acknowledge with its next heartbeat, so the revision the
/// phone had just before the change still counts for `changeGrace` seconds.
///
/// Screens: `PhoneWatchService.shared?.presence ?? WatchPresence.fixture(.none)` (no watch link in UI tests or
/// fixtures); `WatchPresence.fixture(_:)` builds any state for previews and tests.
@MainActor @Observable final class WatchPresence {
    enum State: String, Equatable {
        /// Not supported or not paired: show nothing about watches anywhere.
        case none
        /// Paired, our watch app not installed: the quiet "there is a watch app" hint.
        case available
        /// Installed, not reachable right now.
        case installed
        /// Reachable now: the small "connected" mark.
        case connected
        /// Connected and keeping up with the live workout.
        case following
    }

    /// The session's flags. Read only when the session is activated; otherwise everything but `isSupported` is false.
    struct Session: Equatable {
        var isSupported = false, isActivated = false, isPaired = false, isWatchAppInstalled = false, isReachable = false
    }

    static let heartbeatWindow: TimeInterval = 30
    static let changeGrace: TimeInterval = 10

    private(set) var isSupported = false
    private(set) var isPaired = false
    private(set) var isWatchAppInstalled = false
    private(set) var isReachable = false
    private(set) var isFollowingLiveWorkout = false
    var state: State {
        Self.derive(
            supported: isSupported, paired: isPaired, installed: isWatchAppInstalled, reachable: isReachable,
            following: isFollowingLiveWorkout)
    }

    @ObservationIgnored private var session = Session()
    @ObservationIgnored private var workout: (session: UUID, revision: UInt64, previous: UInt64?, changed: Date)?
    @ObservationIgnored private var heard: (session: UUID, revision: UInt64, at: Date)?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private let clock: () -> Date

    init(clock: @escaping () -> Date = Date.init) { self.clock = clock }

    /// The pure rule behind `state`.
    static func derive(supported: Bool, paired: Bool, installed: Bool, reachable: Bool, following: Bool) -> State {
        guard supported, paired else { return .none }
        guard installed else { return .available }
        guard reachable else { return .installed }
        return following ? .following : .connected
    }

    /// A presence fixed in `state`, for previews, fixtures and tests (it never changes on its own).
    static func fixture(_ state: State) -> WatchPresence {
        let presence = WatchPresence()
        var s = Session(isSupported: state != .none, isActivated: state != .none, isPaired: state != .none)
        s.isWatchAppInstalled = [.installed, .connected, .following].contains(state)
        s.isReachable = [.connected, .following].contains(state)
        presence.update(s)
        presence.isFollowingLiveWorkout = state == .following
        return presence
    }

    /// New session flags (after activation, a reachability or watch-state change, the app becoming active).
    func update(_ new: Session) {
        session = new
        let live = new.isSupported && new.isActivated
        set(\.isSupported, new.isSupported)
        set(\.isPaired, live && new.isPaired)
        set(\.isWatchAppInstalled, live && new.isPaired && new.isWatchAppInstalled)
        set(\.isReachable, live && new.isPaired && new.isWatchAppInstalled && new.isReachable)
        evaluate()
    }

    /// The phone's live workout (nil when none runs), after every change and on each wrist message.
    func phone(workout session: UUID?, revision: UInt64?) {
        let now = clock()
        if let session, let revision {
            if let old = workout, old.session == session {
                if old.revision != revision { workout = (session, revision, old.revision, now) }
            } else {
                workout = (session, revision, nil, now)
            }
        } else {
            workout = nil
        }
        evaluate()
    }

    /// A heartbeat from the wrist naming the workout and revision it holds.
    func wrist(session: UUID?, revision: UInt64?) {
        if let session, let revision { heard = (session, revision, clock()) }
        evaluate()
    }

    private func evaluate() {
        let now = clock()
        var following = false
        var until: Date?
        if isReachable, let workout, let heard, heard.session == workout.session {
            let fresh = heard.at.addingTimeInterval(Self.heartbeatWindow)
            let current = heard.revision >= workout.revision
            let graced = heard.revision == workout.previous && now < workout.changed.addingTimeInterval(Self.changeGrace)
            if now < fresh && (current || graced) {
                following = true
                until = current ? fresh : min(fresh, workout.changed.addingTimeInterval(Self.changeGrace))
            }
        }
        set(\.isFollowingLiveWorkout, following)
        // One wake-up at the moment "following" would lapse, only while it is true (no polling otherwise).
        expiry?.cancel()
        expiry = nil
        if let until {
            let delay = max(0.5, until.timeIntervalSince(now))
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.evaluate()
            }
        }
    }

    /// Assign only on a real change, so observers are not woken for nothing.
    private func set(_ key: ReferenceWritableKeyPath<WatchPresence, Bool>, _ value: Bool) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }
}
