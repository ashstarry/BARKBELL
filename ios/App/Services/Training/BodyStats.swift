// SPDX-License-Identifier: AGPL-3.0-only
// Uses openGym strength-level.js (StrengthLevel.swift) and recovery.js (Recovery.swift) at e4a68a94.
import BarkbellData
import Foundation
import OpenGymCore
import SwiftData

/// The BODY tab's numbers beside the weight (b29, `docs/02` §5.57, option A): BMI and body fat as plain numbers with
/// their change and a faint line — never a category word ("overweight", "normal"), and the coaches never comment on
/// them anywhere. Height and body fat live in the body store (`BodyMeasurement`), never in iCloud.
enum BodyStats {
    /// Body-mass index: kilograms over metres squared. Nil without a usable weight or height.
    static func bmi(weightKg: Double?, heightCm: Double?) -> Double? {
        guard let kg = weightKg, let cm = heightCm, kg.isFinite, cm.isFinite, kg > 0, cm > 0 else { return nil }
        let m = cm / 100
        return kg / (m * m)
    }

    /// The BMI tile from the weight trend: the 7-day average over the height squared, its change the same way, the
    /// faint line from the daily weights. Nil without a height or a 7-day average.
    static func bmiTrend(_ weight: BodyWeightTrend, heightCm: Double?) -> (value: Double, change: Double?, points: [Double])? {
        guard let value = bmi(weightKg: weight.averageKg, heightCm: heightCm), let cm = heightCm else { return nil }
        let m2 = (cm / 100) * (cm / 100)
        return (value, weight.changeKg.map { $0 / m2 }, weight.points.map { $0.kg / m2 })
    }

    /// "−0.6", "+0.2", "±0": a change shown with one decimal, as the weight tile shows it (U+2212 minus).
    static func change(_ now: Double, _ delta: Double?) -> String? {
        guard let delta, delta.isFinite else { return nil }
        let shown = (now * 10).rounded() / 10 - ((now - delta) * 10).rounded() / 10
        let rounded = (shown * 10).rounded() / 10
        return rounded == 0 ? "±0" : (rounded > 0 ? "+" : "\u{2212}") + TrainingNumber.format(abs(rounded))
    }

    /// Height in the user's unit: "5 ft 10 in" (pounds users) or "178 cm".
    static func height(_ cm: Double, unit: String) -> String {
        if unit == "lb" {
            let inches = Int((cm / 2.54).rounded())
            return "\(inches / 12) ft \(inches % 12) in"
        }
        return TrainingNumber.format(cm, decimals: 0) + " cm"
    }

    /// Typed height: centimetres for kilogram users; for pounds users feet and inches ("5 10", "5'10", "5.10" or a
    /// plain number of inches ≥ 36). Accepted between 100 and 250 cm. Nil otherwise.
    static func parseHeight(_ text: String, unit: String) -> Double? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard !clean.isEmpty else { return nil }
        var cm: Double?
        if unit == "lb" {
            let parts = clean.split(whereSeparator: { " '’\".ftin".contains($0) }).compactMap { Double($0) }
            if parts.count == 2, parts[1] < 12 { cm = (parts[0] * 12 + parts[1]) * 2.54 }
            else if parts.count == 1, let n = parts.first { cm = n >= 36 ? n * 2.54 : n * 12 * 2.54 }
        } else {
            cm = Double(clean)
        }
        guard let value = cm, value.isFinite, (100...250).contains(value) else { return nil }
        return value
    }

    /// Typed body fat in percent, accepted between 3 and 70.
    static func parseBodyFat(_ text: String) -> Double? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        guard let value = Double(clean), value.isFinite, (3...70).contains(value) else { return nil }
        return value
    }
}

// MARK: - strength level

/// One strength-level line (the BODY tab's lift tiles and the exercise detail, b29).
struct StrengthLine: Equatable {
    /// 0 = beginner … 4 = elite (the number of lit ticks minus one); nil = no graded lift yet (all ticks empty).
    let level: Int?
    /// Localisation key of the level word ("strength.level.intermediate").
    let word: String?
    /// The next level's key and the estimated 1-rep max (kg) it needs; nil at elite.
    let next: (word: String, kg: Double)?

    static func == (a: StrengthLine, b: StrengthLine) -> Bool {
        a.level == b.level && a.word == b.word && a.next?.word == b.next?.word && a.next?.kg == b.next?.kg
    }

    static let ranks: [StrengthRank] = [.beginner, .novice, .intermediate, .advanced, .elite]

    /// The founder's rule (2026-11-30): a level shows only when a weigh-in and the user's sex are both known — no
    /// default table for display. Otherwise the line is hidden entirely (nil).
    static func make(_ assessment: StrengthAssessment?, hasWeighIn: Bool, sex: String?) -> StrengthLine? {
        guard visible(hasWeighIn: hasWeighIn, sex: sex) else { return nil }
        guard let assessment, let index = ranks.firstIndex(of: assessment.rank) else {
            return StrengthLine(level: nil, word: nil, next: nil)
        }
        let next = assessment.nextRank.flatMap { rank in
            assessment.nextWeight.map { (word: key(rank), kg: $0.kilograms) }
        }
        return StrengthLine(level: index, word: key(assessment.rank), next: next)
    }

    /// The visibility rule alone.
    static func visible(hasWeighIn: Bool, sex: String?) -> Bool { hasWeighIn && (sex == "male" || sex == "female") }

    static func key(_ rank: StrengthRank) -> String { "strength.level." + rank.rawValue }
}

extension TrainingStore {
    /// The graded lifts by openGym standard (`strengthLevels`): the user's best estimated 1-rep max against the latest
    /// weigh-in, in the table of the sex they gave. Empty without a weigh-in or a sex (the founder's rule; the caller
    /// hides the lines).
    func strengthAssessments() throws -> (byLift: [StandardLift: StrengthAssessment], hasWeighIn: Bool, sex: String?) {
        let ctx = ModelContext(container)
        let sex = try ctx.fetch(FetchDescriptor<BodyCalibration>()).first?.sex
        let hasWeighIn = try ctx.fetchCount(FetchDescriptor<BodyweightEntry>()) > 0
        guard StrengthLine.visible(hasWeighIn: hasWeighIn, sex: sex) else { return ([:], hasWeighIn, sex) }
        let (_, history) = try history(ctx, forProgression: false)
        var byLift: [StandardLift: StrengthAssessment] = [:]
        for assessment in try rules.strengths(in: history) where byLift[assessment.lift] == nil {
            byLift[assessment.lift] = assessment
        }
        return (byLift, hasWeighIn, sex)
    }

    /// The exercise detail's line for one exercise; nil when it has no standard or the rule hides it.
    func strengthLine(exerciseID: String) throws -> StrengthLine? {
        guard try rules.standard(for: exerciseID) != nil else { return nil }
        let ctx = ModelContext(container)
        let sex = try ctx.fetch(FetchDescriptor<BodyCalibration>()).first?.sex
        let hasWeighIn = try ctx.fetchCount(FetchDescriptor<BodyweightEntry>()) > 0
        guard StrengthLine.visible(hasWeighIn: hasWeighIn, sex: sex) else { return nil }
        let (_, history) = try history(ctx, forProgression: false)
        // The detail grades this exercise alone; no graded set yet → no line (nothing to say about it).
        guard let assessment = try rules.strength(for: exerciseID, history: history) else { return nil }
        return StrengthLine.make(assessment, hasWeighIn: hasWeighIn, sex: sex)
    }
}

// MARK: - muscle map

/// The muscle map's colour for one muscle (b29): what the training did to it, never about the body.
enum MuscleState: String, CaseIterable, Equatable {
    /// Fatigue above one half (openGym `fatiguedMuscles`): light red.
    case recovering
    /// Trained within 14 days and recovered: lime.
    case ready
    /// Trained, but not for 14+ days (openGym `detrainedMuscles`: strength starts to slip): grey.
    case dusty
    /// Never trained: paper beige.
    case never
}

enum MuscleMap {
    /// The muscles the recovery engine reports (openGym `recovery.js` MUSCLES), head to toe.
    static let muscles = ["trapezius", "front-delts", "side-delts", "rear-delts", "chest", "lats", "upper-back", "serratus",
                          "biceps", "triceps", "forearm", "abs", "obliques", "lower-back", "gluteal", "quadriceps",
                          "hamstring", "adductors", "hip-flexors", "calves", "tibialis"]

    /// Pure: one state per muscle. `fatigue` and `strength` come from the engine at `now`; `trained` is every muscle
    /// any completed working set ever hit. Order: never → recovering (fatigue > 0.5) → dusty (strength < 1) → ready.
    static func states(fatigue: [String: Double], strength: [String: Double], trained: Set<String>) -> [String: MuscleState] {
        var out: [String: MuscleState] = [:]
        for slug in muscles {
            if !trained.contains(slug) { out[slug] = .never }
            else if (fatigue[slug] ?? 0) > 0.5 { out[slug] = .recovering }
            else if (strength[slug] ?? 0) < 1 { out[slug] = .dusty }
            else { out[slug] = .ready }
        }
        return out
    }

    /// The legend's names: muscles grouped as people say them, biggest first, at most `limit` per state.
    static let groups: [(key: String, slugs: [String])] = [
        ("muscle.chest", ["chest"]), ("muscle.back", ["lats", "upper-back"]), ("muscle.frontDelts", ["front-delts"]),
        ("muscle.quads", ["quadriceps"]), ("muscle.hamstrings", ["hamstring"]), ("muscle.glutes", ["gluteal"]),
        ("muscle.shoulders", ["side-delts", "rear-delts"]), ("muscle.biceps", ["biceps"]), ("muscle.triceps", ["triceps"]),
        ("muscle.abs", ["abs"]), ("muscle.calves", ["calves", "tibialis"]), ("muscle.lowerBack", ["lower-back"]),
        ("muscle.traps", ["trapezius"]), ("muscle.forearms", ["forearm"]), ("muscle.obliques", ["obliques", "serratus"]),
        ("muscle.adductors", ["adductors"]), ("muscle.hipFlexors", ["hip-flexors"]),
    ]

    /// The legend keys for `state`: a group is listed under the state most of its muscles are in (the first one on a
    /// tie), at most `limit` groups.
    static func legend(_ states: [String: MuscleState], _ state: MuscleState, limit: Int = 4) -> [String] {
        groups.filter { group in
            let mine = group.slugs.compactMap { states[$0] }
            guard let first = mine.first else { return false }
            let counts = Dictionary(grouping: mine, by: { $0 }).mapValues(\.count)
            let top = counts.values.max() ?? 0
            let winner = mine.first { counts[$0] == top } ?? first
            return winner == state
        }.prefix(limit).map(\.key)
    }
}

extension TrainingStore {
    /// Every muscle's state now, from the ported recovery engine over the finished workouts (sets filled in from the
    /// plan left out, as for every history reader). Empty dictionary: nothing trained yet.
    func muscleStates(now: Date) throws -> [String: MuscleState] {
        let ctx = ModelContext(container)
        let (sessions, _) = try history(ctx, forProgression: false)
        let latestKg = try ctx.fetch(FetchDescriptor<BodyweightEntry>(sortBy: [SortDescriptor(\.measuredAt, order: .reverse)])).first?.kg
        func record(_ session: WorkoutSession, at start: Date) -> JSONValue {
            guard case .object(var fields) = engineSession(session, withoutFilled: true).record else { return .null }
            fields["start"] = .number(start.timeIntervalSince1970 * 1000)
            return .object(fields)
        }
        let workouts = sessions.map { record($0, at: $0.startedAt) }
        guard !workouts.isEmpty else { return MuscleMap.states(fatigue: [:], strength: [:], trained: []) }
        let engine = try Recovery()
        let ms = now.timeIntervalSince1970 * 1000
        var options: [String: JSONValue] = ["unit": .string(unit.rawValue)]
        if let latestKg { options["bodyweightKg"] = .number(latestKg) }
        let fatigue = try engine.fatigue(workouts, now: ms, options: .object(options))
        let strength = try engine.strength(workouts, now: ms, options: .object(options))
        // Every muscle any workout ever hit: the same workouts moved to `now` read full strength.
        let moved = try engine.strength(sessions.map { record($0, at: now) }, now: ms, options: .object(options))
        let trained = Set(moved.filter { $0.value >= 1 }.map(\.key))
        return MuscleMap.states(fatigue: fatigue, strength: strength, trained: trained)
    }
}
