// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// The Rest Shield on HOME, moving a session on PLAN, the exercise library, body weight on BODY and the history
/// import from the splash — each through the real screens over the sample gym (or the empty store for the import).
final class PlanBodyImportTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func sampleGym(environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-shell-testing", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = environment
        app.launch()
        app.buttons["onboarding.sampleGym"].tap()
        XCTAssertTrue(app.buttons["coachSettings"].waitForExistence(timeout: 12))
        return app
    }

    private func waitFor(_ element: XCUIElement, label predicate: String, timeout: TimeInterval = 6) -> Bool {
        waitFor(element, NSPredicate(format: "label " + predicate), timeout: timeout)
    }
    private func waitFor(_ element: XCUIElement, _ predicate: NSPredicate, timeout: TimeInterval = 6) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor func testRaiseAndLowerShieldFromHome() throws {
        let app = sampleGym()
        let key = app.buttons["home.shield"]
        XCTAssertTrue(key.waitForExistence(timeout: 4))
        XCTAssertEqual(key.label, "Shield off")
        key.tap()
        let three = app.buttons["shield.raise.3"]
        XCTAssertTrue(three.waitForExistence(timeout: 5), "the shield moment offers 3 days")
        XCTAssertTrue(app.buttons["shield.raise.7"].exists, "and a week")
        three.tap()
        XCTAssertTrue(waitFor(key, label: "== 'Shield active'"), "the key lights up")
        let streak = app.descendants(matching: .any)["home.streak"]
        if streak.exists { XCTAssertTrue(streak.label.contains("frozen"), streak.label) }
        XCTAssertTrue(app.buttons["home.start"].exists, "training stays possible under the shield")

        key.tap()
        let lower = app.buttons["shield.lower"]
        XCTAssertTrue(lower.waitForExistence(timeout: 5))
        lower.tap()
        XCTAssertTrue(waitFor(key, label: "== 'Shield off'"), "the shield is down again")
    }

    @MainActor func testMoveSessionWithTheSwapKey() throws {
        let app = sampleGym()
        app.buttons["PLAN"].tap()
        let swap = app.buttons["plan.swap.0"]
        XCTAssertTrue(swap.waitForExistence(timeout: 5))
        let days = (0..<7).map { app.descendants(matching: .any)["plan.day.\($0)"] }
        let before = days.map(\.label)
        swap.tap()
        let sheet = app.descendants(matching: .any)["plan.move"]
        guard sheet.waitForExistence(timeout: 4) else {
            throw XCTSkip("No session can move this week today (the week ends today): nothing to test.")
        }
        let target = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'plan.move.target.'")).firstMatch
        XCTAssertTrue(target.exists)
        let index = try XCTUnwrap(Int(target.identifier.split(separator: ".").last ?? ""))
        target.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 4))
        let moved = days[index]
        XCTAssertTrue(waitFor(moved, NSPredicate(format: "label != %@", before[index])), "the day the session moved to changed")
        XCTAssertNotEqual(days.map(\.label), before)
        XCTAssertTrue(moved.label.contains("moved"), moved.label)
        XCTAssertFalse(app.descendants(matching: .any)["plan.note"].exists, "no refusal")
    }

    @MainActor func testSearchTheLibraryAndOpenAMove() throws {
        let app = sampleGym()
        app.buttons["PLAN"].tap()
        app.buttons["plan.segment.library"].tap()
        // TASK-026: the search is a magnifier key that opens the field (focused).
        let key = app.buttons["plan.library.searchKey"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
        let search = app.textFields["plan.library.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        if (search.value(forKey: "hasKeyboardFocus") as? Bool) != true { search.tap() }
        // Four hip thrusts are in the roster now; rows under the keyboard are not built (lazy list), so name the one we want.
        search.typeText("barbell hip thrust")
        let row = app.buttons["plan.library.1060"]
        XCTAssertTrue(row.waitForExistence(timeout: 4), "the search finds the barbell hip thrust")
        XCTAssertFalse(app.buttons["plan.library.0025"].exists, "and leaves the bench press out")
        row.tap()
        XCTAssertTrue(app.buttons["detail.close"].waitForExistence(timeout: 6), "the exercise page opens")
    }

    @MainActor func testLogABodyWeight() throws {
        let app = sampleGym()
        app.buttons["BODY"].tap()
        let tile = app.buttons["body.record.weight"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        tile.tap()
        let input = app.textFields["body.weight.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        input.tap()
        input.typeText("81.5")
        app.buttons["body.weight.save"].tap()
        let first = app.descendants(matching: .any)["body.weight.entry.0"]
        XCTAssertTrue(waitFor(first, label: "CONTAINS '81.5'"), "the new entry leads the list")
    }

    @MainActor func testImportASmallCSVFromTheSplash() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "import_sample_hevy", withExtension: "csv"))
        let app = XCUIApplication()
        app.launchArguments = ["-shell-testing", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = ["BB_IMPORT_CSV": try Data(contentsOf: url).base64EncodedString()]
        app.launch()
        let line = app.buttons["onboarding.import"]
        XCTAssertTrue(line.waitForExistence(timeout: 12))
        line.tap()
        let pick = app.buttons["import.pick"]
        XCTAssertTrue(pick.waitForExistence(timeout: 5))
        pick.tap()
        let workouts = app.descendants(matching: .any)["import.count.workouts"]
        XCTAssertTrue(workouts.waitForExistence(timeout: 5))
        XCTAssertTrue(workouts.label.contains("3"), workouts.label)
        XCTAssertTrue(app.descendants(matching: .any)["import.unmatched"].exists, "the unknown lift is listed")
        app.buttons["import.confirm"].tap()
        let counts = app.descendants(matching: .any)["import.done.counts"]
        XCTAssertTrue(counts.waitForExistence(timeout: 5))
        XCTAssertTrue(counts.label.hasPrefix("3 workouts"), counts.label)
        app.buttons["import.undo"].tap()
        // The confirmation dialog can surface its button twice (sheet and popover representations).
        let remove = app.buttons.matching(identifier: "import.undo.confirm").count > 0
            ? app.buttons.matching(identifier: "import.undo.confirm").firstMatch : app.buttons["Remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 4))
        remove.tap()
        XCTAssertTrue(app.descendants(matching: .any)["import.undone"].waitForExistence(timeout: 5))
        app.buttons["import.done"].tap()
        XCTAssertTrue(app.buttons["onboarding.enter"].waitForExistence(timeout: 5), "back on the splash, onboarding untouched")
    }
}
