// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest
@testable import BARKBELL

final class CardStoreTests: XCTestCase {
    let date = Date(timeIntervalSince1970: 1_795_622_400)
    private enum Interrupt: Error { case simulated }

    @MainActor private func fixture() throws -> (ModelContainer, CardStore) {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let store = try CardStore(container: db, seed: 501, now: { self.date })
        XCTAssertTrue(try DemoSeed.populate(in: db, endingAt: date))
        try store.refresh()
        return (db, store)
    }

    @MainActor func testSettlementReplayIndependentSealsAndOpeningAcrossRestart() throws {
        let (db, store) = try fixture()
        let oldPacks = store.waitingPacks.count
        let id = try store.makeSampleWorkout()
        let result = try store.settle(workoutID: id)
        XCTAssertGreaterThan(result.score.final, 0)
        XCTAssertEqual(result.weeklyAfter - result.weeklyBefore, result.score.final, accuracy: 0.001)
        XCTAssertEqual(result.packs.filter { $0.reason == .record }.count, 1)
        XCTAssertEqual(store.waitingPacks.count, oldPacks + result.packs.count)
        XCTAssertEqual(try store.settle(workoutID: id).packs.map(\.id), result.packs.map(\.id))
        let before = store.catalog.cards.reduce(0) { $0 + store.collection.progress($1.id).copies }
        var stars = 0
        for pack in result.packs.reversed() {
            let relaunched = try CardStore(container: db, seed: 999, now: { self.date })
            let reveal = try relaunched.open(packID: pack.id)
            XCTAssertEqual(reveal.cards.count, 3)
            XCTAssertEqual(reveal.cards.first?.copy, pack.firstCard)
            stars += reveal.cards.filter(\.starUp).count
            let retry = try store.open(packID: pack.id)
            XCTAssertEqual(reveal.cards.map(\.copy), retry.cards.map(\.copy))
            XCTAssertEqual(reveal.cards.map(\.afterCopies), retry.cards.map(\.afterCopies))
        }
        XCTAssertGreaterThan(stars, 0)
        XCTAssertEqual(store.waitingPacks.count, oldPacks)
        XCTAssertEqual(store.catalog.cards.reduce(0) { $0 + store.collection.progress($1.id).copies },
                       before + result.packs.count * 3)
        XCTAssertEqual(try ModelContext(db).fetchCount(FetchDescriptor<CardSettlementReceipt>()), 1)
        let imported = try BarkbellStore.makeContainer(inMemory: true)
        try BarkbellBackup.restore(BarkbellBackup.export(from: db), into: imported)
        let recovered = try CardStore(container: imported)
        XCTAssertEqual(try recovered.settle(workoutID: id).weeklyAfter, result.weeklyAfter)
        XCTAssertEqual(try recovered.open(packID: result.packs[0].id).cards[0].copy, result.packs[0].firstCard)
    }

    @MainActor func testRollbackLeavesPackOwnershipAndLedgerUntouched() throws {
        let (db, store) = try fixture()
        let snapshot = try BarkbellBackup.export(from: db)
        store.beforeSave = { throw Interrupt.simulated }
        XCTAssertThrowsError(try store.makeSampleWorkout())
        XCTAssertEqual(try BarkbellBackup.export(from: db), snapshot)
        let pack = try XCTUnwrap(store.waitingPacks.first)
        XCTAssertThrowsError(try store.open(packID: pack.id))
        XCTAssertEqual(try BarkbellBackup.export(from: db), snapshot)
        store.beforeSave = nil
        let recovered = try CardStore(container: db, seed: 603)
        XCTAssertEqual(try recovered.open(packID: pack.id).cards.first?.copy, pack.firstCard)
        XCTAssertEqual(try recovered.open(packID: pack.id).cards.count, 3)
        XCTAssertTrue(recovered.waitingPacks.isEmpty)
    }

    @MainActor func testStarterInventoryConservationAndPartialRevealRecovery() throws {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let ctx = ModelContext(db)
        ctx.insert(UserProfile())
        try ctx.save()
        let s = try CardStore(container: db, seed: 21)
        let packs = try s.grantStarterGift(focus: [.leg])
        XCTAssertEqual(packs.count, 3)
        XCTAssertEqual(s.collection.uniqueOwned, 0)
        let split = try s.open(packID: packs[2].id)
        XCTAssertEqual(split.cards[0].copy, packs[2].firstCard)
        let other = try CardStore(container: db)
        let remaining = try other.grantStarterGift(focus: [.upper])
        XCTAssertEqual(Set(remaining.map(\.id)), Set(packs.prefix(2).map(\.id)))
        for pack in remaining { _ = try other.open(packID: pack.id) }
        XCTAssertTrue(try other.grantStarterGift().isEmpty)
        XCTAssertEqual(other.catalog.cards.reduce(0) { $0 + other.collection.progress($1.id).copies }, 9)
        XCTAssertEqual(other.deck.cards.count, 3)
        XCTAssertTrue(other.deck.cards.contains { $0.card.id == "041" })
    }

    @MainActor func testOpeningFulfilsCurrentWishWithoutChangingSealAndCrossesStars() throws {
        let (db, s) = try fixture()
        let initial = try XCTUnwrap(s.waitingPacks.first)
        let ctx = ModelContext(db)
        let profile = try XCTUnwrap(ctx.fetch(FetchDescriptor<UserProfile>()).first)
        let wish = initial.firstCard.id == "009" ? "003" : "009"
        profile.wishCardNumber = Int(wish)
        profile.wishPacksOpened = try XCTUnwrap(s.catalog[wish]).rarity.pityLimit
        try ctx.save()
        let reveal = try s.open(packID: initial.id)
        XCTAssertEqual(reveal.cards[0].copy, initial.firstCard)
        XCTAssertTrue(reveal.cards.contains { $0.copy.id == wish && $0.beforeCopies == 2 && $0.star == .two && $0.starUp })
        XCTAssertEqual(s.collection.misses, 0)
        XCTAssertEqual(s.collection.progress(wish).copiesToNextStar, 6 - s.collection.progress(wish).copies)
    }

    @MainActor func testSixthCopyCrossesHoloExactlyOnce() throws {
        let (db, s) = try fixture()
        let pack = try XCTUnwrap(s.waitingPacks.first)
        let ctx = ModelContext(db)
        let number = try XCTUnwrap(Int(pack.firstCard.id))
        let existing = try ctx.fetch(FetchDescriptor<CardOwnership>()).first { $0.cardNumber == number }
        let row = existing ?? CardOwnership()
        if existing == nil { row.cardNumber = number; ctx.insert(row) }
        row.copies = 5
        try ctx.save()
        let first = try XCTUnwrap(s.open(packID: pack.id).cards.first)
        XCTAssertEqual(first.previousStar, .two)
        XCTAssertEqual(first.star, .three)
        XCTAssertTrue(first.starUp)
        XCTAssertEqual(first.afterCopies, 6)
        _ = try s.open(packID: pack.id)
        XCTAssertNil(s.collection.progress(first.copy.id).copiesToNextStar)
    }

    @MainActor func testPartialCheckpointCannotLoseTheFinalSetOrInventTimerEvidence() throws {
        let (db, s) = try fixture()
        let ctx = ModelContext(db)
        let session = WorkoutSession()
        session.startedAt = date.addingTimeInterval(-900)
        let entry = ExerciseEntry()
        entry.exerciseID = "0025"
        entry.workout = session
        ctx.insert(session)
        ctx.insert(entry)
        try ctx.save()
        var partial = WorkoutSummary(start: session.startedAt, end: date.addingTimeInterval(-300), timeZone: .current)
        partial.completionFraction = 0.5
        var first = WorkoutSet(exerciseID: "0025")
        first.region = .upper
        first.restOffsetSeconds = 7
        partial.sets = [first]
        try s.recordProgress(workoutID: session.id, summary: partial)
        for number in 0..<6 {
            let row = SetEntry()
            row.position = number; row.reps = 8; row.kg = 40
            row.completedAt = session.startedAt.addingTimeInterval(Double(number * 90))
            row.exercise = entry; ctx.insert(row)
        }
        session.endedAt = date; session.completionFraction = 1; session.outcome = "completed"
        try ctx.save()
        let result = try s.settle(workoutID: session.id)
        XCTAssertTrue(result.score.workout.eligible)
        XCTAssertEqual(result.score.workout.sets.count, 6)
        XCTAssertEqual(result.score.workout.sets.first?.restOffsetSeconds, 7)
        XCTAssertNil(result.score.workout.sets.last?.restOffsetSeconds)
        XCTAssertEqual(result.packs.filter { $0.reason == .workout }.map(\.cardCount), [3])
    }

    @MainActor func testDeckLockEmptySlotsAndPresetsSurviveReload() throws {
        let (db, s) = try fixture()
        try s.clear(slot: 1)
        try s.savePreset(.leg)
        try s.equip("042", in: 1)
        try s.applyPreset(.leg)
        XCTAssertEqual(s.slotIDs, ["002", nil, "003"])
        let ctx = ModelContext(db)
        let workout = WorkoutSession()
        ctx.insert(workout)
        try ctx.save()
        try s.lockDeck(for: workout.id)
        XCTAssertTrue(s.deckLocked)
        XCTAssertThrowsError(try s.equip("042", in: 0))
        XCTAssertThrowsError(try s.autoPick())
        let other = try CardStore(container: db)
        XCTAssertTrue(other.deckLocked)
        XCTAssertEqual(other.slotIDs, ["002", nil, "003"])
        XCTAssertEqual(other.presetIDs[.leg], ["002", "003"])
        let fresh = ModelContext(db)
        let reloaded = try XCTUnwrap(fresh.fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == workout.id })
        XCTAssertEqual(reloaded.lockedCardNumbers, [2, 3])
        XCTAssertEqual(reloaded.lockedCardStars, [2, 1])
    }

    @MainActor func testMonthEndGoldRequiresEveryPlannedDayAndIsIssuedOnce() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func day(_ n: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: n, hour: 12))! }
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let ctx = ModelContext(db)
        let profile = UserProfile()
        profile.trainingDays = [1]
        ctx.insert(profile)
        for date in [2, 9, 16, 23] {
            let row = PlannedWorkout()
            row.day = day(date)
            row.status = date == 16 ? "shielded" : "completed"
            ctx.insert(row)
        }
        var ids: [UUID] = []
        for offset in [0.0, 3600.0] {
            let session = WorkoutSession()
            session.endedAt = day(30).addingTimeInterval(offset)
            session.startedAt = session.endedAt!.addingTimeInterval(-600)
            session.completionFraction = 1; session.outcome = "completed"
            ctx.insert(session)
            let cardio = BarkbellData.CardioSegment()
            cardio.workout = session; cardio.durationSeconds = 600; ctx.insert(cardio)
            ids.append(session.id)
        }
        try ctx.save()
        let store = try CardStore(container: db, seed: 123, now: { day(30) }, calendar: calendar)
        // TASK-012: the card store no longer judges the month from calendar rows; the day ledger decides it
        // (`MonthRewardTests`) and hands the month to `settle`. A plain settle pays no attendance pack.
        XCTAssertFalse(try store.settle(workoutID: ids[0]).packs.contains { $0.reason == .attendance })
        let paid = try store.transaction { tx in
            try store.settle(tx.workout(ids[1]), in: tx, sample: false, attendanceMonth: day(30))
        }
        XCTAssertEqual(paid.packs.filter { $0.reason == .attendance }.map(\.type), [.gold])
        let later = ModelContext(db)
        let third = WorkoutSession()
        third.endedAt = day(30).addingTimeInterval(7200)
        third.startedAt = third.endedAt!.addingTimeInterval(-600)
        third.completionFraction = 1; third.outcome = "completed"
        later.insert(third)
        let cardio = BarkbellData.CardioSegment()
        cardio.workout = third; cardio.durationSeconds = 600; later.insert(cardio)
        try later.save()
        let again = try store.transaction { tx in
            try store.settle(tx.workout(third.id), in: tx, sample: false, attendanceMonth: day(30))
        }
        XCTAssertFalse(again.packs.contains { $0.reason == .attendance }, "issued once per month")
    }

    @MainActor func testAllSixtyCardsMatchExhaustiveEngineResult() throws {
        let (_, store) = try fixture()
        let target = try store.representativeWorkout()
        var binder = CardCollection()
        let ids = store.catalog.cards.map(\.id)
        for (index, id) in ids.enumerated() {
            for _ in 0..<([1, 3, 6][index % 3]) { try binder.receive(CardCopy(id: id), catalog: store.catalog) }
        }
        var expected: [String] = [], maximum = -Double.infinity
        for a in 0..<(ids.count - 2) {
            for b in (a + 1)..<(ids.count - 1) {
                for c in (b + 1)..<ids.count {
                    let trial = [ids[a], ids[b], ids[c]]
                    let deck = try Deck(ids: trial, collection: binder, catalog: store.catalog)
                    let score = ScoreEngine.score(target, deck: deck).final
                    if score > maximum { maximum = score; expected = trial }
                }
            }
        }
        XCTAssertEqual(try CardStore.optimalIDs(for: target, collection: binder, catalog: store.catalog), expected)
    }

    @MainActor func testAutoPickMatchesIndependentOrderedPermutationMaximum() throws {
        let (_, s) = try fixture()
        let target = try s.representativeWorkout()
        let owned = s.catalog.cards.map(\.id).filter { s.collection.progress($0).copies > 0 }
        var expected = 0.0
        for a in owned {
            for b in owned where a != b {
                for c in owned where a != c && b != c {
                    let deck = try Deck(ids: [a,b,c], collection: s.collection, catalog: s.catalog)
                    expected = max(expected, ScoreEngine.score(target, deck: deck).final)
                }
            }
        }
        try s.autoPick()
        XCTAssertEqual(ScoreEngine.score(target, deck: s.deck).final, expected, accuracy: 0.0001)
        XCTAssertGreaterThan(expected, 0)
    }
}
