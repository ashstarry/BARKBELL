// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import OpenGymCore
import XCTest

@testable import BARKBELL

/// TASK-026: the library's chips — groups, counts and combined filters (muscle group × gear × "My gym" × search) —
/// and the grouping of the default list.
@MainActor final class LibraryFilterTests: XCTestCase {
    private var catalogue: ExerciseCatalogue!

    override func setUpWithError() throws { catalogue = try ExerciseCatalogue() }

    /// A home gym (dumbbells, a bench, a band) or a full gym (every tile).
    private func index(full: Bool, _ language: ExerciseLanguage = .english) throws -> LibraryIndex {
        let equipment = full
            ? ["barbell", "dumbbell", "kettlebell", "cable", "band", "bench", "adjustable bench", "pull-up bar"] + MachineKinds.equipment
            : ["dumbbell", "bench", "band"]
        let machines = full ? TrainingGearTile.all.filter(\.machine).map(\.id) : []
        let library = ExerciseLibrary(catalogue: catalogue, rules: try Equipment(), equipment: equipment, machines: machines,
                                      language: language)
        return LibraryIndex(library: library, catalogue: catalogue)
    }

    /// The nine groups split the 215 moves exactly as documented on `LibraryMuscle`, in both languages.
    func testMuscleGroupsPartitionTheRoster() throws {
        for language in [ExerciseLanguage.english, .spanish] {
            let all = try index(full: true, language)
            let open = LibraryFilter(mineOnly: false)
            let expected: [LibraryMuscle: Int] = [.chest: 22, .back: 30, .shoulders: 24, .arms: 31, .legs: 49, .glutes: 21,
                                                  .core: 14, .fullBody: 12, .cardio: 12]
            for muscle in LibraryMuscle.allCases { XCTAssertEqual(all.count(muscle, open), expected[muscle], "\(muscle)") }
            XCTAssertEqual(LibraryMuscle.allCases.reduce(0) { $0 + all.count($1, open) }, ExerciseCatalogue.rosterSize)
            XCTAssertEqual(all.total, ExerciseCatalogue.rosterSize)
            // Gear families also partition the roster, and every family has moves.
            XCTAssertEqual(LibraryGear.allCases.reduce(0) { $0 + all.count($1, open) }, ExerciseCatalogue.rosterSize)
            XCTAssertTrue(LibraryGear.allCases.allSatisfy { all.count($0, open) > 0 })
        }
        // Spot checks against the catalogue's own fields.
        let all = try index(full: true)
        func entry(_ id: String) -> LibraryIndex.Entry? { all.entries.first { $0.move.id == id } }
        XCTAssertEqual(entry("0025")?.muscle, .chest)        // barbell bench press
        XCTAssertEqual(entry("0025")?.gear, .barbell)
        XCTAssertEqual(entry("1060")?.muscle, .glutes)       // barbell hip thrust (upper legs, target glutes)
        XCTAssertEqual(entry("0739")?.gear, .machines)       // sled 45° leg press
        XCTAssertEqual(entry("1161")?.gear, .cardio)         // rowing machine (a leverage machine of kind "cardio")
        XCTAssertEqual(entry("2197")?.gear, .cardio)         // treadmill
        XCTAssertEqual(entry("3094")?.gear, .bodyweight)     // jumping jack
        XCTAssertEqual(entry("3422")?.gear, .other)          // medicine ball crunch
    }

    /// Each chip's number is exactly what the list holds after tapping it alone, for any mix of the other chips.
    func testChipCountsMatchTheListTheyLeadTo() throws {
        for full in [false, true] {
            let library = try index(full: full)
            let mixes: [LibraryFilter] = [
                LibraryFilter(), LibraryFilter(mineOnly: false), LibraryFilter(gear: [.dumbbells]),
                LibraryFilter(muscles: [.legs], gear: [.machines]), LibraryFilter(muscles: [.chest, .back], mineOnly: false),
                LibraryFilter(gear: [.barbell, .cables], mineOnly: false), LibraryFilter(query: "press"),
                LibraryFilter(muscles: [.arms], mineOnly: false, query: "curl"),
            ]
            for base in mixes {
                for muscle in LibraryMuscle.allCases {
                    var tapped = base; tapped.muscles = [muscle]
                    XCTAssertEqual(library.count(muscle, base), library.results(tapped).count, "\(muscle) on \(base), full \(full)")
                }
                for gear in LibraryGear.allCases {
                    var tapped = base; tapped.gear = [gear]
                    XCTAssertEqual(library.count(gear, base), library.results(tapped).count, "\(gear) on \(base), full \(full)")
                }
                var mine = base; mine.mineOnly = true
                XCTAssertEqual(library.mineCount(base), library.results(mine).count, "my gym on \(base), full \(full)")
            }
        }
    }

    /// Chips in a row OR together, rows AND together, "My gym" keeps only what the gear covers, search narrows further.
    func testFiltersCombine() throws {
        let home = try index(full: false)
        let open = LibraryFilter(mineOnly: false)
        let legsOrGlutes = home.results(LibraryFilter(muscles: [.legs, .glutes], mineOnly: false))
        XCTAssertEqual(legsOrGlutes.count, 49 + 21)
        let legsMachines = home.results(LibraryFilter(muscles: [.legs], gear: [.machines], mineOnly: false))
        XCTAssertFalse(legsMachines.isEmpty)
        XCTAssertTrue(legsMachines.allSatisfy { move in
            home.entries.first { $0.move.id == move.id }.map { $0.muscle == .legs && $0.gear == .machines } == true
        })
        // At home no machine is covered: legs × machines × my gym is empty, and the machines chip says 0.
        XCTAssertTrue(home.results(LibraryFilter(muscles: [.legs], gear: [.machines])).isEmpty)
        XCTAssertEqual(home.count(.machines, LibraryFilter(muscles: [.legs])), 0)
        // "My gym" never shows a move the gear lacks; off, the whole roster is back.
        XCTAssertTrue(home.results(LibraryFilter()).allSatisfy(\.available))
        XCTAssertLessThan(home.results(LibraryFilter()).count, ExerciseCatalogue.rosterSize)
        XCTAssertEqual(home.results(open).count, ExerciseCatalogue.rosterSize)
        // A full gym covers more than a home gym.
        XCTAssertGreaterThan(try index(full: true).results(LibraryFilter()).count, home.results(LibraryFilter()).count)
        // Search narrows the chips' result and both languages are searched.
        let pressChest = home.results(LibraryFilter(muscles: [.chest], mineOnly: false, query: "press"))
        XCTAssertFalse(pressChest.isEmpty)
        XCTAssertTrue(pressChest.allSatisfy { home.library.search("press").contains($0) })
        XCTAssertEqual(Set(home.results(LibraryFilter(mineOnly: false, query: "sentadilla")).map(\.id)),
                       Set(home.library.search("sentadilla").map(\.id)))
        // "Clear" is offered only once a chip moved away from the opening state.
        XCTAssertFalse(LibraryFilter().narrowed)
        XCTAssertFalse(LibraryFilter(query: "row").narrowed)
        XCTAssertTrue(LibraryFilter(mineOnly: false).narrowed)
        XCTAssertTrue(LibraryFilter(gear: [.bands]).narrowed)
    }

    /// The default list: groups in chip order, no empty group, roster order inside, together exactly the results.
    func testDefaultListIsGroupedByMuscle() throws {
        let library = try index(full: true, .spanish)
        for filter in [LibraryFilter(), LibraryFilter(mineOnly: false), LibraryFilter(gear: [.cables]), LibraryFilter(query: "curl")] {
            let sections = library.sections(filter)
            let order = sections.map { LibraryMuscle.allCases.firstIndex(of: $0.muscle)! }
            XCTAssertEqual(order, order.sorted(), "groups in chip order")
            XCTAssertTrue(sections.allSatisfy { !$0.moves.isEmpty })
            for section in sections {
                XCTAssertTrue(section.moves.allSatisfy { move in library.entries.first { $0.move.id == move.id }?.muscle == section.muscle })
                let positions = section.moves.map { move in library.entries.firstIndex { $0.move.id == move.id }! }
                XCTAssertEqual(positions, positions.sorted(), "roster order inside \(section.muscle)")
            }
            XCTAssertEqual(Set(sections.flatMap(\.moves).map(\.id)), Set(library.results(filter).map(\.id)))
            XCTAssertEqual(sections.flatMap(\.moves).count, library.results(filter).count)
        }
        XCTAssertEqual(library.sections(LibraryFilter(mineOnly: false)).count, LibraryMuscle.allCases.count)
        // Every group has a picture: its first move.
        for muscle in LibraryMuscle.allCases {
            XCTAssertEqual(library.picture(muscle), library.sections(LibraryFilter(mineOnly: false)).first { $0.muscle == muscle }?.moves.first?.id)
        }
    }
}
