// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// TASK-017: the courtesy arbiter end to end on screen — the real `CourtesyQueue`, `CourtesyRules` and moment views
/// in the `courtesy.journey` harness, with fixture facts and a fixture clock (`-courtesy-now`), state kept across
/// launches (`-courtesy-keep`).
@MainActor
final class CourtesyJourneyTests: XCTestCase {
    private let day1 = "2026-12-01T18:00:00Z"
    private let day2 = "2026-12-02T18:00:00Z"

    private func launch(_ scenario: String, at clock: String, keep: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-shell-testing", "-training-fresh", "-ui-fixture", "courtesy.journey",
                               "-courtesy-scenario", scenario, "-courtesy-now", clock,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + (keep ? ["-courtesy-keep"] : [])
        app.launch()
        return app
    }

    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// A record workout's result is closed → the rating card; "Not now" → it does not come back the next day.
    func testRatingAfterRecordThenNotNowNextDay() {
        continueAfterFailure = false
        var app = launch("rating", at: day1, keep: false)
        let close = element("courtesy.journey.closeResult", app)
        XCTAssertTrue(close.waitForExistence(timeout: 12))
        close.tap()
        let notNow = element("courtesy.rate.no", app)
        XCTAssertTrue(notNow.waitForExistence(timeout: 6), "the rating card appears after the record's result")
        XCTAssertTrue(element("courtesy.rate.yes", app).exists)
        notNow.tap()
        XCTAssertFalse(element("courtesy.rate.no", app).waitForExistence(timeout: 2))

        // The next day: two launches (the first right after the one that showed it), a record result each time.
        for _ in 0..<2 {
            app = launch("rating", at: day2, keep: true)
            let next = element("courtesy.journey.closeResult", app)
            XCTAssertTrue(next.waitForExistence(timeout: 12))
            next.tap()
            XCTAssertFalse(element("courtesy.rating", app).waitForExistence(timeout: 3), "no rating card the next day")
        }
    }

    /// The 10th workout's milestone and the Apple Health hint are due on the same day: only the milestone shows.
    func testMilestoneBeatsHintSameDay() {
        continueAfterFailure = false
        let app = launch("milestone", at: day1, keep: false)
        let nice = element("courtesy.milestone.nice", app)
        XCTAssertTrue(nice.waitForExistence(timeout: 12), "the milestone appears on the Train landing")
        XCTAssertTrue(element("courtesy.milestone.workouts10", app).exists)
        XCTAssertFalse(element("courtesy.hint.health", app).exists)
        nice.tap()
        XCTAssertFalse(element("courtesy.milestone.nice", app).waitForExistence(timeout: 2))
        // Closing it does not bring the hint the same day.
        XCTAssertFalse(element("courtesy.hint.health", app).waitForExistence(timeout: 3))
    }
}
