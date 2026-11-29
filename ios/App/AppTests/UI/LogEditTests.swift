// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// TASK-022 on the real stores: a finished workout opened from LOG, a weight corrected and saved, then the workout
/// deleted after the one confirmation — the day is no longer "trained".
@MainActor
final class LogEditTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func find(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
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
    private func capture(_ name: String) {
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        item.name = name
        item.lifetime = .keepAlways
        add(item)
    }
    /// The coach's full-page reactions take the next tap: wave them off for a moment.
    private func quietCoach(_ app: XCUIApplication) {
        let end = Date().addingTimeInterval(3)
        while Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            for id in ["logger.overtime.next", "logger.coach.dismiss"] {
                let e = app.buttons[id].firstMatch
                if e.exists && e.isHittable { e.tap() }
            }
        }
    }

    /// A fresh CHILL profile, one set logged, the workout finished; back on LOG.
    private func finishedWorkout() -> XCUIApplication {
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
        tap("logger.nextSet", app)
        XCTAssertTrue(find("logger.rest", app).waitForExistence(timeout: 5))
        quietCoach(app)
        tap("logger.finish", app)
        tap("logger.exit.finish", app)
        tap("reward.close", app)
        let logTab = app.buttons["LOG"].firstMatch
        XCTAssertTrue(logTab.waitForExistence(timeout: 8))
        logTab.tap()
        return app
    }

    func testOpenEditAndDeleteAFinishedWorkout() {
        executionTimeAllowance = 600
        let app = finishedWorkout()
        let today = String(Calendar.current.component(.day, from: Date()))
        let cell = find("log.day." + today, app)
        XCTAssertTrue(cell.waitForExistence(timeout: 8))
        XCTAssertEqual(cell.value as? String, "Trained")
        capture("07B_log_details_key")

        // Open it: read first, the logged set shows its numbers.
        tap("log.workout.open.0", app)
        XCTAssertTrue(find("log.workout.page", app).waitForExistence(timeout: 8))
        let weight = find("log.workout.weight.0.0", app)
        reach(weight, app)
        XCTAssertFalse(weight.isEnabled, "nothing looks like a form before Edit")
        let before = Double((weight.value as? String ?? "").replacingOccurrences(of: ",", with: "")) ?? 0
        capture("LOG_detail_read")

        // Edit: change the first set's weight, save.
        tap("log.workout.edit", app)
        reach(weight, app)
        XCTAssertTrue(weight.isEnabled)
        weight.tap()
        let input = find("logger.input.value", app)
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        tap("logger.input.clear", app)
        let changed = before + 5
        input.typeText(String(Int(changed)))
        tap("logger.input.save", app)
        let keep = find("log.workout.typo.keep", app)
        if keep.waitForExistence(timeout: 2) { keep.tap() }
        XCTAssertTrue(find("logger.input.value", app).waitForNonExistence(timeout: 5))
        tap("log.workout.done", app)
        XCTAssertTrue(find("log.workout.edit", app).waitForExistence(timeout: 5), "Done leaves edit mode")
        XCTAssertEqual(find("log.workout.weight.0.0", app).value as? String, String(Int(changed)))
        capture("LOG_detail_saved")

        // Closed and opened again: the saved number is the journal's.
        tap("log.workout.close", app)
        tap("log.workout.open.0", app)
        XCTAssertTrue(find("log.workout.page", app).waitForExistence(timeout: 8))
        XCTAssertEqual(find("log.workout.weight.0.0", app).value as? String, String(Int(changed)))

        // Delete with the one confirmation: the day is no longer trained.
        tap("log.workout.edit", app)
        tap("log.workout.delete", app)
        let confirm = app.alerts.buttons["Delete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        capture("LOG_detail_delete")
        confirm.tap()
        XCTAssertTrue(find("log.workout.page", app).waitForNonExistence(timeout: 8))
        let after = find("log.day." + today, app)
        XCTAssertTrue(after.waitForExistence(timeout: 8))
        XCTAssertNotEqual(after.value as? String, "Trained")
        XCTAssertFalse(find("log.workout.open.0", app).exists, "no workout left on the day")
        capture("07B_log_after_delete")
    }
}
