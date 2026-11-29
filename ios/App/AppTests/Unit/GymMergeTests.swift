// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-018 merge rules end to end: real card and training stores on two "phones" (in-memory stores), the iCloud
/// mirroring stood in for by `CloudRemoteSimulator`, `GymMerge` run on each phone after its import as the app does.
@MainActor final class GymMergeTests: XCTestCase {
    private var claimsA = UserDefaults(suiteName: "gymmerge.a." + UUID().uuidString)!
    private var claimsB = UserDefaults(suiteName: "gymmerge.b." + UUID().uuidString)!

    override func setUp() async throws {
        LiveWorkoutClaims.enforced = true
        LiveWorkoutClaims.defaults = claimsA
    }

    override func tearDown() async throws {
        LiveWorkoutClaims.enforced = false
        LiveWorkoutClaims.defaults = .standard
    }

    /// One phone: a gym from the onboarding flow (`RulesGym`) or an empty store, plus its mirror.
    final class Phone {
        let gym: RulesGym?
        let db: ModelContainer
        let mirror: CloudRemoteSimulator.Device
        let claims: UserDefaults
        init(_ gym: RulesGym?, db: ModelContainer, cloud: CloudRemoteSimulator, claims: UserDefaults) {
            self.gym = gym; self.db = db; mirror = cloud.device(db); self.claims = claims
        }
    }

    let cloud = CloudRemoteSimulator()

    private func phone(days: [Int] = [1, 3, 5], pact: Int = 2, coach: String = "mack", claims: UserDefaults) throws -> Phone {
        LiveWorkoutClaims.defaults = claims
        let gym = try RulesGym(days: days, pactDay: pact, setUp: false)
        var setup = try gym.store.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.sex = "female"
        setup.trainingDays = days
        setup.cardioPreference = "none"
        setup.coachID = coach
        gym.store.chooseVenue("home", in: &setup)
        try gym.store.completeSetup(setup)
        return Phone(gym, db: gym.db, cloud: cloud, claims: claims)
    }

    private func emptyPhone(claims: UserDefaults) throws -> Phone {
        Phone(nil, db: try BarkbellStore.makeContainer(inMemory: true), cloud: cloud, claims: claims)
    }

    /// What the app does after an import: pull, merge, refresh the stores and the day.
    @discardableResult
    private func importAndMerge(_ phone: Phone, at day: Int = 20) throws -> GymMergeReport {
        LiveWorkoutClaims.defaults = phone.claims
        try cloud.pull(phone.mirror)
        let report = try GymMerge.run(in: phone.db, now: RulesGym.date(day, 12, calendar: .current), calendar: .current)
        if let gym = phone.gym {
            // Both phones live on the same day (their own clocks would judge the streak on different days).
            gym.clock.date = max(gym.clock.date, RulesGym.date(day, 12, calendar: .current))
            try gym.store.refresh()
            try gym.store.refreshDay()
            try gym.cards.refresh()
        }
        return report
    }

    /// Both phones push, pull, merge, push the merge and pull again; the second round must change nothing.
    private func settle(_ a: Phone, _ b: Phone, at day: Int = 20) throws {
        try cloud.push(a.mirror)
        try cloud.push(b.mirror)
        try importAndMerge(a, at: day)
        try importAndMerge(b, at: day)
        try cloud.push(a.mirror)
        try cloud.push(b.mirror)
        try importAndMerge(a, at: day)
        try importAndMerge(b, at: day)
        try cloud.push(a.mirror)
        try cloud.push(b.mirror)
        XCTAssertFalse(try importAndMerge(a, at: day).changed, "phone A settled")
        XCTAssertFalse(try importAndMerge(b, at: day).changed, "phone B settled")
    }

    private func synced(_ db: ModelContainer) throws -> [String: NSObject] {
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: BarkbellBackup.export(from: db)) as? [String: NSObject])
        // FIXLIST-002: body weights are device-only too (each phone keeps its own); they never meet in a merge.
        return all.filter {
            !["healthObservation", "bodyCalibration", "coachHistory", "bodyweightEntry", "formatVersion"].contains($0.key)
        }
    }

    /// The two phones hold the same gym: every synced table, row by row (a readable failure names table, id, field).
    private func assertSameGym(_ a: ModelContainer, _ b: ModelContainer, file: StaticString = #filePath, line: UInt = #line) throws {
        let left = try synced(a), right = try synced(b)
        var problems: [String] = []
        for table in Set(left.keys).union(right.keys).sorted() {
            let rowsA = (left[table] as? [[String: Any]]) ?? [], rowsB = (right[table] as? [[String: Any]]) ?? []
            func byID(_ rows: [[String: Any]]) -> [String: [String: Any]] {
                Dictionary(rows.map { (($0["id"] as? String) ?? "?", $0) }, uniquingKeysWith: { a, _ in a })
            }
            let ia = byID(rowsA), ib = byID(rowsB)
            if rowsA.count != rowsB.count { problems.append("\(table): \(rowsA.count) rows vs \(rowsB.count)") }
            for id in Set(ia.keys).union(ib.keys).sorted() {
                guard let ra = ia[id], let rb = ib[id] else { problems.append("\(table) \(id): only on \(ia[id] == nil ? "B" : "A")"); continue }
                for key in Set(ra.keys).union(rb.keys).sorted() where !((ra[key] as? NSObject)?.isEqual(rb[key]) ?? (rb[key] == nil)) {
                    problems.append("\(table) \(id).\(key): \(String(describing: ra[key]).prefix(160)) | \(String(describing: rb[key]).prefix(160))")
                }
            }
        }
        XCTAssertEqual(problems, [], file: file, line: line)
    }

    private func count<T: PersistentModel>(_: T.Type, _ db: ModelContainer) throws -> Int {
        try ModelContext(db).fetchCount(FetchDescriptor<T>())
    }

    private func openStarter(_ gym: RulesGym) throws {
        for pack in try gym.cards.grantStarterGift() { _ = try gym.cards.open(packID: pack.id) }
    }

    private func ledger(_ db: ModelContainer) throws -> RewardLedger {
        let row = try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<CardRewardJournal>()).first)
        return try JSONDecoder().decode(CardJournalPayload.self, from: row.payload).ledger
    }

    // MARK: -

    func testEmptyNewPhoneAdoptsCloudGym() throws {
        let a = try phone(claims: claimsA)
        let gymA = try XCTUnwrap(a.gym)
        try openStarter(gymA)
        try gymA.train(on: 2)
        try gymA.train(on: 4)
        try gymA.at(5, 9)
        let streak = gymA.streak
        let b = try emptyPhone(claims: claimsB)
        try cloud.push(a.mirror)
        let report = try importAndMerge(b, at: 5)
        XCTAssertEqual(report.gymsBefore, 1)
        XCTAssertFalse(report.mergedGyms)
        XCTAssertEqual(report.removedDuplicates, 0)
        // The new phone opens the same gym with its own stores: nothing to set up.
        let cardsB = try CardStore(container: b.db, seed: 5, now: { gymA.clock.date })
        let trainingB = try TrainingStore(container: b.db, cards: cardsB, now: { gymA.clock.date })
        try trainingB.refreshDay()
        XCTAssertEqual(try ModelContext(b.db).fetch(FetchDescriptor<UserProfile>()).map(\.id),
                       try ModelContext(a.db).fetch(FetchDescriptor<UserProfile>()).map(\.id))
        XCTAssertEqual(try count(WorkoutSession.self, b.db), 2)
        XCTAssertEqual(totalCopies(cardsB), totalCopies(gymA.cards))
        XCTAssertEqual(cardsB.slotIDs, gymA.cards.slotIDs)
        XCTAssertEqual(try ModelContext(b.db).fetch(FetchDescriptor<StreakState>()).first?.currentDays, streak)
        XCTAssertFalse(trainingB.week.isEmpty, "the plan is there")
        XCTAssertEqual(trainingB.setupRemaining, 0)
        // The only write of the merge is the deck's gym mark; once it travelled back, both phones hold the same gym.
        try cloud.push(b.mirror)
        try importAndMerge(a, at: 5)
        try assertSameGym(a.db, b.db)
    }

    func testOnboardedTwiceKeepsTheGymWithWorkouts() throws {
        let a = try phone(pact: 2, coach: "mack", claims: claimsA)
        try openStarter(a.gym!)
        let trained = try a.gym!.train(on: 2)
        // The new phone did not find the gym in time and was set up again, a week later, with another coach.
        let b = try phone(pact: 9, coach: "vera", claims: claimsB)
        try openStarter(b.gym!)
        let copiesA = totalCopies(a.gym!.cards), copiesB = totalCopies(b.gym!.cards)
        let profileA = try XCTUnwrap(ModelContext(a.db).fetch(FetchDescriptor<UserProfile>()).first?.id)
        let routinesA = Set(try ModelContext(a.db).fetch(FetchDescriptor<Routine>()).map(\.id))
        try settle(a, b, at: 9)
        for db in [a.db, b.db] {
            let profiles = try ModelContext(db).fetch(FetchDescriptor<UserProfile>())
            XCTAssertEqual(profiles.map(\.id), [profileA], "the gym with workouts")
            XCTAssertEqual(profiles.first?.coachID, "vera", "settings of the most recently set-up profile")
            XCTAssertEqual(try ModelContext(db).fetch(FetchDescriptor<WorkoutSession>()).map(\.id), [trained])
            XCTAssertEqual(Set(try ModelContext(db).fetch(FetchDescriptor<Routine>()).map(\.id)), routinesA, "one plan: the gym's")
            XCTAssertEqual(try count(TrainingProgramJournal.self, db), 1)
            XCTAssertEqual(try count(CardRewardJournal.self, db), 1)
        }
        try assertSameGym(a.db, b.db)
        XCTAssertGreaterThanOrEqual(totalCopies(a.gym!.cards), max(copiesA, copiesB))
        XCTAssertEqual(totalCopies(a.gym!.cards), totalCopies(b.gym!.cards))
        XCTAssertEqual(a.gym!.store.week.map(\.routineID), b.gym!.store.week.map(\.routineID))
    }

    func testTwoGymsWithWorkoutsMergeHistoryAndKeepEarlierPact() throws {
        let a = try phone(pact: 2, coach: "rocco", claims: claimsA)
        let first = try a.gym!.train(on: 2)
        let b = try phone(pact: 3, coach: "roxie", claims: claimsB)
        let second = try b.gym!.train(on: 4)
        let third = try b.gym!.train(on: 6)
        let profileA = try XCTUnwrap(ModelContext(a.db).fetch(FetchDescriptor<UserProfile>()).first?.id)
        let pointsA = try ledger(a.db).weeklyPoints(at: a.gym!.date(2), calendar: .current)
        let pointsB = try ledger(b.db).weeklyPoints(at: b.gym!.date(4), calendar: .current)
        try settle(a, b, at: 7)
        for db in [a.db, b.db] {
            XCTAssertEqual(try ModelContext(db).fetch(FetchDescriptor<UserProfile>()).map(\.id), [profileA], "the earlier pact")
            XCTAssertEqual(Set(try ModelContext(db).fetch(FetchDescriptor<WorkoutSession>()).map(\.id)), [first, second, third])
            let merged = try ledger(db)
            for id in [first, second, third] { XCTAssertNotNil(merged.settledPoints(for: id), "\(id) stays paid") }
            XCTAssertEqual(merged.weeklyPoints(at: a.gym!.date(4), calendar: .current), pointsA + pointsB, accuracy: 0.01,
                           "the week counts both gyms' workouts")
        }
        try assertSameGym(a.db, b.db)
        XCTAssertEqual(try ModelContext(a.db).fetch(FetchDescriptor<UserProfile>()).first?.coachID, "roxie")
    }

    func testCardsUnionAndCopiesNeverDrop() throws {
        let a = try phone(pact: 2, claims: claimsA)
        try openStarter(a.gym!)
        try a.gym!.train(on: 2)
        for pack in a.gym!.cards.waitingPacks { _ = try a.gym!.cards.open(packID: pack.id) }
        let b = try phone(pact: 3, claims: claimsB)
        try openStarter(b.gym!)
        try b.gym!.train(on: 4)
        for pack in b.gym!.cards.waitingPacks { _ = try b.gym!.cards.open(packID: pack.id) }
        func copies(_ gym: RulesGym) -> [String: Int] {
            Dictionary(uniqueKeysWithValues: gym.cards.catalog.cards.map { ($0.id, gym.cards.collection.progress($0.id).copies) })
        }
        let beforeA = copies(a.gym!), beforeB = copies(b.gym!)
        let packs = Set(try ModelContext(a.db).fetch(FetchDescriptor<CardPack>()).map(\.id))
            .union(try ModelContext(b.db).fetch(FetchDescriptor<CardPack>()).map(\.id))
        try settle(a, b, at: 5)
        let after = copies(a.gym!)
        XCTAssertEqual(after, copies(b.gym!))
        for (card, mine) in beforeA {
            XCTAssertGreaterThanOrEqual(after[card] ?? 0, max(mine, beforeB[card] ?? 0), card)
        }
        // Every pack of both gyms is still there, and the opened ones prove at least the cards they gave.
        XCTAssertEqual(Set(try ModelContext(a.db).fetch(FetchDescriptor<CardPack>()).map(\.id)), packs)
        XCTAssertGreaterThan(after.values.reduce(0, +), max(beforeA.values.reduce(0, +), beforeB.values.reduce(0, +)))
        // Stars are the engine's rule over the merged copies.
        for card in a.gym!.cards.catalog.cards where (after[card.id] ?? 0) > 0 {
            XCTAssertNotNil(a.gym!.cards.collection.progress(card.id).star, card.id)
        }
    }

    func testOpenedPackStaysOpened() throws {
        let a = try phone(pact: 2, claims: claimsA)
        let starter = try a.gym!.cards.grantStarterGift()
        let b = try emptyPhone(claims: claimsB)
        try cloud.push(a.mirror)
        try importAndMerge(b, at: 2)
        try cloud.push(b.mirror)
        try importAndMerge(a, at: 2)
        let pack = try XCTUnwrap(starter.first)
        // Phone A opens the pack. Phone B, offline, still shows it sealed and its stale row is written last.
        _ = try a.gym!.cards.open(packID: pack.id)
        let stale = ModelContext(b.db)
        let row = try XCTUnwrap(stale.fetch(FetchDescriptor<CardPack>()).first { $0.id == pack.id })
        row.state = "available"; row.eligibleTraits = row.eligibleTraits + []
        row.openedAt = nil
        try stale.save()
        try cloud.push(a.mirror)
        try cloud.push(b.mirror)
        try importAndMerge(a, at: 2)
        try importAndMerge(b, at: 2)
        for db in [a.db, b.db] {
            XCTAssertEqual(try ModelContext(db).fetch(FetchDescriptor<CardPack>()).first { $0.id == pack.id }?.state, "opened")
        }
        XCTAssertFalse(a.gym!.cards.waitingPacks.contains { $0.id == pack.id })
        XCTAssertNoThrow(try a.gym!.cards.open(packID: pack.id), "replays the opening, never opens twice")
    }

    func testPaidRewardsStayPaid() throws {
        // One gym on two phones; both train offline the same week; phone B's card journal is written last and wins.
        let a = try phone(pact: 2, claims: claimsA)
        let b = try emptyPhone(claims: claimsB)
        try cloud.push(a.mirror)
        try importAndMerge(b, at: 2)
        let gymB = try RulesGym(days: [1, 3, 5], pactDay: 2, db: b.db, setUp: false)
        let onA = try a.gym!.train(on: 3)
        LiveWorkoutClaims.defaults = claimsB
        let onB = try gymB.train(on: 4)
        let packsBefore = Set(try ModelContext(a.db).fetch(FetchDescriptor<CardPack>()).map(\.id))
            .union(try ModelContext(b.db).fetch(FetchDescriptor<CardPack>()).map(\.id))
        let paidA = try XCTUnwrap(ledger(a.db).settledPoints(for: onA))
        let paidB = try XCTUnwrap(ledger(b.db).settledPoints(for: onB))
        try cloud.push(a.mirror)
        try cloud.push(b.mirror)
        try cloud.pull(a.mirror)
        XCTAssertNil(try ledger(a.db).settledPoints(for: onA), "the journal record of phone B won")
        try settle(a, Phone(gymB, db: b.db, cloud: cloud, claims: claimsB), at: 6)
        for db in [a.db, b.db] {
            let merged = try ledger(db)
            XCTAssertEqual(merged.settledPoints(for: onA), paidA)
            XCTAssertEqual(merged.settledPoints(for: onB), paidB)
            XCTAssertEqual(Set(try ModelContext(db).fetch(FetchDescriptor<CardPack>()).map(\.id)), packsBefore,
                           "no pack lost, none paid twice")
        }
        // Asking for the result again replays it: no new pack.
        _ = try a.gym!.cards.settle(workoutID: onA)
        _ = try a.gym!.cards.settle(workoutID: onB)
        XCTAssertEqual(Set(try ModelContext(a.db).fetch(FetchDescriptor<CardPack>()).map(\.id)), packsBefore)
    }

    func testStreakRecomputedFromMergedHistory() throws {
        // Plan Mon / Wed / Fri. Phone A trains Monday and Wednesday; phone B, which only saw Monday, trains Friday
        // and believes Wednesday was missed. Its (shorter) streak is written last.
        let a = try phone(pact: 2, claims: claimsA)
        try a.gym!.train(on: 2)
        let b = try emptyPhone(claims: claimsB)
        try cloud.push(a.mirror)
        try importAndMerge(b, at: 2)
        let gymB = try RulesGym(days: [1, 3, 5], pactDay: 2, db: b.db, setUp: false)
        try a.gym!.train(on: 4)
        try a.gym!.at(4, 20)
        LiveWorkoutClaims.defaults = claimsB
        try gymB.train(on: 6)
        try gymB.at(6, 20)
        // Streaks count calendar days (a planned rest day counts): A has Mon–Wed (3), B missed Wednesday.
        XCTAssertEqual(a.gym!.streak, 3)
        let streakB = gymB.streak
        XCTAssertLessThan(streakB, 5, "phone B missed Wednesday")
        let phoneB = Phone(gymB, db: b.db, cloud: cloud, claims: claimsB)
        try settle(a, phoneB, at: 6)
        try a.gym!.at(6, 21)
        try gymB.at(6, 21)
        XCTAssertEqual(a.gym!.streak, 5, "Mon, Wed and Fri trained, Tue and Thu rest: from the merged history")
        XCTAssertEqual(gymB.streak, 5)
        XCTAssertGreaterThanOrEqual(gymB.longest, 5)
        XCTAssertEqual(try count(StreakState.self, a.db), 1)
    }

    func testMergeIsIdempotentAndSymmetric() throws {
        let a = try phone(pact: 2, coach: "mack", claims: claimsA)
        try openStarter(a.gym!)
        try a.gym!.train(on: 2)
        let b = try phone(pact: 3, coach: "vera", claims: claimsB)
        try openStarter(b.gym!)
        try b.gym!.train(on: 4)
        try a.gym!.store.logBodyWeight(80.2, at: a.gym!.date(5, 7))
        try cloud.push(a.mirror)
        try cloud.push(b.mirror)
        // Two fresh phones receive the same records in opposite orders (B's tables first, then A's, and back).
        func union(_ first: Phone, _ second: Phone) throws -> ModelContainer {
            let db = try BarkbellStore.makeContainer(inMemory: true)
            let other = CloudRemoteSimulator()
            for source in [first, second] {
                let copy = other.device(source.db)
                try other.push(copy)
            }
            try other.pull(other.device(db))
            return db
        }
        let ab = try union(a, b), ba = try union(b, a)
        var random = SystemRandomNumberGenerator()
        let now = RulesGym.date(6, 12, calendar: .current)
        XCTAssertTrue(try GymMerge.run(in: ab, now: now, calendar: .current, random: &random).mergedGyms)
        XCTAssertTrue(try GymMerge.run(in: ba, now: now, calendar: .current, random: &random).mergedGyms)
        try assertSameGym(ab, ba)
        XCTAssertFalse(try GymMerge.run(in: ab, now: now, calendar: .current, random: &random).changed, "idempotent")
        XCTAssertFalse(try GymMerge.run(in: ba, now: now, calendar: .current, random: &random).changed)
        // And the stores open on the merged gym.
        let cards = try CardStore(container: ab, seed: 3)
        XCTAssertNoThrow(try TrainingStore(container: ab, cards: cards))
    }

    func testLiveWorkoutElsewhereIsNotTakenOver() throws {
        let a = try phone(pact: 2, claims: claimsA)
        let b = try emptyPhone(claims: claimsB)
        try cloud.push(a.mirror)
        try importAndMerge(b, at: 2)
        LiveWorkoutClaims.defaults = claimsB
        let gymB = try RulesGym(days: [1, 3, 5], pactDay: 2, db: b.db, setUp: false)
        // Phone A starts a workout and logs a set; it reaches phone B while it runs.
        LiveWorkoutClaims.defaults = claimsA
        a.gym!.clock.date = a.gym!.date(3, 18)
        try a.gym!.store.startQuick(minutes: 20)
        let live = try XCTUnwrap(a.gym!.store.active?.id)
        try cloud.push(a.mirror)
        let phoneB = Phone(gymB, db: b.db, cloud: cloud, claims: claimsB)
        try importAndMerge(phoneB, at: 3)
        LiveWorkoutClaims.defaults = claimsB
        try gymB.store.refresh()
        XCTAssertNil(gymB.store.active, "phone B does not show it as its own")
        // Hours later phone B is opened: the forgotten-workout rule must not finish phone A's workout.
        gymB.clock.date = gymB.date(3, 23)
        XCTAssertNil(try gymB.store.recoverForgotten())
        XCTAssertEqual(try ModelContext(b.db).fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == live }?.endedAt, nil)
        // Phone A still runs it, and finishing it there shows up on phone B as a finished workout.
        LiveWorkoutClaims.defaults = claimsA
        XCTAssertEqual(a.gym!.store.active?.id, live)
        a.gym!.clock.date = a.gym!.date(3, 18, 20)
        try a.gym!.store.finish(.completed)
        try cloud.push(a.mirror)
        try importAndMerge(phoneB, at: 3)
        let finished = try XCTUnwrap(ModelContext(b.db).fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == live })
        XCTAssertNotNil(finished.endedAt)
        LiveWorkoutClaims.defaults = claimsB
        XCTAssertNil(gymB.store.active)
    }

    /// Every copy of every card in the binder.
    private func totalCopies(_ cards: CardStore) -> Int {
        cards.catalog.cards.reduce(0) { $0 + cards.collection.progress($1.id).copies }
    }
}
