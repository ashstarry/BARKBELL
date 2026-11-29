// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import Observation
import os
import SwiftData

/// Private iCloud sync (TASK-018, `docs/02` §5.42): a new phone with the same Apple ID opens on the user's gym.
///
/// SwiftData mirrors the gym store into the user's private CloudKit database when the build carries a container
/// (`BARKBELL_ICLOUD_CONTAINER`); this service does what mirroring does not:
/// - **First launch on a new phone**: no gym on the device, an iCloud account, a configured build → the shell waits
///   on the splash ("Looking for your gym…") until the first import ends or 8 seconds pass. Found → a welcome-back
///   beat in the coach's voice, then the Train tab; not found → onboarding as today.
/// - **After every import** (and at launch): `GymMerge` makes the store hold one gym again, then the stores are
///   refreshed and the day ledger recomputed. A gym that arrives late takes over with one coach line, never a question.
/// - **Status** for Settings › Data; the **cloud delete** of "Delete my data"; which live workouts belong to this
///   device (`LiveWorkoutClaims`).
///
/// In a build without a container, in unit-test hosts, UI tests and screenshot fixtures the service is inert:
/// `ready` from the start, nothing merged, the plain local status line (`testLocalBuildHasNoCloudAndBehavesAsToday`).
@Observable @MainActor final class CloudSync {
    enum Mode: Equatable {
        /// No container in this build (or a test host): everything stays on this iPhone, exactly as before.
        case local
        /// Mirroring into this private CloudKit container.
        case cloud(String)
    }

    /// What CloudKit says about the user's account for this app.
    enum Account: Equatable { case unknown, available, signedOut, appOff, unavailable }

    /// The Settings › Data line.
    enum Status: Equatable {
        case localOnly, upToDate, syncing, appOff, signedOut

        /// Key of the short value ("iCloud: up to date") in the string catalogue.
        var valueKey: String {
            switch self {
            case .localOnly, .appOff, .signedOut: return "settings.data.where.value"
            case .upToDate: return "cloud.status.up_to_date"
            case .syncing: return "cloud.status.syncing"
            }
        }

        /// Key of the sentence under it.
        var noteKey: String {
            switch self {
            case .localOnly: return "settings.data.where.note"
            case .upToDate, .syncing: return "cloud.status.note"
            case .appOff: return "cloud.status.app_off"
            case .signedOut: return "cloud.status.signed_out"
            }
        }
    }

    /// The first-launch search for an existing gym.
    enum Lookup: Equatable { case notNeeded, looking, found, notFound }

    /// One coach line about the gym arriving, shown once over whatever screen is up.
    struct News: Equatable, Identifiable {
        enum Kind: Equatable {
            /// The search found the gym: the welcome-back beat.
            case welcomeBack
            /// The gym arrived after onboarding had started (nothing set up here yet): it simply takes over.
            case arrivedLate
            /// Two gyms met (this device had set one up): they are one now.
            case merged
        }
        let id = UUID()
        let kind: Kind
        let coachID: String
        let languageCode: String

        /// Key of the line in the string catalogue.
        var lineKey: String {
            let coach = ["mack", "roxie", "rocco", "vera"].contains(coachID) ? coachID : "mack"
            switch kind {
            case .welcomeBack: return "cloud.welcome.\(coach)"
            case .arrivedLate, .merged: return "cloud.arrived.\(coach)"
            }
        }
    }

    /// The running instance (set by `launch`), for the hooks that have no environment (the wipe, the store opener).
    private(set) static var shared: CloudSync?

    let mode: Mode
    private(set) var account: Account = .unknown
    private(set) var lookup: Lookup = .notNeeded
    /// The stores may open (the shell and the watch link wait for it).
    private(set) var ready = false
    /// A mirroring event (import or export) is running.
    private(set) var syncing = false
    /// The last event failed (mirroring retries on its own).
    private(set) var lastEventFailed = false
    /// "Delete my data" could not reach iCloud yet: the store runs locally until the cloud delete succeeds.
    private(set) var eraseWaiting = false
    /// Set when the gym arrives; the overlay shows it and clears it.
    var news: News?

    let defaults: UserDefaults
    private let probe: any CloudAccountProbe
    private let eraser: any CloudGymErasing
    let lookupLimit: Duration
    private let sleep: @Sendable (Duration) async -> Void
    private let now: () -> Date
    private let calendar: Calendar
    private let launchedAt: Date
    private var container: ModelContainer?
    private weak var cards: CardStore?
    private weak var training: TrainingStore?
    private var waiters: [() -> Void] = []
    private var lookupTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var events: MirroringEvents?
    private let log = Logger(subsystem: BuildIdentity.bundleID, category: "cloud")

    static let pendingEraseKey = "cloud.pendingErase.v1"
    static let safetyCopiesKey = "cloud.safetyCopies.v1"
    static let claimsMigratedKey = "cloud.liveWorkoutsMigrated.v1"

    init(mode: Mode, defaults: UserDefaults = .standard, probe: (any CloudAccountProbe)? = nil,
         eraser: (any CloudGymErasing)? = nil, lookupLimit: Duration = .seconds(8),
         sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         now: @escaping () -> Date = AppClock.now, calendar: Calendar = .current) {
        self.mode = mode
        self.defaults = defaults
        switch mode {
        case .local:
            self.probe = probe ?? FixedAccount(.unknown)
            self.eraser = eraser ?? FixedEraser(succeeds: true)
        case .cloud(let identifier):
            self.probe = probe ?? CloudKitAccountProbe(containerIdentifier: identifier)
            self.eraser = eraser ?? CloudKitGymEraser(containerIdentifier: identifier)
        }
        self.lookupLimit = lookupLimit
        self.sleep = sleep
        self.now = now
        self.calendar = calendar
        launchedAt = now()
        eraseWaiting = mode != .local && defaults.bool(forKey: Self.pendingEraseKey)
    }

    /// The app's instance: the container from the build setting, inert in test hosts, UI tests and fixtures.
    static func launch() -> CloudSync {
        let service = CloudSync(mode: CloudConfiguration.mode())
        shared = service
        return service
    }

    #if DEBUG
    /// Tests and the `-cloud-fixture` launch make their own and register it here.
    static func install(_ service: CloudSync?) { shared = service }
    #endif

    /// The identifier to open the gym store with: nil in the local build and while a cloud delete is pending (so
    /// nothing is imported before the old gym is gone from iCloud).
    var storeContainerIdentifier: String? {
        guard case .cloud(let identifier) = mode, !eraseWaiting else { return nil }
        return identifier
    }

    var isCloudBuild: Bool { mode != .local }

    /// The Settings › Data line.
    var status: Status {
        guard isCloudBuild else { return .localOnly }
        switch account {
        case .signedOut: return .signedOut
        case .appOff: return .appOff
        case .available:
            return syncing || lastEventFailed || eraseWaiting || lookup == .looking || !seenEvent ? .syncing : .upToDate
        case .unknown, .unavailable: return .syncing
        }
    }
    private var seenEvent = false

    // MARK: - Launch

    /// Once, right after the store opened. Local build: ready at once and nothing else.
    func start(container: ModelContainer) {
        self.container = container
        guard isCloudBuild else { markReady(); return }
        LiveWorkoutClaims.enforced = true
        claimRunningWorkoutsOnce()
        observe()
        mergeNow(reason: "launch")
        refreshAccount()
        if eraseWaiting { retryErase() }
        let hasGym = (try? ModelContext(container).fetchCount(FetchDescriptor<UserProfile>())) ?? 0 > 0
        lastSeenProfile = try? ModelContext(container).fetch(FetchDescriptor<UserProfile>()).first?.id
        guard !hasGym, !eraseWaiting else { markReady(); return }
        lookup = .looking
        lookupTask = Task { [weak self] in
            guard let self else { return }
            await self.waitForAccount()
            guard self.lookup == .looking else { return }
            guard self.account == .available else { self.finishLookup(found: false); return }
            await self.sleep(self.lookupLimit)
            if self.lookup == .looking { self.finishLookup(found: self.hasProfile) }
        }
    }

    /// Run `body` once the stores may open (at once when they may already).
    func whenReady(_ body: @escaping () -> Void) {
        if ready { body() } else { waiters.append(body) }
    }

    /// Suspends until the stores may open.
    func untilReady() async {
        if ready { return }
        await withCheckedContinuation { continuation in whenReady { continuation.resume() } }
    }

    /// The shell's stores, refreshed after every merge.
    func attach(cards: CardStore, training: TrainingStore) {
        self.cards = cards
        self.training = training
    }

    private func markReady() {
        guard !ready else { return }
        ready = true
        let pending = waiters
        waiters = []
        for body in pending { body() }
    }

    private var hasProfile: Bool {
        guard let container else { return false }
        return ((try? ModelContext(container).fetchCount(FetchDescriptor<UserProfile>())) ?? 0) > 0
    }

    private func finishLookup(found: Bool) {
        guard lookup == .looking else { return }
        lookupTask?.cancel()
        lookup = found ? .found : .notFound
        if found, let profile = currentProfile {
            arrived(profile)
            news = News(kind: .welcomeBack, coachID: profile.coachID, languageCode: profile.languageCode)
        }
        markReady()
    }

    private var currentProfile: UserProfile? {
        guard let container else { return nil }
        return try? ModelContext(container).fetch(FetchDescriptor<UserProfile>()).first
    }

    /// The gym came from iCloud: no onboarding leftovers, no starter gift (it was given on the first phone).
    private func arrived(_ profile: UserProfile) {
        try? SetupDraft.clear()
        defaults.set(false, forKey: "training.starterPending")
        lastSeenProfile = profile.id
    }

    // MARK: - Account

    private var accountTask: Task<Void, Never>?
    private var accountKnown = false

    func refreshAccount() {
        accountTask?.cancel()
        accountTask = Task { [weak self] in
            guard let self else { return }
            let value = await self.probe.status()
            self.account = value
            self.accountKnown = true
            if value == .available, self.eraseWaiting { self.retryErase() }
        }
    }

    private func waitForAccount() async {
        while !accountKnown && !Task.isCancelled { await accountTask?.value }
    }

    // MARK: - Mirroring events

    private func observe() {
        events = MirroringEvents { [weak self] event in self?.handle(event) }
        observers.append(NotificationCenter.default.addObserver(forName: BarkbellBackup.didRestore, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.claimRunningWorkouts() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: CloudKitAccountProbe.changed, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.refreshAccount() }
        })
    }

    /// One mirroring event (from SwiftData's container, or the simulator in tests and fixtures).
    func handle(_ event: MirroringEvent) {
        seenEvent = true
        syncing = !event.finished
        guard event.finished else { return }
        lastEventFailed = !event.succeeded
        if event.kind == .importing { importFinished(succeeded: event.succeeded) }
    }

    /// An import ended: resolve the first-launch search, make the store one gym, refresh the stores.
    func importFinished(succeeded: Bool) {
        let looking = lookup == .looking
        mergeNow(reason: "import")
        if looking { finishLookup(found: hasProfile) }
    }

    private var lastSeenProfile: UUID?

    /// `GymMerge` on the store, its safety copies kept a week, then the stores and the day ledger recomputed.
    func mergeNow(reason: String) {
        guard let container, isCloudBuild, !eraseWaiting else { return }
        do {
            let report = try GymMerge.run(in: container, now: now(), calendar: calendar)
            keepSafetyCopies(report.safetyCopies)
            let remaining = try GymMerge.restoreMissing(storedSafetyCopies(), in: container)
            storeSafetyCopies(remaining)
            if report.changed { log.notice("gym merge (\(reason, privacy: .public)): \(report.removedDuplicates) duplicates, merged \(report.mergedGyms)") }
            claimRunningWorkoutsOnce()
            LiveWorkoutClaims.prune(running: runningWorkouts())
            try? training?.refresh()
            try? training?.refreshDay()
            try? cards?.refresh()
            guard reason != "launch", lookup != .looking, let profile = currentProfile else {
                if reason == "launch" { lastSeenProfile = currentProfile?.id }
                return
            }
            if report.mergedGyms {
                news = News(kind: .merged, coachID: profile.coachID, languageCode: profile.languageCode)
            } else if lastSeenProfile == nil, (profile.pactSignedAt ?? now()) < launchedAt {
                // Onboarding was on screen (no gym here) and a gym set up before this launch came in.
                arrived(profile)
                news = News(kind: .arrivedLate, coachID: profile.coachID, languageCode: profile.languageCode)
            }
            lastSeenProfile = profile.id
        } catch {
            log.error("gym merge failed: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: - Safety copies (identical duplicates; see GymMergeReport)

    private struct StoredCopy: Codable { var savedAt: Date; var data: Data }

    private func storedSafetyCopies() -> [Data] {
        storedCopies().map(\.data)
    }

    private func storedCopies() -> [StoredCopy] {
        guard let data = defaults.data(forKey: Self.safetyCopiesKey),
              let copies = try? JSONDecoder().decode([StoredCopy].self, from: data) else { return [] }
        let week = now().addingTimeInterval(-7 * 86_400)
        return copies.filter { $0.savedAt > week }
    }

    private func keepSafetyCopies(_ copies: [Data]) {
        guard !copies.isEmpty else { return }
        let all = storedCopies() + copies.map { StoredCopy(savedAt: now(), data: $0) }
        defaults.set(try? JSONEncoder().encode(all), forKey: Self.safetyCopiesKey)
    }

    private func storeSafetyCopies(_ remaining: [Data]) {
        let kept = storedCopies().filter { remaining.contains($0.data) }
        if kept.isEmpty { defaults.removeObject(forKey: Self.safetyCopiesKey) }
        else { defaults.set(try? JSONEncoder().encode(kept), forKey: Self.safetyCopiesKey) }
    }

    // MARK: - Live workouts

    private func runningWorkouts() -> Set<UUID> {
        guard let container else { return [] }
        let rows = (try? ModelContext(container).fetch(FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.endedAt == nil && $0.outcome == "active" }))) ?? []
        return Set(rows.map(\.id))
    }

    /// The first launch of a cloud build: a workout already running here was started here.
    private func claimRunningWorkoutsOnce() {
        guard !defaults.bool(forKey: Self.claimsMigratedKey) else { return }
        claimRunningWorkouts()
        defaults.set(true, forKey: Self.claimsMigratedKey)
    }

    /// After a JSON restore: a running workout in the backup is this device's to resume.
    private func claimRunningWorkouts() {
        for id in runningWorkouts() { LiveWorkoutClaims.claim(id) }
    }

    // MARK: - Delete my data

    /// After the local wipe: delete the gym from iCloud too. On failure the store runs locally from the next launch
    /// until a retry succeeds (before anything is imported).
    func eraseCloudGym() async {
        guard isCloudBuild else { return }
        defaults.set(true, forKey: Self.pendingEraseKey)
        lastSeenProfile = nil
        if await eraser.erase() {
            defaults.removeObject(forKey: Self.pendingEraseKey)
        } else {
            eraseWaiting = true
            log.notice("cloud delete waits for iCloud")
        }
    }

    private var eraseTask: Task<Void, Never>?

    private func retryErase() {
        guard eraseTask == nil else { return }
        eraseTask = Task { [weak self] in
            guard let self else { return }
            let done = await self.eraser.erase()
            self.eraseTask = nil
            if done {
                self.defaults.removeObject(forKey: Self.pendingEraseKey)
                // Mirroring starts with the next launch (the store is open without it now).
                self.log.notice("cloud delete done; sync resumes at next launch")
            }
        }
    }
}
