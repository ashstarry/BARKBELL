// SPDX-License-Identifier: AGPL-3.0-only
// Source: openGym frontend/src/lib/starter.js, history.js defaultConfig, api/coach/core/starter-plans.js at e4a68a94.
import Foundation

/// An exercise prescription in a starter template. For time holds, amount is seconds.
public struct StarterLine: Codable, Equatable, Sendable {
    /// Stable identifier, including any leading zeroes.
    public var id: String
    /// Number of prescribed sets.
    public let sets: Int
    /// Reps per set or seconds per timed hold.
    public let amount: Int
    /// Optional persisted logging mode.
    public let mode: String?

    /// Creates a template line, preserving seconds when a timed movement is substituted.
    public init(id: String, sets: Int, amount: Int, mode: String? = nil) {
        self.id = id
        self.sets = sets
        self.amount = amount
        self.mode = mode
    }
}

/// A template routine before a fresh user routine id is assigned.
public struct StarterRoutineTemplate: Codable, Equatable, Sendable {
    /// Template key used by schedule references.
    public let key: String
    /// Canonical English title used by the upstream template.
    public let name: String
    /// Semantic icon key, retained under its upstream field name.
    public let emoji: String
    /// Ordered exercise occurrences.
    public var entries: [StarterLine]

    /// Constructs a keyed routine template.
    public init(key: String, name: String, emoji: String, entries: [StarterLine]) {
        self.key = key
        self.name = name
        self.emoji = emoji
        self.entries = entries
    }
}

/// An upstream weekday and routine key. Zero is Sunday and one is Monday.
public struct TemplateDay: Codable, Equatable, Sendable {
    /// Weekday, with Sunday at zero.
    public let day: Int
    /// Template key used by schedule references.
    public let key: String
}

/// An upstream plan, containing its schedules and immutable starter prescriptions.
public struct StarterTemplate: Codable, Equatable, Sendable {
    /// Stable identifier, including any leading zeroes.
    public let id: String
    /// Routines in the prescribed rotation.
    public let routines: [StarterRoutineTemplate]
    /// Scheduled weekdays and their corresponding routine references.
    public let schedule: [TemplateDay]
}

/// A ready-to-log starter exercise.
public struct StarterEntry: Codable, Equatable, Sendable {
    /// Stable identifier, including any leading zeroes.
    public let id: String
    /// Number of prescribed sets.
    public let sets: Int
    /// Reps per working set when prescribed.
    public let reps: Int?
    /// Duration in seconds per timed set when prescribed.
    public let sec: Int?
    /// Optional persisted logging mode.
    public let mode: String?
    /// Initial target load in the stored unit. Starter prescriptions seed zero.
    public let weight: Double
    /// True for a timed bodyweight or band exercise.
    public let bodyweight: Bool?
}

/// A new routine whose id can be persisted independently of its template.
public struct StarterRoutine: Codable, Equatable, Sendable {
    /// Newly minted routine id suitable for persistence.
    public let id: String
    /// Routine title in the requested language.
    public let name: String
    /// Semantic icon key, retained under its upstream field name.
    public let emoji: String
    /// Ordered prescriptions for this routine.
    public let ex: [StarterEntry]
}

/// Weekday (0 = Sunday) and the id of its newly created routine.
public struct StarterDay: Codable, Equatable, Sendable {
    /// Weekday, with Sunday at zero.
    public let day: Int
    /// Fresh routine id selected for this day.
    public let routineId: String
}

/// Number of prescribed movements replaced or dropped while adapting the plan.
public struct StarterFit: Codable, Equatable, Sendable {
    /// Movements replaced by an available alternative.
    public let swapped: Int
    /// Movements omitted because there was no allowed alternative.
    public let dropped: Int
}

/// A fitted weekly schedule with optional equipment fit reporting.
public struct StarterPlan: Codable, Equatable, Sendable {
    /// Routines in the prescribed rotation.
    public let routines: [StarterRoutine]
    /// Scheduled weekdays and their corresponding routine references.
    public let schedule: [StarterDay]
    /// Equipment-fit counts, absent when equipment was unspecified.
    public let fit: StarterFit?
}

/// A weekly programming target for one barbell exercise.
public struct StarterLoadTarget: Codable, Equatable, Sendable {
    /// Percentage of one-rep maximum.
    public let pct: Double
}

/// One week of progression, exertion targets and optional deload.
public struct StarterWeek: Codable, Equatable, Sendable {
    /// Target rating of perceived exertion.
    public let rpe: Double?
    /// Per-exercise targets keyed by catalogue id.
    public let t: [String: StarterLoadTarget]?
    /// Whether this week intentionally reduces training load.
    public let deload: Bool?
}

/// One of the three upstream multiweek programmes.
public struct StarterProgrammeDefinition: Codable, Equatable, Sendable {
    /// Stable identifier, including any leading zeroes.
    public let id: String
    /// Starter template id this programme builds upon.
    public let plan: String
    /// Scheduled training days per week.
    public let days: Int
    /// Ordered week prescriptions.
    public let weeks: [StarterWeek]
}

/// A programme linked to concrete, newly built routines.
public struct StarterProgramme: Codable, Equatable, Sendable {
    /// Newly minted programme id suitable for persistence.
    public let id: String
    /// Canonical display name.
    public let name: String
    /// Identifier of the originating programme template.
    public let src: String
    /// Creation time in milliseconds since the Unix epoch.
    public let at: Int64
    /// Routine ids keyed by zero-based Sunday weekday as strings.
    public let days: [String: [String]]
    /// Ordered week prescriptions.
    public let weeks: [StarterWeek]
}

/// Starter-plan builder. Candidate searches are restricted to the 215 illustrated exercises (deviation 1).
public struct StarterPlanner: Sendable {
    /// The 215 illustrated movements used to resolve original prescriptions.
    public let catalogue: ExerciseCatalogue
    /// Compatibility checks used while fitting a plan.
    public let equipmentRules: Equipment
    /// All eight starter plans in chooser order.
    public let templates: [StarterTemplate]
    /// Available multiweek programmes in chooser order.
    public let programmes: [StarterProgrammeDefinition]
    /// Identifiers of the four away-from-gym plans.
    public let awayPlans: [String]
    private let ignoredWords: Set<String>
    private let candidates: [Candidate]

    private struct Candidate: Sendable {
        let exercise: ExerciseMovement
        let words, muscles: Set<String>
        let needsBall: Bool
    }

    /// Loads all eight starter templates. A supplied allowlist narrows every replacement search within the illustrated roster.
    public init(allowedIDs: Set<String>? = nil) throws {
        let tables: PlannerTables = try plannerResource("PlannerTables")
        templates = tables.templates
        programmes = tables.programmes
        awayPlans = tables.awayPlans
        catalogue = try ExerciseCatalogue()
        equipmentRules = try Equipment()
        let ignored = Set(tables.equipment.flatMap(Self.tokens) + ["lever", "leverage", "machine", "sled"])
        ignoredWords = ignored
        candidates = catalogue.exercises.compactMap {
            let ex = $0.movement
            let name = ex.name.lowercased()
            guard allowedIDs?.contains(ex.id) ?? true else { return nil }
            // DECISION (deviation 5): an Olympic lift is never picked automatically as a replacement (a barbell gym
            // without a sled or a jump rope would otherwise get a power clean); people choose them in the library.
            guard ex.category != "olympic" else { return nil }
            guard
                !name.matchesPlanner(
                    #"stretch|isometric|squeeze|yoga|\bpose\b|toe touch|\broll(er)?\b|mobility|circles|warm-?up|boxing|against wall"#
                )
            else { return nil }
            return Candidate(
                exercise: ex, words: Set(Self.tokens(name)).subtracting(ignored),
                muscles: Set([ex.mainMuscle] + ex.secondaryMuscles),
                needsBall: name.matchesPlanner("exercise ball|stability ball|swiss ball|bosu"))
        }
    }

    private static func tokens(_ string: String) -> [String] {
        string.lowercased().components(
            separatedBy: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").inverted
        )
        .filter { !$0.isEmpty }
    }

    private func similarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        let n = a.intersection(b).count
        return n == 0 ? 0 : Double(n) / Double(a.count + b.count - n)
    }

    /// Finds the highest-scoring available movement, breaking ties by the original string id.
    public func substituteFor(
        _ exercise: ExerciseMovement, equipment: [String], taken: Set<String> = [],
        machines: [String] = []
    ) -> ExerciseMovement? {
        let hasBall = equipment.contains("stability ball") || equipment.contains("bosu ball")
        let words = Set(Self.tokens(exercise.name)).subtracting(ignoredWords)
        let muscles = Set([exercise.mainMuscle] + exercise.secondaryMuscles)
        var best: ExerciseMovement?
        var bestScore = -Double.infinity
        for candidate in candidates {
            let c = candidate.exercise
            guard c.bodyPart == exercise.bodyPart, !taken.contains(c.id), !candidate.needsBall || hasBall,
                equipmentRules.available(c, equipment: equipment, machines: machines)
            else { continue }
            let overlap = similarity(muscles, candidate.muscles)
            guard c.target == exercise.target || c.mainMuscle == exercise.mainMuscle || overlap > 0 else { continue }
            var score =
                Double(c.target == exercise.target ? 2 : 0) + Double(c.mainMuscle == exercise.mainMuscle ? 1 : 0)
            score += 3 * similarity(words, candidate.words)
            score += 2 * overlap
            if exercise.equipment != "body weight", c.equipment == "body weight" { score -= 3 }
            if score > bestScore || (score == bestScore && c.id < (best?.id ?? "")) {
                best = c
                bestScore = score
            }
        }
        return best
    }

    /// Fits prescriptions without duplicating an id within a routine. Unknown original rows survive imports.
    public func fitRoutines(_ routines: [StarterRoutineTemplate], equipment: [String], machines: [String] = [])
        -> (routines: [StarterRoutineTemplate], fit: StarterFit)
    {
        var swapped = 0
        var dropped = 0
        let fitted = routines.compactMap { template -> StarterRoutineTemplate? in
            var routine = template
            var taken = Set(template.entries.map(\.id))
            routine.entries = template.entries.compactMap { original in
                guard let ex = catalogue[original.id]?.movement,
                    !equipmentRules.available(ex, equipment: equipment, machines: machines)
                else { return original }
                guard let replacement = substituteFor(ex, equipment: equipment, taken: taken, machines: machines) else {
                    dropped += 1
                    return nil
                }
                var line = original
                line.id = replacement.id
                taken.insert(replacement.id)
                swapped += 1
                return line
            }
            return routine.entries.isEmpty ? nil : routine
        }
        return (fitted, StarterFit(swapped: swapped, dropped: dropped))
    }

    /// Converts a template line to its initial workout target, including weighted holds and bodyweight flags.
    public func entry(_ line: StarterLine) -> StarterEntry {
        let timed = line.mode == "time"
        let bodyweight = ["body weight", "band", "resistance band"].contains(
            catalogue[line.id]?.movement.equipment ?? "")
        return StarterEntry(
            id: line.id, sets: line.sets, reps: timed ? nil : line.amount, sec: timed ? line.amount : nil,
            mode: timed ? "time" : nil, weight: 0, bodyweight: timed && bodyweight ? true : nil)
    }

    // Template keys are stable even when user routines have been renamed.
    private static let spanishNames = [
        "push": "Día de empuje", "pull": "Día de tirón", "legs": "Día de piernas",
        "upper-a": "Tren superior A", "upper-b": "Tren superior B",
        "lower-a": "Tren inferior A", "lower-b": "Tren inferior B",
        "fb-a": "Cuerpo completo A", "fb-b": "Cuerpo completo B", "fb-c": "Cuerpo completo C",
        "5x5-a": "5×5 A", "5x5-b": "5×5 B", "5x5-c": "5×5 C",
        "home-a": "Peso corporal A", "home-b": "Peso corporal B", "db-a": "Mancuernas A",
        "db-b": "Mancuernas B", "band-a": "Bandas A", "band-b": "Bandas B", "hotel": "Habitación de hotel",
    ]

    /// Plan ids and training days per week, in chooser order.
    public func starterPlanOptions() -> [(id: String, days: Int)] {
        templates.map { ($0.id, $0.schedule.count) }
    }

    /// Programme ids with their duration in weeks and training days per week.
    public func starterProgrammeOptions() -> [(id: String, weeks: Int, days: Int)] {
        programmes.map { ($0.id, $0.weeks.count, $0.days) }
    }

    /// The original PPL demo routines with fresh ids on every call.
    public func starterRoutines(language: ExerciseLanguage = .english, makeID: () -> String = { UUID().uuidString })
        -> [StarterRoutine]
    {
        buildStarterPlan("ppl", language: language, makeID: makeID)?.routines ?? []
    }

    /// Returns the weekdays claimed by a template in their prescribed order.
    public func starterPlanDays(_ id: String) -> [Int]? {
        templates.first { $0.id == id }?.schedule.map(\.day)
    }

    /// Builds an upstream plan. Nil equipment skips fitting; an empty list means a bodyweight-only gym.
    public func buildStarterPlan(
        _ id: String, equipment: [String]? = nil, machines: [String] = [],
        language: ExerciseLanguage = .english, makeID: () -> String = { UUID().uuidString }
    ) -> StarterPlan? {
        guard let plan = templates.first(where: { $0.id == id }) else { return nil }
        let fit = equipment.map { fitRoutines(plan.routines, equipment: $0, machines: machines) }
        let source = fit?.routines ?? plan.routines
        let routines = source.map { template in
            let displayName = language == .spanish ? (Self.spanishNames[template.key] ?? template.name) : template.name
            return StarterRoutine(
                id: makeID(), name: displayName, emoji: template.emoji, ex: template.entries.map(entry))
        }
        let byKey = Dictionary(uniqueKeysWithValues: zip(source.map(\.key), routines.map(\.id)))
        let schedule = plan.schedule.compactMap { item in
            byKey[item.key].map { StarterDay(day: item.day, routineId: $0) }
        }
        return StarterPlan(routines: routines, schedule: schedule, fit: fit?.fit)
    }

    /// Fits a template onto the user's selected weekdays (0 = Sunday), in Monday-first training order.
    /// Repeats its prescribed rotation if more days are selected and returns no sessions on rest days.
    public func week(
        equipment: [String], machines: [String] = [], days: [Int], templateID: String = "full-body",
        language: ExerciseLanguage = .english, makeID: () -> String = { UUID().uuidString }
    ) -> StarterPlan? {
        guard
            let plan = buildStarterPlan(
                templateID, equipment: equipment, machines: machines, language: language, makeID: makeID)
        else { return nil }
        let weekdays = [1, 2, 3, 4, 5, 6, 0].filter(days.contains)
        // DECISION: run the template's existing rotation on selected days; preserve repeated A/B/A slots.
        let schedule =
            plan.schedule.isEmpty
            ? []
            : weekdays.enumerated().map { i, day in
                StarterDay(day: day, routineId: plan.schedule[i % plan.schedule.count].routineId)
            }
        return StarterPlan(routines: plan.routines, schedule: schedule, fit: plan.fit)
    }

    /// Creates a programme without saving or starting it. Supply epoch milliseconds and an id factory for replay.
    public func buildStarterProgramme(
        _ id: String, name: String, now: Int64,
        language: ExerciseLanguage = .english, makeID: () -> String = { UUID().uuidString }
    ) -> (routines: [StarterRoutine], programme: StarterProgramme)? {
        guard let def = programmes.first(where: { $0.id == id }),
            let plan = buildStarterPlan(def.plan, language: language, makeID: makeID)
        else { return nil }
        var days: [String: [String]] = [:]
        for slot in plan.schedule { days[String(slot.day), default: []].append(slot.routineId) }
        return (
            plan.routines, StarterProgramme(id: makeID(), name: name, src: id, at: now, days: days, weeks: def.weeks)
        )
    }
}
