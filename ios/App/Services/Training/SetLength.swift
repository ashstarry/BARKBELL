// SPDX-License-Identifier: AGPL-3.0-only
// The one-limb test adapts openGym frontend/src/lib/exercises.js (`isOneLimb`) at e4a68a94.
import Foundation
import OpenGymCore

/// TASK-027: how long one set should take, for the white "this set" part of the workout clock (`docs/02` §5.52,
/// founder's numbers). Different moves take different time and slow ones much more, so the time comes from what the
/// catalogue knows, then a generous margin:
///
/// - seconds per rep: barbell or Smith 5; machine, cable, dumbbell, kettlebell, band 4; body weight 3.5; olympic 6
///   (each rep is reset); +2 when the name says slow, tempo, pause, negative or eccentric;
/// - set-up before the first rep: barbell or Smith 20 s; dumbbell or kettlebell 12 s; machine, cable, band 10 s;
///   body weight 8 s;
/// - one side at a time: the reps count twice, plus 10 s to change sides;
/// - a timed hold: its seconds (twice if per side) + 20 s, no set-up;
/// - then × 1.25, rounded half up, never under 60 s or over 240 s.
enum SetLength {
    static let minimum = 60, maximum = 240

    /// What the equipment asks for each rep and before the first one.
    enum Kit: Equatable {
        case barbell, dumbbell, machine, bodyweight

        var secondsPerRep: Double {
            switch self {
            case .barbell: 5
            case .dumbbell, .machine: 4
            case .bodyweight: 3.5
            }
        }
        var setUp: Double {
            switch self {
            case .barbell: 20
            case .dumbbell: 12
            case .machine: 10
            case .bodyweight: 8
            }
        }

        // DECISION: the founder's list names barbell, Smith, machine, cable, dumbbell, kettlebell, band and body
        // weight. The catalogue's other kinds follow the nearest of those: the bar family (EZ, trap, olympic bar,
        // landmine) is a barbell; hand-held loads (macebell, medicine ball, sandbag, clubbell) are dumbbells; sled,
        // assisted and the cardio machines are machines; everything else carries no load to set up (body weight).
        init(equipment: String) {
            switch equipment.lowercased() {
            case "barbell", "smith machine", "ez barbell", "olympic barbell", "trap bar", "landmine": self = .barbell
            case "dumbbell", "kettlebell", "macebell", "medicine ball", "sandbag", "clubbell": self = .dumbbell
            case "leverage machine", "cable", "band", "resistance band", "sled machine", "assisted",
                "stationary bike", "elliptical machine", "stepmill machine", "skierg machine", "upper body ergometer":
                self = .machine
            default: self = .bodyweight
            }
        }
    }

    /// Seconds one set should take. `amount` is the set's reps, or its seconds when `timed` (a hold).
    static func seconds(equipment: String, category: String, name: String, perSide: Bool, timed: Bool,
                        amount: Int) -> Int {
        let amount = Double(max(0, amount))
        let sides: Double = perSide ? 2 : 1
        let raw: Double
        if timed {
            raw = amount * sides + 20
        } else {
            let kit = Kit(equipment: equipment)
            var perRep = category.lowercased() == "olympic" ? 6 : kit.secondsPerRep
            if slow(name) { perRep += 2 }
            raw = amount * sides * perRep + kit.setUp + (perSide ? 10 : 0)
        }
        let generous = (raw * 1.25).rounded(.toNearestOrAwayFromZero)
        return min(maximum, max(minimum, Int(generous)))
    }

    /// `seconds(…)` for a catalogue exercise (nil: an unknown id gets the shortest window).
    static func seconds(_ exercise: CatalogueExercise?, timed: Bool, amount: Int) -> Int {
        guard let move = exercise?.movement else { return minimum }
        return seconds(equipment: move.equipment, category: move.category, name: move.name,
                       perSide: oneLimb(move), timed: timed, amount: amount)
    }

    /// A move whose name says it is done slowly.
    static func slow(_ name: String) -> Bool {
        let words = name.lowercased().split { !$0.isLetter }
        return words.contains { ["slow", "tempo", "pause", "paused", "negative", "negatives", "eccentric"].contains($0) }
    }

    /// openGym's `isOneLimb`: "single / one arm, leg or hand" or "unilateral" in the name, not a stretch or roller,
    /// and a single-leg push-up or plank is a two-arm exercise.
    static func oneLimb(_ move: ExerciseMovement) -> Bool {
        if move.custom || move.bodyPart == "cardio" { return false }
        return oneLimb(name: move.name)
    }

    static func oneLimb(name: String) -> Bool {
        let yes = #/(?i)\b(single|one)[\s-]+(arm|leg|hand)\b|\bunilateral\b/#
        let no = #/(?i)stretch|\broll(er|ball)?\b|two to one|single leg (push|plank)|leg push up/#
        return name.contains(yes) && !name.contains(no)
    }
}
