// SPDX-License-Identifier: AGPL-3.0-only
// Exercise IDs refer to the openGym exercise text catalogue at e4a68a94.
import Foundation
import SwiftData

/// Explicit development/preview fixture with 28 days of training history and an upcoming plan.
public enum DemoSeed {
    /// Adds data only to a completely empty container. Supply a fixed clock and calendar in tests.
    @discardableResult
    public static func populate(in container: ModelContainer, endingAt: Date = Date(), calendar: Calendar = .current) throws -> Bool {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        for table in backupTables where try table.count(context) > 0 { return false }

        let today = calendar.startOfDay(for: endingAt)
        func day(_ offset: Int, after start: Date) -> Date {
            calendar.date(byAdding: .day, value: offset, to: start)!
        }
        let weekday = (calendar.component(.weekday, from: today) + 5) % 7 // Monday = 0.
        // DECISION: previews open on a scheduled lower-body day, with 28 preceding days of history.
        let historyStart = day(-28, after: today)
        let trainingOffsets = [0, 2, 5]

        let profile = UserProfile()
        profile.tier = "drill"
        profile.cardioPreference = "little"
        profile.pactSignedAt = historyStart
        profile.trainingDays = trainingOffsets.map { (weekday + $0) % 7 + 1 }.sorted()
        profile.wishCardNumber = 2
        profile.usedCardioKinds = ["inclineWalk"]
        context.insert(profile)

        let lower = routine("Lower Body", movements: [("3593", 50), ("1060", 40)], in: context)
        let upper = routine("Upper Body", movements: [("0025", 40), ("0861", 32.5)], in: context)
        var pointsByMonday: [Date: Int] = [:]
        var latestWorkout: WorkoutSession?
        let weightsKg = [[76.2, 76.4], [76.1, 76.3], [76.4, 76.1], [76.3, 76.1]]
        // Captured fixture scores for the prescribed work and deck. Live settlement belongs to CardEngine.
        let workoutScores = [34_150, 4_920, 42_185, 6_360, 42_185, 6_360,
                             42_185, 6_360, 42_185, 9_240, 108_252, 6_360]
        for week in 0..<4 {
            let blockStart = day(week * 7, after: historyStart)
            for (index, offset) in trainingOffsets.enumerated() {
                let date = day(offset, after: blockStart)
                let ordinal = week * 3 + index
                let routine = ordinal.isMultiple(of: 2) ? lower : upper
                let workout = session(for: routine, on: date, week: week, hasPR: ordinal == 9 || ordinal == 10, in: context)
                workout.score = workoutScores[ordinal]
                latestWorkout = workout
                let planned = PlannedWorkout()
                planned.day = date
                planned.status = "completed"
                planned.workoutID = workout.id
                planned.routine = routine
                context.insert(planned)
                let daysSinceMonday = (calendar.component(.weekday, from: date) + 5) % 7
                pointsByMonday[day(-daysSinceMonday, after: date), default: 0] += workout.score
            }
            for (index, offset) in [2, 6].enumerated() {
                let weight = BodyweightEntry()
                weight.measuredAt = day(offset, after: blockStart).addingTimeInterval(7 * 3600)
                weight.kg = weightsKg[week][index]
                context.insert(weight)
            }
        }
        for (monday, points) in pointsByMonday {
            let ledger = WeeklyScore()
            ledger.weekStart = monday
            ledger.points = points
            context.insert(ledger)
        }
        for offset in trainingOffsets {
            let plan = PlannedWorkout()
            plan.day = day(offset, after: today)
            plan.routine = offset == 2 ? upper : lower
            context.insert(plan)
        }
        for (number, copies, foils) in [(2, 3, 0), (9, 2, 1), (1, 1, 0), (3, 2, 0), (42, 4, 0)] {
            let card = CardOwnership()
            card.cardNumber = number
            card.copies = copies
            card.foilCopies = foils
            card.hasEverOwnedFoil = foils > 0
            context.insert(card)
        }
        for (index, number) in [2, 9, 3].enumerated() {
            let slot = DeckSlot()
            slot.position = index
            slot.cardNumber = number
            context.insert(slot)
        }
        let pack = CardPack()
        pack.workoutID = latestWorkout?.id
        pack.earnedAt = latestWorkout?.endedAt ?? today
        pack.kind = "standard"
        pack.state = "available"
        pack.source = "workout"
        context.insert(pack)
        let streak = StreakState()
        streak.currentDays = 28
        streak.longestDays = 28
        streak.lastEvaluatedDay = day(-1, after: today)
        context.insert(streak)
        try context.save()
        return true
    }

    private static func routine(_ name: String, movements: [(String, Double)], in context: ModelContext) -> Routine {
        let routine = Routine()
        routine.name = name
        routine.finisherMinutes = 10
        context.insert(routine)
        for (index, movement) in movements.enumerated() {
            let exercise = RoutineExercise()
            exercise.position = index
            exercise.exerciseID = movement.0
            exercise.targetKg = movement.1
            exercise.routine = routine
            context.insert(exercise)
        }
        return routine
    }

    private static func session(for routine: Routine, on date: Date, week: Int, hasPR: Bool, in context: ModelContext) -> WorkoutSession {
        let workout = WorkoutSession()
        workout.name = routine.name
        workout.routineID = routine.id
        workout.startedAt = date.addingTimeInterval(17 * 3600)
        workout.endedAt = workout.startedAt.addingTimeInterval(Double(36 + week) * 60)
        workout.completionFraction = 1
        workout.outcome = "completed"
        workout.lockedCardNumbers = [2, 9, 3]
        workout.lockedCardStars = [week == 3 ? 2 : 1, 1, 1]
        context.insert(workout)
        for movement in (routine.exercises ?? []).sorted(by: { $0.position < $1.position }) {
            let entry = ExerciseEntry()
            entry.exerciseID = movement.exerciseID
            entry.position = movement.position
            entry.workout = workout
            context.insert(entry)
            for index in 0...movement.targetSets {
                let set = SetEntry()
                set.position = index
                set.isWarmup = index == 0
                let load = (movement.targetKg ?? 0) + Double(week) * 2.5
                set.kg = set.isWarmup ? load / 2 : load
                set.reps = set.isWarmup ? 10 : movement.targetReps
                set.rpe = set.isWarmup ? nil : Double(6 + index)
                set.isPR = hasPR && index == 1
                set.completedAt = workout.startedAt.addingTimeInterval(Double(movement.position * 12 + index * 2 + 1) * 60)
                set.exercise = entry
                context.insert(set)
            }
        }
        let segment = CardioSegment()
        segment.kind = "inclineWalk"
        segment.exerciseID = "3666"
        segment.durationSeconds = 600
        segment.distanceMeters = 750
        segment.speedKPH = 4.5
        segment.inclinePercent = 5
        segment.workout = workout
        context.insert(segment)
        return workout
    }
}
