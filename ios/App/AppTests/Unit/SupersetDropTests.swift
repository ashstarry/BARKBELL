// SPDX-License-Identifier: AGPL-3.0-only
// b34 (`docs/02` §5.57): supersets and drop sets in the live workout — superset order (uneven sets, skipped done
// moves, round rest, risky reset, split), drop math (planned and on the spot), records and volume, opt-in gates,
// card evidence and the plan's TUNE IT edits.
import BarkbellData
import CardEngine
import Foundation
import OpenGymCore
import SwiftData
import XCTest

@testable import BARKBELL

final class SupersetDropTests: XCTestCase {
    final class Clock {
        var date = Date(timeIntervalSince1970: 1_795_622_400)
        func advance(_ seconds: Double) { date.addTimeInterval(seconds) }
    }

    /// A gym plan on every day; today's routine gets `moves` (exercise id, sets) in front, untimed.
    @MainActor private func setup(_ moves: [(String, Int)]) throws -> (ModelContainer, CardStore, TrainingStore, Clock, UUID) {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let clock = Clock()
        let c = try CardStore(container: db, seed: 34, now: { clock.date })
        let t = try TrainingStore(container: db, cards: c, now: { clock.date })
        var setup = try t.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.sex = "female"
        setup.trainingDays = Array(1...7)
        setup.cardioPreference = "none"
        t.chooseVenue("gym", in: &setup)
        try t.completeSetup(setup)
        let routineID = try XCTUnwrap(t.nextWorkout?.routineID)
        let ctx = ModelContext(db)
        let routine = try XCTUnwrap(ctx.fetch(FetchDescriptor<Routine>()).first { $0.id == routineID })
        let slots = (routine.exercises ?? []).sorted { $0.position < $1.position }
        for slot in slots { ctx.delete(slot) }
        for (i, move) in moves.enumerated() {
            let slot = RoutineExercise()
            slot.exerciseID = move.0
            slot.position = i
            slot.targetSets = move.1
            slot.targetReps = 8
            slot.targetKg = 40
            slot.routine = routine
            ctx.insert(slot)
        }
        try ctx.save()
        try t.refresh()
        return (db, c, t, clock, routineID)
    }

    @MainActor private func slot(_ t: TrainingStore, _ routine: UUID, _ index: Int) throws -> UUID {
        try XCTUnwrap(t.planWorkouts().first { $0.id == routine }?.moves[index].id)
    }

    /// Logs the cursor's next open row with its own numbers and returns its entry's exercise id.
    @MainActor @discardableResult private func logNext(_ t: TrainingStore, _ clock: Clock) throws -> String {
        let s = try XCTUnwrap(t.active)
        let next = try XCTUnwrap(s.nextSet)
        let entry = try XCTUnwrap(s.entries.first { $0.id == next.entryID })
        let row = try XCTUnwrap(entry.rows.first { $0.id == next.rowID })
        clock.advance(40)
        _ = try t.logSet(row.id, kg: row.kg, reps: row.reps, confirmTypo: true)
        return entry.exerciseID
    }

    @MainActor private func current(_ t: TrainingStore) -> String? { t.active?.current?.exerciseID }

    // MARK: Superset order

    @MainActor func testSupersetAlternatesRestsOnceAfterARoundAndFinishesTheLongerMoveAlone() throws {
        // Leg extension (machine, no warm-up ramp) 2 sets, leg curl 3 sets, then a cable curl.
        let (_, _, t, clock, routine) = try setup([("0585", 2), ("0586", 3), ("0868", 2)])
        XCTAssertTrue(try t.setSuperset(slotID: slot(t, routine, 0), routineID: routine, linked: true), "first link: explainer")
        XCTAssertFalse(try t.setSuperset(slotID: slot(t, routine, 0), routineID: routine, linked: true))
        try t.startToday()
        let s = try XCTUnwrap(t.active)
        XCTAssertEqual(s.entries.map { $0.superset?.tag }, ["A1", "A2", nil])
        XCTAssertEqual(s.entries[0].superset?.risky, false)
        XCTAssertEqual(s.flow, .partner(entryID: s.entries[1].id, gap: 0))
        // Round 1: A1 → A2 with no rest, then one rest.
        XCTAssertEqual(try logNext(t, clock), "0585")
        XCTAssertEqual(current(t), "0586")
        XCTAssertNil(t.active?.restDeadline, "no rest between members")
        XCTAssertNotNil(t.active?.setFrom, "the partner's set window starts at once")
        guard case .roundRest(let seconds, let round, let rounds)? = t.active?.flow else { return XCTFail("round rest ahead") }
        XCTAssertEqual(seconds, 90)
        XCTAssertEqual(round, 1)
        XCTAssertEqual(rounds, 3)
        XCTAssertEqual(try logNext(t, clock), "0586")
        XCTAssertEqual(current(t), "0585", "back to A1 for round 2")
        XCTAssertEqual(t.active?.restKind, "round")
        XCTAssertEqual(t.active?.restDeadline, clock.date.addingTimeInterval(90))
        // Round 2.
        XCTAssertEqual(try logNext(t, clock), "0585")
        XCTAssertEqual(try logNext(t, clock), "0586")
        // Round 3: A1 is done (2 sets), A2 goes alone with a rest after it, A1 skipped.
        XCTAssertEqual(current(t), "0586")
        XCTAssertEqual(t.active?.restKind, "round")
        XCTAssertEqual(try logNext(t, clock), "0586")
        XCTAssertEqual(current(t), "0586", "the superset is over: the logger stays, the next exercise follows as usual")
        XCTAssertNil(t.active?.restKind)
        XCTAssertNotNil(t.active?.restDeadline)
        XCTAssertEqual(t.active?.nextSet.flatMap { n in t.active?.entries.first { $0.id == n.entryID }?.exerciseID }, "0868")
    }

    @MainActor func testRiskyPairKeepsAResetAndSplitForTodayEndsTheAlternation() throws {
        // Barbell squat + barbell hip thrust: two heavy barbell compounds (risky).
        let (db, _, t, clock, routine) = try setup([("3593", 3), ("1060", 3)])
        let tuning0 = try t.planMoveTuning(slotID: slot(t, routine, 0), routineID: routine)
        XCTAssertEqual(tuning0.risk?.heavyBarbell, true)
        XCTAssertNotNil(tuning0.saferExerciseID)
        try t.setSuperset(slotID: slot(t, routine, 0), routineID: routine, linked: true)
        let tuning = try t.planMoveTuning(slotID: slot(t, routine, 0), routineID: routine)
        XCTAssertTrue(tuning.paired)
        XCTAssertEqual(tuning.gapSeconds, 30, "a risky pair keeps 0:30 between its moves")
        try t.startToday()
        XCTAssertEqual(t.active?.entries.first?.superset?.risky, true)
        // Warm-ups of A1 are done alone with the ordinary rest.
        while let next = t.active?.nextSet, next.warmup, t.active?.entries.first(where: { $0.id == next.entryID })?.exerciseID == "3593" {
            try logNext(t, clock)
            XCTAssertEqual(current(t), "3593")
            XCTAssertNil(t.active?.restKind)
        }
        XCTAssertEqual(try logNext(t, clock), "3593")
        XCTAssertEqual(current(t), "1060")
        XCTAssertEqual(t.active?.restKind, "gap")
        XCTAssertEqual(t.active?.restDeadline, clock.date.addingTimeInterval(30))
        // The user can set the reset to 0 in the plan; today: split the pair.
        let a = try XCTUnwrap(t.active?.entries.first)
        try t.splitSuperset(entryID: a.id)
        XCTAssertNil(t.active?.entries.first?.superset)
        try t.selectExercise(a.id)
        XCTAssertEqual(try logNext(t, clock), "3593")
        XCTAssertEqual(current(t), "3593", "split: no more alternation")
        // The plan keeps the pair.
        let slots = try ModelContext(db).fetch(FetchDescriptor<RoutineExercise>()).filter { $0.routine?.id == routine }
        XCTAssertEqual(Set(slots.compactMap(\.supersetGroup)).count, 1)
        try t.setSupersetGap(slotID: slot(t, routine, 0), routineID: routine, seconds: 0)
        XCTAssertEqual(try t.planMoveTuning(slotID: slot(t, routine, 0), routineID: routine).gapSeconds, 0)
    }

    @MainActor func testSwapInPartnerUnlinkReorderAndRemoveKeepGroupsTidy() throws {
        let (_, _, t, _, routine) = try setup([("3593", 3), ("1060", 3), ("0585", 3)])
        let a = try slot(t, routine, 0)
        try t.setSuperset(slotID: a, routineID: routine, linked: true)
        let safer = try XCTUnwrap(t.planMoveTuning(slotID: a, routineID: routine).saferExerciseID)
        try t.swapInPartner(slotID: a, routineID: routine, exerciseID: safer)
        let after = try t.planMoveTuning(slotID: a, routineID: routine)
        XCTAssertTrue(after.paired)
        XCTAssertNil(after.risk)
        XCTAssertEqual(after.gapSeconds, 0)
        // Moving the partner away from A unlinks (openGym cleanupSg).
        var moves = try XCTUnwrap(t.planWorkouts().first { $0.id == routine }?.moves)
        try t.reorderMoves(in: routine, to: [moves[0].id, moves[2].id, moves[1].id])
        moves = try XCTUnwrap(t.planWorkouts().first { $0.id == routine }?.moves)
        XCTAssertTrue(moves.allSatisfy { $0.supersetGroup == nil })
        // Link, remove the partner (no group left), undo (the link is back).
        try t.setSuperset(slotID: moves[0].id, routineID: routine, linked: true)
        let snapshot = try t.removeMove(moves[1].id, from: routine)
        XCTAssertTrue(try XCTUnwrap(t.planWorkouts().first { $0.id == routine }?.moves).allSatisfy { $0.supersetGroup == nil })
        try t.restoreMove(snapshot)
        moves = try XCTUnwrap(t.planWorkouts().first { $0.id == routine }?.moves)
        XCTAssertNotNil(moves[0].supersetGroup)
        XCTAssertEqual(moves[0].supersetGroup, moves[1].supersetGroup)
        try t.setSuperset(slotID: moves[0].id, routineID: routine, linked: false)
        XCTAssertTrue(try XCTUnwrap(t.planWorkouts().first { $0.id == routine }?.moves).allSatisfy { $0.supersetGroup == nil })
    }

    // MARK: Drops

    @MainActor func testPlannedDropsComeWithNoRestAndCountForVolumeButNotRecords() throws {
        let (db, _, t, clock, routine) = try setup([("0585", 2), ("0868", 2)])
        try t.setFinisher(slotID: slot(t, routine, 0), routineID: routine, drops: 2, percent: 20)
        let tuning = try t.planMoveTuning(slotID: slot(t, routine, 0), routineID: routine)
        XCTAssertEqual(tuning.finisherDrops, 2)
        XCTAssertEqual(tuning.dropKg.count, 2)
        XCTAssertLessThan(tuning.dropKg[0], tuning.mainKg)
        XCTAssertLessThan(tuning.dropKg[1], tuning.dropKg[0])
        try t.startToday()
        let entry = try XCTUnwrap(t.active?.entries.first)
        XCTAssertEqual(entry.finisherDrops, 2)
        let last = try XCTUnwrap(entry.rows.last)
        XCTAssertEqual(last.drops.count, 2, "planned drops wait under the last set")
        XCTAssertTrue(entry.rows.dropLast().allSatisfy { $0.drops.isEmpty })
        try logNext(t, clock)
        XCTAssertNil(t.active?.dropRow)
        XCTAssertNil(t.active?.dropOffer, "never on an earlier set")
        clock.advance(10)
        _ = try t.logSet(last.id, kg: 50, reps: 8, confirmTypo: true)
        // The set stays 50 × 8; drops are rebuilt from it, each 20 % lighter on the unit's step (2.5 kg, 5 lb); no rest.
        XCTAssertEqual(t.active?.dropRow, last.id)
        XCTAssertNil(t.active?.restDeadline)
        XCTAssertEqual(t.active?.nextSet?.drop, 0)
        XCTAssertEqual(t.active?.nextSet?.plannedDrops, 2)
        let logged = try XCTUnwrap(t.active?.entries.first?.rows.last)
        XCTAssertEqual(logged.kg, 50)
        let step = t.unit == .lb ? 5.0 : 2.5
        var expected: [Double] = []
        var w = Mass.kilograms(50).value(in: t.unit)
        for _ in 0..<2 { w = (w * 0.8 / step).rounded() * step; expected.append(w) }
        XCTAssertEqual(logged.drops.count, expected.count)
        for (drop, want) in zip(logged.drops, expected) { XCTAssertEqual(Mass.kilograms(drop.kg).value(in: t.unit), want, accuracy: 0.01) }
        clock.advance(30)
        try t.logDrop(rowID: last.id, kg: 40, reps: 7)
        XCTAssertEqual(t.active?.nextSet?.drop, 1)
        XCTAssertNil(t.active?.restDeadline)
        clock.advance(30)
        try t.logDrop(rowID: last.id, kg: 30, reps: 6)
        XCTAssertNil(t.active?.dropRow)
        XCTAssertNotNil(t.active?.restDeadline, "the rest after the exercise runs once the drops are done")
        let row = try XCTUnwrap(t.active?.entries.first?.rows.last)
        XCTAssertEqual(row.kg, 50, "the finished set is never changed")
        XCTAssertEqual(row.reps, 8)
        XCTAssertEqual(row.drops, [SetDrop(kg: 40, reps: 7, done: true), SetDrop(kg: 30, reps: 6, done: true)])
        // Volume counts drops; records use the main set only.
        let set = try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<SetEntry>()).first { $0.id == last.id })
        XCTAssertEqual(set.dropVolumeKg, 40 * 7 + 30 * 6)
        XCTAssertFalse(set.isPR && set.kg != 50)
        // Undo takes back the last drop first, then the one before, then the set.
        XCTAssertEqual(try t.undoLastSet(), last.id)
        XCTAssertEqual(t.active?.entries.first?.rows.last?.drops.map(\.done), [true, false])
        XCTAssertEqual(t.active?.dropRow, last.id)
        XCTAssertNotNil(t.active?.entries.first?.rows.last?.completedAt)
        // A program flag remembers the user has done drop sets.
        let profile = try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<UserProfile>()).first)
        let journal = try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<TrainingProgramJournal>()).first { $0.id == profile.id })
        XCTAssertEqual(try JSONDecoder().decode(TrainingProgramData.self, from: journal.payload).usedDropSets, true)
    }

    @MainActor func testOnTheSpotDropOnlyAfterTheLastSetWhileItsRestRuns() throws {
        let (_, _, t, clock, _) = try setup([("0868", 2), ("0585", 2)])
        try t.startToday()
        try logNext(t, clock)
        XCTAssertNil(t.active?.dropOffer, "never after an earlier set")
        try logNext(t, clock)
        let offer = try XCTUnwrap(t.active?.dropOffer, "after the last set")
        let entry = try XCTUnwrap(t.active?.entries.first)
        XCTAssertEqual(offer.rowID, entry.rows.last?.id)
        XCTAssertLessThan(offer.kg, entry.rows.last?.kg ?? 0)
        // Moving on to the next exercise takes it away.
        try t.beginExercise(try XCTUnwrap(t.active?.entries.last?.id))
        XCTAssertNil(t.active?.dropOffer)
        try t.selectExercise(entry.id)
        XCTAssertNil(t.active?.dropOffer)
        // Added on the spot: the row is untouched, a drop waits, no rest; it can be logged and undone.
        let kg = try t.addDrop(rowID: offer.rowID)
        XCTAssertEqual(kg, offer.kg)
        XCTAssertEqual(t.active?.dropRow, offer.rowID)
        XCTAssertNil(t.active?.restDeadline)
        XCTAssertEqual(t.active?.nextSet?.plannedDrops, 0)
        try t.logDrop(rowID: offer.rowID, kg: kg, reps: 6)
        XCTAssertEqual(t.active?.entries.first?.rows.last?.drops, [SetDrop(kg: kg, reps: 6, done: true)])
        XCTAssertNotNil(t.active?.dropOffer, "another drop may follow while the rest runs")
        // An open drop added on the spot goes when the user moves on; finishing keeps only logged drops.
        try t.addDrop(rowID: offer.rowID)
        try t.selectExercise(try XCTUnwrap(t.active?.entries.last?.id))
        XCTAssertEqual(t.active?.entries.first?.rows.last?.drops.count, 1)
        XCTAssertNil(t.active?.dropRow)
    }

    @MainActor func testDropEvidenceAndSupersetEvidenceForCards() throws {
        let (db, c, t, clock, routine) = try setup([("0585", 2), ("0586", 2)])
        try t.setSuperset(slotID: slot(t, routine, 0), routineID: routine, linked: true)
        try t.startToday()
        for _ in 0..<4 { try logNext(t, clock) }
        let row = try XCTUnwrap(t.active?.entries.last?.rows.last)
        let kg = try t.addDrop(rowID: row.id)
        try t.logDrop(rowID: row.id, kg: kg, reps: 8)
        let tx = try CardInventoryTransaction(container: db, catalog: c.catalog, seed: 0, calendar: .current)
        let session = try XCTUnwrap(ModelContext(db).fetch(FetchDescriptor<WorkoutSession>()).first)
        let s = try XCTUnwrap(tx.context.fetch(FetchDescriptor<WorkoutSession>()).first { $0.id == session.id })
        let summary = try c.summary(for: s, in: tx, through: clock.date)
        let work = summary.sets.filter { !$0.warmup }
        XCTAssertEqual(work.filter(\.superset).count, 4, "a round is two superset sets")
        XCTAssertEqual(work.filter(\.dropSet).count, 1)
        XCTAssertEqual(work.first(where: \.dropSet)?.extraVolumeKg, kg * 8)
        XCTAssertTrue(work.first(where: \.dropSet)?.planned ?? false, "#036 counts it")
    }

    // MARK: Opt-in gates

    @MainActor func testQuickBuildPairsAccessoriesOnlyForSupersetUsersAndNeverHeavyBarbellLifts() throws {
        let (_, _, t, _, routine) = try setup([("0585", 3), ("0586", 3)])
        let plain = t.quickPairs([TrainingMove(id: "0868", sets: 3, reps: 8, kg: 20, timed: false),
                                  TrainingMove(id: "0585", sets: 3, reps: 8, kg: 40, timed: false)])
        XCTAssertNotNil(plain[0].superset, "two calm accessories pair")
        XCTAssertEqual(plain[0].superset, plain[1].superset)
        let heavy = t.quickPairs([TrainingMove(id: "3593", sets: 3, reps: 8, kg: 60, timed: false),
                                  TrainingMove(id: "0868", sets: 3, reps: 8, kg: 20, timed: false)])
        XCTAssertTrue(heavy.allSatisfy { $0.superset == nil }, "a heavy barbell lift is never auto-paired")
        // A never-user's quick workout has no superset.
        try t.startQuick(minutes: 40)
        XCTAssertTrue(t.active?.entries.allSatisfy { $0.superset == nil } ?? false)
        _ = try t.finish(.abandoned)
        // After linking one themselves, the gate opens (the flag is what the builder reads).
        try t.setSuperset(slotID: slot(t, routine, 0), routineID: routine, linked: true)
        let data = try t.programData()
        XCTAssertEqual(data.usedSupersets, true)
        XCTAssertNotEqual(data.usedDropSets, true)
    }

    func testRiskRulesReadTheCatalogue() throws {
        let catalogue = try ExerciseCatalogue()
        func m(_ id: String) throws -> ExerciseMovement { try XCTUnwrap(catalogue[id]?.movement) }
        XCTAssertEqual(SupersetRisk.assess(try m("3593"), try m("1060"))?.heavyBarbell, true, "squat + hip thrust")
        XCTAssertNil(SupersetRisk.assess(try m("0585"), try m("0586")), "leg extension + leg curl: front and back")
        XCTAssertEqual(SupersetRisk.assess(try m("0032"), try m("0085"))?.lowerBack, true, "deadlift + Romanian deadlift")
        XCTAssertEqual(SupersetRisk.assess(try m("0585"), try m("3593"))?.sameMuscle, true, "two quad moves")
    }
}
