// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import Foundation
import Observation
import SwiftData
import UIKit
import WatchConnectivity
import WatchLink

/// The phone app's side of the Apple Watch (WATCH-002): one `PhoneWatchHost` over the real training store.
///
/// Created at launch (`launch(container:)`, from `BarkbellApp`), so the watch link and the Health mirroring handler
/// exist before any scene, also on a background launch the watch caused. The store is opened here at launch and handed
/// to the shell (`stores(...)`, the one hook in `ShellRoot.openStores`), so there is one training writer.
/// UI tests (`-shell-testing`), screenshot fixtures and unit-test hosts never launch it; the shell then opens its
/// stores as before and nothing talks to a watch.
@MainActor final class PhoneWatchService: PhoneWatchHostDelegate {
    private(set) static var shared: PhoneWatchService?

    let port: TrainingWatchPort
    let host: PhoneWatchHost
    /// What the screens may say about the watch (see `WatchPresence`).
    let presence = WatchPresence()
    /// Results of workouts the watch finished, for the shell to present once (FIXLIST-001 item 6).
    let finishedResults = WatchFinishedResults()
    let container: ModelContainer
    private(set) var cards: CardStore?
    private(set) var training: TrainingStore?
    private weak var coach: CoachSession?
    private weak var rest: RestSession?
    weak var health: HealthWriter? {
        didSet { health?.watchOwnership = self }
    }
    /// The projection the watch was last told about (or that the host saw when it handled a watch message).
    private var lastKnown: WorkoutState?
    private var knownRecords: Set<UUID> = []
    private var knownCards = 0
    private var relayedLine: String?
    private var observers: [NSObjectProtocol] = []
    private var sessionFlags: [NSKeyValueObservation] = []

    private init(container: ModelContainer) {
        self.container = container
        port = TrainingWatchPort(store: nil)
        host = PhoneWatchHost(port: port)
        host.delegate = self
        port.phoneChanged = { [weak self] before in self?.phoneChanged(before) }
        if let error = host.budgetRestoreError { Instrument.note("Watch plan budget reset \(error)") }
    }

    /// Whether this process talks to a watch: not in UI tests, screenshot fixtures or a unit-test host.
    static var enabled: Bool {
        let info = ProcessInfo.processInfo
        if info.environment["XCTestConfigurationFilePath"] != nil { return false }
        // UI tests and the screenshot harness always pass -shell-testing.
        if info.arguments.contains("-shell-testing") || info.isFreshGalleryFixture { return false }
        return WCSession.isSupported()
    }

    /// Once at launch: open the stores, wire the host and start the link.
    static func launch(container: ModelContainer) {
        guard shared == nil, enabled else { return }
        let service = PhoneWatchService(container: container)
        shared = service
        do {
            let (cards, training) = try makeStores(container: container, seed: nil, restDuration: launchRestOverride)
            service.attach(cards: cards, training: training)
        } catch {
            // The shell retries opening the stores and attaches them then.
            Instrument.note("Watch link waits for the store \(error)")
        }
    }

    /// The shell's stores (the hook in `ShellRoot.openStores`): the ones opened at launch when the watch link runs,
    /// otherwise new ones exactly as the shell made them before WATCH-002.
    static func stores(
        container: ModelContainer, seed: UInt64?, restDuration: Int?, coach: CoachSession, rest: RestSession
    ) throws -> (CardStore, TrainingStore) {
        if let service = shared, service.container === container {
            if service.training == nil {
                let (cards, training) = try makeStores(container: container, seed: seed, restDuration: restDuration)
                service.attach(cards: cards, training: training)
            }
            service.coach = coach
            service.rest = rest
            rest.restGeneration = { [weak service] id, end in service?.training?.restGeneration(workoutID: id, deadline: end) }
            service.watchCoach()
            if let cards = service.cards, let training = service.training { return (cards, training) }
        }
        return try makeStores(container: container, seed: seed, restDuration: restDuration)
    }

    private static func makeStores(container: ModelContainer, seed: UInt64?, restDuration: Int?) throws
        -> (CardStore, TrainingStore)
    {
        let cards = try CardStore(container: container, seed: seed)
        let training = try TrainingStore(container: container, cards: cards, restDurationOverride: restDuration)
        return (cards, training)
    }

    /// The shell's debug rest overrides (`ShellRoot.openStores`), so the launch-time store matches its own.
    private static var launchRestOverride: Int? {
        #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-training-fast-rest") { return 2 }
            if args.contains("-training-system-rest") { return 28 }
        #endif
        return nil
    }

    private func attach(cards: CardStore, training: TrainingStore) {
        self.cards = cards
        self.training = training
        port.store = training
        lastKnown = port.snapshot
        knownRecords = records()
        knownCards = training.active?.cardsGained ?? 0
        #if WATCH_LAB
            WatchWireLab.prepare(self)
        #endif
        host.activate()
        followPresence()
        let centre = NotificationCenter.default
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.significantTimeChangeNotification] {
            observers.append(
                centre.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.refreshPresence()
                        self?.publishPlan()
                    }
                })
        }
    }

    // MARK: watch presence (for the screens)

    /// Feed `presence` without touching the watch team's files: the host's channel callbacks are decorated (they still
    /// run first and unchanged), and the session's flags are read, never activated or polled.
    private func followPresence() {
        let channel = host.channel
        let availability = channel.availability
        channel.availability = { [weak self] in
            availability?()
            self?.refreshPresence()
        }
        let respond = channel.respond
        channel.respond = { [weak self] message in
            let replies = respond?(message) ?? []
            self?.wristSaid(message)
            return replies
        }
        let receive = channel.receive
        channel.receive = { [weak self] message in
            receive?(message)
            self?.wristSaid(message)
        }
        let session = WCSession.default
        let changed: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.refreshPresence() }
        }
        sessionFlags = [
            session.observe(\.isPaired) { _, _ in changed() },
            session.observe(\.isWatchAppInstalled) { _, _ in changed() },
            session.observe(\.isReachable) { _, _ in changed() },
            session.observe(\.activationState) { _, _ in changed() },
        ]
        refreshPresence()
    }

    private func refreshPresence() {
        let session = WCSession.default
        var flags = WatchPresence.Session(isSupported: WCSession.isSupported())
        flags.isActivated = session.activationState == .activated
        if flags.isActivated {
            flags.isPaired = session.isPaired
            flags.isWatchAppInstalled = session.isWatchAppInstalled
            flags.isReachable = session.isReachable
        }
        presence.update(flags)
        notePhoneWorkout()
    }

    private func notePhoneWorkout() {
        guard presence.isReachable, training != nil else { return presence.phone(workout: nil, revision: nil) }
        let state = port.snapshot
        presence.phone(workout: state.running ? state.session : nil, revision: state.running ? state.revision : nil)
    }

    private func wristSaid(_ message: WireMessage) {
        switch message {
        case .heartbeat(_, let session, let revision), .idleHeartbeat(_, let session, let revision, _):
            notePhoneWorkout()
            presence.wrist(session: session, revision: revision)
        default: break
        }
    }

    // MARK: phone-side changes

    /// The store committed a change the app itself made: tell the watch (snapshot, join / finish moments, wake),
    /// then the plan when no workout runs. A refresh that changed nothing the watch sees sends nothing.
    private func phoneChanged(_ before: WorkoutState?) {
        let link = WCSession.default
        guard training != nil, link.activationState == .activated, link.isPaired, link.isWatchAppInstalled else {
            return
        }
        let state = port.snapshot
        let previous = lastKnown ?? before ?? state
        lastKnown = state
        if state != previous {
            host.phoneChangedWorkout(from: previous)
            relayHighlights()
        }
        notePhoneWorkout()
        if !state.running { host.planChanged() }
    }

    private func publishPlan() {
        guard training != nil else { return }
        port.invalidate()
        host.planChanged()
    }

    /// A record or a newly revealed card on the live workout, as one ordered batch (record first).
    private func relayHighlights() {
        let records = records()
        let cards = training?.active?.cardsGained ?? 0
        var kinds: [MomentKind] = []
        if !records.subtracting(knownRecords).isEmpty { kinds.append(.record) }
        if cards > knownCards { kinds.append(.card) }
        knownRecords = records
        knownCards = cards
        guard !kinds.isEmpty else { return }
        let state = port.snapshot
        host.relay(kinds.map { Moment(id: UUID(), kind: $0, coach: state.coach, tier: state.tier, timestamp: Date()) })
    }

    private func records() -> Set<UUID> {
        Set(training?.active?.entries.flatMap(\.rows).filter { $0.isPR && $0.completedAt != nil }.map(\.id) ?? [])
    }

    /// Follow the coach director's output: an actual overtime nag goes to the wrist as its kind (no sentence).
    private func watchCoach() {
        guard let coach else { return }
        withObservationTracking {
            _ = coach.current
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.coachSpoke()
                self?.watchCoach()
            }
        }
    }

    private func coachSpoke() {
        guard let moment = coach?.current, moment.line.id != relayedLine else { return }
        relayedLine = moment.line.id
        let kind: MomentKind? =
            switch moment.line.scenario {
            case .over30: .over30
            case .over120: .over120
            case .over240: .over240
            default: nil
            }
        guard let kind, port.snapshot.running else { return }
        let state = port.snapshot
        host.relay([Moment(id: UUID(), kind: kind, coach: state.coach, tier: state.tier, timestamp: Date())])
    }

    // MARK: PhoneWatchHostDelegate

    func persistWatchChange() throws {
        // Every command commits with its receipt in the store's own transaction; only a failed save remains.
        try port.takeFailure()
    }

    func watchArmedRest(session: UUID, generation: UInt64, deadline: Date) {
        rest?.yieldAlert(workoutID: session, deadline: deadline)
    }

    func watchChangedWorkout(from before: WorkoutState, to state: WorkoutState) {
        lastKnown = state
        // A watch start tells the coach the workout began; a watch log tells the coach the set (FIXLIST-001 item 7:
        // the logger's own event, state only while the phone is locked or in the background), then restarts the rest
        // (Live Activity, notice, the coach's rest events), in the logger's order.
        if state.running {
            if !before.running || before.session != state.session {
                coach?.send(.workoutStarted(id: state.session.uuidString))
            }
            if let training {
                let foreground = UIApplication.shared.applicationState == .active
                for event in WristCoach.events(from: before, to: state, store: training, foreground: foreground) {
                    coach?.send(event)
                }
            }
            if let end = state.restEnd, state.restGeneration != before.restGeneration || before.restEnd == nil {
                rest?.start(workoutID: state.session, deadline: end, heavy: false)
            } else {
                rest?.restore(workoutID: state.session, deadline: state.restEnd)
            }
        } else if state.summary != nil && before.summary == nil {
            rest?.finish()
        }
        finishedResults.watchChanged(from: before, to: state)
        relayHighlights()
        notePhoneWorkout()
    }
}

// MARK: - Health ownership

extension PhoneWatchService: WorkoutHealthOwnership {
    func healthOwner(for session: UUID) -> WorkoutHealthOwner {
        guard let training,
            let (s, rt) = try? training.watchRecord(session, in: ModelContext(container)), let ledger = rt.watch
        else { return .phone }
        if let workout = ledger.healthWorkout {
            return .watch(workout: workout, average: training.watchAverageHeartRate(session))
        }
        // The watch took part and the workout ended a moment ago: its own Health save is on the way.
        if ledger.joined == true, let end = s.endedAt, AppClock.now().timeIntervalSince(end) < 10 * 60 { return .awaitingWatch }
        return .phone
    }
}
