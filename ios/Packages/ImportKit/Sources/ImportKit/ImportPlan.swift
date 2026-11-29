// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import OpenGymCore

/// Duplicate key of an imported workout: its start, to the minute, in absolute time.
///
/// The same workout exported twice (or by both Strong and Hevy) starts in the same minute; two different workouts
/// never do. Seconds are dropped because Hevy writes minutes and Strong writes seconds.
// DECISION: the duplicate key is the start minute alone; titles and contents can be edited between exports.
public enum ImportKey {
    public static func workout(start: Date) -> String { "start:\(Int((start.timeIntervalSince1970 / 60).rounded(.down)))" }
}

/// What the store already holds, as far as an import cares.
public struct ExistingHistory: Sendable {
    /// Keys of workouts imported earlier (any batch).
    public var importedKeys: Set<String>
    /// Workouts logged in BARKBELL itself, start to end.
    public var loggedWorkouts: [DateInterval]
    /// Formal completed sets per exercise id (date, kg), for personal-record flags.
    public var bests: [String: [(date: Date, kg: Double)]]

    public init(importedKeys: Set<String> = [], loggedWorkouts: [DateInterval] = [],
                bests: [String: [(date: Date, kg: Double)]] = [:]) {
        self.importedKeys = importedKeys
        self.loggedWorkouts = loggedWorkouts
        self.bests = bests
    }
}

/// One strength set row to write.
public struct ImportPlanSet: Equatable, Sendable {
    public var id: UUID
    public var position: Int
    public var kg: Double
    public var reps: Int
    public var rpe: Double?
    public var isWarmup: Bool
    /// BARKBELL's flag means "missed set"; imported sets were all done, including "to failure" ones. Always false.
    public var isFailed: Bool
    public var isPR: Bool
    public var completedAt: Date
    /// Seconds of a timed hold (a plank): the app keeps these outside `SetEntry` (see `ImportLedger.holdSeconds`).
    public var holdSeconds: Int?
    /// Metres of a loaded carry.
    public var carryMetres: Double?
    public var kind: ImportSetKind
}

/// One exercise row to write.
public struct ImportPlanEntry: Equatable, Sendable {
    public var id: UUID
    public var exerciseID: String
    /// The name the file used, kept even when matched.
    public var originalName: String
    public var position: Int
    public var note: String
    public var sets: [ImportPlanSet]
}

/// One cardio segment to write.
public struct ImportPlanCardio: Equatable, Sendable {
    public var id: UUID
    public var position: Int
    public var exerciseID: String?
    /// The app's cardio key ("inclineWalk", "bike", "rower", "stairs", "elliptical", "jumpRope", "outdoorWalk") or
    /// "cardio" when none fits.
    public var kind: String
    public var durationSeconds: Int
    public var distanceMeters: Double?
    public var speedKPH: Double?
}

/// One finished historical workout to write.
public struct ImportPlanWorkout: Equatable, Sendable {
    public var id: UUID
    public var key: String
    public var name: String
    public var startedAt: Date
    /// Equals `startedAt` when the file gave no length.
    public var endedAt: Date
    public var notes: String
    public var entries: [ImportPlanEntry]
    public var cardio: [ImportPlanCardio]
    public var setCount: Int { entries.reduce(0) { $0 + $1.sets.count } + cardio.count }
}

/// Everything an import would write, computed without touching the store. Show its counts, then apply it.
public struct ImportPlan: Equatable, Sendable {
    public var batchID: UUID
    public var source: ImportSource
    public var layout: ImportLayout
    public var fileName: String
    /// New workouts, oldest first.
    public var workouts: [ImportPlanWorkout]
    /// Starts of workouts left out because an earlier import already has them (same file twice, overlapping files).
    public var alreadyImported: [Date]
    /// Starts of workouts left out because they fall inside a workout logged in BARKBELL.
    public var overlapsLogged: [Date]
    /// Starts of workouts left out because they are older than the history the app keeps (`keepFrom`).
    public var tooOld: [Date] = []
    public var setCount: Int { workouts.reduce(0) { $0 + $1.setCount } }
}

/// Turns a parsed file into rows for the data layer.
///
/// Imported workouts are finished history (outcome `imported`, score 0, no card deck, completion 0, no plan link):
/// they feed history, records and "previous best", and nothing that pays or counts attendance.
public enum ImportPlanner {
    /// Plans the write. Deterministic for a given `batchID`, `ids` and input.
    /// - Parameter keepFrom: the first day of the history the app keeps; a workout starting before it is left out
    ///   (`tooOld`). Nil keeps everything.
    public static func plan(_ result: ImportResult, fileName: String, existing: ExistingHistory,
                            catalogue: ExerciseCatalogue, keepFrom: Date? = nil, batchID: UUID = UUID(),
                            ids: () -> UUID = UUID.init) -> ImportPlan {
        var plan = ImportPlan(batchID: batchID, source: result.format.source, layout: result.format.layout,
                              fileName: fileName, workouts: [], alreadyImported: [], overlapsLogged: [])
        var seen = existing.importedKeys
        var bests = existing.bests.mapValues { $0.sorted { $0.date < $1.date } }
        for workout in result.workouts.sorted(by: { $0.start < $1.start }) {
            if let keepFrom, workout.start < keepFrom { plan.tooOld.append(workout.start); continue }
            let key = ImportKey.workout(start: workout.start)
            if seen.contains(key) { plan.alreadyImported.append(workout.start); continue }
            if existing.loggedWorkouts.contains(where: { $0.start <= workout.start && workout.start <= $0.end }) {
                plan.overlapsLogged.append(workout.start); continue
            }
            seen.insert(key)
            plan.workouts.append(planned(workout, key: key, catalogue: catalogue, bests: &bests, ids: ids))
        }
        return plan
    }

    private static func planned(_ w: ImportedWorkout, key: String, catalogue: ExerciseCatalogue,
                                bests: inout [String: [(date: Date, kg: Double)]], ids: () -> UUID) -> ImportPlanWorkout {
        let end = w.end ?? w.start
        let strengthSets = w.exercises.reduce(0) { total, e in total + e.sets.filter { !isCardio($0, e, catalogue) }.count }
        var ordinal = 0
        func completion() -> Date {
            ordinal += 1
            guard end > w.start else { return w.start }
            // Spread the sets evenly through the workout, in file order.
            return w.start.addingTimeInterval(end.timeIntervalSince(w.start) * Double(ordinal) / Double(strengthSets + 1))
        }
        var entries: [ImportPlanEntry] = [], cardio: [ImportPlanCardio] = []
        for exercise in w.exercises {
            var sets: [ImportPlanSet] = []
            let id = exercise.exerciseID
            for set in exercise.sets {
                if isCardio(set, exercise, catalogue) {
                    let seconds = set.seconds ?? 0
                    cardio.append(ImportPlanCardio(
                        id: ids(), position: cardio.count, exerciseID: id, kind: cardioKind(exercise),
                        durationSeconds: seconds, distanceMeters: set.metres,
                        speedKPH: seconds > 0 ? set.metres.map { $0 / Double(seconds) * 3.6 } : nil))
                    continue
                }
                let kg = set.weightKg ?? 0
                let timed = set.reps == nil && set.seconds != nil
                let formal = set.kind != .warmup && !timed && kg > 0
                let previousMax = (bests[id] ?? []).filter { $0.date <= w.start }.map(\.kg).max() ?? 0
                let pr = formal && previousMax > 0 && kg > previousMax
                if formal { bests[id, default: []].append((w.start, kg)) }
                sets.append(ImportPlanSet(
                    id: ids(), position: sets.count, kg: kg, reps: set.reps ?? 0, rpe: set.rpe,
                    isWarmup: set.kind == .warmup, isFailed: false, isPR: pr, completedAt: completion(),
                    holdSeconds: timed ? set.seconds : nil, carryMetres: set.reps == nil ? set.metres : nil, kind: set.kind))
            }
            guard !sets.isEmpty else { continue }
            entries.append(ImportPlanEntry(id: ids(), exerciseID: id, originalName: exercise.name, position: entries.count,
                                           note: exercise.notes.joined(separator: "\n"), sets: sets))
        }
        return ImportPlanWorkout(id: ids(), key: key, name: w.title, startedAt: w.start, endedAt: max(end, w.start),
                                 notes: w.notes, entries: entries, cardio: cardio)
    }

    /// A set without reps or load whose exercise is cardio (catalogue category, or a cardio word in an unmatched name),
    /// or any set measured only by distance without load.
    static func isCardio(_ set: ImportedSet, _ exercise: ImportedExercise, _ catalogue: ExerciseCatalogue) -> Bool {
        guard set.reps == nil, set.weightKg == nil, (set.metres ?? 0) > 0 || (set.seconds ?? 0) > 0 else { return false }
        if let id = exercise.match.catalogueID, let entry = catalogue[id] { return entry.movement.category == "cardio" || (set.metres ?? 0) > 0 }
        return (set.metres ?? 0) > 0 || cardioName(exercise.name)
    }

    static func cardioName(_ name: String) -> Bool {
        let words = Set(exerciseWords(name))
        let cardio: Set<String> = ["run", "running", "jog", "jogging", "walk", "walking", "bike", "cycling", "cycle", "spinning",
                                   "treadmill", "elliptical", "stair", "stairmaster", "rower", "rowing", "swim", "swimming",
                                   "hiking", "hike", "skating", "boxing", "aerobic", "aerobics", "cardio", "sprint", "sprints",
                                   "correr", "caminar", "bicicleta", "cinta", "eliptica", "natacion"]
        return !words.isDisjoint(with: cardio)
    }

    static func cardioKind(_ exercise: ImportedExercise) -> String {
        switch exercise.match.catalogueID {
        case "3666": return "inclineWalk"
        case "3893", "2139": return "bike"
        case "1161": return "rower"
        case "2311": return "stairs"
        case "2192", "2658": return "elliptical"
        case "2612": return "jumpRope"
        default:
            let words = Set(exerciseWords(exercise.name))
            if !words.isDisjoint(with: ["walk", "walking", "hike", "hiking", "caminar"]) { return "outdoorWalk" }
            if !words.isDisjoint(with: ["bike", "cycling", "cycle", "spinning", "bicicleta"]) { return "bike" }
            if !words.isDisjoint(with: ["rower", "rowing"]) { return "rower" }
            return "cardio"
        }
    }
}
