// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import Foundation
import SwiftData
import UIKit
import WidgetKit

/// Keeps the widgets' snapshot (`Shared/CoachWidgetSnapshot.swift`) current. It reads the training store through its own
/// context — never writes it — and rewrites the App Group file whenever the app becomes active, a workout starts or
/// ends, anything is saved (plan, coach, tier, language, shield) or the low-sleep choice changes. The widgets are
/// reloaded only when the snapshot actually changed, so logging sets does not spend the widget reload budget.
@MainActor final class WidgetSnapshotWriter {
    private let container: ModelContainer
    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date
    private let url: URL?
    private let reload: () -> Void
    private var last: CoachWidgetSnapshot?
    private var tokens: [NSObjectProtocol] = []
    /// Days of plan written before today (for missed-day counting) and after it (the coming week).
    static let pastDays = 42, futureDays = 7

    init(container: ModelContainer, defaults: UserDefaults = .standard, calendar: Calendar = .current,
         now: @escaping () -> Date = AppClock.now, url: URL? = CoachWidgetSnapshot.sharedURL,
         reload: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() }, observe: Bool = true) {
        self.container = container; self.defaults = defaults; self.calendar = calendar; self.now = now
        self.url = url; self.reload = reload
        guard observe else { return }
        let centre = NotificationCenter.default
        for name in [UIApplication.didBecomeActiveNotification, ModelContext.didSave, .trainingStartedForReminders,
                     .trainingEndedForHealth, .sleepChoiceChanged] {
            tokens.append(centre.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            })
        }
        refresh()
    }

    /// App start: the writer for the real store. UI-test gyms (in-memory, `-shell-testing`) never touch the
    /// widgets; a DEBUG `-widget-fixture` launch writes that fixture instead and starts no writer.
    static func start(container: ModelContainer?, ephemeral: Bool) -> WidgetSnapshotWriter? {
        #if DEBUG
        if writeFixture(arguments: ProcessInfo.processInfo.arguments) { return nil }
        #endif
        guard let container, !ephemeral, !ProcessInfo.processInfo.isFreshGalleryFixture else { return nil }
        return WidgetSnapshotWriter(container: container)
    }

    deinit { for token in tokens { NotificationCenter.default.removeObserver(token) } }

    /// Rebuild the snapshot; write it and reload the widgets if it changed. Returns the snapshot it wrote, if any.
    @discardableResult func refresh() -> CoachWidgetSnapshot? {
        guard let snapshot = try? Self.make(context: ModelContext(container), now: now(), calendar: calendar,
                                            defaults: defaults, pack: LocalCoachState.pack) else { return nil }
        guard snapshot != last else { return nil }
        if last == nil, CoachWidgetSnapshot.read(from: url) == snapshot { last = snapshot; return nil }
        guard snapshot.write(to: url) else { return nil }
        last = snapshot
        reload()
        return snapshot
    }

    /// The snapshot for the store's current contents at `now`.
    static func make(context ctx: ModelContext, now date: Date, calendar: Calendar, defaults: UserDefaults,
                     pack: LinePack?) throws -> CoachWidgetSnapshot {
        guard let profile = try ctx.fetch(FetchDescriptor<UserProfile>()).first else { return .invitation() }
        let spanish = profile.languageCode.hasPrefix("es")
        let locale = TrainingNumber.appLocale(for: profile.languageCode)
        let copy = TrainingCopy(locale: locale)
        let today = calendar.startOfDay(for: date)
        let key = { (day: Date) -> String in WidgetPlanner(.invitation(), calendar: calendar).key(day) }

        var s = CoachWidgetSnapshot(onboarded: true, coach: profile.coachID, tier: profile.tier,
                               language: spanish ? "es" : "en", localeIdentifier: locale.identifier)

        let workouts = try ctx.fetch(FetchDescriptor<WorkoutSession>())
        let finished = workouts.filter { $0.endedAt != nil && $0.outcome != "abandoned" }
        // T: the reminder plan's time (the picked one, else usual start − 30 min, rounded and clamped) + 30 min; 18:00
        // when unknown.
        s.startMinute = min(1439, fireMinute(now: date, starts: finished.map(\.startedAt),
                                             chosen: ReminderChoice.minute(in: .standard), calendar: calendar) + 30)
        let horizon = calendar.date(byAdding: .day, value: -(pastDays + 1), to: today) ?? today
        s.finishes = finished.compactMap { w in
            guard let end = w.endedAt, end >= horizon else { return nil }
            return .init(at: end, unwell: w.outcome == "unwell")
        }.sorted { $0.at < $1.at }
        s.activeSince = workouts.filter { $0.endedAt == nil && $0.outcome == "active" }.map(\.startedAt).max()

        let streak = try ctx.fetch(FetchDescriptor<StreakState>()).first
        s.streak = streak?.currentDays ?? 0
        s.streakThrough = streak?.lastEvaluatedDay.map { key(calendar.startOfDay(for: $0)) }
        if let from = streak?.shieldFrom {
            s.shieldFrom = key(calendar.startOfDay(for: from))
            s.shieldThrough = streak?.shieldUntil.map { key(calendar.startOfDay(for: $0)) }
        }

        let plans = try ctx.fetch(FetchDescriptor<PlannedWorkout>())
        let grouped = Dictionary(grouping: plans) { calendar.startOfDay(for: $0.day) }
        let first = ([profile.pactSignedAt].compactMap { $0 } + workouts.map(\.startedAt) + plans.map(\.day)).min() ?? today
        s.firstDay = key(calendar.startOfDay(for: first))
        let sleep = LowSleepDay(defaults: defaults, calendar: calendar, now: { date })
        let weekdays = Set(profile.trainingDays)
        func iso(_ day: Date) -> Int { (calendar.component(.weekday, from: day) + 5) % 7 + 1 }
        func name(_ row: PlannedWorkout?) -> String? { row?.routine.map { copy.plan($0.name) } }

        for offset in -pastDays...futureDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let rows = grouped[day] ?? []
            let live = rows.first { !["rescheduled", "cancelled"].contains($0.status) }
            let kind: CoachWidgetSnapshot.Day.Kind
            if rows.contains(where: { ["completed", "madeUp"].contains($0.status) }) { kind = .trained }
            else if rows.contains(where: { $0.status == "unwell" }) || !sleep.shouldNudge(on: day) { kind = .excused }
            else if rows.isEmpty { kind = weekdays.contains(iso(day)) ? .training : .rest }
            else { kind = live != nil ? .training : .rest }
            s.days.append(.init(date: key(day), kind: kind, name: kind == .training || kind == .trained ? name(live ?? rows.first) : nil))
            // The coming week's sessions repeat weekly after the written window.
            if offset >= 0, let live, let routine = name(live), weekdays.contains(iso(day)) { s.weekly[iso(day)] = routine }
        }
        for day in weekdays where s.weekly[day] == nil { s.weekly[day] = "" }

        if let pack {
            s.lines = lines(pack: pack, coach: Coach(rawValue: profile.coachID) ?? .mack, tier: Tier(rawValue: profile.tier) ?? .chill,
                            language: spanish ? .es : .en, address: Address(rawValue: profile.addressMode) ?? .neutral)
        }
        return s
    }

    /// The delivered `widget*` pools for one coach and tier, resolved for language and form of address,
    /// in a stable order (the widget rotates through them by day).
    static func lines(pack: LinePack, coach: Coach, tier: Tier, language: Language, address: Address) -> [String: [String]] {
        let pools: [(String, Scenario)] = [("morning", .widgetMorning), ("afternoon", .widgetAfternoon), ("evening", .widgetEvening),
                                           ("done", .widgetDone), ("rest", .widgetRest), ("shield", .widgetShield),
                                           ("unwell", .widgetUnwell), ("idle", .widgetIdle)]
        var result: [String: [String]] = [:]
        for (name, scenario) in pools {
            let picked = pack.lines.filter { $0.coach == coach && $0.tier == tier && $0.scenario == scenario }
                .sorted { $0.id < $1.id }.map { $0.text[language].resolve(address) }
            if !picked.isEmpty { result[name] = picked }
        }
        return result
    }

    #if DEBUG || BARKBELL_ADMIN
    /// `-widget-fixture <kind> [-widget-coach <name>] [-widget-tier <tier>] [-widget-language <en|es>]`: writes a
    /// fixed state (WidgetFixtures) to the shared container instead of the store's, for simulator screenshots.
    static func writeFixture(arguments: [String]) -> Bool {
        func value(_ flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        guard let raw = value("-widget-fixture"), let kind = WidgetFixtures.Kind(rawValue: raw) else { return false }
        let coach = value("-widget-coach") ?? "mack", tier = value("-widget-tier") ?? "drill"
        let language = value("-widget-language") ?? "en"
        let lines = LocalCoachState.pack.map {
            Self.lines(pack: $0, coach: Coach(rawValue: coach) ?? .mack, tier: Tier(rawValue: tier) ?? .drill,
                       language: language == "es" ? .es : .en, address: .neutral)
        }
        // Move the fixture so its moment is now: the real widget then shows exactly that state.
        let snapshot = WidgetFixtures.live(kind, WidgetFixtures.snapshot(kind, coach: coach, tier: tier, language: language, lines: lines))
        guard snapshot.write() else { return false }
        let group = UserDefaults(suiteName: CoachWidgetSnapshot.appGroup)
        if kind == .poked, let data = try? JSONEncoder.widget.encode(WidgetPlanner.Poke(at: AppClock.now(), count: 1)) {
            group?.set(data, forKey: "widget.poke.v1")
        } else {
            group?.removeObject(forKey: "widget.poke.v1")
        }
        WidgetCenter.shared.reloadAllTimelines()
        return true
    }
    #endif
}
