// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import Foundation
import Observation
import SwiftData
import UIKit

/// Owns the app's training-day system integrations. The screen may change notification preferences here.
@MainActor @Observable final class WorkoutSystemServices {
    let healthWriter: HealthWriter
    private let container: ModelContainer
    private let observers = ObservationTokens()
    private var lastInput: NudgeInput?
    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date
    @ObservationIgnored private lazy var reminders: ReminderScheduler? = LocalCoachState.pack.map {
        ReminderScheduler(centre:SystemNudgeCentre(),calendar:calendar,pack:$0,defaults:defaults) { [unowned self] in try self.input() }
    }
    var notificationsEnabled: Bool {
        get { defaults.object(forKey:"training.reminders.enabled") as? Bool ?? true }
        set {
            defaults.set(newValue,forKey:"training.reminders.enabled")
            changed(force:true)
        }
    }
    /// The reminder time the athlete picked (`ReminderChoice`), nil while the estimate stands. Setting it reschedules.
    var chosenReminderMinute: Int? {
        get { ReminderChoice.minute(in: defaults) }
        set {
            ReminderChoice.store(newValue, in: defaults)
            changed(force:true)
        }
    }
    init(container: ModelContainer, defaults: UserDefaults = .standard, calendar: Calendar = .current, now: @escaping () -> Date = AppClock.now) {
        healthWriter = HealthWriter(container:container,store:AppleWorkoutStore(),defaults:defaults,calendar:calendar,now:now)
        self.container = container; self.defaults = defaults; self.calendar = calendar; self.now = now
        // SampleGym fixtures save real profile/workout objects to an in-memory container.
        // Never turn those saves into real pending notifications or HealthKit retries.
        guard !ProcessInfo.processInfo.isFreshGalleryFixture else { return }
        let centre = NotificationCenter.default
        observers.values.append(centre.addObserver(forName:.trainingEndedForHealth,object:nil,queue:.main) { [weak self] note in
            guard let id = note.object as? UUID else { return }
            Task { @MainActor in
                self?.changed(force:true)
                _ = await self?.healthWriter.write(id)
            }
        })
        // TASK-022: a past workout deleted or moved on LOG.
        observers.values.append(centre.addObserver(forName:.historyWorkoutDeleted,object:nil,queue:.main) { [weak self] note in
            guard let id = note.object as? UUID else { return }
            Task { @MainActor in
                self?.changed(force:true)
                _ = await self?.healthWriter.removeDeleted(id)
            }
        })
        observers.values.append(centre.addObserver(forName:.historyWorkoutMoved,object:nil,queue:.main) { [weak self] note in
            guard let id = note.object as? UUID else { return }
            Task { @MainActor in
                self?.changed(force:true)
                _ = await self?.healthWriter.rewriteMoved(id)
            }
        })
        observers.values.append(centre.addObserver(forName:UIApplication.didBecomeActiveNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.activated() }
        })
        observers.values.append(centre.addObserver(forName:ModelContext.didSave,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.changed(force:false) }
        })
        observers.values.append(centre.addObserver(forName:.trainingStartedForReminders,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.changed(force:true) }
        })
        observers.values.append(centre.addObserver(forName:.sleepChoiceChanged,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.changed(force:true) }
        })
        // TASK-014: "Not today" under a nudge — the plan is redrawn without the rest of today.
        observers.values.append(centre.addObserver(forName:CoachReplyCenter.silenced,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.changed(force:true) }
        })
    }

    private func activated() {
        changed(force:true)
        Task { await healthWriter.activate() }
    }

    /// Settings → Apple Health → "Save workouts": off until the athlete turns it on (independent of the sleep check).
    var healthWriteEnabled: Bool { healthWriter.healthWriteEnabled }
    func setHealthWriteEnabled(_ enabled: Bool) async throws {
        if enabled { try await HealthAccess.request(defaults:defaults) }
        defaults.set(enabled,forKey:"healthWriteEnabled")
        if enabled { Task { await healthWriter.activate() } }
    }
    /// The reminder time Settings and the starter guide show: the picked one, else the estimate from the finished workouts.
    func reminderTime() -> ReminderTime {
        let finished = (try? ModelContext(container).fetch(FetchDescriptor<WorkoutSession>())) ?? []
        return usualReminderTime(now:now(),starts:finished.filter { $0.endedAt != nil && $0.outcome != "abandoned" }.map(\.startedAt),
                                 chosen:chosenReminderMinute,calendar:calendar)
    }
    func writeLatest() async -> String {
        do {
            guard let id = try healthWriter.latestID() else { return "skipped: no ended workout" }
            return await healthWriter.write(id,verifySaved:true)
        } catch { return error.localizedDescription }
    }


    private func changed(force: Bool) {
        guard let snapshot = try? input(), force || snapshot != lastInput else { return }
        lastInput = snapshot
        Task { await reminders?.reschedule() }
    }

    private func input() throws -> NudgeInput {
        let ctx = ModelContext(container), date = now(), today = calendar.startOfDay(for:date)
        guard let p = try ctx.fetch(FetchDescriptor<UserProfile>()).first else {
            return .init(plan:[],coach:.mack,tier:.chill,language:.en,address:.neutral)
        }
        let workouts = try ctx.fetch(FetchDescriptor<WorkoutSession>()).filter { !$0.isImported }
        let finished = workouts.filter { $0.endedAt != nil && $0.outcome != "abandoned" }
        let finishedDays = Set(finished.compactMap(\.endedAt).map(calendar.startOfDay))
        let plans = try ctx.fetch(FetchDescriptor<PlannedWorkout>())
        let shield = try ctx.fetch(FetchDescriptor<StreakState>()).first
        let until = shield?.shieldUntil ?? (shield?.shieldFrom != nil ? Date.distantFuture : nil)
        let sleep = LowSleepDay(defaults:defaults,calendar:calendar,now:now)
        let weekdays = Set(p.trainingDays)
        // One rule for every surface: the day ledger counts the missed planned days (shield, unwell,
        // rest-after-a-short-night, made-up and imported workouts are handled there).
        let missed = (try? TrainingStore.remindersMissedDays(container: container, calendar: calendar, now: date,
                                                             restToday: { !sleep.shouldNudge(on: $0) })) ?? 0
        let rests = Set((0..<14).compactMap { calendar.date(byAdding:.day,value:$0,to:today) }.filter { !sleep.shouldNudge(on:$0) })
        let active = workouts.contains { $0.endedAt == nil && $0.outcome == "active" }
        let settings = LocalCoachState.settings(for:p)
        return .init(plan:reminderPlan(now:date,calendar:calendar,trainingDays:weekdays,missed:missed,
                                       completedToday:finishedDays.contains(today) || active,shieldUntil:until,
                                       notifications:notificationsEnabled,restDays:rests,fireMinute:fireMinute(now:date,starts:finished.map(\.startedAt),
                                                                                chosen:chosenReminderMinute,calendar:calendar)),
                     weekdays:weekdays,shieldFrom:shield?.shieldFrom,shieldThrough:until,
                     coach:settings.coach,tier:settings.tier,language:settings.language,address:settings.address,
                     voice:!settings.textOnly)
    }
    func showPlan() async -> String {
        await reminders?.reschedule()
        let rows = reminders?.details ?? []
        return rows.isEmpty ? "Empty reminder plan" : rows.joined(separator:"\n")
    }
    func sendNext() async -> String {
        do { return try await reminders?.debugSend() ?? "Empty reminder plan" }
        catch { return error.localizedDescription }
    }
}

private final class ObservationTokens {
    var values: [NSObjectProtocol] = []
    deinit { for value in values { NotificationCenter.default.removeObserver(value) } }
}

extension Notification.Name {
    static let trainingStartedForReminders = Notification.Name("barkbell.training.startedForReminders")
    static let trainingEndedForHealth = Notification.Name("barkbell.training.endedForHealth")
    static let sleepChoiceChanged = Notification.Name("barkbell.sleep.choiceChanged")
}
