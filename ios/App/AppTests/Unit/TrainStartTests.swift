// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// TASK-025: the logic that could silently go wrong — which card a tap turns, which workouts count as training for
/// the BODY figure, when START plays its entrance, and the home card's one-line summary.
@MainActor final class TrainStartTests: XCTestCase {

    // MARK: Tap a card (item 4)

    func testATapOnAFaceDownCardTurnsThatCard() {
        var fan = PackFan(count: 3)
        // Slots: 0 middle, 1 left, 2 right; card i starts in slot i.
        XCTAssertEqual(fan.target(tapped: 1), 1, "left tapped → left turns")
        fan.turn(1)
        XCTAssertEqual(fan.current, 1)
        XCTAssertEqual(fan.slot(of: 1), 0, "the turned card comes to the middle")
        XCTAssertEqual(fan.slot(of: 0), 1, "the middle card takes its place on the left")
        XCTAssertEqual(fan.target(tapped: 2), 2, "right tapped → right turns")
        fan.turn(2)
        XCTAssertEqual(fan.target(tapped: nil), 0, "the last face-down card")
        fan.turn(0)
        XCTAssertTrue(fan.allTurned)
        XCTAssertNil(fan.target(tapped: nil))
        XCTAssertNil(fan.target(tapped: 1))
        XCTAssertEqual(fan.order, [1, 2, 0])
    }

    func testATapElsewhereTurnsMiddleThenLeftThenRight() {
        var fan = PackFan(count: 3)
        var order: [Int] = []
        while let next = fan.target(tapped: nil) {
            // Which spot the card stood in when it was turned.
            order.append(fan.slot(of: next))
            fan.turn(next)
        }
        XCTAssertEqual(order, [0, 1, 2], "middle, left, right")
        XCTAssertEqual(fan.order, [0, 1, 2])
    }

    func testATapOnAFaceUpCardTurnsTheNextOne() {
        var fan = PackFan(count: 3)
        fan.turn(0)
        // Card 0 is face up in the middle: tapping it again counts as a tap elsewhere → the left card.
        XCTAssertEqual(fan.target(tapped: 0), 1)
        fan.turn(2)  // the right card by its own tap
        // The middle is now card 2 (face up), card 0 sits right (face up), card 1 left (face down).
        XCTAssertEqual(fan.target(tapped: 2), 1)
        XCTAssertEqual(fan.target(tapped: 0), 1)
    }

    func testSmallPacks() {
        var two = PackFan(count: 2)
        XCTAssertEqual(two.target(tapped: 1), 1)
        two.turn(1)
        XCTAssertEqual(two.target(tapped: nil), 0)
        var one = PackFan(count: 1)
        XCTAssertEqual(one.target(tapped: 5), 0, "an index that is not in the pack is a tap elsewhere")
        one.turn(0)
        XCTAssertTrue(one.allTurned)
    }

    // MARK: Body praise (item 5)

    private func session(_ outcome: String, sets: [(reps: Int, done: Bool, warm: Bool, filled: Bool, failed: Bool)],
                         exercise: String = "3593", daysAgo: Int, cardio: Int = 0, in ctx: ModelContext, now: Date) {
        let s = WorkoutSession()
        s.startedAt = now.addingTimeInterval(-Double(daysAgo) * 86_400)
        s.endedAt = s.startedAt.addingTimeInterval(60)
        s.outcome = outcome
        ctx.insert(s)
        let e = ExerciseEntry(); e.exerciseID = exercise; e.workout = s; ctx.insert(e)
        for (i, spec) in sets.enumerated() {
            let r = SetEntry()
            r.position = i; r.kg = 60; r.reps = spec.reps; r.isWarmup = spec.warm; r.isFilledFromPlan = spec.filled
            r.isFailed = spec.failed; r.completedAt = spec.done ? s.startedAt.addingTimeInterval(30) : nil
            r.exercise = e
            ctx.insert(r)
        }
        if cardio > 0 {
            let c = CardioSegment(); c.durationSeconds = cardio; c.workout = s; ctx.insert(c)
        }
    }

    private func mood(_ sessions: [WorkoutSession], now: Date) -> BodyModel.Mood {
        BodyMoodRule.resolve(sessions: sessions, now: now, calendar: Calendar(identifier: .gregorian)) { id in
            ["3593": "upper legs", "0025": "chest"][id]
        }.0
    }

    func testAnAbandonedUnwellOrEmptyWorkoutIsNotPraise() throws {
        let now = Date(timeIntervalSince1970: 1_795_651_200)
        let container = try BarkbellStore.makeContainer(inMemory: true)
        let ctx = ModelContext(container)
        // The founder's case: one minute, one set, abandoned.
        session("abandoned", sets: [(8, true, false, false, false)], daysAgo: 0, in: ctx, now: now)
        try ctx.save()
        XCTAssertEqual(mood(try ctx.fetch(FetchDescriptor<WorkoutSession>()), now: now), .fresh,
                       "an abandoned workout is not training: still the fresh start, not praise")

        // Ended unwell, and a "completed" workout where nothing was logged by the user (filled from the plan, a
        // warm-up, a failed set, an open row): none of them is training either.
        session("unwell", sets: [(8, true, false, false, false)], daysAgo: 0, in: ctx, now: now)
        session("completed", sets: [(8, true, false, true, false), (8, true, true, false, false), (0, true, false, false, true),
                                    (8, false, false, false, false)], daysAgo: 0, in: ctx, now: now)
        try ctx.save()
        XCTAssertEqual(mood(try ctx.fetch(FetchDescriptor<WorkoutSession>()), now: now), .fresh)

        // A real workout today (legs and chest): praise.
        session("completed", sets: [(8, true, false, false, false)], daysAgo: 0, in: ctx, now: now)
        let chest = WorkoutSession(); chest.startedAt = now; chest.endedAt = now; chest.outcome = "completed"; ctx.insert(chest)
        let e = ExerciseEntry(); e.exerciseID = "0025"; e.workout = chest; ctx.insert(e)
        let r = SetEntry(); r.reps = 5; r.kg = 80; r.completedAt = now; r.exercise = e; ctx.insert(r)
        try ctx.save()
        XCTAssertEqual(mood(try ctx.fetch(FetchDescriptor<WorkoutSession>()), now: now), .praise)
    }

    func testAnAbandonedWorkoutDoesNotWakeTheLegs() throws {
        let now = Date(timeIntervalSince1970: 1_795_651_200)
        let container = try BarkbellStore.makeContainer(inMemory: true)
        let ctx = ModelContext(container)
        // Legs last trained 10 days ago; upper body yesterday; a one-minute abandoned squat session today.
        session("completed", sets: [(8, true, false, false, false)], daysAgo: 10, in: ctx, now: now)
        session("completed", sets: [(8, true, false, false, false)], exercise: "0025", daysAgo: 1, in: ctx, now: now)
        session("abandoned", sets: [(8, true, false, false, false)], daysAgo: 0, in: ctx, now: now)
        try ctx.save()
        XCTAssertEqual(mood(try ctx.fetch(FetchDescriptor<WorkoutSession>()), now: now), .asleep)
        // A cardio-only workout counts as training (it keeps the figure off vacation).
        let s = WorkoutSession(); s.outcome = "completed"
        XCTAssertFalse(BodyMoodRule.counts(s), "not ended")
        s.endedAt = now
        XCTAssertFalse(BodyMoodRule.counts(s), "nothing recorded")
        let c = CardioSegment(); c.durationSeconds = 600; c.workout = s; ctx.insert(s); ctx.insert(c)
        XCTAssertTrue(BodyMoodRule.counts(s))
    }

    // MARK: The entrance only on a fresh START (item 1)

    func testTheEntrancePlaysOnlyOnAFreshStart() {
        let a = UUID(), b = UUID()
        XCTAssertTrue(WorkoutEntrance.plays(runningBefore: nil, started: a, loggedSets: 0), "a new workout")
        XCTAssertFalse(WorkoutEntrance.plays(runningBefore: a, started: a, loggedSets: 0), "resuming the running workout")
        XCTAssertFalse(WorkoutEntrance.plays(runningBefore: a, started: a, loggedSets: 3))
        XCTAssertFalse(WorkoutEntrance.plays(runningBefore: nil, started: a, loggedSets: 2), "sets already logged (a restored workout)")
        XCTAssertTrue(WorkoutEntrance.plays(runningBefore: b, started: a, loggedSets: 0), "a different, new workout")
    }

    func testTheEntranceIsHandedOverOnce() {
        let id = UUID()
        let card = WorkoutEntranceCard(workoutID: id, title: "T", stage: "S", strip: "X", word: "W", coachID: "mack", tier: "drill")
        WorkoutEntrance.prepare(card)
        XCTAssertNil(WorkoutEntrance.peek(UUID()), "another workout's logger does not take it")
        XCTAssertEqual(WorkoutEntrance.peek(id), card)
        WorkoutEntrance.clear(id)
        XCTAssertNil(WorkoutEntrance.peek(id), "re-entering the logger shows no entrance")
    }

    // MARK: The home card's one line (item 7)

    func testDaySummary() {
        XCTAssertEqual(DaySummary.moves(exercises: 5, cardioMinutes: 10), 6, "the cardio block is one move")
        XCTAssertEqual(DaySummary.moves(exercises: 3, cardioMinutes: 0), 3)
        XCTAssertEqual(DaySummary.minutes(sets: 16, cardioMinutes: 10), 60, "16 × 3 + 10 = 58 → 60")
        XCTAssertEqual(DaySummary.minutes(sets: 0, cardioMinutes: 0), 5, "never under 5")
        let en = TrainingCopy(locale: Locale(identifier: "en_US")), es = TrainingCopy(locale: Locale(identifier: "es_ES"))
        XCTAssertEqual(DaySummary.line(moves: 6, minutes: 50, copy: en), "6 MOVES · ABOUT 50 MIN")
        XCTAssertEqual(DaySummary.line(moves: 1, minutes: 5, copy: en), "1 MOVE · ABOUT 5 MIN")
        XCTAssertEqual(DaySummary.line(moves: 6, minutes: 50, copy: es), "6 EJERCICIOS · UNOS 50 MIN")
    }
}
