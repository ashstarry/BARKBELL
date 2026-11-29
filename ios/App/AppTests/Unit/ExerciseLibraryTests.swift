// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import OpenGymCore
import XCTest

@testable import BARKBELL

/// TASK-012 Part H (library) and Part I (gear tile labels).
final class ExerciseLibraryTests: XCTestCase {
    private func library(
        _ language: ExerciseLanguage, equipment: [String] = [], machines: [String] = [], extra: [CatalogueExercise] = []
    ) throws -> ExerciseLibrary {
        let catalogue = try ExerciseCatalogue()
        return ExerciseLibrary(
            entries: catalogue.exercises + extra, rules: try Equipment(), equipment: equipment, machines: machines,
            language: language)
    }

    /// "Press francés" is not in the shipped roster; a test-only move carries it.
    private func frenchPress() throws -> CatalogueExercise {
        let text = { (name: String, part: String, target: String) in
            #"{"name":"\#(name)","bodyPart":"\#(part)","equipment":"ez barbell","target":"\#(target)","secondaryMuscles":[],"instructions":[]}"#
        }
        let json = #"""
            {"movement":{"id":"t001","name":"ez barbell lying triceps extension","bodyPart":"upper arms","equipment":"ez barbell","target":"triceps","mainMuscle":"triceps","category":"strength","secondaryMuscles":[],"needs":[],"kit":[],"custom":true},
             "textSource":"test","english":\#(text("ez barbell lying triceps extension", "upper arms", "triceps")),
             "spanish":\#(text("press francés con barra EZ", "brazos", "tríceps"))}
            """#
        return try JSONDecoder().decode(CatalogueExercise.self, from: Data(json.utf8))
    }

    @MainActor func testAllCatalogueMovesListed() throws {
        let catalogue = try ExerciseCatalogue()
        for language in [ExerciseLanguage.english, .spanish] {
            let library = try library(language)
            XCTAssertEqual(library.moves.count, catalogue.exercises.count)
            XCTAssertEqual(library.moves.map(\.id), catalogue.exercises.map(\.id))
            XCTAssertEqual(library.groups().flatMap(\.moves).count, catalogue.exercises.count)
            XCTAssertTrue(library.moves.allSatisfy { !$0.name.isEmpty && !$0.muscleGroup.isEmpty && !$0.primaryMuscles.isEmpty })
        }
        // The store's library is the same roster.
        let gym = try RulesGym()
        XCTAssertEqual(try gym.store.exerciseLibrary(language: .english).moves.count, ExerciseCatalogue.rosterSize)
    }

    @MainActor func testGearFilter() throws {
        let home = try library(.english)
        let gym = try library(
            .english, equipment: ["barbell", "dumbbell", "kettlebell", "cable", "band", "bench", "adjustable bench", "pull-up bar"]
                + MachineKinds.equipment,
            machines: TrainingGearTile.all.filter(\.machine).map(\.id))
        let available = home.groups(onlyAvailable: true).flatMap(\.moves)
        XCTAssertFalse(available.isEmpty)
        XCTAssertTrue(available.allSatisfy(\.available))
        XCTAssertLessThan(available.count, home.moves.count)
        XCTAssertGreaterThan(gym.moves.filter(\.available).count, available.count)
        // A leg press needs its tile: not at home, yes in a full gym.
        let legPress = try XCTUnwrap(home.moves.first { $0.gearTile == "leg-press" })
        XCTAssertFalse(legPress.available)
        XCTAssertTrue(try XCTUnwrap(gym.moves.first { $0.id == legPress.id }).available)
        XCTAssertEqual(home.moves.first { $0.id == "0025" }?.gearTile, "barbell")  // barbell bench press
        XCTAssertTrue(home.moves.filter { $0.gearTile != nil }.allSatisfy { tile in
            TrainingGearTile.all.contains { $0.id == tile.gearTile }
        })
        XCTAssertEqual(home.search("squat", onlyAvailable: true).filter { !$0.available }, [])
    }

    @MainActor func testAccentInsensitiveSearch() throws {
        let spanish = try library(.spanish, extra: [try frenchPress()])
        let lower = spanish.search("sentadilla"), upper = spanish.search("SENTADILLA")
        XCTAssertFalse(lower.isEmpty)
        XCTAssertEqual(lower, upper)
        XCTAssertTrue(lower.contains { $0.name == "Sentadilla con barra" })
        XCTAssertEqual(spanish.search("sentadílla"), lower)
        XCTAssertEqual(spanish.search("press frances").map(\.name), ["Press francés con barra EZ"])
        XCTAssertEqual(spanish.search("PRESS FRANCÉS").map(\.name), ["Press francés con barra EZ"])
        // Both languages are searched whatever the library's language.
        let english = try library(.english, extra: [try frenchPress()])
        XCTAssertEqual(english.search("press frances").map(\.id), ["t001"])
        XCTAssertEqual(Set(english.search("sentadilla").map(\.id)), Set(lower.map(\.id)))
        XCTAssertEqual(spanish.search("barbell squat").map(\.id), english.search("barbell squat").map(\.id))
        XCTAssertEqual(spanish.search("").count, ExerciseCatalogue.rosterSize + 1)
        // Fast enough for every keystroke: measured over 1,000 queries.
        let queries = ["s", "se", "sen", "sentadilla", "press frances", "barbell bench", "curl", "zzz"]
        let started = Date()
        for index in 0..<1_000 { _ = spanish.search(queries[index % queries.count]) }
        let perQuery = Date().timeIntervalSince(started) / 1_000
        print("ExerciseLibrary.search: \(String(format: "%.3f", perQuery * 1_000)) ms per query (\(ExerciseCatalogue.rosterSize + 1) moves)")
        XCTAssertLessThan(perQuery, 0.016)
    }

    @MainActor func testSpanishSentenceCase() throws {
        XCTAssertEqual(ExerciseLibrary.displayName("empuje de cadera con barra", language: .spanish), "Empuje de cadera con barra")
        XCTAssertEqual(ExerciseLibrary.displayName("press de hombros sentado en Smith", language: .spanish),
                       "Press de hombros sentado en Smith")
        XCTAssertEqual(ExerciseLibrary.displayName("barbell hip thrust", language: .english), "Barbell Hip Thrust")
        let gym = try RulesGym()
        XCTAssertEqual(gym.store.displayName(exerciseID: "1060", language: .spanish), "Empuje de cadera con barra")
        XCTAssertEqual(gym.store.displayName(exerciseID: "1060", language: .english),
                       gym.store.catalogue["1060"]?.english.name.capitalized(with: Locale(identifier: "en_US")))
        let spanish = try library(.spanish)
        XCTAssertTrue(spanish.moves.allSatisfy { move in
            let rest = move.name.dropFirst()
            return move.name.first?.isUppercase == true && !rest.contains(" De ") && !rest.contains(" Con ")
        })
    }

    /// Part I: the 30 tiles' labels come from the string catalog with exactly the text they had in code.
    func testGearTileLabelsComeFromCatalog() {
        let before: [String: (String, String)] = [
            "barbell": ("Barbell + rack", "Soporte de barra"), "smith": ("Smith", "Máquina Smith"),
            "kettlebell": ("Kettlebells", "Pesas rusas"), "cable": ("Cables", "Poleas"),
            "pull-up bar": ("Pull-up bar", "Barra de dominadas"), "leg-press": ("Leg press", "Prensa de piernas"),
            "hack-squat": ("Hack squat", "Hack squat"), "squat-machine": ("Squat machine", "Máquina de sentadilla"),
            "belt-squat": ("Belt squat", "Belt squat"), "hip-thrust": ("Hip thrust machine", "Máquina de hip thrust"),
            "leg-extension": ("Leg extension", "Extensión de piernas"), "leg-curl": ("Leg curl", "Curl femoral"),
            "calf-raise": ("Calf machine", "Máquina de gemelos"),
            "hip-abduction": ("Hip abductor / adductor", "Abductores y aductores"),
            "glute-machine": ("Glute kickback", "Patada de glúteo"), "chest-press": ("Chest press", "Press de pecho"),
            "pec-deck": ("Pec deck", "Pec deck y contractor inverso"), "shoulder-press": ("Shoulder press", "Press de hombros"),
            "lateral-raise": ("Lateral raise machine", "Máquina de elevaciones laterales"),
            "triceps-machine": ("Triceps / dip machine", "Máquina de tríceps y fondos"),
            "lat-pulldown": ("Lat pulldown", "Jalón al pecho"), "seated-row": ("Row machine", "Máquina de remo"),
            "t-bar-row": ("T-bar row", "Remo en T"), "biceps-curl": ("Biceps curl machine", "Máquina de bíceps"),
            "back-extension": ("Back extension", "Extensión lumbar y GHD"), "band": ("Bands", "Bandas elásticas"),
            "assisted-pullup": ("Assisted pull-up", "Dominadas y fondos asistidos"),
            "ab-machine": ("Ab and twist machines", "Máquinas de abdomen y giro"),
            "push-sled": ("Sled", "Trineo de empuje y arrastre"), "other": ("Other machines", "Todas las demás máquinas"),
        ]
        XCTAssertEqual(TrainingGearTile.all.count, before.count)
        for tile in TrainingGearTile.all {
            XCTAssertEqual(tile.labelKey, "gear.tile." + tile.id)
            XCTAssertNotEqual(tile.labelEN, tile.labelKey, "missing English for \(tile.id)")
            XCTAssertNotEqual(tile.labelES, tile.labelKey, "missing Spanish for \(tile.id)")
            XCTAssertEqual(tile.labelEN, before[tile.id]?.0, tile.id)
            XCTAssertEqual(tile.labelES, before[tile.id]?.1, tile.id)
        }
    }
}
