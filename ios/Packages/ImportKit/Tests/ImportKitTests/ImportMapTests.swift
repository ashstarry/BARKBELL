// SPDX-License-Identifier: AGPL-3.0-only
@testable import ImportKit
import OpenGymCore
import XCTest

final class ImportMapTests: XCTestCase {
    let matcher = ExerciseMatcher(catalogue: Fixture.catalogue)

    func id(_ name: String) -> String? { matcher.match(name).catalogueID }

    func testBracketEquipmentNames() {
        XCTAssertEqual(id("Bench Press (Barbell)"), "0025")
        XCTAssertEqual(id("Barbell Bench Press"), "0025")
        XCTAssertEqual(id("Bench Press, Barbell"), "0025")
        XCTAssertEqual(id("Incline Bench Press (Dumbbell)"), "0314")
        // Not in the alias table: found by the normalised catalogue name.
        XCTAssertEqual(id("Dumbbell Incline Bench Press"), "0314")
        XCTAssertEqual(matcher.match("Seated Hip Abduction (Machine)").kind, .exact)
        XCTAssertEqual(id("Seated Hip Abduction (Machine)"), "0597")
        XCTAssertEqual(id("Leg Extension (Machine)"), "0585")
        XCTAssertEqual(id("Lever Leg Extension"), "0585")
        XCTAssertEqual(id("Squat (Smith Machine)"), "0770")
        XCTAssertEqual(id("Smith Squat"), "0770")
        XCTAssertEqual(id("Lat Pulldown (Cable)"), "2330")
        XCTAssertEqual(id("Triceps Pushdown (Cable - Straight Bar)"), "0201")
        XCTAssertEqual(id("Bicep Curls (Dumbbell)"), "0294", "plural")
        // Equipment decides: the same movement with other equipment is another exercise.
        XCTAssertEqual(id("Bench Press (Dumbbell)"), "0289")
        XCTAssertEqual(id("Bench Press (Smith Machine)"), "0748")
        XCTAssertNotEqual(id("Romanian Deadlift (Dumbbell)"), id("Romanian Deadlift (Barbell)"))
    }

    func testAccentAndCaseInsensitive() {
        XCTAssertEqual(id("BENCH PRESS (barbell)"), "0025")
        XCTAssertEqual(id("  bench   press  (BARBELL) "), "0025")
        XCTAssertEqual(id("PRESS DE BANCA CON BARRA"), "0025")
        XCTAssertEqual(id("Press de banca (Barra)"), "0025")
        XCTAssertEqual(id("Extensión de piernas en máquina"), "0585")
        XCTAssertEqual(id("extension de piernas en maquina"), "0585")
        XCTAssertEqual(id("Sentadilla con mancuernas"), "0413")
        XCTAssertEqual(id("Elevación lateral en polea"), "0178")
        // A one-letter typo is a fuzzy match with its score; a different exercise is not.
        let typo = matcher.match("Romanain Deadlift (Barbell)")
        XCTAssertEqual(typo.kind, .fuzzy)
        XCTAssertEqual(typo.catalogueID, "0085")
        XCTAssertGreaterThanOrEqual(typo.score, ExerciseMatcher.fuzzyThreshold)
        XCTAssertLessThan(typo.score, 1)
        XCTAssertNil(id("Leg Curl (Band) Nordic"))
        // The parsed Spanish Hevy file resolves the localised title.
        let hevy = try! Fixture.parse(Fixture.hevySpanishDates)
        XCTAssertEqual(hevy.workouts.first?.exercises.first?.match.catalogueID, "0025")
        XCTAssertEqual(hevy.workouts.count, 2)
    }

    func testUnmatchedKeptByName() throws {
        // Invented names no roster will ever hold, with and without equipment, near real names and far from them.
        for name in ["Zorblax Pull (Cable)", "Quibble Press (Barbell)", "Frobnicated Squat (Dumbbell)", "Wobble Curl",
                     "Bench Flurp (Barbell)", "Moonwalk Deadlift (Kettlebell)", "Glorp", "Squat Squat Squat Squat (Barbell)"] {
            let m = matcher.match(name)
            XCTAssertNil(m.catalogueID, name)
            XCTAssertEqual(m.kind, .unmatched, name)
        }
        let result = try Fixture.parse(Fixture.hevyKg)
        let face = try XCTUnwrap(result.summary.unmatched.first { $0.name == "Zorblax Pull (Cable)" })
        XCTAssertEqual(face.sets, 1)
        XCTAssertEqual(face.workouts, 1)
        XCTAssertFalse(result.summary.matched.contains { $0.name == "Zorblax Pull (Cable)" })
        // Written by name, so the user sees their own exercise and later imports land on the same one.
        let container = try Fixture.store()
        let plan = try Fixture.importInto(container, Fixture.hevyKg)
        let entry = try XCTUnwrap(plan.workouts[0].entries.first { $0.originalName == "Zorblax Pull (Cable)" })
        XCTAssertEqual(entry.exerciseID, "Zorblax Pull (Cable)")
        XCTAssertEqual(ImportedExerciseID.unmatched("  Zorblax   Pull (Cable) "), "Zorblax Pull (Cable)")
        XCTAssertEqual(ImportedExerciseID.unmatched("0025"), "#0025")
        // Match rate counts sets.
        let matchedSets = result.summary.matched.reduce(0) { $0 + $1.sets }
        XCTAssertEqual(result.summary.setMatchRate, Double(matchedSets) / Double(result.summary.sets), accuracy: 1e-12)
    }

    func testNewRosterLiftsMatch() {
        // TASK-015 added 15 moves; the names Strong and Hevy use for them now land there.
        let expected: [(String, String)] = [
            ("Overhead Press (Barbell)", "1162"), ("Military Press", "1162"), ("OHP", "1162"), ("Strict Military Press (Barbell)", "1162"),
            ("Triceps Extension (Cable)", "0194"), ("Overhead Triceps Extension (Cable)", "0194"),
            ("Chest Supported Incline Row (Dumbbell)", "0327"), ("Seated Incline Curl (Dumbbell)", "0318"),
            ("Incline Curl (Dumbbell)", "0318"), ("Seated Palms Up Wrist Curl", "0401"), ("Seated Palms Down Wrist Curl", "0385"),
            ("Bulgarian Split Squat", "2290"), ("Bulgarian Split Squat (Dumbbell)", "2290"),
            ("Snatch (Barbell)", "1533"), ("Power Clean", "0648"), ("Power Clean (Barbell)", "0648"),
            ("Clean and Jerk (Barbell)", "5122"), ("Clean & Jerk", "5122"),
            ("Cable Crunch", "0175"), ("Shrug (Dumbbell)", "0406"), ("Shrug (Barbell)", "0095"), ("Shrug", "0095"),
            ("Face Pull (Cable)", "5656"), ("Cable 1-Arm Face Pull", "5656"),
            ("Rear Delt Reverse Fly (Cable)", "0225"), ("Reverse Fly Single Arm (Cable)", "0225"),
            ("Preacher Curl (Barbell)", "6406"),
            // The catalogue's own names still resolve without the table (English and Spanish).
            ("Barbell Standing Military Press", "1162"), ("Sentadilla búlgara con mancuernas", "2290"), ("Arrancada con barra", "1533"),
        ]
        for (name, target) in expected { XCTAssertEqual(id(name), target, name) }
        // Kept apart on purpose: a real Olympic lifter in the samples logs these as lifts of their own.
        for name in ["Power Snatch (Barbell)", "Clean (Barbell)", "Hang Snatch (Barbell)", "Hang Clean (Barbell)",
                     "Snatch Pull (Barbell)", "Pendlay Row (Barbell)", "Seated Overhead Press (Barbell)", "Overhead Press (Dumbbell)"] {
            XCTAssertNotEqual(id(name), "1533", name)
            XCTAssertNotEqual(id(name), "0648", name)
            XCTAssertNotEqual(id(name), "1162", name)
        }
        XCTAssertNil(id("Power Snatch (Barbell)"))
        XCTAssertNil(id("Clean (Barbell)"))
        XCTAssertEqual(id("Overhead Press (Dumbbell)"), "0426", "equipment still decides")
    }

    func testAliasTableCoversCommonNames() {
        // Every alias points at a shipped move, and no normalised name points at two different moves.
        var seen: [String: String] = [:]
        for (name, target) in ImportAliases.table {
            XCTAssertNotNil(Fixture.catalogue[target], "\(name) → \(target) is not in the catalogue")
            let key = exerciseKey(name)
            if let earlier = seen[key] { XCTAssertEqual(earlier, target, "\(name) conflicts") }
            seen[key] = target
        }
        XCTAssertGreaterThanOrEqual(seen.count, 150)
        for name in ImportAliases.neverMatch { XCTAssertNil(seen[exerciseKey(name)], "\(name) is both aliased and never matched") }
        // The most frequent names in real Strong and Hevy exports that have a counterpart among the 200 moves.
        let common: [(String, String)] = [
            ("Squat (Barbell)", "0043"), ("Seated Leg Curl (Machine)", "0599"), ("Lat Pulldown (Cable)", "2330"),
            ("Leg Extension (Machine)", "0585"), ("Bench Press (Barbell)", "0025"), ("Incline Bench Press (Dumbbell)", "0314"),
            ("Front Squat (Barbell)", "0042"), ("Romanian Deadlift (Barbell)", "0085"), ("Bicep Curl (Cable)", "0868"),
            ("Bent Over Row (Barbell)", "0027"), ("Chest Press (Machine)", "0576"), ("Deadlift (Barbell)", "0032"),
            ("Seated Row (Cable)", "0861"), ("Leg Press", "0739"), ("Lateral Raise (Dumbbell)", "0334"), ("Chest Dip", "0251"),
            ("Calf Press on Leg Press", "0738"), ("Back Extension (Machine)", "0573"), ("Bench Press (Dumbbell)", "0289"),
            ("Leg Press (Machine)", "0739"), ("Hip Abduction (Machine)", "0597"), ("Shoulder Press (Dumbbell)", "0405"),
            ("Pull Up", "0652"), ("Hip Adduction (Machine)", "0598"), ("Seated Shoulder Press (Machine)", "1454"),
            ("Single Arm Lateral Raise (Cable)", "0178"), ("Skullcrusher (Barbell)", "0061"), ("Lateral Raise (Cable)", "0178"),
            ("Triceps Pushdown", "0241"), ("Hip Thrust (Machine)", "2146"), ("Hammer Curl (Dumbbell)", "0313"),
            ("Standing Calf Raise (Dumbbell)", "0417"), ("Band Pullaparts", "1503"), ("Incline Bench Press (Barbell)", "0047"),
            ("Lunge (Dumbbell)", "0336"), ("Rear Delt Reverse Fly (Machine)", "0602"), ("Seated Row (Machine)", "1350"),
            ("Bent Over One Arm Row (Dumbbell)", "0293"), ("Ab Wheel", "0857"), ("Lat Pulldown (Machine)", "0579"),
            ("Chin Up", "1326"), ("Plank", "0463"), ("Push Up", "0662"), ("Goblet Squat", "1760"), ("Treadmill", "3666"),
            ("Rowing (Machine)", "1161"), ("Jump Rope", "2612"), ("Kettlebell Swing", "0549"), ("Burpee", "1160"),
            ("Overhead Press (Dumbbell)", "0426"), ("Butterfly (Pec Deck)", "0596"), ("Triceps Pressdown", "0241"),
        ]
        for (name, target) in common { XCTAssertEqual(id(name), target, name) }
    }
}
