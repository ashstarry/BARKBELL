// SPDX-License-Identifier: AGPL-3.0-only
// Adapts openGym frontend/src/lib/bw-load.js (BodyweightLoad.swift) at e4a68a94: the effective load of a body-weight set.
import BarkbellData
import Foundation
import OpenGymCore
import SwiftData

/// Body-weight moves in the logger (b29, `docs/02` §5.57): the weight cell says `BW`, `BW+10` or `BW−20`, never "0".
///
/// Storage (`SetEntry`): `kg` is the external load's size (≥ 0, as openGym logs `w`), `assistLoad` its direction
/// (nil = the exercise's default: assisted exercises take weight off, every other body-weight move adds). Deviation
/// from openGym: openGym fixes the direction per exercise slot (`target.assisted`); BARKBELL lets each set choose
/// (`ios/OPENGYM_PORT.md`).
enum BodyweightLift {
    /// The weight cell shows BW for this move: body-weight or assisted equipment (openGym `assisted` machines too).
    /// Timed holds keep their seconds; the caller checks that.
    static func applies(to movement: ExerciseMovement?) -> Bool {
        guard let movement, movement.bodyPart != "cardio" else { return false }
        return movement.equipment == "body weight" || assistsByDefault(movement)
    }

    /// Assisted exercises (the catalogue's `assisted` equipment, or openGym's assisted leverage machines) default to
    /// taking weight off.
    static func assistsByDefault(_ movement: ExerciseMovement?) -> Bool {
        guard let movement else { return false }
        return movement.equipment == "assisted"
            || (movement.equipment == "leverage machine" && movement.name.range(of: #"\bassist(ed)?\b"#, options: [.regularExpression, .caseInsensitive]) != nil)
    }

    /// The set's direction: its own, else the exercise's default.
    static func assists(_ stored: Bool?, movement: ExerciseMovement?) -> Bool { stored ?? assistsByDefault(movement) }

    /// "BW", "BW+10", "BW−20" (U+2212), the number in the user's unit with the app's number format. `word`: the
    /// language's body-weight word ("BW"; "PC" in Spanish, as the lock screen and the watch write it).
    static func label(kg: Double, assist: Bool, unit: MassUnit, word: String = "BW") -> String {
        let value = Mass.kilograms(kg).value(in: unit)
        let shown = TrainingNumber.format(value, grouping: false)
        guard kg > 0, shown != "0" else { return word }
        return word + (assist ? "\u{2212}" : "+") + shown
    }

    /// The load a set really moved, for records, NEW PR!, the 1-rep max and progress: the share of body weight the
    /// movement lifts (openGym `bw-load.js`: pull-ups, chin-ups and dips 1, push-ups 0.64 …) at the weigh-in nearest the
    /// workout, plus the added load or minus the assistance, never below zero. A move openGym gives no share (a
    /// body-weight squat) counts its added load alone; without any weigh-in the added load stands and an assisted set
    /// counts nothing.
    static func effectiveKg(loggedKg: Double, assist: Bool, bodyKg: Double?, movement: ExerciseMovement?) -> Double {
        let external = max(0, loggedKg)
        let share = movement.flatMap { BodyweightLoad.contribution(for: $0, assisted: assist)?.share } ?? 0
        let body = max(0, bodyKg ?? 0) * share
        return max(0, assist ? body - external : body + external)
    }

    /// Whether the move's body weight counts in its records at all (openGym gives it a share).
    static func countsBodyweight(_ movement: ExerciseMovement?, assist: Bool) -> Bool {
        movement.flatMap { BodyweightLoad.contribution(for: $0, assisted: assist) } != nil
    }
}

extension TrainingStore {
    /// Every stored weigh-in as openGym's daily records (kilograms), for `BodyweightLoad.Timeline`.
    func bodyweightTimeline(_ ctx: ModelContext) throws -> BodyweightLoad.Timeline {
        let rows = try ctx.fetch(FetchDescriptor<BodyweightEntry>(sortBy: [SortDescriptor(\.measuredAt)]))
        return Self.bodyweightTimeline(rows.map { ($0.measuredAt, $0.kg) }, calendar: ledgerCalendar)
    }

    /// Pure: weigh-ins as `{ d, w, t }` records in the calendar's time zone.
    static func bodyweightTimeline(_ rows: [(Date, Double)], calendar: Calendar) -> BodyweightLoad.Timeline {
        let records: [JSONValue] = rows.compactMap { at, kg in
            guard kg.isFinite, kg > 0 else { return nil }
            let d = calendar.dateComponents([.year, .month, .day], from: at)
            let day = String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
            return .object(["d": .string(day), "w": .number(kg), "t": .number(at.timeIntervalSince1970 * 1000)])
        }
        return BodyweightLoad.Timeline(records: records, unit: .kg, timeZone: calendar.timeZone)
    }

    /// The weigh-in nearest `date` in kilograms, nil without any.
    static func bodyKg(_ timeline: BodyweightLoad.Timeline, at date: Date) -> Double? {
        let kg = timeline.weight(start: date).kilograms
        return kg > 0 ? kg : nil
    }

    /// The effective load (kg) of a stored set of `exerciseID`, the movement's body weight at `bodyKg` included.
    func effectiveKg(_ set: SetEntry, exerciseID: String, bodyKg: Double?) -> Double {
        let movement = catalogue[exerciseID]?.movement
        guard BodyweightLift.applies(to: movement) else { return set.kg }
        return BodyweightLift.effectiveKg(loggedKg: set.kg, assist: BodyweightLift.assists(set.assistLoad, movement: movement),
                                          bodyKg: bodyKg, movement: movement)
    }
}
