// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-019: each admin panel action through the real in-memory stores.
@MainActor final class AdminActionsTests: XCTestCase {
    private var saved: UserDefaults?

    override func setUp() async throws {
        saved = AppClock.storage
        AppClock.storage = UserDefaults(suiteName: "admin.actions.tests." + UUID().uuidString)
        AppClock.offset = 0
    }

    override func tearDown() async throws {
        AppClock.offset = 0
        AppClock.storage = saved
        AdminOverrides.iconUnlock = nil
        AdminHooks.courtesy = nil
    }

    private func make() throws -> (ModelContainer, CardStore, TrainingStore, AdminActions) {
        let (db, cards, training) = try AdminClockTests.gym()
        return (db, cards, training, AdminActions(container: db, cards: cards, training: training, announceDayChange: false))
    }

    func testGrants() throws {
        let (db, cards, _, actions) = try make()
        let before = cards.waitingPacks.count
        for type in PackType.allCases { try actions.grantPack(type) }
        XCTAssertEqual(cards.waitingPacks.count, before + 3)
        XCTAssertEqual(Set(cards.waitingPacks.suffix(3).map(\.type)), Set(PackType.allCases))

        try actions.giveCard(5, stars: 2)
        XCTAssertEqual(cards.collection.progress("005").star, .two)
        try actions.giveCard(5, stars: 1)
        XCTAssertEqual(cards.collection.progress("005").star, .one)
        // The star-up pack holds exactly the missing copies (1 → 3 copies) and opening it lifts the star.
        try actions.grantStarUp(5)
        let pack = try XCTUnwrap(cards.waitingPacks.last)
        XCTAssertEqual(pack.cardCount, 2)
        let reveal = try cards.open(packID: pack.id)
        XCTAssertEqual(reveal.cards.map(\.copy.id), ["005", "005"])
        XCTAssertTrue(reveal.cards.contains { $0.starUp })
        XCTAssertEqual(cards.collection.progress("005").star, .two)

        try actions.reachRank(.gold)
        let ledger = try cards.transaction { $0.journal.ledger }
        XCTAssertEqual(ledger.weeklyPoints(at: AppClock.now(), calendar: cards.calendar), WeeklyTier.gold.threshold + 1)
        XCTAssertEqual(WeeklyTier.current(points: ledger.weeklyPoints(at: AppClock.now(), calendar: cards.calendar)), .gold)
        XCTAssertEqual(try ModelContext(db).fetch(FetchDescriptor<WeeklyScore>()).map(\.points).max(),
                       Int(WeeklyTier.gold.threshold + 1))

        let waiting = cards.waitingPacks.count
        XCTAssertTrue(try actions.payMonthReward().contains("waiting"))
        XCTAssertEqual(cards.waitingPacks.last?.reason, .attendance)
        XCTAssertTrue(try actions.payMonthReward().contains("already"))
        XCTAssertEqual(cards.waitingPacks.count, waiting + 1)

        try actions.resetCollection()
        XCTAssertTrue(cards.waitingPacks.isEmpty)
        XCTAssertNil(cards.collection.progress("005").star)
        XCTAssertEqual(try ModelContext(db).fetchCount(FetchDescriptor<CardOwnership>()), 0)
    }

    func testFinishes() throws {
        let (db, _, training, actions) = try make()
        func last() throws -> WorkoutSession {
            try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.endedAt)]))
                .last { $0.endedAt != nil })
        }
        _ = try actions.startToday()
        try actions.logExercise()
        let (completed, _) = try actions.finish(.complete)
        XCTAssertEqual(try last().id, completed)
        XCTAssertEqual(try last().outcome, "completed")

        // A record needs an earlier best of the same lift: train on until today's plan repeats a lift.
        for _ in 0..<6 {
            actions.jump(by: 86_400)
            _ = try actions.startToday()
            if training.active?.entries.contains(where: { $0.previousKg != nil && !$0.timed }) == true { break }
            _ = try actions.finish(.complete)
        }
        let (record, line) = try actions.finish(.record)
        XCTAssertEqual(line, "Finished with a personal record.")
        let sets = try ModelContext(db).fetch(FetchDescriptor<SetEntry>()).filter { $0.exercise?.workout?.id == record }
        XCTAssertTrue(sets.contains { $0.isPR })

        actions.jump(by: 86_400)
        _ = try actions.startToday()
        try actions.logNextSet()
        let (abandoned, words) = try actions.finish(.abandoned)
        XCTAssertTrue(words.contains("under 60"))
        XCTAssertEqual(try last().id, abandoned)
        XCTAssertEqual(try last().outcome, "abandoned")

        actions.jump(by: 86_400)
        _ = try actions.startToday()
        _ = try actions.finish(.unwell)
        XCTAssertEqual(try last().outcome, "unwell")
        XCTAssertNil(training.active)
        XCTAssertThrowsError(try actions.logNextSet())
    }

    func testHistoryEdits() throws {
        let (db, _, training, actions) = try make()
        func finished() throws -> [WorkoutSession] {
            try ModelContext(db).fetch(FetchDescriptor<WorkoutSession>()).filter { $0.endedAt != nil }
        }
        try actions.addTrainingDays(3)
        XCTAssertEqual(AppClock.offset, 0, "the clock comes back")
        let days = Set(try finished().map { Calendar.current.startOfDay(for: $0.startedAt) })
        let today = Calendar.current.startOfDay(for: Date())
        XCTAssertEqual(days, Set((1...3).map { Calendar.current.date(byAdding: .day, value: -$0, to: today)! }))
        // (No streak here: the days lie before this gym's pact, which the day ledger starts from.)

        try actions.madeUpDay()
        XCTAssertEqual(try finished().count, 4)
        actions.missDay()
        XCTAssertEqual(AppClock.offset, 86_400)
        actions.realTime()

        let weights = try training.bodyWeightEntries(days: 30).count
        try actions.bodyWeightSeries(days: 5)
        XCTAssertEqual(try training.bodyWeightEntries(days: 30).count, weights + 5)

        let line = try actions.importSample()
        XCTAssertEqual(line, "Imported the sample CSV.")
        XCTAssertTrue(try ModelContext(db).fetch(FetchDescriptor<WorkoutSession>()).contains { $0.isImported })

        try actions.loadDemoGym()
        XCTAssertEqual(try ModelContext(db).fetchCount(FetchDescriptor<UserProfile>()), 1)
        XCTAssertGreaterThanOrEqual(try finished().count, 12)
    }

    func testCoachSleepAndCourtesyForcing() throws {
        let (db, _, training, actions) = try make()
        try actions.setCoach("vera", tier: "savage", coach: nil)
        let profile = try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<UserProfile>()).first)
        XCTAssertEqual([profile.coachID, profile.tier], ["vera", "savage"])

        try actions.forceSleep(.low(280))
        XCTAssertEqual(training.lowSleep.assessment?.decision, .low(280))
        try actions.forceSleep(.noData)
        XCTAssertEqual(training.lowSleep.assessment?.decision, .noData)
        training.lowSleep.reset()

        // Icons: forced unlocked, forced locked, then the real rules again.
        AdminOverrides.iconUnlock = true
        XCTAssertTrue(AppIconFacts.read(ModelContext(db), catalog: nil).legendary)
        AdminOverrides.iconUnlock = false
        XCTAssertEqual(AppIconFacts.read(ModelContext(db), catalog: nil), AppIconFacts())
        AdminOverrides.iconUnlock = nil
        XCTAssertFalse(AppIconFacts.read(ModelContext(db), catalog: nil).perfectMonth)

        // A feature built elsewhere connects through its hook; the panel's rows call it.
        final class Courtesy: AdminFeatureHook {
            var shown: [String] = []
            var states: [String] { ["ratingAsk", "whatsNew"] }
            func show(_ state: String) -> String { shown.append(state); return "Showing \(state)." }
            func reset() -> String { shown.removeAll(); return "Courtesy state reset." }
        }
        let courtesy = Courtesy()
        AdminHooks.courtesy = courtesy
        XCTAssertEqual(AdminHooks.courtesy?.states, ["ratingAsk", "whatsNew"])
        XCTAssertEqual(AdminHooks.courtesy?.show("ratingAsk"), "Showing ratingAsk.")
        XCTAssertEqual(courtesy.shown, ["ratingAsk"])
        XCTAssertEqual(AdminHooks.courtesy?.reset(), "Courtesy state reset.")
        XCTAssertTrue(courtesy.shown.isEmpty)
    }

    func testRankLedgerEditKeepsOtherWeeks() throws {
        var ledger = RewardLedger()
        let calendar = Calendar.current
        let now = Date()
        let lastWeek = calendar.date(byAdding: .day, value: -7, to: now)!
        ledger.importWeek(at: lastWeek, points: 1234, calendar: calendar)
        ledger = try AdminActions.ledger(ledger, settingWeekOf: now, to: 500, calendar: calendar)
        XCTAssertEqual(ledger.weeklyPoints(at: now, calendar: calendar), 500)
        XCTAssertEqual(ledger.weeklyPoints(at: lastWeek, calendar: calendar), 1234)
        ledger = try AdminActions.ledger(ledger, settingWeekOf: now, to: 900, calendar: calendar)
        XCTAssertEqual(ledger.weeklyPoints(at: now, calendar: calendar), 900)
    }

    func testFixtureBrowserReachesEveryListedScreen() throws {
        let names = FixtureRouter.names()
        XCTAssertGreaterThan(names.count, 140)
        XCTAssertTrue(names.contains("rest.running"))
        let (db, cards, training, _) = try make()
        _ = db
        let coach = CoachSession(persist: false)
        let rest = RestSession(coach: coach)
        for name in names {
            XCTAssertNotNil(FixtureRouter.view(arguments: [FixtureRouter.flag, name], cards: cards, training: training,
                                               coach: coach, rest: rest, navigation: TrainingNavigation(),
                                               rewards: RewardNavigation(), locale: Locale(identifier: "es")), name)
        }
    }
}
