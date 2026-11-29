// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

// TASK-017 (`docs/02` §5.40, §5.41): every polite, non-essential interruption — what's new, an icon unlock, a
// milestone, the rating ask, a one-time hint — goes through one arbiter. This file is the pure part: the persisted
// state, today's facts, and the rules that pick at most one moment. `CourtesyQueue` owns the state and the screens.

/// The kinds of courtesy moments, highest priority first.
enum CourtesyKind: Int, Codable, CaseIterable, Comparable {
    case whatsNew, iconUnlock, milestone, rating, hint
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    /// Kinds that may appear right after a result flow closes (the "happy moment" kinds).
    var happy: Bool { self == .iconUnlock || self == .milestone || self == .rating }
}

/// The milestones worth a second of attention, each shown once ever.
enum CourtesyMilestone: String, Codable, CaseIterable {
    case firstWorkout, workouts10, workouts50, workouts100, firstRecord, firstThreeStar, pactYear

    /// The finished-workout count that reaches this milestone (nil for the others).
    var workoutCount: Int? {
        switch self {
        case .firstWorkout: 1
        case .workouts10: 10
        case .workouts50: 50
        case .workouts100: 100
        default: nil
        }
    }
}

/// The one-time hints for things people will not find by themselves, in the order they win a tie.
enum CourtesyHint: String, Codable, CaseIterable {
    // DECISION: among hints the watch comes first (its window is the first workouts), then Health (first offered
    // after the first workout), the widget, notifications, then the lock screen.
    case watch, health, widget, notifications, lockScreen
}

/// Where the user is when the arbiter is asked.
enum CourtesyPlace: Equatable {
    /// The Train tab appeared with nothing else on screen.
    case trainLanding
    /// A result flow (or a pack opening reached from it) has just been closed.
    case resultClosed
}

/// What the arbiter picked.
enum CourtesyMoment: Equatable, Identifiable {
    case whatsNew(version: String)
    case iconUnlock(String)
    case milestone(CourtesyMilestone)
    case rating
    case hint(CourtesyHint)

    var kind: CourtesyKind {
        switch self {
        case .whatsNew: .whatsNew
        case .iconUnlock: .iconUnlock
        case .milestone: .milestone
        case .rating: .rating
        case .hint: .hint
        }
    }
    var id: String {
        switch self {
        case .whatsNew(let v): "whatsNew." + v
        case .iconUnlock(let i): "iconUnlock." + i
        case .milestone(let m): "milestone." + m.rawValue
        case .rating: "rating"
        case .hint(let h): "hint." + h.rawValue
        }
    }
}

/// The Apple Watch facts the hints read (`WatchPresence.State` without the observable).
enum CourtesyWatch: String, Codable { case none, available, installed, connected, following }

/// Everything the arbiter remembers. Stored as one JSON value in the app's defaults (not synced, not in backups);
/// "Delete my data" removes the whole defaults domain and with it this state.
struct CourtesyState: Codable, Equatable {
    struct Rating: Codable, Equatable {
        /// The user tapped "Rate BARKBELL": never ask again.
        var rateTapped = false
        var notNowCount = 0
        var lastNotNowAt: Date?
        /// The app version and the finished-workout count at the last "Not now".
        var notNowVersion: String?
        var notNowWorkouts: Int?
        /// Every version the card was shown in, and every time it was shown.
        var askedVersions: [String] = []
        var askedAt: [Date] = []
    }
    /// The app launch counter (cold start or back from the background).
    var launches = 0
    /// The day and the launch of the last moment shown.
    var lastShownDay: Date?
    var lastShownLaunch: Int?
    /// The version seen at the last launch; nil until the first launch after install (or after a wipe).
    var lastSeenVersion: String?
    /// An update was installed: the version whose "what's new" waits to be shown.
    var whatsNewDue: String?
    var whatsNewShown: [String] = []
    var rating = Rating()
    /// Milestones reached but not shown yet (they wait for a day with room), and those already shown.
    var milestonesPending: [CourtesyMilestone] = []
    var milestonesShown: [CourtesyMilestone] = []
    var hintsShown: [CourtesyHint] = []
    /// The finished-workout count and whether a record existed when last observed (nil before the first look).
    struct Baseline: Codable, Equatable { var workouts: Int; var record: Bool }
    var baseline: Baseline?
    var threeStarSeen = false
}

/// Today's facts, gathered by the host when the arbiter is asked. Defaults are the quiet answers.
struct CourtesyFacts {
    /// TASK-016 (logging from the lock screen) is in the build since the `ios-foundation` merge: the hint is on.
    static let lockScreenLoggingAvailable = true

    var now: Date
    var calendar: Calendar = .current
    var place: CourtesyPlace = .trainLanding
    var appVersion: String = "1.0"

    // Blocks
    /// A profile exists and the pact was signed (nil while onboarding).
    var pactSignedAt: Date?
    var workoutLive = false
    /// The start flow is under way (a workout route is opening, or the app was opened to start one).
    var startingWorkout = false
    /// A result, its beats or a pack opening is on screen.
    var inResultFlow = false
    var lowSleepDay = false
    var shieldUp = false
    /// An unwell exit or an abandoned workout today.
    var rough = false
    /// Another sheet, cover, care moment or prompt is on screen.
    var otherSheetUp = false

    // Facts
    /// Finished workouts (tracked, not imported; completed or saved, not abandoned or unwell).
    var finishedWorkouts = 0
    /// The result just closed (or today) was a happy moment: a record, a three-star card, a streak of 7 / 30 / 100
    /// reached today, a perfect month.
    var happyMoment = false
    /// `BARKBELL_APP_STORE_ID` is set (otherwise the rating ask and the store links are hidden).
    var hasAppStoreID = false
    /// `WhatsNew.json` has lines for this version.
    var whatsNewAvailable: (String) -> Bool = { _ in false }
    /// An icon unlock waiting to be celebrated (TASK-014 Part C): an `AppIconChoice` raw value, from `AppIconUnlocks`.
    var iconUnlockDue: String?
    var widgetAdded = false
    var healthConnected = false
    var notificationsDeclined = false
    var watch: CourtesyWatch = .none
    /// b20 part B: the home's own watch-install strip (or its balloon) is showing or still can show
    /// (`WatchInstallPrompt.stripPending`): the watch hint stays away so the user never gets two prompts about it.
    var watchInstallPromptPending = false
    var lockScreenLoggingAvailable = CourtesyFacts.lockScreenLoggingAvailable
}

/// Why nothing was picked (for tests and the debug log).
enum CourtesyBlock: Equatable {
    case alreadyToday, previousLaunch, onboarding, workout, starting, resultFlow, lowSleep, shield, rough, otherSheet
}

/// The pure rules: state + today's facts → at most one moment.
enum CourtesyRules {
    static let quietDaysAfterOnboarding = 3
    static let ratingMinWorkouts = 8
    static let ratingMinDays = 14
    static let ratingBackoffDays = 90
    static let ratingBackoffWorkouts = 20
    static let ratingMaxNotNow = 3
    static let ratingMaxPerYear = 3
    static let streakMoments: Set<Int> = [7, 30, 100]

    // MARK: Decide

    /// The moment to show now, or nil.
    static func decide(_ state: CourtesyState, _ facts: CourtesyFacts) -> CourtesyMoment? {
        guard block(state, facts) == nil else { return nil }
        return due(state, facts).first
    }

    /// The first reason nothing may be shown now, or nil.
    static func block(_ state: CourtesyState, _ f: CourtesyFacts) -> CourtesyBlock? {
        let cal = f.calendar
        if let last = state.lastShownDay, cal.isDate(last, inSameDayAs: f.now) { return .alreadyToday }
        if let launch = state.lastShownLaunch, launch == state.launches - 1 { return .previousLaunch }
        guard let pact = f.pactSignedAt else { return .onboarding }
        if days(from: pact, to: f.now, cal) < quietDaysAfterOnboarding { return .onboarding }
        if f.workoutLive { return .workout }
        if f.startingWorkout { return .starting }
        if f.inResultFlow { return .resultFlow }
        if f.lowSleepDay { return .lowSleep }
        if f.shieldUp { return .shield }
        if f.rough { return .rough }
        if f.otherSheetUp { return .otherSheet }
        return nil
    }

    /// Every moment due now, highest priority first (blocks aside). Only the first is shown; the others wait.
    static func due(_ state: CourtesyState, _ f: CourtesyFacts) -> [CourtesyMoment] {
        var result: [CourtesyMoment] = []
        if let version = state.whatsNewDue, !state.whatsNewShown.contains(version), f.whatsNewAvailable(version) {
            result.append(.whatsNew(version: version))
        }
        if let icon = f.iconUnlockDue { result.append(.iconUnlock(icon)) }
        result += milestones(state, f).map { .milestone($0) }
        if ratingDue(state, f) { result.append(.rating) }
        result += hints(state, f).map { .hint($0) }
        return result.filter { f.place == .trainLanding || $0.kind.happy }
            .filter { $0.kind != .rating || f.place == .resultClosed }
            .sorted { $0.kind < $1.kind }
    }

    /// Milestones waiting, in the order they were reached; the pact's first anniversary joins from that day on.
    static func milestones(_ state: CourtesyState, _ f: CourtesyFacts) -> [CourtesyMilestone] {
        var list = state.milestonesPending.filter { !state.milestonesShown.contains($0) }
        if let pact = f.pactSignedAt, let year = f.calendar.date(byAdding: .year, value: 1, to: pact),
           f.calendar.startOfDay(for: f.now) >= f.calendar.startOfDay(for: year),
           !state.milestonesShown.contains(.pactYear), !list.contains(.pactYear) {
            list.append(.pactYear)
        }
        return list
    }

    /// Part B: only at a happy moment, earned first, backed off after "Not now", never after "Rate".
    static func ratingDue(_ state: CourtesyState, _ f: CourtesyFacts) -> Bool {
        let r = state.rating
        guard f.hasAppStoreID, !r.rateTapped, r.notNowCount < ratingMaxNotNow, f.happyMoment else { return false }
        guard f.finishedWorkouts >= ratingMinWorkouts, let pact = f.pactSignedAt,
              days(from: pact, to: f.now, f.calendar) >= ratingMinDays else { return false }
        guard !r.askedVersions.contains(f.appVersion) else { return false }
        let yearAgo = f.calendar.date(byAdding: .day, value: -365, to: f.now) ?? f.now
        guard r.askedAt.filter({ $0 > yearAgo }).count < ratingMaxPerYear else { return false }
        if let declined = r.lastNotNowAt {
            // DECISION: "90 days and a new version or 20 more workouts, whichever is later" = at least 90 days, and
            // then either a newer version or 20 more finished workouts than at the last "Not now".
            guard days(from: declined, to: f.now, f.calendar) >= ratingBackoffDays else { return false }
            let newVersion = r.notNowVersion.map { $0 != f.appVersion } ?? true
            let more = f.finishedWorkouts >= (r.notNowWorkouts ?? 0) + ratingBackoffWorkouts
            guard newVersion || more else { return false }
        }
        return true
    }

    /// Part F: hints not shown before whose condition is not already met.
    static func hints(_ state: CourtesyState, _ f: CourtesyFacts) -> [CourtesyHint] {
        CourtesyHint.allCases.filter { hint in
            guard !state.hintsShown.contains(hint) else { return false }
            switch hint {
            case .watch: return f.watch == .available && f.finishedWorkouts >= 1 && !f.watchInstallPromptPending
            case .health: return !f.healthConnected && f.finishedWorkouts >= 1
            case .widget: return !f.widgetAdded && f.finishedWorkouts >= 2
            case .notifications: return f.notificationsDeclined && f.finishedWorkouts >= 3
            case .lockScreen: return f.lockScreenLoggingAvailable && f.finishedWorkouts >= 3
            }
        }
    }

    // MARK: Record

    /// A new launch (cold start or back from the background) of `version`. The first launch after install (no version
    /// remembered) never shows "what's new"; a changed version queues its card.
    static func launched(_ state: inout CourtesyState, version: String) {
        state.launches += 1
        if let seen = state.lastSeenVersion, seen != version { state.whatsNewDue = version }
        state.lastSeenVersion = version
    }

    /// The counts the milestones read, as last seen. The first observation only sets the baseline, so nobody who
    /// updates with 60 workouts behind them is congratulated on their first.
    static func observe(_ state: inout CourtesyState, finishedWorkouts: Int, hasRecord: Bool) {
        guard let base = state.baseline else {
            state.baseline = .init(workouts: finishedWorkouts, record: hasRecord)
            return
        }
        if finishedWorkouts > base.workouts {
            for m in CourtesyMilestone.allCases {
                if let n = m.workoutCount, n > base.workouts, n <= finishedWorkouts { queue(&state, m) }
            }
        }
        if hasRecord && !base.record { queue(&state, .firstRecord) }
        state.baseline = .init(workouts: max(base.workouts, finishedWorkouts), record: base.record || hasRecord)
    }

    /// A card reached three stars in a pack just opened.
    // DECISION: the first three-star card is the first one seen by this version (the arbiter keeps no card history).
    static func threeStarReached(_ state: inout CourtesyState) {
        if !state.threeStarSeen { queue(&state, .firstThreeStar) }
        state.threeStarSeen = true
    }

    private static func queue(_ state: inout CourtesyState, _ m: CourtesyMilestone) {
        if !state.milestonesShown.contains(m) && !state.milestonesPending.contains(m) { state.milestonesPending.append(m) }
    }

    /// The moment was put on screen: it counts for the day and the launch, and is not shown again where its rule
    /// says once.
    static func shown(_ state: inout CourtesyState, _ moment: CourtesyMoment, _ f: CourtesyFacts) {
        state.lastShownDay = f.now
        state.lastShownLaunch = state.launches
        switch moment {
        case .whatsNew(let v):
            state.whatsNewShown.append(v)
            if state.whatsNewDue == v { state.whatsNewDue = nil }
        case .iconUnlock: break
        case .milestone(let m):
            state.milestonesPending.removeAll { $0 == m }
            if !state.milestonesShown.contains(m) { state.milestonesShown.append(m) }
        case .rating:
            state.rating.askedVersions.append(f.appVersion)
            state.rating.askedAt.append(f.now)
        case .hint(let h):
            if !state.hintsShown.contains(h) { state.hintsShown.append(h) }
        }
    }

    /// "Rate BARKBELL" was tapped: never again. (iOS does not say whether a review was written; this is the signal.)
    static func rateTapped(_ state: inout CourtesyState) { state.rating.rateTapped = true }

    /// "Not now" on the rating card.
    static func notNow(_ state: inout CourtesyState, _ f: CourtesyFacts) {
        state.rating.notNowCount += 1
        state.rating.lastNotNowAt = f.now
        state.rating.notNowVersion = f.appVersion
        state.rating.notNowWorkouts = f.finishedWorkouts
    }

    /// Whole days between two moments by the calendar (start of day to start of day).
    static func days(from a: Date, to b: Date, _ cal: Calendar) -> Int {
        cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: b)).day ?? 0
    }
}
