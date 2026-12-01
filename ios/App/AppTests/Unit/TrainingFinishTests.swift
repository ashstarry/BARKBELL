// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-010: ending a workout with unlogged sets (filled from the plan) and undoing the last logged set.
final class TrainingFinishTests: XCTestCase {
    final class Clock {
        var date = Date(timeIntervalSince1970: 1_795_622_400)
        func advance(_ seconds: Double) { date.addTimeInterval(seconds) }
    }

    /// "home": its 40-minute quick workout is four exercises of three working sets (12 planned).
    @MainActor private func setup(_ venue: String = "home", cardio: String = "none") throws -> (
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
        try t.completeSetup(setup)
        return (db, c, t, clock)
    }

    /// A 40-minute quick workout at home: four exercises of three working sets, no cardio finisher.
    @MainActor private func startTwelve(_ store: TrainingStore) throws -> (UUID, [TrainingSetView]) {
        let id = try store.startQuick(minutes: 40)
        let working = try XCTUnwrap(store.active).entries.flatMap(\.rows).filter { !$0.isWarmup }
        XCTAssertEqual(working.count, 12)
        return (id, working)
    }

    /// Ten recorded cardio minutes make the workout valid from the first set (cards show only on a valid workout;
    /// without cardio that takes six working sets). A quick workout has no cardio unit in its plan.
    @MainActor private func validate(_ store: TrainingStore) throws {
        try store.finishCardio(kind: "bike", seconds: 600)
    }

    @MainActor private func rows(_ db: ModelContainer, _ id: UUID) throws -> [SetEntry] {
        let session = try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == id })
        return (session.entries ?? []).sorted { $0.position < $1.position }
            .flatMap { ($0.sets ?? []).sorted { $0.position < $1.position } }
    }

    @MainActor private func session(_ db: ModelContainer, _ id: UUID) throws -> WorkoutSession {
        try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == id })
    }

    @MainActor private func streak(_ db: ModelContainer) throws -> Int {
        try ModelContext(db).fetch(FetchDescriptor<StreakState>()).first?.currentDays ?? 0
    }

    private func workoutPack(_ result: CardWorkoutResult) -> CardPackPreview? {
        result.packs.first { $0.reason == .workout }
    }

    // MARK: Part A

    @MainActor func testFinishFillsOpenSetsBackedByTime() throws {
        let (db, c, s, clock) = try setup()
        let (id, working) = try startTwelve(s)
        let start = clock.date
        clock.advance(40 * 60)
        let preview = try s.finishPreview()
        XCTAssertEqual(
            preview,
            FinishPreview(
                planned: 12, logged: 0, filled: 12, counted: 12, completionFraction: 1, cards: 3, voidPack: false,
                valid: true))
        // `.abandoned` is what the logger sends below 100 %: it also means "the user ended it".
        XCTAssertEqual(try s.finish(.abandoned), id)
        XCTAssertEqual(try session(db, id).outcome, "completed")
        XCTAssertEqual(try session(db, id).completionFraction, 1)
        let filled = try rows(db, id).filter { !$0.isWarmup }
        XCTAssertEqual(filled.map(\.id), working.map(\.id))
        XCTAssertTrue(filled.allSatisfy { $0.isFilledFromPlan && !$0.isPR && !$0.isFailed && $0.rpe == nil })
        XCTAssertEqual(filled.map(\.kg), working.map(\.kg))
        XCTAssertEqual(filled.map(\.reps), working.map(\.reps))
        XCTAssertEqual(filled.compactMap(\.completedAt), (1...12).map { start.addingTimeInterval(Double($0 * 120)) })
        XCTAssertEqual(try streak(db), 1)
        let result = try c.settle(workoutID: id)
        XCTAssertEqual(workoutPack(result)?.cardCount, 3)
        XCTAssertEqual(result.loggedSets, 0)
        XCTAssertEqual(result.filledSets, 12)
        XCTAssertTrue(result.score.workout.sets.allSatisfy { $0.restOffsetSeconds == nil && !$0.personalRecord })
        XCTAssertEqual(try session(db, id).filledWorkingSets, 12)
    }

    @MainActor func testFinishRightAfterStartFillsNothing() throws {
        let (db, c, s, clock) = try setup()
        let (id, _) = try startTwelve(s)
        clock.advance(60)
        let preview = try s.finishPreview()
        XCTAssertEqual(preview.filled, 0)
        XCTAssertEqual(preview.cards, 0)
        XCTAssertFalse(preview.valid)
        XCTAssertEqual(try s.finish(.completed), id)
        XCTAssertTrue(try rows(db, id).allSatisfy { $0.completedAt == nil && !$0.isFilledFromPlan })
        XCTAssertEqual(try session(db, id).outcome, "abandoned")
        XCTAssertEqual(try streak(db), 0)
        let result = try c.settle(workoutID: id)
        XCTAssertNil(workoutPack(result))
        XCTAssertTrue(result.packs.isEmpty)
    }

    @MainActor func testFilledSetNeverSetsARecord() throws {
        let (db, c, s, clock) = try setup("gym")
        let first = try s.startQuick(minutes: 20, focus: "upper")
        let entry = try XCTUnwrap(s.active?.entries.first { e in e.rows.contains { !$0.isWarmup && $0.kg >= 10 } })
        let work = entry.rows.filter { !$0.isWarmup }
        XCTAssertGreaterThanOrEqual(work.count, 2)
        let light = (work[0].kg / 2).rounded(.down)
        _ = try s.logSet(work[0].id, kg: light, reps: work[0].reps, confirmTypo: true)
        clock.advance(30 * 60)
        _ = try s.finish(.completed)
        let filled = try rows(db, first).filter { $0.exercise?.id == entry.id && $0.isFilledFromPlan }
        XCTAssertFalse(filled.isEmpty)
        // Heavier than the logged set, and the logged set made the in-workout best non-zero: still no record.
        XCTAssertTrue(filled.allSatisfy { $0.kg > light && !$0.isPR })
        let paid = try c.settle(workoutID: first)
        XCTAssertFalse(paid.score.workout.sets.contains(where: \.personalRecord))
        XCTAssertFalse(paid.packs.contains { $0.reason == .record })

        // The next workout: "previous best" is the logged set, not the heavier filled ones.
        clock.advance(600)
        _ = try s.startQuick(minutes: 20, focus: "upper")
        let again = try XCTUnwrap(s.active?.entries.first { $0.exerciseID == entry.exerciseID })
        let row = try XCTUnwrap(again.rows.first { !$0.isWarmup })
        let between = light + 1
        XCTAssertLessThan(between, try XCTUnwrap(filled.first).kg)
        _ = try s.logSet(row.id, kg: between, reps: row.reps, confirmTypo: true)
        let logged = try XCTUnwrap(s.active?.entries.first { $0.id == again.id }?.rows.first { $0.id == row.id })
        XCTAssertTrue(logged.isPR)
    }

    @MainActor func testFilledSetsKeepNextTarget() throws {
        let (_, _, s, clock) = try setup("gym")
        _ = try s.startQuick(minutes: 20, focus: "upper")
        let before = try XCTUnwrap(s.active).entries.map { ($0.exerciseID, $0.targetKg, $0.targetReps) }
        let rowsBefore = try XCTUnwrap(s.active).entries.map { $0.rows.filter { !$0.isWarmup }.map(\.kg) }
        clock.advance(30 * 60)
        _ = try s.finish(.completed)
        clock.advance(600)
        _ = try s.startQuick(minutes: 20, focus: "upper")
        let after = try XCTUnwrap(s.active).entries.map { ($0.exerciseID, $0.targetKg, $0.targetReps) }
        XCTAssertEqual(after.map(\.0), before.map(\.0))
        XCTAssertEqual(after.map(\.1), before.map(\.1))
        XCTAssertEqual(after.map(\.2), before.map(\.2))
        XCTAssertEqual(try XCTUnwrap(s.active).entries.map { $0.rows.filter { !$0.isWarmup }.map(\.kg) }, rowsBefore)
        // Every filled set is invisible to "last time" as well.
        XCTAssertTrue(try XCTUnwrap(s.active).entries.allSatisfy { $0.previousKg == nil })
    }

    @MainActor func testUnwellAndAutomaticDoNotFill() throws {
        let (db, _, s, clock) = try setup()
        let (unwell, working) = try startTwelve(s)
        _ = try s.logSet(working[0].id, kg: working[0].kg, reps: working[0].reps)
        clock.advance(30 * 60)
        XCTAssertEqual(try s.finishPreview().filled, 11)
        XCTAssertEqual(try s.finish(.unwell), unwell)
        XCTAssertEqual(try session(db, unwell).outcome, "unwell")
        XCTAssertEqual(try rows(db, unwell).filter { $0.completedAt != nil }.count, 1)
        XCTAssertFalse(try rows(db, unwell).contains(where: \.isFilledFromPlan))

        let (automatic, rows2) = try startTwelve(s)
        _ = try s.logSet(rows2[0].id, kg: rows2[0].kg, reps: rows2[0].reps)
        clock.advance(45 * 60)
        XCTAssertEqual(try s.recoverForgotten(), automatic)
        XCTAssertEqual(try session(db, automatic).outcome, "automatic")
        XCTAssertEqual(try rows(db, automatic).filter { $0.completedAt != nil }.count, 1)
        XCTAssertFalse(try rows(db, automatic).contains(where: \.isFilledFromPlan))
    }

    @MainActor func testFinishPreviewMatchesFinish() throws {
        enum Situation: CaseIterable { case nothingLogged, someLogged, allLogged }
        for situation in Situation.allCases {
            let (db, c, s, clock) = try setup()
            let (id, working) = try startTwelve(s)
            var expected: (filled: Int, cards: Int, void: Bool, valid: Bool)
            switch situation {
            case .nothingLogged:
                clock.advance(10 * 60 + 30)  // five sets backed
                expected = (5, 0, false, false)
            case .someLogged:
                for row in working.prefix(3) {
                    clock.advance(100)
                    _ = try s.logSet(row.id, kg: row.kg, reps: row.reps)
                }
                XCTAssertEqual(s.active?.cardsGained, 0)  // three sets: not yet a valid workout
                clock.advance(8 * 60 + 119)  // four more: 7 of 12, valid, under 60 %: one card, kept (no 60 % void)
                expected = (4, 1, false, true)
            case .allLogged:
                for row in working {
                    clock.advance(100)
                    _ = try s.logSet(row.id, kg: row.kg, reps: row.reps)
                }
                clock.advance(3600)
                expected = (0, 3, false, true)
            }
            let store = try BarkbellBackup.export(from: db)
            let view = try XCTUnwrap(s.active)
            let preview = try s.finishPreview()
            XCTAssertEqual(try BarkbellBackup.export(from: db), store, "\(situation): the preview wrote")
            try s.refresh()
            XCTAssertEqual(s.active?.progress, view.progress)
            XCTAssertEqual(s.active?.cardsGained, view.cardsGained)
            XCTAssertEqual(try s.finishPreview(), preview, "\(situation): the preview is not repeatable")
            let logged = situation == .nothingLogged ? 0 : situation == .someLogged ? 3 : 12
            XCTAssertEqual(preview.planned, 12)
            XCTAssertEqual(preview.logged, logged)
            XCTAssertEqual(preview.filled, expected.filled, "\(situation)")
            XCTAssertEqual(preview.counted, logged + expected.filled)
            XCTAssertEqual(preview.cards, expected.cards, "\(situation)")
            XCTAssertEqual(preview.voidPack, expected.void, "\(situation)")
            XCTAssertEqual(preview.valid, expected.valid, "\(situation)")

            XCTAssertEqual(try s.finish(.completed), id)
            let done = try rows(db, id).filter { !$0.isWarmup }
            XCTAssertEqual(done.filter(\.isFilledFromPlan).count, preview.filled, "\(situation)")
            XCTAssertEqual(done.filter { $0.completedAt != nil }.count, preview.counted, "\(situation)")
            XCTAssertEqual(try session(db, id).completionFraction, preview.completionFraction, accuracy: 1e-12)
            let result = try c.settle(workoutID: id)
            XCTAssertEqual(workoutPack(result)?.cardCount ?? 0, preview.cards, "\(situation)")
            XCTAssertEqual(result.score.workout.eligible, preview.valid, "\(situation)")
            XCTAssertEqual(result.loggedSets, preview.logged)
            XCTAssertEqual(result.filledSets, preview.filled)
        }
    }

    /// FIXLIST-001 item 2: cardio still running when the finish sheet opens backs no strength set, in the preview
    /// exactly as in the finish — whether the screen first saves the running cardio (`finishCardio`, as the cardio
    /// workbench does) or ends straight away (`finish`, as the strength logger does), and also while it is paused.
    @MainActor func testFinishPreviewMatchesFinishWithRunningCardio() throws {
        enum Route: CaseIterable { case saveCardioThenFinish, finishDirectly, pausedThenFinish }
        // A quick workout without a cardio unit, and today's planned workout whose 20-minute finisher is a plan unit.
        for (finisher, route) in [false, true].flatMap({ f in Route.allCases.map { (f, $0) } }) {
            let (db, c, s, clock) = try setup(cardio: finisher ? "little" : "none")
            let id = finisher ? try s.startToday() : try startTwelve(s).0
            let working = try XCTUnwrap(s.active).entries.flatMap(\.rows).filter { !$0.isWarmup }
            let cardioMinutes = finisher ? 5 : 15
            XCTAssertEqual(try XCTUnwrap(s.active).cardioMinutes, finisher ? 20 : 0)   // "a little" = 20 (TASK-024)
            XCTAssertGreaterThanOrEqual(working.count, 8)
            for row in working.prefix(3) {
                clock.advance(100)
                _ = try s.logSet(row.id, kg: row.kg, reps: row.reps)
            }
            clock.advance(10 * 60)  // ten strength minutes after the last set: five sets backed
            try s.beginCardio(kind: "bike")
            clock.advance(Double(cardioMinutes) * 60)  // cardio still running (or paused, below)
            if route == .pausedThenFinish {
                try s.pauseCardio()
                clock.advance(30)
            }
            let before = try BarkbellBackup.export(from: db)
            let preview = try s.finishPreview()
            XCTAssertEqual(try BarkbellBackup.export(from: db), before, "\(finisher) \(route): the preview wrote")
            XCTAssertEqual(preview.planned, working.count)
            XCTAssertEqual(preview.logged, 3)
            // The cardio minutes are not strength time: 10 min (+30 s paused) back five sets, not more.
            XCTAssertEqual(preview.filled, 5, "\(finisher) \(route)")
            // The finisher's running minutes count toward its plan unit (5 of 20 minutes since TASK-024: a quarter).
            let units = Double(working.count + (finisher ? 1 : 0))
            XCTAssertEqual(preview.completionFraction, (8 + (finisher ? 0.25 : 0)) / units, accuracy: 1e-12)

            switch route {
            case .saveCardioThenFinish:
                // What the cardio workbench does: save the running cardio, then end.
                let live = try XCTUnwrap(s.active)
                let running = live.cardioStartedAt.map { Int(clock.date.timeIntervalSince($0)) } ?? 0
                let seconds = live.cardioElapsedSeconds + running
                XCTAssertEqual(seconds, cardioMinutes * 60)
                try s.finishCardio(kind: "bike", seconds: seconds)
            case .finishDirectly, .pausedThenFinish: break
            }
            XCTAssertEqual(try s.finish(.completed), id)
            let done = try rows(db, id).filter { !$0.isWarmup }
            XCTAssertEqual(done.filter(\.isFilledFromPlan).count, preview.filled, "\(route)")
            XCTAssertEqual(done.filter { $0.completedAt != nil }.count, preview.counted, "\(route)")
            XCTAssertEqual(try session(db, id).completionFraction, preview.completionFraction, accuracy: 1e-12)
            let result = try c.settle(workoutID: id)
            XCTAssertEqual(workoutPack(result)?.cardCount ?? 0, preview.cards, "\(route)")
            XCTAssertEqual(result.score.workout.eligible, preview.valid, "\(route)")
            XCTAssertEqual(result.loggedSets, preview.logged, "\(route)")
            XCTAssertEqual(result.filledSets, preview.filled, "\(route)")
            XCTAssertEqual(
                result.score.workout.cardio.map(\.minutes).reduce(0, +), Double(cardioMinutes), "\(finisher) \(route)")
        }
    }

    // MARK: Part B

    @MainActor func testUndoRestoresTheSet() throws {
        // Two identical gyms: one logs three sets, the other logs, undoes and logs the third again.
        let (dbA, cA, a, clockA) = try setup()
        let (dbB, cB, b, clockB) = try setup()
        let (idA, rowsA) = try startTwelve(a)
        let (idB, rowsB) = try startTwelve(b)
        XCTAssertNil(try b.undoLastSet())
        try validate(a)
        try validate(b)
        for k in 0..<2 {
            clockA.advance(100)
            clockB.advance(100)
            _ = try a.logSet(rowsA[k].id, kg: rowsA[k].kg, reps: rowsA[k].reps)
            _ = try b.logSet(rowsB[k].id, kg: rowsB[k].kg, reps: rowsB[k].reps)
        }
        let open = try XCTUnwrap(b.active)
        clockA.advance(100)
        clockB.advance(100)
        let kg = rowsB[2].kg + 2.5, reps = rowsB[2].reps - 1
        _ = try a.logSet(rowsA[2].id, kg: kg, reps: reps, confirmTypo: true)
        _ = try b.logSet(rowsB[2].id, kg: kg, reps: reps, confirmTypo: true)
        XCTAssertEqual(b.active?.cardsGained, 1)
        XCTAssertNotNil(b.active?.restDeadline)
        XCTAssertEqual(b.active?.undoableSetID, rowsB[2].id)

        XCTAssertEqual(try b.undoLastSet(), rowsB[2].id)
        let undone = try XCTUnwrap(b.active)
        let row = try XCTUnwrap(undone.entries.flatMap(\.rows).first { $0.id == rowsB[2].id })
        XCTAssertNil(row.completedAt)
        XCTAssertEqual(row.kg, kg)
        XCTAssertEqual(row.reps, reps)
        XCTAssertFalse(row.isFailed || row.isPR)
        XCTAssertNil(undone.restDeadline)
        XCTAssertEqual(undone.lastLoggedAt, open.lastLoggedAt)
        XCTAssertEqual(undone.progress, open.progress)
        XCTAssertEqual(undone.score?.workout.completionFraction, open.score?.workout.completionFraction)
        XCTAssertEqual(undone.score?.workout.sets.count, 2)
        XCTAssertEqual(undone.cardsGained, 1)  // the revealed card stays shown
        XCTAssertEqual(undone.undoableSetID, rowsB[1].id)

        _ = try b.logSet(rowsB[2].id, kg: kg, reps: reps, confirmTypo: true)
        let single = try XCTUnwrap(a.active), relogged = try XCTUnwrap(b.active)
        func state(_ v: TrainingSessionView, _ rows: [TrainingSetView]) -> [String] {
            let index = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.id, $0) })
            let sets = v.entries.flatMap(\.rows).filter { index[$0.id] != nil }.map {
                "\(index[$0.id]!) \($0.kg) \($0.reps) \($0.completedAt?.timeIntervalSince1970 ?? -1) \($0.isPR) \($0.isFailed)"
            }
            return sets + [
                "\(v.restDeadline?.timeIntervalSince1970 ?? -1)", "\(v.lastLoggedAt?.timeIntervalSince1970 ?? -1)",
                "\(v.progress)", "\(v.cardsGained)", "\(v.lockedPacks)", "\(v.milestones)",
                "\(v.forgottenDeadline?.timeIntervalSince1970 ?? -1)",
                "\(v.score?.final ?? -1)", "\(v.score?.workout.sets.map(\.restOffsetSeconds) ?? [])",
                "\(v.current.flatMap { e in v.entries.firstIndex { $0.id == e.id } } ?? -1)",
            ]
        }
        XCTAssertEqual(state(relogged, rowsB), state(single, rowsA))

        // The same card: both gyms settle and open an identical workout pack.
        clockA.advance(60)
        clockB.advance(60)
        _ = try a.finish(.unwell)
        _ = try b.finish(.unwell)
        let packA = try XCTUnwrap(workoutPack(try cA.settle(workoutID: idA)))
        let packB = try XCTUnwrap(workoutPack(try cB.settle(workoutID: idB)))
        XCTAssertEqual(packA.cardCount, 1)
        XCTAssertEqual(packB.cardCount, 1)
        XCTAssertEqual(try cA.open(packID: packA.id).cards.map(\.copy.id), try cB.open(packID: packB.id).cards.map(\.copy.id))
        XCTAssertEqual(try rows(dbA, idA).filter { $0.completedAt != nil }.count, 3)
        XCTAssertEqual(try rows(dbB, idB).filter { $0.completedAt != nil }.count, 3)
    }

    @MainActor func testUndoKeepsGainedCardsButSettlementUsesFinalProgress() throws {
        let (_, c, s, clock) = try setup()
        let (id, working) = try startTwelve(s)
        try validate(s)
        for row in working.prefix(3) {
            clock.advance(100)
            _ = try s.logSet(row.id, kg: row.kg, reps: row.reps)
        }
        XCTAssertEqual(s.active?.progress, 0.25)
        XCTAssertEqual(s.active?.cardsGained, 1)
        XCTAssertEqual(try s.undoLastSet(), working[2].id)
        XCTAssertLessThan(try XCTUnwrap(s.active?.progress), 0.25)
        XCTAssertEqual(s.active?.cardsGained, 1)
        XCTAssertEqual(s.active?.lockedPacks, false)
        XCTAssertEqual(try s.finishPreview().cards, 0)
        XCTAssertEqual(try s.finish(.unwell), id)
        XCTAssertNil(workoutPack(try c.settle(workoutID: id)))
    }

    @MainActor func testUndoneRecordLeavesNoTrace() throws {
        let (db, c, s, clock) = try setup()
        let (id, _) = try startTwelve(s)
        let entries = try XCTUnwrap(s.active).entries
        let lift = try XCTUnwrap(entries.first { !$0.timed })
        let others = entries.filter { $0.id != lift.id }.flatMap { $0.rows.filter { !$0.isWarmup } }
        let own = lift.rows.filter { !$0.isWarmup }
        // Five light sets (two of them on the lift), then a heavier third set on the lift: an in-workout record.
        let working = Array(others.prefix(3)) + own
        for (k, row) in working.enumerated() {
            clock.advance(100)
            let kg = k == 5 ? row.kg + 10 : max(1, (row.kg / 2).rounded(.down))
            _ = try s.logSet(row.id, kg: kg, reps: row.reps, confirmTypo: true)
        }
        let record = try XCTUnwrap(s.active?.entries.flatMap(\.rows).first { $0.id == working[5].id })
        XCTAssertTrue(record.isPR)
        XCTAssertTrue(s.active?.score?.workout.sets.contains(where: \.personalRecord) ?? false)
        XCTAssertEqual(try s.undoLastSet(), working[5].id)
        XCTAssertFalse(try XCTUnwrap(s.active?.entries.flatMap(\.rows).first { $0.id == working[5].id }).isPR)
        XCTAssertFalse(s.active?.score?.workout.sets.contains(where: \.personalRecord) ?? true)
        XCTAssertEqual(try s.undoLastSet(), working[4].id)
        XCTAssertEqual(s.active?.lastLoggedAt, try rows(db, id).first { $0.id == working[3].id }?.completedAt)
        for row in working[4...5] {
            clock.advance(100)
            _ = try s.logSet(row.id, kg: max(1, (row.kg / 2).rounded(.down)), reps: row.reps, confirmTypo: true)
        }
        clock.advance(60)
        _ = try s.finish(.unwell)
        let result = try c.settle(workoutID: id)
        XCTAssertFalse(result.packs.contains { $0.reason == .record })
        XCTAssertFalse(try rows(db, id).contains(where: \.isPR))
    }
}
