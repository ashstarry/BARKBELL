// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import OpenGymCore
import UIKit
import XCTest

@testable import BARKBELL

/// TASK-015: the 15 common lifts added to the founder's 200 are wired end to end exactly like the others.
final class NewLiftsTests: XCTestCase {
    /// Catalogue id and the library group it must be listed under (English and Spanish body part).
    static let added: [(id: String, en: String, es: String)] = [
        ("1162", "shoulders", "hombros"),  // barbell standing military press
        ("0194", "upper arms", "brazos"),  // cable overhead triceps extension (rope attachment)
        ("0327", "back", "espalda"),  // dumbbell incline row (chest supported)
        ("0318", "upper arms", "brazos"),  // dumbbell incline curl
        ("0401", "lower arms", "antebrazos"),  // dumbbell seated palms up wrist curl
        ("0385", "lower arms", "antebrazos"),  // dumbbell reverse wrist curl
        ("2290", "upper legs", "piernas"),  // dumbbell bulgarian split squat
        ("0648", "upper legs", "piernas"),  // power clean
        ("1533", "full body", "cuerpo completo"),  // barbell snatch
        ("5122", "full body", "cuerpo completo"),  // barbell clean and jerk
        ("0175", "waist", "abdomen"),  // cable kneeling crunch
        ("0406", "back", "espalda"),  // dumbbell shrug
        ("0095", "back", "espalda"),  // barbell shrug
        ("5656", "shoulders", "hombros"),  // cable standing face pull (with rope)
        ("0225", "shoulders", "hombros"),  // cable standing cross-over high reverse fly
    ]

    @MainActor func testNewLiftsAreFullyWired() throws {
        let catalogue = try ExerciseCatalogue()
        XCTAssertEqual(catalogue.exercises.count, ExerciseCatalogue.rosterSize)
        XCTAssertEqual(Set(Self.added.map(\.id)).count, 15)
        let substitutes = try ExerciseSubstitutes()
        let pool = catalogue.exercises.map(\.movement)
        let rules = try Equipment()
        let english = ExerciseLibrary(catalogue: catalogue, rules: rules, equipment: [], machines: [], language: .english)
        let spanish = ExerciseLibrary(catalogue: catalogue, rules: rules, equipment: [], machines: [], language: .spanish)
        let englishNames = Set(catalogue.exercises.filter { !Self.added.map(\.id).contains($0.id) }.map(\.english.name))
        let spanishNames = Set(catalogue.exercises.filter { !Self.added.map(\.id).contains($0.id) }.map(\.spanish.name))

        for lift in Self.added {
            // Catalogue entry with both names, distinct from every older move's name.
            let entry = try XCTUnwrap(catalogue[lift.id], lift.id)
            XCTAssertEqual(entry.id, lift.id)
            XCTAssertFalse(entry.english.name.isEmpty, lift.id)
            XCTAssertFalse(entry.spanish.name.isEmpty, lift.id)
            XCTAssertNotEqual(entry.english.name, entry.spanish.name, lift.id)
            XCTAssertFalse(englishNames.contains(entry.english.name), lift.id)
            XCTAssertFalse(spanishNames.contains(entry.spanish.name), lift.id)
            XCTAssertEqual(entry.english.instructions.count, entry.spanish.instructions.count, lift.id)

            // Three form cues in each language, taken from that language's own steps.
            let cuesEN = TrainingFormCues.three(for: entry, locale: Locale(identifier: "en_US"))
            let cuesES = TrainingFormCues.three(for: entry, locale: Locale(identifier: "es"))
            XCTAssertEqual(cuesEN.count, 3, lift.id)
            XCTAssertEqual(cuesES.count, 3, lift.id)
            XCTAssertTrue(cuesEN.allSatisfy { !$0.isEmpty && entry.english.instructions.contains($0) }, lift.id)
            XCTAssertTrue(cuesES.allSatisfy { !$0.isEmpty && entry.spanish.instructions.contains($0) }, lift.id)
            XCTAssertTrue(zip(cuesEN, cuesES).allSatisfy { $0 != $1 }, lift.id)

            // The picture: id → slug, and the image set exists in the app's asset catalog.
            let slug = try XCTUnwrap(TrainingArt.slug(for: lift.id), lift.id)
            XCTAssertNotNil(UIImage(named: "ex_" + slug), slug)

            // Swap: at least two neighbours from the shipped roster.
            let offered = substitutes.suggested(pool, for: entry.movement) + substitutes.related(pool, for: entry.movement)
            let neighbours = Set(offered.map(\.id)).subtracting([lift.id])
            XCTAssertGreaterThanOrEqual(neighbours.count, 2, lift.id)
            XCTAssertTrue(neighbours.allSatisfy { catalogue[$0] != nil }, lift.id)

            // The exercise library lists it under the right muscle group, in both languages, and search finds it.
            for (library, group) in [(english, lift.en), (spanish, lift.es)] {
                let move = try XCTUnwrap(library.moves.first { $0.id == lift.id }, lift.id)
                XCTAssertEqual(move.muscleGroup, group, lift.id)
                let listed = try XCTUnwrap(library.groups().first { $0.group == group }, group)
                XCTAssertTrue(listed.moves.contains(move), lift.id)
                XCTAssertTrue(library.search(move.name).contains(move), lift.id)
            }
        }
        // Every roster move, old and new, has a picture name.
        XCTAssertTrue(catalogue.exercises.allSatisfy { TrainingArt.slug(for: $0.id) != nil })
    }
}
