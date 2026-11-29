// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import XCTest

@testable import BARKBELL

/// TASK-017: the courtesy arbiter's rules, table-driven over `CourtesyRules` (pure) and the queue's storage.
final class CourtesyRulesTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    /// Tue 1 Dec 2026, 18:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_796_148_000)

    private func day(_ n: Int, from date: Date? = nil) -> Date { cal.date(byAdding: .day, value: n, to: date ?? now)! }

    /// A quiet, ordinary day 60 days after the pact: nothing blocks.
    private func facts(_ place: CourtesyPlace = .trainLanding, _ edit: (inout CourtesyFacts) -> Void = { _ in }) -> CourtesyFacts {
        var f = CourtesyFacts(now: now, calendar: cal)
        f.place = place
        f.appVersion = "1.2"
        f.pactSignedAt = day(-60)
        f.finishedWorkouts = 12
        f.hasAppStoreID = true
        f.widgetAdded = true
        f.healthConnected = true
        f.lockScreenLoggingAvailable = false  // each hint is switched on by the rows that test it
        edit(&f)
        return f
    }

    /// A state with one hint due (the widget, when the facts say it is not added).
    private func state(_ edit: (inout CourtesyState) -> Void = { _ in }) -> CourtesyState {
        var s = CourtesyState()
        s.launches = 5
        s.lastSeenVersion = "1.2"
        edit(&s)
        return s
    }

    private let hintDue: (inout CourtesyFacts) -> Void = { $0.widgetAdded = false }

    // MARK: Part A

    func testAtMostOnePerDay() {
        let rows: [(String, (inout CourtesyState) -> Void, Bool)] = [
            ("nothing shown yet", { _ in }, true),
            ("shown earlier today", { $0.lastShownDay = self.now.addingTimeInterval(-3600); $0.lastShownLaunch = 1 }, false),
            ("shown yesterday, two launches ago", { $0.lastShownDay = self.day(-1); $0.lastShownLaunch = 3 }, true),
            ("shown yesterday in the previous launch", { $0.lastShownDay = self.day(-1); $0.lastShownLaunch = 4 }, false),
        ]
        for (name, edit, shows) in rows {
            XCTAssertEqual(CourtesyRules.decide(state(edit), facts(.trainLanding, hintDue)) != nil, shows, name)
        }
        // After one is shown, nothing else today.
        var s = state()
        let f = facts(.trainLanding) { $0.widgetAdded = false; $0.healthConnected = false }
        let first = CourtesyRules.decide(s, f)
        XCTAssertEqual(first, .hint(.health))
        CourtesyRules.shown(&s, first!, f)
        XCTAssertNil(CourtesyRules.decide(s, f))
        XCTAssertEqual(CourtesyRules.block(s, f), .alreadyToday)
    }

    func testNeverDuringOrAroundAWorkout() {
        let rows: [(String, (inout CourtesyFacts) -> Void, CourtesyBlock?)] = [
            ("plain day", { _ in }, nil),
            ("workout live", { $0.workoutLive = true }, .workout),
            ("start flow", { $0.startingWorkout = true }, .starting),
            ("result and pack opening", { $0.inResultFlow = true }, .resultFlow),
            ("abandoned today", { $0.rough = true }, .rough),
        ]
        for (name, edit, block) in rows {
            let f = facts(.trainLanding) { hintDue(&$0); edit(&$0) }
            XCTAssertEqual(CourtesyRules.block(state(), f), block, name)
            XCTAssertEqual(CourtesyRules.decide(state(), f) == nil, block != nil, name)
        }
    }

    func testNeverOnCareDays() {
        let rows: [(String, (inout CourtesyFacts) -> Void, CourtesyBlock?)] = [
            ("low sleep", { $0.lowSleepDay = true }, .lowSleep),
            ("rest shield up", { $0.shieldUp = true }, .shield),
            ("unwell exit today", { $0.rough = true }, .rough),
            ("onboarding", { $0.pactSignedAt = nil }, .onboarding),
            ("two days after the pact", { $0.pactSignedAt = self.day(-2) }, .onboarding),
            ("three days after the pact", { $0.pactSignedAt = self.day(-3) }, nil),
            ("another sheet up", { $0.otherSheetUp = true }, .otherSheet),
        ]
        for (name, edit, block) in rows {
            let f = facts(.trainLanding) { hintDue(&$0); edit(&$0) }
            XCTAssertEqual(CourtesyRules.block(state(), f), block, name)
            XCTAssertEqual(CourtesyRules.decide(state(), f) == nil, block != nil, name)
        }
    }

    func testPriorityOrder() {
        let s = state {
            $0.whatsNewDue = "1.2"
            $0.milestonesPending = [.workouts10]
        }
        let landing = facts(.trainLanding) {
            $0.whatsNewAvailable = { _ in true }
            $0.iconUnlockDue = "day7"
            $0.happyMoment = true
            $0.widgetAdded = false
        }
        XCTAssertEqual(CourtesyRules.due(s, landing),
                       [.whatsNew(version: "1.2"), .iconUnlock("day7"), .milestone(.workouts10), .hint(.widget)])
        // After a result: the happy kinds only, the rating among them.
        var closed = landing
        closed.place = .resultClosed
        XCTAssertEqual(CourtesyRules.due(s, closed), [.iconUnlock("day7"), .milestone(.workouts10), .rating])
        // Each winner leaves the next one for another day; nothing is dropped.
        var walk = s
        var f = landing
        var shown: [CourtesyMoment] = []
        for offset in 0..<4 {
            f.now = day(offset * 2)
            if offset > 1 { f.iconUnlockDue = nil }  // TASK-014 keeps its own once-per-icon record
            walk.launches += 2
            guard let m = CourtesyRules.decide(walk, f) else { break }
            shown.append(m)
            CourtesyRules.shown(&walk, m, f)
        }
        XCTAssertEqual(shown, [.whatsNew(version: "1.2"), .iconUnlock("day7"), .milestone(.workouts10), .hint(.widget)])
        // A milestone and a hint due the same day: only the milestone.
        let both = state { $0.milestonesPending = [.workouts10] }
        XCTAssertEqual(CourtesyRules.decide(both, facts(.trainLanding, hintDue)), .milestone(.workouts10))
    }

    // MARK: Part B

    private func happy(_ edit: (inout CourtesyFacts) -> Void = { _ in }) -> CourtesyFacts {
        facts(.resultClosed) { $0.happyMoment = true; edit(&$0) }
    }

    func testRatingNeedsEightWorkoutsAndFourteenDays() {
        let rows: [(Int, Int, Bool)] = [(7, 30, false), (8, 13, false), (8, 14, true), (40, 200, true), (0, 400, false)]
        for (workouts, days, asks) in rows {
            let f = happy { $0.finishedWorkouts = workouts; $0.pactSignedAt = self.day(-days) }
            XCTAssertEqual(CourtesyRules.decide(state(), f) == .rating, asks, "\(workouts) workouts, \(days) days")
        }
    }

    func testRatingOnlyAfterHappyMoment() {
        let rows: [(String, CourtesyFacts, Bool)] = [
            ("result closed, a record", happy(), true),
            ("result closed, nothing special", facts(.resultClosed), false),
            ("train landing on a happy day", facts(.trainLanding) { $0.happyMoment = true }, false),
        ]
        for (name, f, asks) in rows { XCTAssertEqual(CourtesyRules.decide(state(), f) == .rating, asks, name) }
    }

    func testRateTappedMeansNeverAgain() {
        var s = state()
        CourtesyRules.shown(&s, .rating, happy())
        CourtesyRules.rateTapped(&s)
        for (offset, version, workouts) in [(1, "1.2", 12), (200, "1.3", 40), (900, "2.0", 300)] {
            let f = happy { $0.now = self.day(offset); $0.appVersion = version; $0.finishedWorkouts = workouts }
            s.launches += 2
            XCTAssertFalse(CourtesyRules.ratingDue(s, f), "day \(offset)")
        }
    }

    func testNotNowBacksOffThenStops() {
        var s = state()
        let first = happy()
        CourtesyRules.shown(&s, .rating, first)
        CourtesyRules.notNow(&s, first)
        // The back-off alone (days later, version, workouts, asks). The version rule is set aside here: it would
        // refuse every row in the declined version by itself.
        var backoff = s
        backoff.rating.askedVersions = []
        let rows: [(Int, String, Int, Bool)] = [
            (1, "1.2", 13, false),     // the next day
            (89, "1.3", 40, false),    // new version, but not 90 days yet
            (90, "1.2", 31, false),    // 90 days, same version, 19 more workouts
            (90, "1.2", 32, true),     // 90 days and 20 more workouts
            (90, "1.3", 13, true),     // 90 days and a new version
        ]
        for (offset, version, workouts, asks) in rows {
            let f = happy { $0.now = self.day(offset); $0.appVersion = version; $0.finishedWorkouts = workouts }
            XCTAssertEqual(CourtesyRules.ratingDue(backoff, f), asks, "day \(offset) v\(version) \(workouts)")
        }
        XCTAssertTrue(CourtesyRules.ratingDue(s, happy { $0.now = self.day(90); $0.appVersion = "1.3" }))
        // Once per version: the version it was declined in never asks again.
        XCTAssertFalse(CourtesyRules.ratingDue(s, happy { $0.now = self.day(400); $0.finishedWorkouts = 200 }))
        // The second and third "Not now", then never again.
        var t = s
        for (offset, version) in [(100, "1.3"), (200, "1.4")] {
            let f = happy { $0.now = self.day(offset); $0.appVersion = version; $0.finishedWorkouts = 12 + offset }
            XCTAssertTrue(CourtesyRules.ratingDue(t, f), "ask \(version)")
            CourtesyRules.shown(&t, .rating, f)
            CourtesyRules.notNow(&t, f)
        }
        XCTAssertEqual(t.rating.notNowCount, 3)
        XCTAssertFalse(CourtesyRules.ratingDue(t, happy { $0.now = self.day(800); $0.appVersion = "3.0"; $0.finishedWorkouts = 900 }))
        // At most three asks in any 365 days, whatever else is true.
        var u = state()
        u.rating.askedAt = [day(-300), day(-200), day(-100)]
        u.rating.askedVersions = ["1.0", "1.1"]
        XCTAssertFalse(CourtesyRules.ratingDue(u, happy()))
        u.rating.askedAt[0] = day(-366)
        XCTAssertTrue(CourtesyRules.ratingDue(u, happy()))
    }

    func testRatingHiddenWithoutAppId() {
        XCTAssertNil(CourtesyRules.decide(state(), happy { $0.hasAppStoreID = false }))
        let rows: [(String, Bool)] = [("", false), ("$(BARKBELL_APP_STORE_ID)", false), ("12a", false), ("6473829101", true)]
        for (id, present) in rows {
            let config = CourtesyConfig(supportEmail: "", appStoreID: id)
            XCTAssertEqual(config.hasAppStoreID, present, id)
            XCTAssertEqual(config.reviewURL != nil, present, id)
            XCTAssertEqual(config.storeURL != nil, present, id)
        }
        XCTAssertEqual(CourtesyConfig(supportEmail: "", appStoreID: "6473829101").reviewURL?.absoluteString,
                       "https://apps.apple.com/app/id6473829101?action=write-review")
        XCTAssertFalse(CourtesyConfig(supportEmail: "", appStoreID: "").hasSupportEmail)
    }

    // MARK: Part C

    func testWhatsNewOncePerVersionNotOnFirstInstall() throws {
        let entries = try WhatsNew(data: Data(#"{"1.2":{"en":["a","b","c","d"],"es":["x"]},"1.3":{"en":[]}}"#.utf8))
        var s = CourtesyState()
        CourtesyRules.launched(&s, version: "1.2")
        XCTAssertNil(s.whatsNewDue, "first install")
        CourtesyRules.launched(&s, version: "1.2")
        XCTAssertNil(s.whatsNewDue, "same version")
        s.lastSeenVersion = "1.1"
        CourtesyRules.launched(&s, version: "1.2")
        XCTAssertEqual(s.whatsNewDue, "1.2")
        let f = facts(.trainLanding) { $0.whatsNewAvailable = entries.has }
        XCTAssertEqual(CourtesyRules.decide(s, f), .whatsNew(version: "1.2"))
        CourtesyRules.shown(&s, .whatsNew(version: "1.2"), f)
        s.launches += 2
        XCTAssertNil(CourtesyRules.decide(s, facts(.trainLanding) { $0.now = self.day(2); $0.whatsNewAvailable = entries.has }))
        // A version with no lines shows nothing.
        CourtesyRules.launched(&s, version: "1.3")
        s.launches += 1
        XCTAssertEqual(s.whatsNewDue, "1.3")
        XCTAssertNil(CourtesyRules.decide(s, facts(.trainLanding) { $0.now = self.day(5); $0.whatsNewAvailable = entries.has }))
        // At most three lines; Spanish falls back to its own list.
        XCTAssertEqual(entries.lines(for: "1.2", spanish: false), ["a", "b", "c"])
        XCTAssertEqual(entries.lines(for: "1.2", spanish: true), ["x"])
        // The bundled list has the current version.
        XCTAssertFalse(WhatsNew.bundled.lines(for: CourtesyConfig.appVersion, spanish: false).isEmpty)
        XCTAssertFalse(WhatsNew.bundled.lines(for: CourtesyConfig.appVersion, spanish: true).isEmpty)
    }

    // MARK: Part D

    func testEachMilestoneOnce() {
        var s = state()
        CourtesyRules.observe(&s, finishedWorkouts: 0, hasRecord: false)
        XCTAssertTrue(s.milestonesPending.isEmpty, "the first look sets the baseline")
        CourtesyRules.observe(&s, finishedWorkouts: 1, hasRecord: true)
        XCTAssertEqual(s.milestonesPending, [.firstWorkout, .firstRecord])
        for m in [CourtesyMilestone.firstWorkout, .firstRecord] { CourtesyRules.shown(&s, .milestone(m), facts()) }
        CourtesyRules.observe(&s, finishedWorkouts: 1, hasRecord: true)
        CourtesyRules.observe(&s, finishedWorkouts: 9, hasRecord: true)
        XCTAssertTrue(s.milestonesPending.isEmpty)
        CourtesyRules.observe(&s, finishedWorkouts: 12, hasRecord: true)   // 10 crossed between two looks
        XCTAssertEqual(s.milestonesPending, [.workouts10])
        CourtesyRules.threeStarReached(&s)
        CourtesyRules.threeStarReached(&s)
        XCTAssertEqual(s.milestonesPending, [.workouts10, .firstThreeStar])
        CourtesyRules.shown(&s, .milestone(.workouts10), facts())
        CourtesyRules.shown(&s, .milestone(.firstThreeStar), facts())
        CourtesyRules.observe(&s, finishedWorkouts: 100, hasRecord: true)
        XCTAssertEqual(s.milestonesPending, [.workouts50, .workouts100])
        // The pact's first year joins from the anniversary, once.
        let year = facts { $0.pactSignedAt = self.cal.date(byAdding: .year, value: -1, to: self.now) }
        XCTAssertTrue(CourtesyRules.milestones(s, year).contains(.pactYear))
        XCTAssertFalse(CourtesyRules.milestones(s, facts()).contains(.pactYear))
        CourtesyRules.shown(&s, .milestone(.pactYear), year)
        XCTAssertFalse(CourtesyRules.milestones(s, year).contains(.pactYear))
        // Someone updating with 60 workouts behind them is not congratulated on the first.
        var veteran = state()
        CourtesyRules.observe(&veteran, finishedWorkouts: 60, hasRecord: true)
        CourtesyRules.observe(&veteran, finishedWorkouts: 61, hasRecord: true)
        XCTAssertTrue(veteran.milestonesPending.isEmpty)
    }

    // MARK: Part F

    func testHintNotShownWhenAlreadyDone() {
        let rows: [(String, (inout CourtesyFacts) -> Void, [CourtesyHint])] = [
            ("all done", { _ in }, []),
            ("no widget yet", { $0.widgetAdded = false }, [.widget]),
            ("widget, one workout", { $0.widgetAdded = false; $0.finishedWorkouts = 1 }, []),
            ("Health not connected", { $0.healthConnected = false; $0.finishedWorkouts = 1 }, [.health]),
            ("Health, no workout yet", { $0.healthConnected = false; $0.finishedWorkouts = 0 }, []),
            ("notifications declined", { $0.notificationsDeclined = true }, [.notifications]),
            ("notifications declined, two workouts", { $0.notificationsDeclined = true; $0.finishedWorkouts = 2 }, []),
            ("lock screen not in the build", { $0.lockScreenLoggingAvailable = false }, []),
            ("lock screen in the build", { $0.lockScreenLoggingAvailable = true }, [.lockScreen]),
        ]
        for (name, edit, hints) in rows { XCTAssertEqual(CourtesyRules.hints(state(), facts(.trainLanding, edit)), hints, name) }
        XCTAssertTrue(CourtesyFacts.lockScreenLoggingAvailable, "switched on at the TASK-016 merge")
        // A hint that was shown is never shown again.
        var s = state()
        let f = facts(.trainLanding, hintDue)
        CourtesyRules.shown(&s, .hint(.widget), f)
        XCTAssertEqual(CourtesyRules.hints(s, f), [])
        // Hints wait for the Train tab: never after a result.
        XCTAssertNil(CourtesyRules.decide(state(), facts(.resultClosed, hintDue)))
    }

    func testWatchHintOnlyWhenPairedWithoutApp() {
        for watch in [CourtesyWatch.none, .available, .installed, .connected, .following] {
            let f = facts(.trainLanding) { $0.watch = watch; $0.finishedWorkouts = 1 }
            XCTAssertEqual(CourtesyRules.hints(state(), f).contains(.watch), watch == .available, watch.rawValue)
        }
        XCTAssertFalse(CourtesyRules.hints(state(), facts { $0.watch = .available; $0.finishedWorkouts = 0 }).contains(.watch))
        // No watch paired: nothing about watches in Settings either; installed reads "Installed".
        let copy = TrainingCopy(locale: Locale(identifier: "en_US"))
        XCTAssertNil(AppleWatchPanel.rowStatus(.none, copy: copy))
        XCTAssertEqual(AppleWatchPanel.rowStatus(.available, copy: copy), "Log from your wrist")
        for state in [WatchPresence.State.installed, .connected, .following] {
            XCTAssertEqual(AppleWatchPanel.rowStatus(state, copy: copy), "Installed")
        }
    }

    // MARK: Delete my data

    @MainActor func testDeleteMyDataClearsCourtesyState() async throws {
        let suite = "courtesy.wipe." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let queue = CourtesyQueue(defaults: defaults, config: CourtesyConfig(supportEmail: "", appStoreID: "1"),
                                  whatsNew: WhatsNew(entries: [:]), version: "1.2")
        queue.launched()
        queue.present(.rating, happy())
        queue.notNow()
        XCTAssertNotEqual(CourtesyQueue.load(defaults), CourtesyState())

        final class Centre: WipeNotificationCentre {
            func removeAllPendingNotificationRequests() {}
            func removeAllDeliveredNotifications() {}
        }
        let container = try BarkbellStore.makeContainer(inMemory: true)
        try await DataWipe(container: container, defaults: defaults, defaultsDomain: suite, folders: [],
                           notifications: Centre(), endLiveActivities: {}, resetIcon: {}).run()
        XCTAssertNil(defaults.data(forKey: CourtesyQueue.stateKey))
        XCTAssertEqual(CourtesyQueue.load(defaults), CourtesyState())
        // The app's queue reads the empty state back, so nothing it holds in memory survives the wipe.
        queue.reload()
        XCTAssertEqual(queue.state, CourtesyState())
        XCTAssertNil(queue.current)
    }

    // MARK: Part G

    func testSupportMailCarriesOnlyDeviceDetails() throws {
        let copy = TrainingCopy(locale: Locale(identifier: "en_US"))
        let details = SupportMail.Details(appVersion: "0.1 (1)", osVersion: "iOS 27.2", device: "iPhone18,2",
                                          language: "en-US", coach: "Mack")
        let mail = SupportMail.draft(to: "help@example.com", details: details, copy: copy)
        XCTAssertEqual(mail.to, "help@example.com")
        let tail = try XCTUnwrap(mail.body.components(separatedBy: "——").last)
        XCTAssertEqual(tail.split(separator: "\n").map(String.init),
                       ["App: 0.1 (1)", "System: iOS 27.2", "Device: iPhone18,2", "Language: en-US", "Coach: Mack"])
        XCTAssertEqual(mail.mailtoURL?.scheme, "mailto")
        XCTAssertTrue(mail.mailtoURL?.absoluteString.hasPrefix("mailto:help@example.com?subject=") == true)
    }
}

/// TASK-017 G2: the plate grid's toggle rule, the same in kg and lb (at least one plate stays on).
final class PlateToggleTests: XCTestCase {
    func testPoundPlatesToggleKeepsOneOn() {
        XCTAssertEqual(TrainingPanel.lbPlateChoices, [45, 35, 25, 15, 10, 5, 2.5])
        let base: [Double] = [45, 35, 25, 10, 5, 2.5]
        XCTAssertEqual(TrainingPanel.toggled(15, in: base), [45, 35, 25, 15, 10, 5, 2.5])
        XCTAssertEqual(TrainingPanel.toggled(35, in: base), [45, 25, 10, 5, 2.5])
        XCTAssertEqual(TrainingPanel.toggled(45, in: [45]), [45], "the last plate stays on")
        XCTAssertEqual(TrainingPanel.toggled(20, in: [25, 10]), [25, 20, 10])
    }
}
