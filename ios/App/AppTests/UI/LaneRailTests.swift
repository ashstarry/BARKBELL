// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// TASK-028 A1 / A5 on the simulator (iPhone 15 Pro size, 393 × 852): the home lane's chevron key pages the lane so the
/// first hidden tile becomes the first one, and goes at the lane's end; the library's pull tab shows while the list
/// scrolls and slides away after it stops. Screenshots go to `ios/build/ui/task028/uitest/`.
@MainActor final class LaneRailTests: XCTestCase {
    private static let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build/ui/task028/uitest")

    override func setUpWithError() throws { continueAfterFailure = true }

    private func launch(_ fixture: String, spanish: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-shell-testing", "-training-fresh", "-AppleLanguages", spanish ? "(es)" : "(en)",
                               "-AppleLocale", spanish ? "es_ES" : "en_US",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL",
                               "-ui-fixture", fixture, "-ui-fixture-device", "393x852x59"]
        app.launch()
        return app
    }

    private func find(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func shoot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let item = XCTAttachment(screenshot: shot)
        item.name = name; item.lifetime = .keepAlways
        add(item)
        let file = Self.out.appendingPathComponent(name + ".png")
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: file)
    }

    private func pause(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    func testHomeLaneKeyPagesToTheFirstHiddenTile() {
        let app = launch("home.six")
        let first = app.buttons["home.exercise.3593"], fourth = app.buttons["home.exercise.0840"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        pause(1.5)
        shoot("lane_rest")
        let start = first.frame, cut = fourth.frame
        let lane = find("home.lane", app).frame
        XCTAssertGreaterThan(cut.maxX, lane.maxX, "the fourth tile is cut at the lane's right end")
        // The key: centred on the lane's right margin line, on the pictures' middle (the tiles' pictures are square).
        let key = CGPoint(x: lane.maxX, y: start.minY + start.width / 2)
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: key.x - window.frame.minX, dy: key.y - window.frame.minY)).tap()
        pause(1.0)
        shoot("lane_paged")
        // Six tiles: one page reaches the lane's end (the key is gone there; see the screenshot).
        XCTAssertLessThanOrEqual(first.frame.maxX, start.minX + 1, "the first tile scrolled out")
        XCTAssertLessThan(fourth.frame.minX, cut.minX - start.width, "the cut tile moved to the front")
        XCTAssertLessThanOrEqual(fourth.frame.maxX, lane.maxX + 1, "and shows whole")
        // Swiping back still works.
        find("home.lane", app).swipeRight()
        pause(1.0)
        XCTAssertEqual(first.frame.minX, start.minX, accuracy: 2, "swiping back returns to the start")
        shoot("lane_back")
    }

    func testLibraryPullTabShowsWhileScrollingAndRetracts() {
        let app = launch("plan.library")
        XCTAssertTrue(find("plan.library.total", app).waitForExistence(timeout: 20))
        pause(1.0)
        shoot("rail_rest")
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.8))
        start.press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.3)),
                    withVelocity: .slow, thenHoldForDuration: 0.6)
        shoot("rail_scrolling")
        pause(2.0)
        shoot("rail_retracted")
    }
}
