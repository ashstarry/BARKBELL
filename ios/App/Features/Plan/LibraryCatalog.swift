// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import OpenGymCore

/// The muscle groups the library is browsed by (TASK-026): the catalogue's own body parts, with the big "upper legs"
/// part split into legs and glutes by its target muscle, and the small parts folded into their neighbours.
// DECISION: "upper legs" whose target is the glutes or the abductors is GLUTES (the founder named Glutes as a chip);
// "lower legs" (calves) joins LEGS, "lower arms" (forearms) joins ARMS, "neck" joins SHOULDERS, "waist" is CORE.
// The 215 moves fall into nine groups: chest 22, back 30, shoulders 24, arms 31, legs 49, glutes 21, core 14,
// full body 12, cardio 12.
enum LibraryMuscle: String, CaseIterable, Identifiable, Hashable {
    case chest, back, shoulders, arms, legs, glutes, core, fullBody, cardio
    var id: String { rawValue }

    /// The group of a catalogue movement (its English body part and target, the language-independent keys).
    static func of(_ movement: ExerciseMovement) -> LibraryMuscle {
        switch movement.bodyPart {
        case "chest": .chest
        case "back": .back
        case "shoulders", "neck": .shoulders
        case "upper arms", "lower arms": .arms
        case "upper legs": ["glutes", "abductors"].contains(movement.target) ? .glutes : .legs
        case "lower legs": .legs
        case "waist": .core
        case "cardio": .cardio
        default: .fullBody
        }
    }

    /// Catalog key of the group's name ("Chest" / "Pecho").
    var labelKey: String { "library.group." + rawValue }
}

/// The equipment the library is narrowed by: the gear families of the "where you train" step.
// DECISION: nine families. Kettlebells keep their own chip (the venue step has a kettlebell tile); the smith machine,
// sleds and assisted machines are MACHINES; treadmill, bikes, ellipticals, stair climbers, ergometers and the rower are
// CARDIO; loose kit (medicine ball, sandbag, mace, roller, bosu, suspension straps, ropes, a weighted ball) is OTHER.
enum LibraryGear: String, CaseIterable, Identifiable, Hashable {
    case barbell, dumbbells, kettlebells, cables, machines, bodyweight, bands, cardio, other
    var id: String { rawValue }

    static func of(_ movement: ExerciseMovement) -> LibraryGear {
        if movement.machineKind == "cardio" { return .cardio }
        switch movement.equipment {
        case "barbell", "olympic barbell", "ez barbell", "trap bar", "landmine": return .barbell
        case "dumbbell": return .dumbbells
        case "kettlebell": return .kettlebells
        case "cable": return .cables
        case "leverage machine", "smith machine", "sled machine", "assisted": return .machines
        case "body weight": return .bodyweight
        case "band", "resistance band": return .bands
        case "stationary bike", "elliptical machine", "stepmill machine", "skierg machine", "upper body ergometer": return .cardio
        default: return .other
        }
    }

    var labelKey: String { "library.gear." + rawValue }

    /// The gear picture the venue step already shows for this family (nil: no picture, the chip draws dots).
    var artName: String? {
        switch self {
        case .barbell: "gear_barbell_rack"
        case .dumbbells: "gear_dumbbells"
        case .kettlebells: "gear_kettlebells"
        case .cables: "gear_cables"
        case .machines: "gear_chest_press"
        case .bodyweight: "gear_pullup_bar"
        case .bands: "gear_bands"
        case .cardio: "gear_treadmill"
        case .other: nil
        }
    }
}

/// What the library shows: muscle groups and gear families picked (each row ORs its own chips, the rows AND
/// together), "My gym" (only moves the user's gear covers) and an optional search.
struct LibraryFilter: Equatable {
    var muscles: Set<LibraryMuscle> = []
    var gear: Set<LibraryGear> = []
    /// DECISION: "My gym" is on by default (the old "My gym only" filter was too); it is a chip of the gear row.
    var mineOnly = true
    var query = ""

    /// Any chip away from the opening state (what "Clear" resets).
    var narrowed: Bool { !muscles.isEmpty || !gear.isEmpty || !mineOnly }
}

/// The roster indexed by muscle group and gear family, with the counts each chip shows. Pure: built from the
/// `ExerciseLibrary` of the user's gym and the catalogue's movements.
struct LibraryIndex {
    struct Entry {
        let move: LibraryMove
        let muscle: LibraryMuscle
        let gear: LibraryGear
    }
    struct Section: Identifiable {
        var id: LibraryMuscle { muscle }
        let muscle: LibraryMuscle
        let moves: [LibraryMove]
    }
    enum Facet { case muscle, gear, mine }

    let library: ExerciseLibrary
    let entries: [Entry]

    /// `movement` looks a move up in the catalogue (`TrainingStore.catalogue`); a move it cannot find is listed under
    /// FULL BODY / OTHER.
    init(library: ExerciseLibrary, movement: (String) -> ExerciseMovement?) {
        self.library = library
        entries = library.moves.map { move in
            let m = movement(move.id)
            return Entry(move: move, muscle: m.map(LibraryMuscle.of) ?? .fullBody, gear: m.map(LibraryGear.of) ?? .other)
        }
    }

    init(library: ExerciseLibrary, catalogue: ExerciseCatalogue) {
        self.init(library: library) { catalogue[$0]?.movement }
    }

    /// Every move in the library (the proud number).
    var total: Int { entries.count }

    /// The ids the search keeps (nil: no search).
    private func searched(_ filter: LibraryFilter) -> Set<String>? {
        let query = filter.query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? nil : Set(library.search(query).map(\.id))
    }

    private func keeps(_ entry: Entry, _ filter: LibraryFilter, _ found: Set<String>?, ignoring facet: Facet? = nil) -> Bool {
        if facet != .muscle, !filter.muscles.isEmpty, !filter.muscles.contains(entry.muscle) { return false }
        if facet != .gear, !filter.gear.isEmpty, !filter.gear.contains(entry.gear) { return false }
        if facet != .mine, filter.mineOnly, !entry.move.available { return false }
        if let found, !found.contains(entry.move.id) { return false }
        return true
    }

    /// The moves the filter keeps, in roster order.
    func results(_ filter: LibraryFilter) -> [LibraryMove] {
        let found = searched(filter)
        return entries.filter { keeps($0, filter, found) }.map(\.move)
    }

    /// The kept moves grouped by muscle group, groups in chip order, empty groups left out, roster order inside.
    func sections(_ filter: LibraryFilter) -> [Section] {
        let found = searched(filter)
        let kept = entries.filter { keeps($0, filter, found) }
        return LibraryMuscle.allCases.compactMap { muscle in
            let moves = kept.filter { $0.muscle == muscle }.map(\.move)
            return moves.isEmpty ? nil : Section(muscle: muscle, moves: moves)
        }
    }

    /// The number on a muscle chip: what the list would hold with this group picked alone, under the other chips.
    func count(_ muscle: LibraryMuscle, _ filter: LibraryFilter) -> Int {
        let found = searched(filter)
        return entries.filter { $0.muscle == muscle && keeps($0, filter, found, ignoring: .muscle) }.count
    }

    /// The number on a gear chip: what the list would hold with this family picked alone, under the other chips.
    func count(_ gear: LibraryGear, _ filter: LibraryFilter) -> Int {
        let found = searched(filter)
        return entries.filter { $0.gear == gear && keeps($0, filter, found, ignoring: .gear) }.count
    }

    /// The number on the "My gym" chip: the moves the user's gear covers, under the other chips.
    func mineCount(_ filter: LibraryFilter) -> Int {
        let found = searched(filter)
        return entries.filter { $0.move.available && keeps($0, filter, found, ignoring: .mine) }.count
    }

    /// The picture of a muscle chip: the group's first move in roster order.
    // DECISION: the roster order is the founder's, so its first move of a group is that group's signature move.
    func picture(_ muscle: LibraryMuscle) -> String? { entries.first { $0.muscle == muscle }?.move.id }
}
