// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

/// The one place every polite interruption goes through (TASK-017 Part A). Nothing courtesy-shaped presents itself:
/// the host asks the queue at the two allowed places (the Train tab landing, a result flow just closed), the queue
/// gathers today's facts, asks `CourtesyRules`, and puts at most one moment in `current`, which `CourtesyHost` draws.
///
/// State lives in the app's defaults under `stateKey` (not synced, not in backups); "Delete my data" removes the
/// whole defaults domain (`DataWipe`), and `reload()` reads the empty state back.
@MainActor @Observable final class CourtesyQueue {
    static let stateKey = "courtesy.state"

    /// The moment on screen (nil when none).
    private(set) var current: CourtesyMoment?
    private(set) var state: CourtesyState

    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let config: CourtesyConfig
    @ObservationIgnored let whatsNew: WhatsNew
    @ObservationIgnored let version: String
    /// Builds today's facts for a place (set by the host once the stores exist).
    @ObservationIgnored var gather: (@MainActor (CourtesyPlace, _ workout: UUID?) async -> CourtesyGathered?)?
    /// The facts the current moment was picked with (its responses are recorded against them).
    @ObservationIgnored private var shownFacts: CourtesyFacts?
    /// A card reached three stars in the result flow on screen: a happy moment for its close.
    @ObservationIgnored private var threeStarInFlow = false
    @ObservationIgnored private var asking = false
    /// Off in UI-test launches unless they ask for it (`-courtesy-on`), so no journey test meets a stray moment.
    @ObservationIgnored var enabled = true

    init(defaults: UserDefaults = .standard, config: CourtesyConfig = .bundled, whatsNew: WhatsNew = .bundled,
         version: String = CourtesyConfig.appVersion) {
        self.defaults = defaults
        self.config = config
        self.whatsNew = whatsNew
        self.version = version
        state = Self.load(defaults)
    }

    static func load(_ defaults: UserDefaults) -> CourtesyState {
        guard let data = defaults.data(forKey: stateKey),
              let state = try? JSONDecoder().decode(CourtesyState.self, from: data) else { return CourtesyState() }
        return state
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: Self.stateKey) }
    }

    /// Replace the whole state (tests and fixtures).
    func replaceState(_ new: CourtesyState) {
        state = new
        save()
    }

    /// Read the stored state again (after "Delete my data" removed it).
    func reload() {
        state = Self.load(defaults)
        current = nil
    }

    // MARK: Events

    /// A launch: cold start, or back from the background.
    func launched() {
        CourtesyRules.launched(&state, version: version)
        save()
    }

    /// The result flow showed a card reaching three stars.
    func noteThreeStar() {
        threeStarInFlow = true
        CourtesyRules.threeStarReached(&state)
        save()
    }

    /// The Train tab appeared; `busy` is anything of its own on screen (a sheet, the shield or low-sleep moment).
    func trainLanded(busy: Bool) {
        guard !busy else { return }
        Task { await ask(.trainLanding, workout: nil) }
    }

    /// A result flow was closed (`workout` is its workout, nil for the starter gift or waiting packs).
    func resultClosed(workout: UUID?) {
        let star = threeStarInFlow
        threeStarInFlow = false
        guard let workout else { return }
        Task { await ask(.resultClosed, workout: workout, threeStar: star) }
    }

    /// Gather the facts, decide, and present at most one moment.
    func ask(_ place: CourtesyPlace, workout: UUID?, threeStar: Bool = false) async {
        guard enabled, current == nil, !asking, let gather else { return }
        asking = true
        defer { asking = false }
        guard let gathered = await gather(place, workout) else { return }
        var facts = gathered.facts
        if threeStar { facts.happyMoment = true }
        CourtesyRules.observe(&state, finishedWorkouts: facts.finishedWorkouts, hasRecord: gathered.hasRecord)
        save()
        guard current == nil, let moment = CourtesyRules.decide(state, facts) else { return }
        present(moment, facts)
    }

    /// Put a moment on screen and count it.
    func present(_ moment: CourtesyMoment, _ facts: CourtesyFacts) {
        CourtesyRules.shown(&state, moment, facts)
        // TASK-014 Part C: an icon is celebrated once ever — shown here counts as seen (the Settings sticker too).
        if case .iconUnlock(let name) = moment, let icon = AppIconChoice(rawValue: name) {
            AppIconSeen(defaults: defaults).markSeen([icon])
        }
        shownFacts = facts
        current = moment
        save()
    }

    // MARK: Responses

    /// "Rate BARKBELL": never ask again (the host opens the review page).
    func rate() {
        CourtesyRules.rateTapped(&state)
        close()
    }

    /// "Not now" on the rating card.
    func notNow() {
        if let facts = shownFacts { CourtesyRules.notNow(&state, facts) }
        close()
    }

    /// Any other way out ("Got it", "Nice", "Later", the key that goes there).
    func close() {
        current = nil
        shownFacts = nil
        save()
    }

    // MARK: Display helpers

    /// The "what's new" lines of a version in the language.
    func whatsNewLines(_ version: String, spanish: Bool) -> [String] { whatsNew.lines(for: version, spanish: spanish) }
}

/// What the host gathered for one ask: the facts, and whether any personal record exists yet (for the milestone).
struct CourtesyGathered {
    var facts: CourtesyFacts
    var hasRecord: Bool
}

extension CourtesyQueue {
    /// The app's queue. DEBUG launches with `-shell-testing` (UI tests, screenshots) keep it off unless `-courtesy-on`
    /// is passed; `-courtesy-reset` starts from an empty state.
    static func forLaunch() -> CourtesyQueue {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-courtesy-reset") { UserDefaults.standard.removeObject(forKey: stateKey) }
        let queue = CourtesyQueue()
        queue.enabled = !args.contains("-shell-testing") || args.contains("-courtesy-on")
        return queue
        #else
        return CourtesyQueue()
        #endif
    }

    /// The clock the facts are read with: now, or in DEBUG the fixed `-courtesy-now <ISO 8601>` of a UI test.
    static var clock: () -> Date {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-courtesy-now"), args.indices.contains(i + 1),
           let fixed = ISO8601DateFormatter().date(from: args[i + 1]) {
            return { fixed }
        }
        #endif
        // The app's clock (real time, except under the admin build's clock offset).
        return { AppClock.now() }
    }
}
