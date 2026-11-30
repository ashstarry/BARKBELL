// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import Observation
import SwiftData

// Founder 2026-11-29 (`docs/02` §5, "评分请求"): the App Store rating is asked with Apple's own prompt only
// (`requestReview`), never with a card of our own, never for "5 stars", never for a reward, never in a coach line.
// It is asked at a high moment of a workout properly finished, after its result flow has closed and the app has
// sat on its home for about a second. At most once per app version; Apple itself shows it at most three times a
// year and may show nothing. This replaces the TASK-017 rating card (§5.40), which asked first in the coach's voice.

/// What the rule reads about the workout whose result was just closed.
struct ReviewRequestFacts: Equatable {
    /// Properly finished tracked workouts so far, this one included (imported history never counts).
    var finishedWorkouts = 0
    /// This workout set a personal record (`SetEntry.isPR` on a working set).
    var personalRecord = false
    /// The result flow pulled a foil (holo) card.
    var foilPulled = false
    /// This workout was properly finished (the whole plan done), not ended early, abandoned, unwell or auto-saved.
    var finishedProperly = false
    /// A Rest Shield is up today.
    var shieldDay = false
    /// The workout came from an imported history (a back-filled one will count the same once that exists).
    var imported = false
    /// The app's marketing version (`CFBundleShortVersionString`).
    var appVersion = "1.0"
    /// The version the prompt was last requested in (nil: never).
    var lastRequestedVersion: String?
}

/// The pure decision: ask Apple for its rating prompt now, or not.
enum ReviewRequestRule {
    /// From the user's second finished workout on (founder: the second, not the third).
    static let minimumWorkouts = 2

    static func shouldRequest(_ f: ReviewRequestFacts) -> Bool {
        guard f.finishedProperly, !f.shieldDay, !f.imported else { return false }
        guard f.lastRequestedVersion != f.appVersion else { return false }
        return f.finishedWorkouts >= minimumWorkouts || f.personalRecord || f.foilPulled
    }
}

/// Carries a due request from the result's close to the moment the shell may ask (`ShellRoot`): the reward flow
/// notes a foil pull, the shell reports the close, and once the home has been quiet for a second it takes the
/// request, which records the version so this version never asks again.
@MainActor @Observable final class ReviewPrompt {
    static let versionKey = "review.lastRequestedVersion"

    /// A request waits for the home.
    private(set) var pending = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let version: String
    /// Off in UI tests, screen fixtures, screenshot runs, unit-test hosts and the admin flavour.
    @ObservationIgnored let enabled: Bool
    @ObservationIgnored private var foilInFlow = false

    init(defaults: UserDefaults = .standard, version: String = CourtesyConfig.appVersion, enabled: Bool = true) {
        self.defaults = defaults
        self.version = version
        self.enabled = enabled
    }

    /// The app's prompt for this launch.
    static func forLaunch(_ info: ProcessInfo = .processInfo) -> ReviewPrompt {
        ReviewPrompt(enabled: allowed(arguments: info.arguments, environment: info.environment))
    }

    /// Never in a UI test or screenshot run (`-shell-testing`), a screen fixture (`-ui-fixture`), a unit-test host,
    /// or the admin ("cheat") flavour.
    nonisolated static func allowed(arguments: [String], environment: [String: String]) -> Bool {
        #if BARKBELL_ADMIN
        return false
        #else
        if arguments.contains("-shell-testing") { return false }
        #if DEBUG
        // Screen fixtures exist only in DEBUG (and the admin flavour, refused above).
        if arguments.contains(FixtureRouter.flag) { return false }
        #endif
        return environment["XCTestConfigurationFilePath"] == nil
        #endif
    }

    var lastRequestedVersion: String? { defaults.string(forKey: Self.versionKey) }

    /// The result flow on screen pulled a foil card.
    func noteFoil() { foilInFlow = true }

    /// A workout's result flow was closed: decide with what the store says about it.
    func resultClosed(workout: UUID, container: ModelContainer, shieldDay: Bool) {
        let foil = foilInFlow
        foilInFlow = false
        guard enabled else { return }
        var facts = Self.read(workout, in: ModelContext(container))
        facts.foilPulled = foil
        facts.shieldDay = shieldDay
        facts.appVersion = version
        facts.lastRequestedVersion = lastRequestedVersion
        pending = ReviewRequestRule.shouldRequest(facts)
    }

    /// A request that may no longer wait (a workout is starting).
    func drop() { pending = false }

    /// The shell is about to call `requestReview`: true once, and the version is remembered.
    func take() -> Bool {
        guard pending, enabled, lastRequestedVersion != version else {
            pending = false
            return false
        }
        pending = false
        defaults.set(version, forKey: Self.versionKey)
        return true
    }

    /// The store's facts about one closed workout.
    static func read(_ id: UUID, in context: ModelContext) -> ReviewRequestFacts {
        var facts = ReviewRequestFacts()
        let ended = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.endedAt != nil }))) ?? []
        let finished = ended.filter { !$0.isImported && $0.outcome == TrainingExit.completed.rawValue }
        facts.finishedWorkouts = finished.count
        guard let session = ended.first(where: { $0.id == id }) else { return facts }
        facts.imported = session.isImported
        facts.finishedProperly = session.outcome == TrainingExit.completed.rawValue
        facts.personalRecord = (session.entries ?? []).contains { entry in
            (entry.sets ?? []).contains { $0.isPR && !$0.isWarmup && $0.completedAt != nil }
        }
        return facts
    }
}
