// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// COACH & SETTINGS end to end over the sample gym: a tier pick plays its audition, the new pages open, and
/// "Delete my data" (held for two seconds) erases the gym and returns to the first onboarding screen.
@MainActor final class SettingsJourneyTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func find(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    private func reach(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = find(id, app)
        XCTAssertTrue(element.waitForExistence(timeout: 10), "Missing \(id)", file: file, line: line)
        for _ in 0..<5 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, id, file: file, line: line)
        return element
    }
    private func shot(_ name: String) {
        let proof = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        proof.name = name; proof.lifetime = .keepAlways; add(proof)
    }

    func testTierAuditionPagesAndDeleteMyData() {
        let app = XCUIApplication()
        app.launchArguments = ["-shell-testing", "-training-fresh", "-training-fast-rest",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        reach("onboarding.sampleGym", app).tap()
        reach("coachSettings", app).tap()

        // A tier pick plays and shows that tier's audition line.
        reach("settings.tier.drill", app).tap()
        XCTAssertTrue(find("settings.audition", app).waitForExistence(timeout: 6))
        XCTAssertTrue(find("settings.tier.drill", app).isSelected)
        shot("settings-audition")

        // The compact icon row opens the icons page with the full picker (founder 2026-11-27).
        reach("settings.icons.more", app).tap()
        XCTAssertTrue(find("settings.icon.main", app).waitForExistence(timeout: 6))
        XCTAssertTrue(find("settings.icon.blackout", app).exists)
        shot("settings-icons")
        reach("settings.icons.back", app).tap()

        // About → credits shows the bundled notices.
        reach("settings.about", app).tap()
        reach("settings.about.credits", app).tap()
        XCTAssertTrue(find("settings.credits.source", app).waitForExistence(timeout: 6))
        reach("settings.credits.back", app).tap()
        reach("settings.about.close", app).tap()

        // Data → Delete my data → hold the thumbprint.
        reach("settings.data", app).tap()
        reach("settings.data.delete", app).tap()
        let hold = reach("settings.delete.hold", app)
        shot("settings-delete")
        hold.press(forDuration: 2.8)
        XCTAssertTrue(find("onboarding.enter", app).waitForExistence(timeout: 15), "Not back at the first onboarding screen")
        XCTAssertFalse(find("coachSettings", app).exists)
        shot("settings-deleted-onboarding")

        // The gym is really empty: the sample gym can be loaded again from scratch.
        reach("onboarding.sampleGym", app).tap()
        XCTAssertTrue(find("coachSettings", app).waitForExistence(timeout: 12))
    }
}
