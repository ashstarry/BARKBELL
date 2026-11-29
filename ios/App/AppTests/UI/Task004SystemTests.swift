// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

@MainActor final class Task004SystemTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    func sampleGym() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-shell-testing","-training-fresh","-AppleLanguages","(en)","-AppleLocale","en_US"]
        app.launch()
        app.buttons["onboarding.sampleGym"].tap()
        XCTAssertTrue(app.buttons["coachSettings"].waitForExistence(timeout:12))
        return app
    }
    func tools(_ app: XCUIApplication) {
        app.buttons["coachSettings"].tap()
        let imprint = app.staticTexts["debugImprint"]
        if !imprint.isHittable { app.swipeUp() }
        imprint.press(forDuration:1.3)
    }
    func press(_ id: String,_ app: XCUIApplication) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout:8),id)
        for _ in 0..<4 where !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.isHittable,id)
        button.tap()
    }
    func testFiveSecondBanner() {
        let app = sampleGym()
        tools(app)
        press("debug.nudge.send",app)
        let text = app.staticTexts.containing(NSPredicate(format:"label BEGINSWITH %@", "In 5 s:")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout:8),app.debugDescription)
        let coach = String(text.label.dropFirst(8).prefix { $0 != " " })
        XCUIDevice.shared.press(.home)
        let spring = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let banner = spring.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@",coach)).firstMatch
        XCTAssertFalse(coach.isEmpty)
        XCTAssertTrue(banner.waitForExistence(timeout:10))
        print("NUDGE_BANNER \(banner.label)")
        let proof = XCTAttachment(screenshot:XCUIScreen.main.screenshot()); proof.name="TASK004-nudge-banner"; proof.lifetime = .keepAlways; add(proof)
    }

    func testWriteAndInspectHealthRecord() {
        let app = sampleGym()
        tools(app)
        press("debug.finishSample",app)
        press("reward.close",app)
        if !app.buttons["coachSettings"].exists { app.buttons["TRAIN"].tap() }
        tools(app)
        press("debug.health.write",app)
        let allowAccess = app.buttons["Allow Health access"]
        if allowAccess.waitForExistence(timeout:3) {
            allowAccess.tap()
            let health = XCUIApplication(bundleIdentifier:"com.apple.HealthPrivacyService")
            let usage = app.staticTexts.containing(NSPredicate(format:"label CONTAINS %@", "Read sleep and watch heart rate")).firstMatch
            if usage.waitForExistence(timeout:10) || health.state == .runningForeground {
                // The permission view is hosted out of process. The Select All row immediately
                // precedes the read-access explanation on the simulator's Health sheet.
                let all = app.descendants(matching:.any)["UIA.Health.AuthSheet.AllCategoryButton"].firstMatch
                if all.exists && all.isHittable { all.tap() }
                else { app.coordinate(withNormalizedOffset:CGVector(dx:0.48,dy:0.50)).tap() }
                app.swipeUp()
                let confirm = app.buttons["UIA.Health.Allow.Button"].firstMatch
                for _ in 0..<3 where !confirm.isHittable { app.swipeUp() }
                confirm.tap()
                let range = app.navigationBars["HealthUI.HKAuthorizationTimeBoundedView"]
                if range.waitForExistence(timeout:6) {
                    let table = app.tables.firstMatch
                    XCTAssertEqual(table.cells.count,2)
                    table.cells.element(boundBy:1).tap() // Recorded and future data on this test simulator.
                    // The remote footer is outside the table's XCUI button query on iOS 27.
                    // The upper, positive footer action is centered at y=676 in its 802-point sheet.
                    if range.exists { table.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.843)).tap() }
                }
            }
        }
        let alert = app.alerts["System check"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout:12))
        print("HEALTH_WRITE_ALERT \(alert.staticTexts.allElementsBoundByIndex.map(\.label))")
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format:"label BEGINSWITH %@ OR label BEGINSWITH %@", "saved ","skipped: already saved ")).firstMatch.exists,alert.debugDescription)
        alert.buttons["Close"].tap()
        press("debug.health.records",app)
        XCTAssertTrue(alert.waitForExistence(timeout:8))
        print("HEALTH_RECORDS_ALERT \(alert.staticTexts.allElementsBoundByIndex.map(\.label))")
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format:"label CONTAINS %@", "workoutWrite")).firstMatch.exists)
    }
}
