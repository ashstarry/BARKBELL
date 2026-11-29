// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// The strength logger's undo (docs/06 §5.4 "撤销上一组") and the finish confirmation's numbers against the result
/// they lead to (finish-fill, docs/06 §5.4), on the real stores.
@MainActor
final class WorkoutUndoFinishTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func find(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    private func button(_ id: String, _ app: XCUIApplication) -> XCUIElement { app.buttons[id].firstMatch }
    private func reach(_ element: XCUIElement, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        if !element.exists {
            XCTAssertTrue(element.waitForExistence(timeout: 10), "Missing " + element.description, file: file, line: line)
        }
        for _ in 0..<4 where !element.isHittable { app.swipeUp() }
        for _ in 0..<4 where !element.isHittable { app.swipeDown() }
        XCTAssertTrue(element.isHittable, element.description, file: file, line: line)
    }
    private func tap(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let e = find(id, app)
        reach(e, app, file: file, line: line)
        e.tap()
    }
    private func clearCoach(_ app: XCUIApplication) {
        for id in ["logger.overtime.next", "logger.coach.dismiss"] {
            let e = button(id, app)
            if e.exists && e.isHittable { e.tap(); return }
        }
    }
    /// The coach reacts to a logged set a moment later (a full-page interrupt that takes the next tap): let it
    /// arrive and wave it off (that also quiets the coach for 90 s).
    private func quietCoach(_ app: XCUIApplication) {
        let end = Date().addingTimeInterval(3)
        while Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            clearCoach(app)
        }
        XCTAssertFalse(find("logger.coach", app).exists && find("logger.coach", app).elementType == .alert)
    }
    private func capture(_ name: String) {
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        item.name = name
        item.lifetime = .keepAlways
        add(item)
    }
    private func numbers(_ text: String) -> [Int] {
        text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    }

    /// A fresh CHILL profile through the short setup, then today's workout in the logger.
    private func startWorkout() -> XCUIApplication {
        let app = XCUIApplication()
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-shell-testing", "-training-fresh", "-training-fast-rest",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(find("onboarding.enter", app).waitForExistence(timeout: 30))
        tap("onboarding.enter", app)
        tap("onboarding.coach.mack", app)
        tap("onboarding.coach.next", app)
        tap("onboarding.tier.chill", app)
        let stamp = find("onboarding.pact.stamp", app)
        reach(stamp, app)
        stamp.press(forDuration: 2.8)
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if alert.waitForExistence(timeout: 2) {
            for name in ["Allow", "Permitir", "Aceptar"] where alert.buttons[name].exists { alert.buttons[name].tap(); break }
        }
        tap("onboarding.skip", app)
        tap("onboarding.skip.next", app)
        tap("onboarding.week.finish", app)
        tap("reward.close", app)
        tap("home.start", app)
        reach(find("logger.nextSet", app), app)
        return app
    }

    /// Log a set, tap its check: the row is open again with its numbers and no rest runs; log it again.
    func testUndoTheLastSet() {
        let app = startWorkout()
        let reps = find("logger.reps", app).value as? String
        let weight = find("logger.weight", app).value as? String
        tap("logger.nextSet", app)
        XCTAssertTrue(find("logger.rest", app).waitForExistence(timeout: 5), "A logged set starts the rest")
        quietCoach(app)
        // The latest logged row's check is the one that takes it back.
        let undo = button("logger.undo", app)
        reach(undo, app)
        XCTAssertEqual(undo.label, "Undo this set")
        capture("09_undo_before")
        undo.tap()
        XCTAssertTrue(find("logger.rest", app).waitForNonExistence(timeout: 5), "Undo ends the rest")
        XCTAssertFalse(button("logger.undo", app).exists, "Nothing logged: nothing to undo")
        reach(find("logger.nextSet", app), app)
        XCTAssertEqual(find("logger.reps", app).value as? String, reps, "The row keeps its numbers")
        XCTAssertEqual(find("logger.weight", app).value as? String, weight)
        capture("09_undo_after")
        // Logged again: the rest runs and the same row is the undoable one.
        tap("logger.nextSet", app)
        XCTAssertTrue(find("logger.rest", app).waitForExistence(timeout: 5))
        XCTAssertTrue(button("logger.undo", app).waitForExistence(timeout: 5))
    }

    /// One set logged, two minutes of session time, FINISH: the sheet's "counted / planned" and "logged, counted by
    /// time" are what the result then shows ("Work sets" and "N logged · M by plan").
    func testFinishSheetMatchesTheResult() {
        executionTimeAllowance = 600
        let app = startWorkout()
        tap("logger.nextSet", app)
        XCTAssertTrue(find("logger.rest", app).waitForExistence(timeout: 5))
        quietCoach(app)
        tap("logger.rest.next", app)
        // 130 s after the last log: one open set is backed by session time (120 s each).
        let until = Date().addingTimeInterval(130)
        while Date() < until {
            RunLoop.current.run(until: min(until, Date().addingTimeInterval(10)))
            clearCoach(app)
        }
        tap("logger.finish", app)
        let count = find("logger.exit.count", app)
        XCTAssertTrue(count.waitForExistence(timeout: 8), "Open sets: the sheet says what ending now counts as")
        let sheet = numbers(count.label)
        XCTAssertGreaterThanOrEqual(sheet.count, 4, count.label)
        let (counted, planned, logged, filled) = (sheet[0], sheet[1], sheet[2], sheet[3])
        XCTAssertGreaterThanOrEqual(filled, 1, count.label)
        XCTAssertEqual(logged + filled, counted, count.label)
        XCTAssertLessThan(counted, planned, count.label)
        capture("09_finish_sheet")
        tap("logger.exit.finish", app)
        let sets = find("reward.workout.sets", app)
        XCTAssertTrue(sets.waitForExistence(timeout: 10))
        XCTAssertEqual(numbers(sets.label).first, counted, sets.label)
        let byPlan = find("reward.workout.byPlan", app)
        XCTAssertTrue(byPlan.waitForExistence(timeout: 5))
        XCTAssertEqual(numbers(byPlan.label), [logged, filled], byPlan.label)
        capture("12A_by_plan")
        // The LOG day card tells the same two counts (the day ledger draws the cell).
        tap("reward.close", app)
        let logTab = app.buttons["LOG"].firstMatch
        XCTAssertTrue(logTab.waitForExistence(timeout: 8))
        logTab.tap()
        let card = find("log.detail", app)
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(card.label.contains("\(logged) logged · \(filled) by plan"), card.label)
        capture("07B_log_by_plan")
    }
}
