// SPDX-License-Identifier: AGPL-3.0-only
// Search folding follows openGym exercises.js `normalizeStr` and its multi-word search at e4a68a94: lowercased,
// accents removed, every query word must appear somewhere in the move's text (both languages).
import BarkbellData
import Foundation
import OpenGymCore
import SwiftData

/// One catalogue move in the Plan tab's library.
struct LibraryMove: Identifiable, Equatable {
    /// Catalogue id (leading zeroes kept).
    let id: String
    /// Display name in the library's language (`ExerciseLibrary.displayName`).
    let name: String
    /// Primary muscles, localized (the catalogue's target muscle).
    let primaryMuscles: [String]
    /// The muscle group it is listed under, localized (the catalogue's body part).
    let muscleGroup: String
    /// The onboarding gear tile it needs (`TrainingGearTile.id`), or nil when no tile covers it (body weight,
    /// dumbbells and other free kit).
    let gearTile: String?
    /// The user's gear covers it (the same test the quick builder uses).
    let available: Bool
}

/// The ~200 catalogue moves with names, muscles, gear and coverage; grouping, "only what my gym has" and search
/// that ignores case and accents in English and Spanish.
struct ExerciseLibrary {
    let language: ExerciseLanguage
    /// Every move, in the catalogue's (founder-approved) order.
    let moves: [LibraryMove]
    private let haystacks: [String]

    /// The library for a gym: `equipment` / `machines` are `UserProfile.equipment` / `.machineKinds`.
    init(
        catalogue: ExerciseCatalogue, rules: Equipment, equipment: [String], machines: [String],
        language: ExerciseLanguage
    ) {
        self.init(entries: catalogue.exercises, rules: rules, equipment: equipment, machines: machines, language: language)
    }

    init(
        entries: [CatalogueExercise], rules: Equipment, equipment: [String], machines: [String],
        language: ExerciseLanguage
    ) {
        self.language = language
        let tiles = Set(TrainingGearTile.all.map(\.id))
        var moves: [LibraryMove] = []
        var haystacks: [String] = []
        for entry in entries {
            let text = entry.text(language)
            let movement = entry.movement
            moves.append(
                LibraryMove(
                    id: entry.id, name: Self.displayName(text.name, language: language),
                    primaryMuscles: [text.target], muscleGroup: text.bodyPart,
                    gearTile: Self.gearTile(movement, rules: rules, tiles: tiles),
                    available: rules.available(movement, equipment: equipment, machines: machines)))
            let words = [entry.english, entry.spanish].flatMap {
                [$0.name, $0.bodyPart, $0.target, $0.equipment] + $0.secondaryMuscles
            }
            haystacks.append(Self.fold(words.joined(separator: " ")))
        }
        self.moves = moves
        self.haystacks = haystacks
    }

    /// The tile a move needs: its machine kind when it is a machine, else its free-weight tile (barbell family,
    /// kettlebell, cable, band) or the pull-up bar it hangs from.
    // DECISION: dumbbells, body weight and loose kit (balls, rollers, suspension straps…) have no tile.
    static func gearTile(_ movement: ExerciseMovement, rules: Equipment, tiles: Set<String>) -> String? {
        if let kind = rules.machineKinds.kind(of: movement), tiles.contains(kind) { return kind }
        switch movement.equipment {
        case "barbell", "olympic barbell", "ez barbell", "trap bar", "landmine": return "barbell"
        case "kettlebell": return "kettlebell"
        case "cable": return "cable"
        case "band", "resistance band": return "band"
        default: break
        }
        return Equipment.accessories(of: movement).contains("pull-up bar") ? "pull-up bar" : nil
    }

    /// Lowercased, accents and other marks removed (openGym `normalizeStr`).
    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
    }

    /// An exercise's display name: English in title case (as the screens show it today), Spanish in sentence case
    /// ("Empuje de cadera con barra"); capitals already in the catalogue (e.g. "Smith") are kept.
    static func displayName(_ raw: String, language: ExerciseLanguage) -> String {
        switch language {
        case .english:
            return raw.capitalized(with: Locale(identifier: "en_US"))
        case .spanish:
            guard let first = raw.first else { return raw }
            return String(first).uppercased(with: Locale(identifier: "es")) + raw.dropFirst()
        }
    }

    /// Moves grouped by muscle group, groups in first-appearance order; `onlyAvailable` keeps what the gym has.
    func groups(onlyAvailable: Bool = false) -> [(group: String, moves: [LibraryMove])] {
        var order: [String] = []
        var byGroup: [String: [LibraryMove]] = [:]
        for move in moves where !onlyAvailable || move.available {
            if byGroup[move.muscleGroup] == nil { order.append(move.muscleGroup) }
            byGroup[move.muscleGroup, default: []].append(move)
        }
        return order.map { ($0, byGroup[$0] ?? []) }
    }

    /// Moves whose text (names, muscles, body part, equipment, in both languages) contains every word of the query,
    /// ignoring case and accents. An empty query lists everything.
    func search(_ query: String, onlyAvailable: Bool = false) -> [LibraryMove] {
        let words = Self.fold(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return moves.indices.filter { index in
            (!onlyAvailable || moves[index].available) && words.allSatisfy { haystacks[index].contains($0) }
        }.map { moves[$0] }
    }
}

extension TrainingStore {
    /// The library for the user's gym in `language`.
    func exerciseLibrary(language: ExerciseLanguage) throws -> ExerciseLibrary {
        let profile = try profile(ModelContext(container))
        return ExerciseLibrary(
            catalogue: catalogue, rules: planner.equipmentRules, equipment: profile?.equipment ?? [],
            machines: profile?.machineKinds ?? [], language: language)
    }

    /// The one display name of a catalogue exercise (English title case, Spanish sentence case).
    func displayName(exerciseID: String, language: ExerciseLanguage) -> String {
        guard let entry = catalogue[exerciseID] else { return exerciseID }
        return ExerciseLibrary.displayName(entry.text(language).name, language: language)
    }
}
