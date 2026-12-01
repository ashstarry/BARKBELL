// SPDX-License-Identifier: AGPL-3.0-only
// Adapts openGym supersetFlow.js, superset-meta.js, history.js (supersetUnits, applyIntensifierPlan's drop sets) and
// workout-model.js (nextDropWeight, drops) at e4a68a94 to BARKBELL's live workout (b34, `docs/02` §5.57).
import BarkbellData
import CardEngine
import Foundation
import OpenGymCore
import SwiftData

/// One weight drop hung on a set (openGym `drops`): weight in kilograms, reps, logged or still waiting.
struct SetDrop: Codable, Equatable {
    var kg: Double
    var reps: Int
    var done: Bool
}

extension SetEntry {
    /// The set's drops, oldest first (the three stored arrays read in step; a short array reads as missing values).
    var drops: [SetDrop] {
        get {
            dropKg.indices.map { i in
                SetDrop(kg: dropKg[i], reps: dropReps.indices.contains(i) ? dropReps[i] : 0,
                        done: dropDone.indices.contains(i) ? dropDone[i] : false)
            }
        }
        set {
            dropKg = newValue.map(\.kg)
            dropReps = newValue.map(\.reps)
            dropDone = newValue.map(\.done)
        }
    }
    /// openGym `extraVolumeOf` for a logged set: kilograms × reps of its logged drops (the main set not included).
    var dropVolumeKg: Double { drops.filter(\.done).reduce(0) { $0 + max(0, $1.kg) * Double(max(0, $1.reps)) } }
}

/// What the superset tag on an exercise says ("A1", "A2"…) and whether its pair is risky.
struct SupersetBadge: Equatable {
    /// "A1".
    let tag: String
    /// "A" (the group's letter in the workout or plan, in order).
    let letter: String
    /// 1-based place in the group.
    let member: Int
    /// Members of the group.
    let size: Int
    /// The group's id.
    let group: String
    /// The pair is risky (`SupersetRisk`): the tag carries a yellow "!".
    let risky: Bool
}

/// What logging the current exercise's next set leads to (the "No rest, then A2 …" line, the lock screen's
/// "THEN REST 2:00 · ROUND 2 OF 4", the watch's next page).
enum TrainingFlowPreview: Equatable {
    /// Straight on to the partner (after `gap` seconds of reset; 0: no rest).
    case partner(entryID: UUID, gap: Int)
    /// The round ends: rest `seconds` once, round `round` of `rounds`.
    case roundRest(seconds: Int, round: Int, rounds: Int)
}

extension TrainingStore {
    /// openGym `pct` default.
    static let defaultDropPercent = 20
    /// At most this many drops hang on one set (planned and on-the-spot together).
    static let dropLimit = 4

    // MARK: Groups

    /// The workout's superset units (openGym `supersetUnits`) over `entries` in workout order.
    func supersetUnits(_ entries: [ExerciseEntry]) -> [[Int]] {
        SupersetGroups.units(entries.map(\.supersetGroup))
    }

    /// Done flags per entry for openGym's flow (a logged or missed row is done).
    func doneFlags(_ entries: [ExerciseEntry]) -> [[Bool]] {
        entries.map { e in (e.sets ?? []).sorted { $0.position < $1.position }.map { $0.completedAt != nil || $0.isFailed } }
    }

    /// Done flags of the working rows only (warm-ups never move between superset members: deviation 7).
    func workFlags(_ entries: [ExerciseEntry]) -> [[Bool]] {
        entries.map { e in
            (e.sets ?? []).filter { !$0.isWarmup }.sorted { $0.position < $1.position }.map { $0.completedAt != nil || $0.isFailed }
        }
    }

    /// The A1 / A2 tags of an ordered list of moves (exercise ids and group ids): letters by group order, numbers by
    /// place; a group of one carries none.
    func supersetBadges(ids: [String], groups: [String?]) -> [SupersetBadge?] {
        var result = [SupersetBadge?](repeating: nil, count: ids.count)
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var letter = 0
        for unit in SupersetGroups.units(groups) where unit.count > 1 {
            let l = String(letters[min(letter, letters.count - 1)])
            letter += 1
            let movements = unit.map { catalogue[ids[$0]]?.movement }
            let risky = zip(movements, movements.dropFirst()).contains { a, b in
                guard let a, let b else { return false }
                return SupersetRisk.assess(a, b) != nil
            }
            for (k, index) in unit.enumerated() {
                result[index] = SupersetBadge(tag: l + String(k + 1), letter: l, member: k + 1, size: unit.count,
                                              group: groups[index] ?? "", risky: risky)
            }
        }
        return result
    }

    // MARK: Drops

    /// openGym `nextDropWeight` on the exercise's step in the workout's unit (2.5 kg, 5 lb): `percent` lighter than
    /// `kg`, never at or above it. Kilograms in and out.
    func nextDropKg(_ kg: Double, percent: Int) -> Double {
        let grid = unit == .lb ? 5.0 : 2.5
        let value = WorkoutModel.nextDropWeight(Mass.kilograms(kg), percent: Double(percent), grid: Mass(grid, unit: unit))
        return value.kilograms
    }

    /// The planned drop chain below a main set (openGym `applyIntensifierPlan`, `on: 'last'`).
    func plannedDrops(kg: Double, reps: Int, count: Int, percent: Int) -> [SetDrop] {
        guard count > 0 else { return [] }
        var w = kg
        return (0..<min(count, Self.dropLimit)).map { _ in
            w = nextDropKg(w, percent: percent)
            return SetDrop(kg: w, reps: reps, done: false)
        }
    }

    /// The entry's last working row (by position), or nil.
    func lastWorkRow(_ entry: ExerciseEntry) -> SetEntry? {
        (entry.sets ?? []).filter { !$0.isWarmup }.max { $0.position < $1.position }
    }

    /// Whether `row` is its exercise's last working set still standing: every other working row is logged or missed.
    func closesExercise(_ row: SetEntry, _ entry: ExerciseEntry) -> Bool {
        !row.isWarmup && !(entry.sets ?? []).contains { $0.id != row.id && !$0.isWarmup && $0.completedAt == nil && !$0.isFailed }
    }

    /// Stamps the planned finisher on an entry's last working row (`finisherDrops` > 0).
    func stampFinisher(_ entry: ExerciseEntry) {
        guard entry.finisherDrops > 0, let last = lastWorkRow(entry), last.completedAt == nil else { return }
        last.drops = plannedDrops(kg: last.kg, reps: last.reps, count: entry.finisherDrops, percent: entry.finisherDropPercent)
    }

    /// Takes away the drops nobody logged on `row` beyond the planned ones (an on-the-spot drop left open).
    func pruneSpotDrops(_ row: SetEntry) {
        let planned = row.exercise.map { lastWorkRow($0)?.id == row.id ? $0.finisherDrops : 0 } ?? 0
        let kept = row.drops.enumerated().filter { $0.element.done || $0.offset < planned }.map(\.element)
        if kept != row.drops { row.drops = kept }
    }

    /// The drop chain ends without the rest of it (the user moved on): open spot drops go, planned ones stay planned.
    func leaveDrops(_ s: WorkoutSession, _ rt: inout TrainingRuntime) {
        if let id = rt.dropRow, let row = ordered(s).flatMap({ $0.sets ?? [] }).first(where: { $0.id == id }) {
            pruneSpotDrops(row)
        }
        rt.dropRow = nil
        rt.dropOffer = nil
    }

    /// At the end of a workout every drop nobody logged goes (history keeps logged drops only).
    func pruneOpenDrops(_ s: WorkoutSession) {
        for row in ordered(s).flatMap({ $0.sets ?? [] }) where row.drops.contains(where: { !$0.done }) {
            row.drops = row.drops.filter(\.done)
        }
    }

    // MARK: The flow after a logged set

    /// Called by `logRow` after a set was logged at `date` with the ordinary rest already set: planned drops start
    /// with no rest; inside a superset the next member follows with no rest (or the pair's reset) and the round ends
    /// with one rest; after an exercise's last set the quiet "Add a drop?" offer stands while the rest runs.
    func flowAfterSet(_ row: SetEntry, entry: ExerciseEntry, session s: WorkoutSession, state rt: inout TrainingRuntime,
                      at date: Date, rest: Int) {
        rt.dropOffer = nil
        rt.restKind = nil
        if rt.dropRow != nil && rt.dropRow != row.id { leaveDrops(s, &rt) }
        if !row.isFailed, closesExercise(row, entry), row.drops.contains(where: { !$0.done }) {
            // Planned drops: rebuilt from what was really lifted, then the first one at once (no rest).
            let open = row.drops.filter { !$0.done }
            let base = row.drops.filter(\.done)
            var w = base.last?.kg ?? row.kg
            let pct = entry.finisherDropPercent > 0 ? entry.finisherDropPercent : Self.defaultDropPercent
            row.drops = base + open.map { _ in
                w = nextDropKg(w, percent: pct)
                return SetDrop(kg: w, reps: row.reps, done: false)
            }
            rt.dropRow = row.id
            rt.restDeadline = nil
            rt.setFrom = date
            return
        }
        rt.dropRow = nil
        if row.isFailed { row.drops = row.drops.filter(\.done) }
        afterSetOrDrops(row, entry: entry, session: s, state: &rt, at: date, rest: rest)
    }

    /// The superset step and the drop offer once a set (and any drops on it) is over.
    func afterSetOrDrops(_ row: SetEntry, entry: ExerciseEntry, session s: WorkoutSession, state rt: inout TrainingRuntime,
                         at date: Date, rest: Int) {
        let entries = ordered(s)
        // Warm-ups are done alone, with their usual rest, before the members alternate (deviation 7).
        if !row.isWarmup, let index = entries.firstIndex(where: { $0.id == entry.id }),
           let unit = supersetUnits(entries).first(where: { $0.contains(index) }), unit.count > 1,
           let step = SupersetFlow.step(doneFlags(entries), unit: unit, from: index), !step.unitDone,
           let next = step.nextIndex
        {
            rt.cursor = entries[next].id
            if !step.roundDone {
                let gap = unit.map { entries[$0].supersetGapSeconds }.max() ?? 0
                if gap > 0 {
                    rt.restDeadline = date.addingTimeInterval(Double(gap))
                    rt.restKind = "gap"
                } else {
                    rt.restDeadline = nil
                    rt.setFrom = date
                }
            } else {
                rt.restDeadline = date.addingTimeInterval(Double(roundRest(entries, unit: unit, rest: rest)))
                rt.restKind = "round"
            }
        }
        // "Add a drop?" (every exercise, only after its last set, while the logger stays on it and its rest runs).
        if !row.isWarmup, !row.isFailed, closesExercise(row, entry), rt.cursor == entry.id, rt.restDeadline != nil,
           row.drops.count < Self.dropLimit, row.drops.allSatisfy(\.done),
           !(catalogue[entry.exerciseID].map { $0.movement.category == "cardio" } ?? false),
           !(rt.targets[entry.id]?.timed ?? false), droppable(entry)
        {
            rt.dropOffer = row.id
        }
    }

    /// A drop needs a load to strip: never on a body-weight move (BW, BW+10, BW−20), a timed hold or cardio.
    // DECISION: body-weight moves get no drop offer (a push-up at BW would "drop" to 0); the plan's finisher is hidden
    // for them too.
    func droppable(_ entry: ExerciseEntry) -> Bool {
        guard let movement = catalogue[entry.exerciseID]?.movement else { return false }
        return movement.category != "cardio" && !BodyweightLift.applies(to: movement) && !(entry.sets ?? []).isEmpty
    }

    /// openGym `restSecFor` for a superset: its own rest after each round, else the members' longest (`rest`, the
    /// profile's rest, for members without one).
    func roundRest(_ entries: [ExerciseEntry], unit: [Int], rest: Int) -> Int {
        let targets = entries.map { SupersetFlow.RestTarget(supersetRest: $0.supersetRestSeconds > 0 ? Double($0.supersetRestSeconds) : nil) }
        return SupersetFlow.restSeconds(targets, unit: unit, defaultSeconds: rest)
    }

    /// What logging the current exercise's next open set leads to (nil: the ordinary rest, or nothing open).
    func flowPreview(_ s: WorkoutSession, _ rt: TrainingRuntime, rest: Int) -> TrainingFlowPreview? {
        let entries = ordered(s)
        guard rt.dropRow == nil, let index = entries.firstIndex(where: { $0.id == rt.cursor }),
              let unit = supersetUnits(entries).first(where: { $0.contains(index) }), unit.count > 1 else { return nil }
        var flags = doneFlags(entries)
        let rows = (entries[index].sets ?? []).sorted { $0.position < $1.position }
        guard let open = rows.firstIndex(where: { $0.completedAt == nil && !$0.isFailed }), !rows[open].isWarmup else { return nil }
        // A planned drop chain on that set comes first; the flow is decided after it.
        flags[index][open] = true
        guard let step = SupersetFlow.step(flags, unit: unit, from: index), !step.unitDone, let next = step.nextIndex else { return nil }
        if !step.roundDone {
            return .partner(entryID: entries[next].id, gap: unit.map { entries[$0].supersetGapSeconds }.max() ?? 0)
        }
        let work = workFlags(entries)
        let rounds = unit.map { work[$0].count }.max() ?? 0
        let round = work[index].filter { $0 }.count + 1
        return .roundRest(seconds: roundRest(entries, unit: unit, rest: rest), round: min(round, rounds), rounds: rounds)
    }

    // MARK: Drop actions

    /// "Add a drop?": hangs one drop under `rowID` (its exercise's last logged set), `percent` lighter than the last
    /// weight; the rest ends and the drop is next, no rest. Returns the drop's weight in kilograms.
    @discardableResult func addDrop(rowID: UUID) throws -> Double {
        try change { _, s, rt in try addDrop(rowID, s, &rt, at: nil) }
    }

    /// The body of `addDrop(rowID:)` inside the caller's transaction (the lock screen's and the watch's key too).
    func addDrop(_ rowID: UUID, _ s: WorkoutSession, _ rt: inout TrainingRuntime, at tap: Date?) throws -> Double {
        let date = tap.map { min(now(), max(s.startedAt, $0)) } ?? now()
        guard let row = ordered(s).flatMap({ $0.sets ?? [] }).first(where: { $0.id == rowID }), let entry = row.exercise,
              row.completedAt != nil, !row.isWarmup, !row.isFailed, row.drops.count < Self.dropLimit,
              row.drops.allSatisfy(\.done), droppable(entry)
        else { throw TrainingError.invalidInput }
        resume(&rt, at: date)
        rt.batch = nil
        let pct = entry.finisherDropPercent > 0 ? entry.finisherDropPercent : Self.defaultDropPercent
        let kg = nextDropKg(row.drops.last?.kg ?? row.kg, percent: pct)
        row.drops = row.drops + [SetDrop(kg: kg, reps: row.reps, done: false)]
        rt.cursor = entry.id
        rt.dropRow = row.id
        rt.dropOffer = nil
        rt.restDeadline = nil
        rt.restKind = nil
        rt.setFrom = date
        rt.lastActivity = date
        return kg
    }

    /// Logs the next open drop of `rowID` as `kg` × `reps` (the number sheet "after 100 × 8", the drop strip's tick,
    /// the lock screen's drop card, the wrist). More drops follow with no rest; after the last one the exercise's rest
    /// runs (and the superset moves on). Records, NEW PR!, the 1-rep max and progression read the main set only.
    func logDrop(rowID: UUID, kg: Double, reps: Int, at tap: Date? = nil) throws {
        guard kg.isFinite, kg >= 0, reps > 0 else { throw TrainingError.invalidInput }
        try change { tx, s, rt in try logDrop(rowID, kg: kg, reps: reps, at: tap, tx: tx, session: s, state: &rt) }
    }

    /// The body of `logDrop` inside the caller's transaction.
    func logDrop(_ rowID: UUID, kg: Double, reps: Int, at tap: Date?, tx: CardInventoryTransaction, session s: WorkoutSession,
                 state rt: inout TrainingRuntime) throws {
        guard let row = ordered(s).flatMap({ $0.sets ?? [] }).first(where: { $0.id == rowID }), let entry = row.exercise,
              row.completedAt != nil, let index = row.drops.firstIndex(where: { !$0.done })
        else { throw TrainingError.missingRow }
        let date = tap.map { min(now(), max(s.startedAt, $0)) } ?? now()
        resume(&rt, at: date)
        rt.batch = nil
        var drops = row.drops
        drops[index] = SetDrop(kg: kg, reps: reps, done: true)
        // Later planned drops follow what was really lifted.
        let pct = entry.finisherDropPercent > 0 ? entry.finisherDropPercent : Self.defaultDropPercent
        var w = kg
        for k in drops.indices where k > index && !drops[k].done {
            w = nextDropKg(w, percent: pct)
            drops[k] = SetDrop(kg: w, reps: reps, done: false)
        }
        row.drops = drops
        rt.lastLoggedAt = date
        rt.lastActivity = date
        rt.setFrom = nil
        if let p = tx.profile {
            let (journal, stored) = try program(tx.context, p.id)
            if stored.usedDropSets != true {
                var data = stored
                data.usedDropSets = true
                try save(data, to: journal, in: tx.context)
            }
        }
        if drops.contains(where: { !$0.done }) {
            rt.dropRow = row.id
            rt.restDeadline = nil
            rt.setFrom = date
        } else {
            rt.dropRow = nil
            let rest = restOverride ?? tx.profile?.restSeconds ?? 90
            rt.restDeadline = date.addingTimeInterval(Double(rest))
            afterSetOrDrops(row, entry: entry, session: s, state: &rt, at: date, rest: rest)
        }
        try bank(s, &rt, tx: tx)
    }

    /// Takes back the last logged drop of `row` (inside `undoLast`): it is open again with its numbers, next, no rest.
    func undoDrop(_ row: SetEntry, _ s: WorkoutSession, _ rt: inout TrainingRuntime, tx: CardInventoryTransaction) throws -> Bool {
        guard let index = row.drops.lastIndex(where: \.done), let entry = row.exercise else { return false }
        var drops = row.drops
        drops[index].done = false
        row.drops = drops
        rt.dropRow = row.id
        rt.dropOffer = nil
        rt.cursor = entry.id
        rt.restDeadline = nil
        rt.restKind = nil
        rt.setFrom = now()
        rt.lastActivity = now()
        let score = try scored(s, rt, tx: tx)
        s.completionFraction = score.workout.completionFraction
        tx.journal.ledger.rewindProgress(id: s.id, score: score)
        tx.journal.liveEvidence[s.id] = score.workout
        return true
    }

    // MARK: Superset actions in the workout

    /// Tapping the A1 / A2 tag: the pair is done as separate exercises for today (the plan keeps it).
    func splitSuperset(entryID: UUID) throws {
        try change { _, s, rt in
            let entries = ordered(s)
            guard let index = entries.firstIndex(where: { $0.id == entryID }),
                  let unit = supersetUnits(entries).first(where: { $0.contains(index) }), unit.count > 1 else { return }
            for i in unit { entries[i].supersetGroup = nil; entries[i].supersetName = nil }
            if rt.restKind == "gap" { rt.restDeadline = nil; rt.restKind = nil }
            if rt.restKind == "round" { rt.restKind = nil }
        }
    }
}

/// Why two moves are a risky superset (b32/b34): two heavy barbell compounds, the same primary muscle, or both loading
/// the lower back. Read from the exercise catalogue; never blocks the pair.
struct SupersetRisk: Equatable {
    var heavyBarbell = false
    var sameMuscle = false
    var lowerBack = false

    /// A heavy barbell compound: barbell (or trap bar) equipment and a compound pattern (openGym `isCompound`).
    static func heavyBarbell(_ m: ExerciseMovement) -> Bool {
        ["barbell", "olympic barbell", "trap bar"].contains(m.equipment) && WarmupRamp.isCompound(m)
    }
    /// Loads the lower back: the catalogue lists it (or the spine) among its muscles.
    static func loadsLowerBack(_ m: ExerciseMovement) -> Bool {
        m.target == "spine" || m.target == "lower back" || m.secondaryMuscles.contains("lower back")
    }
    /// A move that is never auto-paired by the quick builder (heavy barbell compounds).
    static func heavy(_ m: ExerciseMovement) -> Bool { heavyBarbell(m) }

    /// The risks of pairing `a` with `b`, or nil for a calm pair.
    static func assess(_ a: ExerciseMovement, _ b: ExerciseMovement) -> SupersetRisk? {
        guard a.category != "cardio", b.category != "cardio" else { return nil }
        var risk = SupersetRisk()
        risk.heavyBarbell = heavyBarbell(a) && heavyBarbell(b)
        risk.sameMuscle = !a.target.isEmpty && a.target == b.target
        risk.lowerBack = loadsLowerBack(a) && loadsLowerBack(b)
        return risk.heavyBarbell || risk.sameMuscle || risk.lowerBack ? risk : nil
    }

    /// The reset kept between the members of a risky pair unless the user changes it.
    static let defaultGapSeconds = 30
}
