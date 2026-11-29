// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import UserNotifications
import WidgetKit

/// Builds `CourtesyFacts` from the stores and the system (read-only). The host supplies what only it knows: whether
/// anything else is on screen and whether a workout is being opened.
@MainActor struct CourtesyFactsReader {
    let container: ModelContainer
    let training: TrainingStore
    let config: CourtesyConfig
    let whatsNew: WhatsNew
    let version: String
    /// Anything of the shell's own on screen (a cover, the settings page, a reward request waiting).
    let busy: @MainActor () -> Bool
    /// A workout route is opening or the app was just opened to start one.
    let starting: @MainActor () -> Bool
    /// The card catalog (the legendary icon's rule reads it; TASK-014 Part C).
    var catalog: CardCatalog? = nil
    var now: () -> Date = AppClock.now
    var calendar: Calendar = .current

    func gather(_ place: CourtesyPlace, workout: UUID?) async -> CourtesyGathered? {
        let context = ModelContext(container)
        let moment = now()
        let profile = try? context.fetch(FetchDescriptor<UserProfile>()).first
        let sessions = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        let tracked = sessions.filter { $0.endedAt != nil && !$0.isImported }
        // "Finished" is the streak rule's own reading (TASK-010 / TASK-012): a workout ended with "Finish" counts even
        // below 100 %, an abandoned one does not; unwell exits are neither.
        let rows = (try? context.fetch(FetchDescriptor<PlannedWorkout>())) ?? []
        var runtimes: [UUID: TrainingRuntime] = [:]
        for journal in (try? context.fetch(FetchDescriptor<ActiveTrainingJournal>())) ?? [] {
            runtimes[journal.id] = try? JSONDecoder().decode(TrainingRuntime.self, from: journal.payload)
        }
        let counted = Set(tracked.filter {
            $0.outcome != "unwell" && TrainingStore.countsAsStreakDay($0, runtime: runtimes[$0.id], rows: rows)
        }.map(\.id))
        let today = calendar.startOfDay(for: moment)
        // An unwell exit or an abandoned workout today (anything ended today that is not a finished workout).
        let rough = tracked.contains { calendar.isDate($0.startedAt, inSameDayAs: today) && !counted.contains($0.id) }
        let hasRecord = tracked.contains { session in
            (session.entries ?? []).contains { ($0.sets ?? []).contains { $0.isPR && !$0.isWarmup } }
        }

        var facts = CourtesyFacts(now: moment, calendar: calendar)
        facts.place = place
        facts.appVersion = version
        facts.pactSignedAt = profile?.pactSignedAt
        facts.workoutLive = training.active != nil
        facts.startingWorkout = starting()
        facts.inResultFlow = false
        facts.lowSleepDay = training.lowSleep.sleepCheckEnabled && {
            if case .low = training.lowSleep.assessment?.decision { return true }
            return false
        }()
        facts.shieldUp = training.shieldStatus.isUp
        facts.rough = rough
        facts.otherSheetUp = busy()
        facts.finishedWorkouts = counted.count
        facts.hasAppStoreID = config.hasAppStoreID
        let entries = whatsNew
        facts.whatsNewAvailable = { entries.has($0) }
        if place == .resultClosed, let workout {
            facts.happyMoment = happy(workout, sessions: sessions, context: context, today: today)
        }
        facts.watch = CourtesyWatch(rawValue: WatchPresence.current.state.rawValue) ?? .none
        let presence = WatchPresence.current
        facts.watchInstallPromptPending = WatchInstallPrompt.stripPending(WatchInstallMemory.standard.facts(
            paired: presence.isPaired, installed: presence.isWatchAppInstalled, now: facts.now))
        // TASK-014 Part C: an earned icon nobody has seen yet (the first look ever only records what is earned).
        facts.iconUnlockDue = AppIconUnlocks.due(AppIconFacts.read(context, catalog: catalog), seen: AppIconSeen())?.rawValue

        // The system's answers (each quick; read only when something could be due, to keep landings cheap).
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        facts.notificationsDeclined = settings.authorizationStatus == .denied
        let health = await HealthAccess.status()
        // Connected, or nothing to offer on this device.
        facts.healthConnected = health == .connected || health == .unavailable
        facts.widgetAdded = await Self.widgetAdded()
        // The facts may have moved while the system answered.
        facts.otherSheetUp = busy()
        facts.workoutLive = training.active != nil
        return CourtesyGathered(facts: facts, hasRecord: hasRecord)
    }

    /// The closed result was a happy moment: a record in it, a streak of 7 / 30 / 100 reached today with it, or the
    /// perfect-month pack it earned. (A three-star card is noted by the result flow itself.)
    private func happy(_ id: UUID, sessions: [WorkoutSession], context: ModelContext, today: Date) -> Bool {
        guard let session = sessions.first(where: { $0.id == id }) else { return false }
        if (session.entries ?? []).contains(where: { ($0.sets ?? []).contains { $0.isPR && !$0.isWarmup } }) { return true }
        let attendance = PackReason.attendance.rawValue
        let month = (try? context.fetchCount(FetchDescriptor<CardPack>(
            predicate: #Predicate { $0.workoutID == id && $0.source == attendance }))) ?? 0
        if month > 0 { return true }
        let streak = (try? context.fetch(FetchDescriptor<StreakState>()).first?.currentDays) ?? 0
        return CourtesyRules.streakMoments.contains(streak) && calendar.isDate(session.startedAt, inSameDayAs: today)
    }

    /// Any BARKBELL widget on the home or lock screen.
    static func widgetAdded() async -> Bool {
        await withCheckedContinuation { done in
            WidgetCenter.shared.getCurrentConfigurations { result in
                done.resume(returning: ((try? result.get()) ?? []).isEmpty == false)
            }
        }
    }
}

extension WatchPresence {
    /// The presence the screens read: the live watch link, or a fixed one. DEBUG launches can fix the state with
    /// `-ui-watch none|available|installed|connected|following` (screenshots, UI tests).
    static var current: WatchPresence {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-ui-watch"), args.indices.contains(i + 1),
           let state = State(rawValue: args[i + 1]) {
            return fixedForLaunch(state)
        }
        #endif
        return PhoneWatchService.shared?.presence ?? noWatch
    }
    private static let noWatch = WatchPresence.fixture(.none)
    #if DEBUG
    private static var fixed: [State: WatchPresence] = [:]
    private static func fixedForLaunch(_ state: State) -> WatchPresence {
        if let known = fixed[state] { return known }
        let made = WatchPresence.fixture(state)
        fixed[state] = made
        return made
    }
    #endif
}
