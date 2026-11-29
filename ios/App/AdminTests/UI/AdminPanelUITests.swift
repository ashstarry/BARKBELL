// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// TASK-019: the admin build's panel on the simulator (scheme BARKBELL-Admin, configuration Admin — Release-optimised,
/// no DEBUG). Open it from the gear tab, load the demo gym, jump the clock two days and see the home streak change,
/// grant a pack and open it, open three screens from the browser. Screenshots go to ios/build/ui/admin/.
final class AdminPanelUITests: XCTestCase {
    private static let shots = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build/ui/admin")

    override func setUp() { continueAfterFailure = false }

    @MainActor private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? FileManager.default.createDirectory(at: Self.shots, withIntermediateDirectories: true)
        try? png.write(to: Self.shots.appendingPathComponent(name + ".png"))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func openPanel(_ app: XCUIApplication) {
        let gear = app.descendants(matching: .any)["admin.gear"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 20), "the gear tab is on screen")
        gear.tap()
        XCTAssertTrue(app.descendants(matching: .any)["admin.panel"].firstMatch.waitForExistence(timeout: 6))
    }

    @MainActor private func search(_ text: String, field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        if let value = field.value as? String, !value.isEmpty, !value.hasPrefix("Search") {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        field.typeText(text)
    }

    /// Filter the panel to one row and press it.
    @MainActor private func press(_ id: String, search text: String, in app: XCUIApplication) {
        search(text, field: app.searchFields.firstMatch)
        let row = app.buttons["admin." + id].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), id)
        row.tap()
    }

    /// While the search field is active the bar shows its Cancel key instead of the panel's own keys.
    @MainActor private func endSearch(_ app: XCUIApplication) {
        let cancel = app.navigationBars.buttons["Cancel"].firstMatch
        if cancel.exists && cancel.isHittable { cancel.tap() }
    }

    @MainActor private func closePanel(_ app: XCUIApplication) {
        endSearch(app)
        let close = app.buttons["admin.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
    }

    @MainActor private func message(_ app: XCUIApplication) -> String {
        let text = app.staticTexts["admin.message"].firstMatch
        _ = text.waitForExistence(timeout: 5)
        return text.label
    }

    @MainActor func testPanelClockPackAndScreens() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        // A gym to work on: the demo gym (through the panel, with its confirmation), on real time.
        openPanel(app)
        press("clock.real", search: "real time", in: app)
        press("history.demo", search: "demo", in: app)
        let replace = app.buttons["Load the demo gym"].firstMatch
        XCTAssertTrue(replace.waitForExistence(timeout: 5))
        replace.tap()
        XCTAssertTrue(message(app).contains("Demo gym loaded"), message(app))
        closePanel(app)

        // The clock: two days on, the home streak changes.
        let streak = app.descendants(matching: .any)["home.streak"].firstMatch
        XCTAssertTrue(streak.waitForExistence(timeout: 10), "the demo gym has a streak")
        let before = streak.label
        shot("01_home_before_jump")
        openPanel(app)
        shot("02_panel_top")
        press("clock.day", search: "+1 day", in: app)
        press("clock.day", search: "+1 day", in: app)
        XCTAssertTrue(message(app).contains("+2 d"), message(app))
        shot("03_panel_clock_jumped")
        closePanel(app)
        XCTAssertTrue(app.descendants(matching: .any)["admin.clockBanner"].firstMatch.waitForExistence(timeout: 5))
        let changed = NSPredicate { _, _ in !streak.exists || streak.label != before }
        expectation(for: changed, evaluatedWith: nil)
        waitForExpectations(timeout: 10)
        shot("04_home_after_jump")

        // A granted pack, opened.
        openPanel(app)
        press("cards.pack.gold", search: "gold pack", in: app)
        XCTAssertTrue(message(app).contains("gold pack is waiting"), message(app))
        press("cards.open", search: "waiting packs", in: app)
        let shelf = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reward.shelf.pack.")).firstMatch
        if shelf.waitForExistence(timeout: 8) { shelf.tap() }
        let flip = app.buttons["reward.pack.flip"].firstMatch
        XCTAssertTrue(flip.waitForExistence(timeout: 10), "the pack opens")
        flip.tap()
        XCTAssertTrue(app.descendants(matching: .any)["reward.pack.revealed"].firstMatch.waitForExistence(timeout: 8))
        shot("05_pack_opened")
        let close = app.buttons["reward.close"].firstMatch
        if close.waitForExistence(timeout: 3) { close.tap() }

        // Three screens from the browser, then back to real time.
        openPanel(app)
        search("screens", field: app.searchFields.firstMatch)
        app.buttons["admin.screens"].firstMatch.tap()
        for (index, name) in ["home.default", "cards.reveal.legendary", "body.default"].enumerated() {
            search(name, field: app.searchFields["Search screens"].firstMatch)
            let row = app.buttons["admin.screen." + name].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), name)
            row.tap()
            let fixture = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@", "fixture.")).firstMatch
            XCTAssertTrue(fixture.waitForExistence(timeout: 10), name)
            sleep(1)
            shot(String(format: "%02d_screen_%@", 6 + index, name))
            app.buttons["admin.fixture.close"].firstMatch.tap()
        }
        endSearch(app)
        app.navigationBars.buttons.firstMatch.tap()
        press("clock.real", search: "real time", in: app)
        XCTAssertTrue(message(app).contains("real time"), message(app))
        closePanel(app)
    }

    /// Screenshots of every panel section (for review), the Info page and a coach moment.
    @MainActor func testPanelSectionsScreenshots() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        openPanel(app)
        let list = app.collectionViews.firstMatch
        for page in 1...10 {
            shot(String(format: "20_panel_page_%02d", page))
            list.swipeUp(velocity: .slow)
        }
        let info = app.buttons["admin.info"].firstMatch
        XCTAssertTrue(info.waitForExistence(timeout: 5))
        info.tap()
        XCTAssertTrue(app.descendants(matching: .any)["admin.info.list"].firstMatch.waitForExistence(timeout: 8))
        sleep(2)
        shot("30_info")
        endSearch(app)
        app.navigationBars.buttons.firstMatch.tap()
        search("scenario", field: app.searchFields.firstMatch)
        app.buttons["admin.coach.scenarios"].firstMatch.tap()
        sleep(1)
        shot("31_coach_scenarios")
        let full = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH %@", ".Full screen")).firstMatch
        if full.waitForExistence(timeout: 5) {
            full.tap()
            sleep(2)
            shot("32_coach_full_screen")
            app.buttons["admin.moment.close"].firstMatch.tap()
        }
    }
}
