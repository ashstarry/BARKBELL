// SPDX-License-Identifier: AGPL-3.0-only
// openGym frontend/src/lib/warmup-ramp.js and history.js @ e4a68a94
import Foundation

/// Generates and edits warm-up blocks while preserving unrelated fields in stored set rows.
public enum WarmupRamp {
    /// Warm-up policy when the routine slot has no preference.
    public enum Setting: String, Sendable { case off, compounds, all }
    /// Per-slot setting. Nil delegates to the profile policy.
    public enum Mode: String, Sendable { case auto, own, none }

    /// Reads the policy, honoring the plates module switch.
    public static func setting(in profile: JSONValue) -> Setting {
        guard profile["modules"]?["plates"] != false else { return .off }
        return Setting(rawValue: profile["warmupAuto"]?.cvText ?? "") ?? .off
    }

    /// Reads a slot's recognized override.
    public static func mode(of slot: JSONValue) -> Mode? {
        Mode(rawValue: slot["warmup"]?.cvText ?? "")
    }

    /// Reads at most five valid saved rows in their stored order.
    public static func ownRows(of slot: JSONValue) -> [WarmupRung] {
        Array(slot.cvRows("warmupRows").compactMap(clean).prefix(5))
    }

    /// Compares saved blocks after normalizing each row, preserving invalid-row positions.
    public static func sameSavedRows(_ lhs: [JSONValue], _ rhs: [JSONValue]) -> Bool {
        lhs.map(clean) == rhs.map(clean)
    }

    /// The source selected for this slot.
    public enum Source: Equatable, Sendable {
        /// Generate rungs using exercise type and work weight.
        case auto
        /// Scale a saved block to today's weight.
        case own([WarmupRung])
        /// Retain the older halving ramp.
        case count
        /// No generated block.
        case none
    }

    /// Identifies compound lifts by canonical English metadata.
    public static func isCompound(_ movement: ExerciseMovement) -> Bool {
        let soft = ["stretching", "mobility", "yoga", "pilates", "cardio", "rehab"]
        guard movement.bodyPart != "cardio", !soft.contains(movement.category) else { return false }
        let positive =
            #"squat|deadlift|\bpress\b|\brow\b|rowing|pull-?up|chin-?up|\bdips?\b|lunge|clean|snatch|jerk|thrust|good ?morning|step-?up|push-?up|leg press|hack|rack pull|pulldown|pull-down|swing|carry|floor press|landmine"#
        let negative =
            #"curl|extension|raise|\bfly\b|flye|kickback|shrug|calf|crunch|pullover|pushdown|push-down|face pull|wrist|adduct|abduct|lateral|stretch|twist|\bsit-?up"#
        return movement.name.loadMatches(positive) && !movement.name.loadMatches(negative)
    }

    /// Cleans a synced percent/reps or bare-bar row for use in a saved block.
    public static func clean(_ row: JSONValue) -> WarmupRung? {
        guard let r = row["r"]?.loadNumber, r.isFinite else { return nil }
        let reps = Int(min(30, max(1, jsRound(r))))
        if row["wb"] == true { return WarmupRung(percent: nil, reps: reps) }
        guard let pct = row["wp"]?.loadNumber, pct.isFinite else { return nil }
        return WarmupRung(percent: pct == 0 ? 0 : min(95, max(5, jsRound(pct))), reps: reps)
    }

    /// Applies the slot override, legacy ramp count and profile setting in priority order.
    public static func source(
        for exercise: ExerciseMovement, slot: JSONValue = [:], setting: Setting = .off,
        platesEnabled: Bool = true
    ) -> Source {
        let mode: String
        if case .string(let explicit) = slot["mode"], ["reps", "time", "distance", "cardio"].contains(explicit) {
            mode = explicit
        } else {
            let cardio = [slot["min"], slot["speed"]].contains { $0 != nil && $0 != .null }
            mode = cardio || exercise.bodyPart == "cardio" ? "cardio" : "reps"
        }
        if mode == "cardio" || slot["intensifier"]?["type"] == "restpause" { return .none }
        switch Self.mode(of: slot) {
        case .some(.none): return .none
        case .own:
            let rows = ownRows(of: slot)
            return rows.isEmpty ? .none : .own(rows)
        case .auto: return mode == "reps" ? .auto : .none
        default:
            if jsRound(slot["warmupSets"]?.loadNumber ?? 0) > 0 { return .count }
            guard mode == "reps", platesEnabled else { return .none }
            return setting == .all || (setting == .compounds && isCompound(exercise)) ? .auto : .none
        }
    }

    /// Chooses the ordered rungs for a work weight. Thresholds use kilograms in both profile systems.
    public static func rungs(
        work: Mass, bar: Mass? = nil, compound: Bool = false,
        bodyweight: Bool = false, assisted: Bool = false
    ) -> [WarmupRung] {
        let w = work.value(in: work.unit)
        let kg = work.kilograms
        guard w > 0, !assisted else { return [] }
        func rung(_ pct: Double?, _ reps: Int) -> WarmupRung { WarmupRung(percent: pct, reps: reps) }
        if bodyweight { return kg >= 10 ? [rung(0, 5), rung(60, 3)] : [rung(0, 5)] }
        let base = bar?.value(in: work.unit) ?? 0
        let hasBar = base > 0 && base < w
        if compound {
            if kg >= 60 {
                return hasBar
                    ? [rung(nil, 10), rung(40, 5), rung(60, 3), rung(80, 1)] : [rung(40, 8), rung(60, 4), rung(80, 1)]
            }
            if kg >= 30 { return hasBar ? [rung(nil, 10), rung(70, 3)] : [rung(50, 8), rung(75, 3)] }
            return [hasBar ? rung(nil, 10) : rung(50, 8)]
        }
        if kg >= 40 { return [rung(50, 10), rung(75, 4)] }
        return kg >= 10 ? [rung(50, 10)] : []
    }

    /// Materializes rows on a real loading grid, dropping duplicates and rungs at the work weight.
    public static func rows(
        _ rungs: [WarmupRung], work: Mass, grid: LoadGrid, base: Mass? = nil,
        perSide: Bool = false
    ) -> [JSONValue] {
        var last = -1.0
        return rungs.compactMap { rung in
            let w = rung.weight(work: work, grid: grid, base: base).value(in: work.unit)
            guard w > last, rung.percent == 0 || (w > 0 && w < work.value(in: work.unit)) else { return nil }
            last = w
            let reps = JSONValue.number(Double(rung.reps))
            var row: [String: JSONValue] = [
                "w": .number(w), "r": reps, "done": false, "phase": "warmup", "warmup": true,
            ]
            if let pct = rung.percent { row["wp"] = .number(pct) } else { row["wb"] = true }
            if perSide {
                row["r"] = .number(Double(rung.reps) * 2)
                return WorkoutModel.makeSideSet(.object(row))
            }
            return .object(row)
        }
    }

    static func isWarm(_ row: JSONValue) -> Bool {
        WorkoutModel.isWarmupRow(row)
    }
    /// First non-warm-up row's weight in its recording unit.
    public static func workLoad(in rows: [JSONValue], unit: MassUnit) -> Mass {
        Mass(rows.first(where: { !isWarm($0) })?["w"]?.loadNumber ?? 0, unit: unit)
    }

    /// Returns the generated or saved block, or nil when the existing warm-ups should be kept.
    public static func block(
        for exercise: ExerciseMovement, slot: JSONValue, rows session: [JSONValue],
        setting: Setting, platesEnabled: Bool = true, unit: MassUnit,
        grid: LoadGrid, base: Mass? = nil
    ) -> [JSONValue]? {
        let work = workLoad(in: session, unit: unit)
        let block: [WarmupRung]
        switch source(for: exercise, slot: slot, setting: setting, platesEnabled: platesEnabled) {
        case .count, .none: return nil
        case .own(let saved): block = saved
        case .auto:
            let bw =
                slot["bodyweight"]?.loadBool ?? ["body weight", "band", "resistance band"].contains(exercise.equipment)
            let assisted = slot["assisted"]?.loadBool ?? slot["target"]?["assisted"]?.loadBool ?? exercise.loadAssisted
            block = rungs(
                work: work, bar: base, compound: isCompound(exercise),
                bodyweight: bw || exercise.equipment == "weighted", assisted: assisted)
        }
        guard work.value(in: unit) > 0 else { return [] }
        return rows(block, work: work, grid: grid, base: base, perSide: slot["side"] == true)
    }

    /// Combines a calculated block with the existing work rows. Nil preserves all existing rows.
    public static func applying(_ block: [JSONValue]?, to session: [JSONValue]) -> [JSONValue] {
        guard let block else { return session }
        return block + session.filter { !isWarm($0) }
    }

    /// Saves up to five session warm-ups as percents of the first work set.
    public static func saved(from rows: [JSONValue], unit: MassUnit, base: Mass? = nil) -> [WarmupRung]? {
        let work = workLoad(in: rows, unit: unit).value(in: unit)
        let floor = base?.value(in: unit) ?? 0
        guard work > 0 else { return nil }
        let cleanRows = rows.filter(isWarm).prefix(5).compactMap { row -> WarmupRung? in
            let reps: Double
            if case .object(let sides) = row["sides"] {
                reps = max(sides["L"]?["r"]?.loadNumber ?? 0, sides["R"]?["r"]?.loadNumber ?? 0)
            } else {
                reps = row["r"]?.loadNumber ?? 0
            }
            let weight = row["w"]?.loadNumber ?? 0
            if floor > 0 && abs(weight - floor) < 1e-6 { return clean(["wb": true, "r": .number(reps)]) }
            return clean(["wp": .number(jsRound(weight / work * 100)), "r": .number(reps)])
        }
        return cleanRows.isEmpty ? nil : cleanRows
    }

    /// Formats saved rungs with a localized bare-bar label.
    public static func summary(_ rungs: [WarmupRung], barLabel: String) -> String {
        rungs.map { rung in
            let load =
                rung.percent.map {
                    $0 == 0
                        ? "0" : $0.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never)) + "%"
                } ?? barLabel
            return "\(load) × \(rung.reps)"
        }.joined(separator: " · ")
    }
}
extension ExerciseMovement {
    var loadAssisted: Bool { equipment == "leverage machine" && name.loadMatches(#"\bassist(ed)?\b"#) }
}
extension String {
    func loadMatches(_ pattern: String) -> Bool {
        // JS regex word boundaries use the ASCII word set even on a localized custom name.
        let boundary = "(?:(?<=[A-Za-z0-9_])(?![A-Za-z0-9_])|(?<![A-Za-z0-9_])(?=[A-Za-z0-9_]))"
        return range(
            of: pattern.replacingOccurrences(of: #"\b"#, with: boundary),
            options: [.regularExpression, .caseInsensitive]) != nil
    }
}
extension JSONValue {
    var loadBool: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }
}
