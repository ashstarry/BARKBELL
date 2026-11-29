// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import SwiftData
import XCTest
@testable import BARKBELL

/// Settings: "Delete my data", the app-icon unlock rules, the reminder time line, the bar picks and the notices page.
final class SettingsTests: XCTestCase {
    private final class FakeCentre: WipeNotificationCentre {
        var pendingCleared = false, deliveredCleared = false
        func removeAllPendingNotificationRequests() { pendingCleared = true }
        func removeAllDeliveredNotifications() { deliveredCleared = true }
    }

    @MainActor func testDeleteMyDataWipesEveryStore() async throws {
        let container = try BarkbellStore.makeContainer(inMemory: true)
        XCTAssertTrue(try DemoSeed.populate(in: container, endingAt: .now))
        let seed = ModelContext(container)
        let history = CoachHistory(); history.payload = Data([1, 2, 3]); seed.insert(history)
        let weight = BodyweightEntry(); seed.insert(weight)
        try seed.save()
        // The sample gym really has data in both stores before the wipe.
        XCTAssertGreaterThan(try seed.fetchCount(FetchDescriptor<WorkoutSession>()), 0)
        XCTAssertGreaterThan(try seed.fetchCount(FetchDescriptor<CardOwnership>()), 0)
        XCTAssertEqual(try seed.fetchCount(FetchDescriptor<UserProfile>()), 1)

        let suite = "settings.wipe." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        for key in ["training.reminders.enabled", "healthWriteEnabled", "sleepCheckEnabled", SoundPanel.balloonsKey,
                    "training.starterPending", "training.voiceVolume.x"] { defaults.set(true, forKey: key) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folders = ["DeviceCoach", "DeviceSleep", "TrainingSetupDraft"].map { root.appendingPathComponent($0) }
        for folder in folders {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent("state.json"))
        }
        defer { try? FileManager.default.removeItem(at: root); UserDefaults().removePersistentDomain(forName: suite) }
        let centre = FakeCentre()
        var activitiesEnded = false, iconReset = false

        try await DataWipe(container: container, defaults: defaults, defaultsDomain: suite, folders: folders,
                           notifications: centre, endLiveActivities: { activitiesEnded = true },
                           resetIcon: { iconReset = true }).run()

        let after = ModelContext(container)
        func count<T: PersistentModel>(_ type: T.Type) throws -> Int { try after.fetchCount(FetchDescriptor<T>()) }
        let counts: [String: Int] = [
            "profile": try count(UserProfile.self), "routine": try count(Routine.self), "planned": try count(PlannedWorkout.self),
            "workout": try count(WorkoutSession.self), "entry": try count(ExerciseEntry.self), "set": try count(SetEntry.self),
            "cardio": try count(CardioSegment.self), "ownership": try count(CardOwnership.self), "slot": try count(DeckSlot.self),
            "pack": try count(CardPack.self), "weekly": try count(WeeklyScore.self), "streak": try count(StreakState.self),
            "trade": try count(TradeRecord.self), "coach": try count(CoachHistory.self), "bodyweight": try count(BodyweightEntry.self),
            "health": try count(HealthObservation.self), "calibration": try count(BodyCalibration.self),
            "rewardJournal": try count(CardRewardJournal.self), "settlement": try count(CardSettlementReceipt.self),
            "packReceipt": try count(CardPackReceipt.self), "programme": try count(TrainingProgramJournal.self),
            "active": try count(ActiveTrainingJournal.self),
        ]
        XCTAssertEqual(counts.filter { $0.value != 0 }, [:])
        for key in ["training.reminders.enabled", "healthWriteEnabled", "sleepCheckEnabled", SoundPanel.balloonsKey,
                    "training.starterPending", "training.voiceVolume.x"] {
            XCTAssertNil(defaults.object(forKey: key), key)
        }
        for folder in folders { XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), folder.lastPathComponent) }
        XCTAssertTrue(centre.pendingCleared)
        XCTAssertTrue(centre.deliveredCleared)
        XCTAssertTrue(activitiesEnded)
        XCTAssertTrue(iconReset)
    }

    /// FIXLIST-001 item 3: after "Delete my data" the sleep check and the coach hold nothing of the old user until
    /// relaunch. Order as in `SettingsScreen.wipe()`: `coachSession.reset()` before the wipe, `lowSleep.reset()` after.
    @MainActor func testWipeLeavesNoSleepOrCoachState() async throws {
        let container = try BarkbellStore.makeContainer(inMemory: true)
        let suite = "settings.wipe.sleep." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: "sleepCheckEnabled")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); UserDefaults().removePersistentDomain(forName: suite) }
        let folders = ["DeviceCoach", "DeviceSleep", "TrainingSetupDraft"].map { root.appendingPathComponent($0) }
        let diary = folders[1].appendingPathComponent("days.json")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let morning = calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 7))!

        // A low-sleep morning on which the user chose to rest, and a coach in the middle of a workout.
        let sleep = LowSleepDay(defaults: defaults, historyURL: diary, calendar: calendar, now: { morning })
        _ = await sleep.evaluate { _ in SleepAssessment(minutes: 280, largestHeartRateGap: 300, decision: .low(280)) }
        XCTAssertTrue(sleep.choose(.restToday))
        XCTAssertFalse(sleep.shouldNudge(on: morning))
        XCTAssertTrue(FileManager.default.fileExists(atPath: diary.path))
        let coach = CoachSession(clock: { morning }, seed: 7, persist: false, automaticDismissal: false)
        let profile = UserProfile()
        coach.configure(profile)
        _ = coach.send(.workoutStarted(id: "before-the-wipe"))
        XCTAssertEqual(coach.workoutID, "before-the-wipe")

        coach.reset()
        try await DataWipe(container: container, defaults: defaults, defaultsDomain: suite, folders: folders,
                           notifications: FakeCentre(), endLiveActivities: {}, resetIcon: {}).run()
        sleep.reset()

        // Sleep: no assessment, no choice, no prompt, the check off, the diary gone (and a relaunch reads nothing).
        XCTAssertNil(sleep.assessment)
        XCTAssertNil(sleep.prompt)
        XCTAssertNil(sleep.choice(on: morning))
        XCTAssertTrue(sleep.shouldNudge(on: morning))
        XCTAssertFalse(sleep.sleepCheckEnabled)
        XCTAssertNil(defaults.object(forKey: "sleepCheckEnabled"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: diary.path))
        let relaunched = LowSleepDay(defaults: defaults, historyURL: diary, calendar: calendar, now: { morning })
        XCTAssertNil(relaunched.assessment)
        XCTAssertFalse(relaunched.sleepCheckEnabled)
        // An evaluation does not run while the check is off.
        let again = await sleep.evaluate { _ in SleepAssessment(minutes: 200, largestHeartRateGap: nil, decision: .low(200)) }
        XCTAssertNil(again)
        XCTAssertNil(sleep.assessment)

        // Coach: nothing shown, no workout followed, silent until the next profile is configured.
        XCTAssertNil(coach.current)
        XCTAssertNil(coach.workoutID)
        XCTAssertNil(coach.lastHomeLine)
        XCTAssertNil(coach.send(.workoutStarted(id: "after-the-wipe")))
        XCTAssertNil(coach.workoutID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folders[0].path))
        let newcomer = UserProfile()
        coach.configure(newcomer)
        _ = coach.send(.workoutStarted(id: "new-user"))
        XCTAssertEqual(coach.workoutID, "new-user")
    }

    @MainActor func testIconUnlocksReadTheStores() throws {
        let container = try BarkbellStore.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let catalog = try CardCatalog()
        XCTAssertEqual(AppIconFacts.read(context, catalog: catalog), AppIconFacts())
        // Free icons are always there; nothing else is.
        XCTAssertEqual(AppIconChoice.allCases.filter { $0.unlocked(by: AppIconFacts()) }, [.main, .blackout, .limedog])

        let streak = StreakState(); streak.currentDays = 3; streak.longestDays = 30; context.insert(streak)
        let pack = CardPack(); pack.source = PackReason.attendance.rawValue; context.insert(pack)
        try context.save()
        var facts = AppIconFacts.read(context, catalog: catalog)
        XCTAssertEqual(facts, AppIconFacts(longestStreak: 30, perfectMonth: true, legendary: false))
        XCTAssertEqual(AppIconChoice.allCases.filter { $0.unlocked(by: facts) },
                       [.main, .blackout, .limedog, .day7, .day30, .perfectMonth])

        // A common card does not unlock "legendary"; a legendary one with copies does, a zero-copy row does not.
        let common = try XCTUnwrap(catalog.cards.first { $0.rarity == .common }.flatMap { Int($0.id) })
        let legendary = try XCTUnwrap(catalog.cards.first { $0.rarity == .legendary }.flatMap { Int($0.id) })
        let owned = CardOwnership(); owned.cardNumber = common; owned.copies = 2; context.insert(owned)
        let traded = CardOwnership(); traded.cardNumber = legendary; traded.copies = 0; context.insert(traded)
        try context.save()
        XCTAssertFalse(AppIconFacts.read(context, catalog: catalog).legendary)
        traded.copies = 1
        try context.save()
        facts = AppIconFacts.read(context, catalog: catalog)
        XCTAssertTrue(facts.legendary)
        XCTAssertTrue(AppIconChoice.legendary.unlocked(by: facts))
        XCTAssertFalse(AppIconChoice.day100.unlocked(by: facts))

        XCTAssertEqual(AppIconChoice(alternateName: nil), .main)
        XCTAssertEqual(AppIconChoice(alternateName: "AppIconDay30"), .day30)
        XCTAssertEqual(Set(AppIconChoice.allCases.compactMap(\.alternateName)).count, AppIconChoice.allCases.count - 1)
        // Mood icons are registered for later but never offered in the picker.
        XCTAssertEqual(AppIconMood.allCases.map(\.alternateName), ["AppIconMoodProud", "AppIconMoodSad", "AppIconMoodDusty", "AppIconMoodFurious"])
        XCTAssertTrue(Set(AppIconMood.allCases.map(\.alternateName)).isDisjoint(with: AppIconChoice.allCases.compactMap(\.alternateName)))
        // Every alternate the code names is declared to the asset compiler.
        let project = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("project.yml"), encoding: .utf8)
        for name in AppIconChoice.allCases.compactMap(\.alternateName) + AppIconMood.allCases.map(\.alternateName) {
            XCTAssertTrue(project.contains(name), name)
        }
    }

    func testReminderTimeLineFollowsThePlanRule() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 12))!
        // Fewer than three workouts: the 6 PM default, nudged 30 minutes earlier.
        XCTAssertEqual(usualReminderTime(now: now, starts: [], calendar: calendar), ReminderTime(minute: 1050, learned: false))
        let starts = [7, 6, 5].map { calendar.date(from: DateComponents(year: 2026, month: 11, day: 26 - $0, hour: 7, minute: 12))! }
        let learned = usualReminderTime(now: now, starts: starts, calendar: calendar)
        XCTAssertEqual(learned, ReminderTime(minute: 420, learned: true))
        XCTAssertEqual(learned.minute, fireMinute(now: now, starts: starts, calendar: calendar))
        let en = Locale(identifier: "en_US"), es = Locale(identifier: "es_US")
        XCTAssertEqual(RemindersPanel.clock(1050, locale: en).replacingOccurrences(of: "\u{202F}", with: " "), "5:30 PM")
        XCTAssertTrue(RemindersPanel.line(learned, copy: TrainingCopy(locale: en), locale: en).hasPrefix("Around 7:00"))
        XCTAssertTrue(RemindersPanel.line(learned, copy: TrainingCopy(locale: es), locale: es).hasPrefix("Hacia las 7:00"))
    }

    func testBarPicksStoreTheStandardBarAsTwenty() {
        XCTAssertEqual(TrainingPanel.barKg(for: 45, unit: "lb"), 20)
        XCTAssertEqual(TrainingPanel.barKg(for: 20, unit: "kg"), 20)
        XCTAssertEqual(TrainingPanel.barKg(for: 35, unit: "lb"), 35 * 0.45359237, accuracy: 1e-9)
        XCTAssertEqual(TrainingPanel.barPick(for: 20, unit: "lb"), 45)
        XCTAssertEqual(TrainingPanel.barPick(for: 15, unit: "kg"), 15)
        XCTAssertNil(TrainingPanel.barPick(for: 15, unit: "lb"))
    }

    func testNoticesRenderWithoutThePlaceholderSourceLine() throws {
        let sample = NoticesDocument(markdown: """
        # Third-party notices

        BARKBELL source: https://github.com/ashstarry/BARKBELL

        ## openGym

        Copyright © 2026. [openGym source](https://github.com/DuarteSantos8/openGym).
        Second wrapped
           line.

        - App/Resources/Fonts/Anton.ttf
        """)
        XCTAssertEqual(sample.blocks, [
            .heading(level: 1, text: "Third-party notices"), .heading(level: 2, text: "openGym"),
            .paragraph("Copyright © 2026. [openGym source](https://github.com/DuarteSantos8/openGym). Second wrapped line."),
            .item("App/Resources/Fonts/Anton.ttf"),
        ])
        let bundled = try XCTUnwrap(NoticesDocument.bundled())
        XCTAssertTrue(bundled.blocks.contains(.heading(level: 2, text: "openGym")))
        XCTAssertTrue(bundled.blocks.contains(.heading(level: 2, text: "Fonts")))
        XCTAssertFalse(bundled.blocks.contains { if case .paragraph(let text) = $0 { text.contains("pending") } else { false } })
    }
}
