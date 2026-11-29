// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import OpenGymCore
import SwiftData
import XCTest

@testable import BARKBELL

final class TrainingStoreTests: XCTestCase {
    final class Clock {
        var date = Date(timeIntervalSince1970: 1_795_622_400)
        func advance(_ seconds: Double) { date.addTimeInterval(seconds) }
    }
    enum Interruption: Error { case interrupted }

    @MainActor private func setup(_ venue: String = "gym", cardio: String = "none") throws -> (
        ModelContainer, CardStore, TrainingStore, Clock
    ) {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let clock = Clock()
        let c = try CardStore(container: db, seed: 34, now: { clock.date })
        let t = try TrainingStore(container: db, cards: c, now: { clock.date })
        var setup = try t.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.sex = "female"
        setup.trainingDays = Array(1...7)
        setup.cardioPreference = cardio
        t.chooseVenue(venue, in: &setup)
        // TASK-024: the home preset now starts with dumbbells, a bench and bands; these tests want body weight only.
        if venue == "home" { setup.equipment = []; setup.machineKinds = [] }
        XCTAssertEqual(try t.previewWeek(setup).count, 7)
        XCTAssertEqual(try ModelContext(db).fetchCount(FetchDescriptor<UserProfile>()), 0)
        try t.completeSetup(setup)
        return (db, c, t, clock)
    }

    @MainActor func testVenuePresetsWeekResetAndRevealedPreference() throws {
        let (db, _, store, clock) = try setup("apartment", cardio: "little")
        var setup = try store.existingSetup()
        XCTAssertEqual(TrainingGearTile.all.count, 30)
        // TASK-029: the apartment preset is the bench-press barbell, the cables and one chest press (the Smith starts
        // off); "a little" cardio is 20 minutes.
        XCTAssertEqual(Set(TrainingGearTile.all.filter { $0.isSelected(in: setup) }.map(\.id)), ["barbell", "cable", "chest-press"])
        XCTAssertEqual(store.week.count, 7)
        XCTAssertTrue(store.week.allSatisfy { $0.cardioMinutes == 20 && !$0.exercises.isEmpty })
        for day in store.week {
            for move in day.exercises { XCTAssertNotNil(store.catalogue[move.id]) }
        }
        setup = store.guessedSetup(from: setup, remaining: 2)
        try store.completeSetup(setup)
        XCTAssertEqual(store.setupRemaining, 2)
        XCTAssertEqual(store.week.filter { !$0.exercises.isEmpty }.count, 3)
        XCTAssertTrue(store.week.allSatisfy { $0.cardioMinutes == 0 })
        clock.advance(8 * 86400)
        try store.refresh()
        XCTAssertEqual(store.setupRemaining, 0)
        XCTAssertEqual(store.week.filter { !$0.exercises.isEmpty }.count, 3)
        XCTAssertEqual(try ModelContext(db).fetchCount(FetchDescriptor<UserProfile>()), 1)
    }

    @MainActor func testRestartRestDeadlineTypoFailureAndCardTransactionRollback() throws {
        let (db, c, s, clock) = try setup()
        let id = try s.startToday()
        let a = try XCTUnwrap(s.active?.entries.first)
        let r = try XCTUnwrap(a.rows.first { !$0.isWarmup })
        guard case .typo(let warnings) = try s.logSet(r.id, kg: 1950, reps: r.reps) else {
            return XCTFail("Missing correction")
        }
        XCTAssertFalse(warnings.isEmpty)
        XCTAssertFalse(c.deckLocked)
        c.beforeSave = { throw Interruption.interrupted }
        XCTAssertThrowsError(try s.logSet(r.id, kg: r.kg, reps: r.reps, failed: true))
        c.beforeSave = nil
        let resume = try TrainingStore(container: db, cards: c, now: { clock.date })
        XCTAssertNil(resume.active?.entries.first?.rows.first(where: { $0.id == r.id })?.completedAt)
        _ = try resume.logSet(r.id, kg: r.kg, reps: r.reps, failed: true)
        XCTAssertTrue(c.deckLocked)
        let deadline = try XCTUnwrap(resume.active?.restDeadline)
        try resume.adjustRest(seconds: 60)
        XCTAssertEqual(resume.active?.restDeadline, deadline.addingTimeInterval(60))
        clock.advance(160)
        try resume.endRest()
        let second = try XCTUnwrap(
            resume.active?.entries.first?.rows.first { !$0.isWarmup && $0.completedAt == nil })
        _ = try resume.logSet(second.id, kg: second.kg, reps: second.reps)
        _ = try resume.logSet(second.id, kg: second.kg, reps: second.reps)
        XCTAssertEqual(resume.active?.score?.workout.sets.count, 2)
        XCTAssertEqual(
            resume.active?.score?.workout.sets.last?.restOffsetSeconds,
            clock.date.timeIntervalSince(deadline.addingTimeInterval(60)))
        XCTAssertEqual(try resume.finish(.unwell), id)
        let result = try c.settle(workoutID: id)
        XCTAssertTrue(result.score.workout.unwellExit)
        XCTAssertFalse(c.deckLocked)
    }

    @MainActor func testSwappingPreservesLoggedWorkRemovesMachineAndRefits() throws {
        let (db, _, s, clock) = try setup("gym")
        _ = try s.startToday()
        let original = try XCTUnwrap(s.active)
        let entry = try XCTUnwrap(original.entries.first { s.removableMachine(entryID: $0.id) != nil })
        let kind = try XCTUnwrap(s.removableMachine(entryID: entry.id))
        let target = try XCTUnwrap(s.swapChoices(entryID: entry.id, removingMachine: true).first)
        let first = try XCTUnwrap(entry.rows.first { !$0.isWarmup })
        _ = try s.logSet(first.id, kg: first.kg, reps: first.reps)
        XCTAssertFalse(try s.swap(entryID: entry.id, to: target.id, removingMachine: true))
        XCTAssertTrue(try s.existingSetup().machineKinds.contains(kind))
        XCTAssertTrue(
            try s.swap(entryID: entry.id, to: target.id, removingMachine: true, confirmed: true))
        XCTAssertFalse(try s.existingSetup().machineKinds.contains(kind))
        XCTAssertEqual(s.active?.current?.exerciseID, target.id)
        XCTAssertEqual(
            s.active?.entries.first { $0.id == entry.id }?.rows.filter { $0.completedAt != nil }.count, 1)
        XCTAssertFalse(
            s.week.filter { !Calendar.current.isDate($0.date, inSameDayAs: clock.date) }.flatMap(
                \.exercises
            )
            .contains { s.catalogue[$0.id]?.movement.machineKind == kind })
        XCTAssertEqual(try ModelContext(db).fetchCount(FetchDescriptor<WorkoutSession>()), 1)
    }

    @MainActor func testFortyFiveMinuteAutosaveUsesHonestEndAndPaysOnce() throws {
        let (db, c, s, clock) = try setup()
        let id = try s.startQuick(minutes: 20)
        let entry = try XCTUnwrap(s.active?.entries.first)
        let row = try XCTUnwrap(entry.rows.first { !$0.isWarmup })
        _ = try s.logSet(row.id, kg: row.kg, reps: row.reps)
        let logged = clock.date
        clock.advance(2_699)
        XCTAssertNil(try s.recoverForgotten())
        clock.advance(1)
        XCTAssertEqual(try s.recoverForgotten(), id)
        XCTAssertNil(try s.recoverForgotten())
        let session = try XCTUnwrap(
            ModelContext(db).fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == id })
        XCTAssertEqual(session.outcome, "automatic")
        XCTAssertEqual(session.endedAt, logged.addingTimeInterval(90))
        XCTAssertEqual(try c.settle(workoutID: id).score.workout.sets.count, 1)
        XCTAssertEqual(try ModelContext(db).fetchCount(FetchDescriptor<CardSettlementReceipt>()), 1)
    }

    @MainActor func testTimedCardioRelaunchPauseAndInventory() throws {
        let (db, c, s, clock) = try setup()
        let id = try s.startCardio()
        try s.beginCardio(kind: "tabata")
        XCTAssertTrue(c.deckLocked)
        clock.advance(240)
        try s.pauseCardio()
        clock.advance(600)
        let restarted = try TrainingStore(container: db, cards: c, now: { clock.date })
        XCTAssertTrue(try XCTUnwrap(restarted.active).cardioPaused)
        XCTAssertEqual(restarted.active?.cardioElapsedSeconds, 240)
        try restarted.resumeCardio()
        clock.advance(360)
        try restarted.finishCardio(kind: "tabata", seconds: 600)
        try restarted.finishCardio(kind: "tabata", seconds: 600)
        XCTAssertEqual(try restarted.finish(), id)
        XCTAssertEqual(
            try ModelContext(db).fetchCount(FetchDescriptor<BarkbellData.CardioSegment>()), 2)
        let paid = try c.settle(workoutID: id)
        XCTAssertEqual(paid.score.workout.cardio.map(\.minutes).reduce(0, +), 10)
        XCTAssertEqual(paid.score.workout.cardio.first?.intervals, true)
        XCTAssertEqual(Set(paid.packs.compactMap(\.reason)), [.workout])
    }

    @MainActor func testIdempotentSetupPinnedNotesExtraSetAndProgressNotInflated() throws {
        let (db, c, s, clock) = try setup()
        let px = ModelContext(db)
        let routines = try px.fetchCount(FetchDescriptor<Routine>())
        let originalPlanIDs = s.week.compactMap(\.routineID)
        let identical = try s.existingSetup()
        try s.completeSetup(identical)
        XCTAssertEqual(try ModelContext(db).fetchCount(FetchDescriptor<Routine>()), routines)
        XCTAssertEqual(s.week.compactMap(\.routineID), originalPlanIDs)
        let id = try s.startQuick(minutes: 20, focus: "upper")
        let entry = try XCTUnwrap(s.active?.current)
        try s.setNote("Grip one notch wider", entryID: entry.id)
        try s.addSet(entryID: entry.id)
        let extra = try XCTUnwrap(s.active?.current?.rows.last)
        _ = try s.logSet(extra.id, kg: extra.kg, reps: extra.reps)
        XCTAssertEqual(s.active?.progress, 0)
        let current = try TrainingStore(container: db, cards: c, now: { clock.date })
        XCTAssertEqual(current.active?.current?.note, "Grip one notch wider")
        XCTAssertEqual(try current.finish(.abandoned), id)
        let newInstance = try TrainingStore(container: db, cards: c, now: { clock.date })
        XCTAssertEqual(try newInstance.finish(.abandoned), id)
        XCTAssertEqual(try ModelContext(db).fetchCount(FetchDescriptor<CardSettlementReceipt>()), 1)
    }

    @MainActor func testCardioDialSlicesPreserveActualMinutesAndContinuity() throws {
        let (db, c, s, clock) = try setup()
        let id = try s.startCardio()
        try s.setCardioDials(speedKPH: 4, incline: 2, resistance: nil, goalSeconds: 600)
        try s.beginCardio(kind: "inclineWalk")
        clock.advance(180)
        try s.setCardioDials(speedKPH: 5, incline: 12, resistance: nil, goalSeconds: 600)
        let relaunch = try TrainingStore(container: db, cards: c, now: { clock.date })
        XCTAssertEqual(relaunch.active?.cardioIncline, 12)
        XCTAssertEqual(relaunch.active?.cardioElapsedSeconds, 180)
        clock.advance(420)
        try relaunch.finishCardio(kind: "inclineWalk", seconds: 10000)
        _ = try relaunch.finish()
        let segments = try c.settle(workoutID: id).score.workout.cardio
        XCTAssertEqual(segments.map(\.minutes), [3, 7])
        XCTAssertEqual(segments.map(\.inclinePercent), [2, 12])
        XCTAssertEqual(segments.map(\.continuousWithPrevious), [false, true])
    }

    @MainActor func testActualPerformanceTrendAndAcceptedPlateSizes() throws {
        let (db, c, s, clock) = try setup()
        let ctx = ModelContext(db)
        let p = try XCTUnwrap(ctx.fetch(FetchDescriptor<UserProfile>()).first)
        // FIXLIST-001: the kilogram set is the kg user's rack (a pound user has a pound set of their own); the
        // simulator's region would otherwise make this profile a pound user.
        p.setUnits("kg")
        p.plateSizesKg = [10]
        try ctx.save()
        let stack = try XCTUnwrap(s.plates(kg: 45, exerciseID: "0025"))
        XCTAssertEqual(stack.stack.plates.map(\.kilograms), [10])
        XCTAssertGreaterThan(stack.stack.missing.kilograms, 0)
        _ = try s.startQuick(minutes: 20, focus: "upper")
        let entry = try XCTUnwrap(s.active?.current)
        let row = try XCTUnwrap(entry.rows.first { !$0.isWarmup })
        _ = try s.logSet(row.id, kg: 40, reps: 8, confirmTypo: true)
        clock.advance(90)
        _ = try s.finish(.completed)
        let trend = try s.trend(exerciseID: entry.exerciseID)
        XCTAssertEqual(trend.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(trend.first).kg, 40)
        XCTAssertFalse(c.deckLocked)
    }

    @MainActor func testLegacyGymRecoversExpiredWeekAndActiveWorkoutRows() throws {
        let clock = Clock()
        let db = try BarkbellStore.makeContainer(inMemory: true)
        try DemoSeed.populate(in: db, endingAt: clock.date)
        clock.advance(28 * 86400)
        let ctx = ModelContext(db)
        let legacy = WorkoutSession()
        legacy.startedAt = clock.date.addingTimeInterval(-600)
        ctx.insert(legacy)
        let entry = ExerciseEntry()
        entry.exerciseID = "0025"
        entry.workout = legacy
        ctx.insert(entry)
        let logged = SetEntry()
        logged.kg = 25
        logged.reps = 8
        logged.completedAt = clock.date
        logged.exercise = entry
        ctx.insert(logged)
        let next = SetEntry()
        next.position = 1
        next.kg = 25
        next.reps = 8
        next.exercise = entry
        ctx.insert(next)
        try ctx.save()
        let c = try CardStore(container: db, now: { clock.date })
        let store = try TrainingStore(container: db, cards: c, now: { clock.date })
        XCTAssertEqual(store.active?.id, legacy.id)
        XCTAssertEqual(store.active?.lastLoggedAt, clock.date)
        XCTAssertEqual(store.active?.current?.rows.count, 2)
        XCTAssertEqual(store.week.filter { !$0.exercises.isEmpty }.count, 3)
        XCTAssertEqual(try store.startToday(), legacy.id)
        clock.advance(100)
        _ = try store.logSet(next.id, kg: 25, reps: 8)
        XCTAssertEqual(store.active?.score?.workout.sets.count, 2)
    }

    @MainActor func testTimedHomePlankRetainsSecondsWithoutInventingRepetitions() throws {
        let (db, c, s, clock) = try setup("home")
        let id = try s.startToday()
        let entry = try XCTUnwrap(s.active?.entries.first(where: { $0.timed }))
        let row = try XCTUnwrap(entry.rows.first)
        _ = try s.logSet(row.id, kg: 0, reps: 35, confirmTypo: true)
        let restarted = try TrainingStore(container: db, cards: c, now: { clock.date })
        XCTAssertEqual(restarted.active?.entries.first(where: { $0.id == entry.id })?.rows.first?.reps, 35)
        _ = try restarted.finish()
        let settled = try c.settle(workoutID: id)
        XCTAssertEqual(settled.score.workout.sets.first?.weightKg, 0)
        XCTAssertEqual(settled.score.workout.sets.first?.reps, 0)
    }

    @MainActor func testUnloggedReplacementAndUnconfirmedTypoPreserveRestDeadline() throws {
        let (_, _, store, clock) = try setup()
        _ = try store.startToday()
        let original = try XCTUnwrap(store.active?.current)
        let next = try XCTUnwrap(store.swapChoices(entryID: original.id).first)
        let count = store.active?.entries.count
        XCTAssertTrue(try store.swap(entryID: original.id, to: next.id))
        XCTAssertEqual(store.active?.entries.count, count)
        XCTAssertFalse(store.active?.entries.contains { $0.id == original.id } ?? true)
        let substitute = try XCTUnwrap(store.active?.current)
        let working = substitute.rows.filter { !$0.isWarmup }
        XCTAssertGreaterThanOrEqual(working.count, 2)
        _ = try store.logSet(working[0].id, kg: 20, reps: 8, confirmTypo: true)
        let unchanged = try XCTUnwrap(store.active?.restDeadline)
        clock.advance(5)
        guard case .typo = try store.logSet(working[1].id, kg: 1950, reps: 8) else { return XCTFail("Expected typo") }
        XCTAssertEqual(store.active?.restDeadline, unchanged)
        let start = clock.date
        clock.advance(30)
        _ = try store.logSet(working[1].id, kg: 20, reps: 8, startedAt: start)
        XCTAssertEqual(store.active?.score?.workout.sets.last?.restOffsetSeconds, start.timeIntervalSince(unchanged))
    }

    @MainActor func testExplicitZeroRepFailureSuppressesOnlyLowRepWarning() throws {
        let (_, _, store, clock) = try setup()
        _ = try store.startToday()
        let entry = try XCTUnwrap(store.active?.entries.first { $0.rows.filter { !$0.isWarmup }.count >= 3 })
        let rows = entry.rows.filter { !$0.isWarmup }
        _ = try store.logSet(rows[0].id, kg: 25, reps: 12, confirmTypo: true)
        clock.advance(90)
        guard case .saved = try store.logSet(rows[1].id, kg: 25, reps: 0, failed: true) else {
            return XCTFail("Intended missed set prompted for low repetitions")
        }
        let failed = try XCTUnwrap(
            store.active?.entries.first { $0.id == entry.id }?.rows.first { $0.id == rows[1].id })
        XCTAssertTrue(failed.isFailed)
        XCTAssertEqual(failed.reps, 0)
        XCTAssertNotNil(failed.completedAt)
        guard case .typo(let remaining) = try store.logSet(rows[2].id, kg: 1950, reps: 0, failed: true) else {
            return XCTFail("Unusual load still needs confirmation")
        }
        XCTAssertTrue(
            remaining.contains {
                if case .weight = $0 { return true }
                return false
            })
        XCTAssertFalse(
            remaining.contains {
                if case .repetitions(_, _, true) = $0 { return true }
                return false
            })
    }

    @MainActor func testProgressBankAcrossBackupAndFastDuplicateFilter() throws {
        let (db, c, s, clock) = try setup()
        let id = try s.startToday()
        let planned = try XCTUnwrap(s.active).entries.flatMap(\.rows).filter { !$0.isWarmup }
        XCTAssertGreaterThanOrEqual(planned.count, 6)
        var milestones = Set<PackReason>()
        for row in planned {
            clock.advance(100)
            _ = try s.logSet(row.id, kg: row.kg, reps: row.reps)
            milestones.formUnion(s.active?.milestones ?? [])
        }
        XCTAssertTrue(milestones.isSuperset(of: [.workout]))
        XCTAssertEqual(s.active?.cardsGained, 3)
        XCTAssertEqual(s.active?.milestones.filter { $0 == .workout }.count, 1)
        let restored = try BarkbellStore.makeContainer(inMemory: true)
        try BarkbellBackup.restore(BarkbellBackup.export(from: db), into: restored)
        let restoredCards = try CardStore(container: restored, now: { clock.date })
        let resumed = try TrainingStore(container: restored, cards: restoredCards, now: { clock.date })
        XCTAssertEqual(resumed.active?.id, id)
        XCTAssertTrue(resumed.active?.lockedPacks == true)
        XCTAssertEqual(resumed.active?.cardsGained, 3)
        XCTAssertEqual(try resumed.finish(.unwell), id)
        XCTAssertFalse(try restoredCards.settle(workoutID: id).packs.isEmpty)
        XCTAssertTrue(c.deckLocked)  // the source gym remains active; the backup is independent
    }
}
