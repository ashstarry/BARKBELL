// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

final class ShellNavigationTests: XCTestCase {
    @MainActor
    func testSampleGymAndSpanishNavigation() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-shell-testing"]
        app.launch()
        app.buttons["onboarding.sampleGym"].tap()
        XCTAssertTrue(app.buttons["coachSettings"].waitForExistence(timeout: 12))
        capture("Train")
        app.buttons["VIEW WORKOUT"].tap()
        XCTAssertTrue(app.staticTexts["Workout preview"].waitForExistence(timeout: 4))
        app.buttons["Close"].tap()

        app.buttons["PLAN"].tap()
        app.buttons["LIBRARY"].tap()
        // The library is the whole roster now (TASK-012 H): find the seated row through its search.
        // The search field opens from its key (the library's header, since the pull-tab redesign).
        let key = app.buttons["plan.library.searchKey"]
        if key.waitForExistence(timeout: 4) { key.tap() }
        let search = app.textFields["plan.library.search"].exists ? app.textFields["plan.library.search"] : app.textFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("seated row")
        XCTAssertTrue(app.buttons["plan.library.0861"].waitForExistence(timeout: 4))
        app.buttons["MY PLAN"].tap()
        capture("Plan")
        app.buttons["CARDS"].tap()
        XCTAssertTrue(app.staticTexts["BINDER"].exists)
        capture("Cards")
        // A tap on a deck card shows it; the corner key swaps it (an empty slot picks straight away).
        if app.buttons["deckSlotSwap0"].exists { app.buttons["deckSlotSwap0"].tap() } else { app.buttons["deckSlot0"].tap() }
        app.buttons["ownedCardUse1"].tap()
        XCTAssertTrue(app.buttons["deckSlot0"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["deckSlot0"].label.contains("Barkbell Alpha"))
        app.buttons["LOG"].tap()
        XCTAssertTrue(app.buttons["Previous month"].exists)
        capture("Log")
        app.buttons["BODY"].tap()
        XCTAssertTrue(app.staticTexts["BEST SQUAT"].exists || app.descendants(matching: .any)
            .containing(NSPredicate(format: "label CONTAINS %@", "BEST SQUAT")).count > 0)
        capture("Body")

        app.buttons["TRAIN"].tap()
        app.buttons["coachSettings"].tap()
        capture("Settings")
        app.buttons["ESPAÑOL"].tap()
        XCTAssertTrue(app.staticTexts["Coach y ajustes"].waitForExistence(timeout: 4))
        app.buttons["Cerrar"].tap()
        app.buttons["CARTAS"].tap()
        XCTAssertTrue(app.staticTexts["ÁLBUM"].exists)
        capture("Cartas")
    }

    @MainActor
    func testDebugGalleryReloadAndReset() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-shell-testing"]
        app.launch()
        app.buttons["onboarding.sampleGym"].tap()
        XCTAssertTrue(app.buttons["coachSettings"].waitForExistence(timeout: 10))
        func openTools() {
            app.buttons["coachSettings"].tap()
            let imprint = app.staticTexts["debugImprint"]
            if !imprint.isHittable { app.swipeUp() }
            imprint.press(forDuration: 1.3)
        }
        openTools()
        app.buttons["COMPONENT GALLERY"].tap()
        XCTAssertTrue(app.buttons["dismissGallery"].waitForExistence(timeout: 5))
        capture("Gallery")
        app.buttons["dismissGallery"].tap()
        // Swapping the sheet content returns directly to settings.
        app.staticTexts["debugImprint"].press(forDuration: 1.3)
        app.buttons["LOAD SAMPLE DATA"].tap()
        app.buttons["Replace data"].tap()
        XCTAssertTrue(app.buttons["coachSettings"].waitForExistence(timeout: 6))
        openTools()
        app.buttons["RESET GYM"].tap()
        app.buttons["Replace data"].tap()
        XCTAssertTrue(app.buttons["onboarding.sampleGym"].waitForExistence(timeout: 6))
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
