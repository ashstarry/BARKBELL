// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// TASK-026 on the simulator: LOG (and, until b29, BODY) fit one screen on the iPhone 15 Pro (393 × 852, 59 pt status bar) and Pro
/// Max (430 × 932), English and Spanish, default text size — the page chose a density that does not scroll, and its
/// last element is hittable, inside the phone and above the tab bar. Also: the library's search keyboard goes away
/// on a tap outside the field and when the list scrolls. Screenshots go to `ios/build/ui/task026/uitest/`.
@MainActor final class OneScreenFitTests: XCTestCase {
    private static let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build/ui/task026/uitest")

    override func setUpWithError() throws { continueAfterFailure = true }

    private func launch(_ extra: [String], spanish: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-shell-testing", "-training-fresh", "-AppleLanguages", spanish ? "(es)" : "(en)",
                               "-AppleLocale", spanish ? "es_ES" : "en_US",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"] + extra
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

    func testLogAndBodyFitOneScreen() {
        // b29 (docs/02 §5.57, option A): BODY grew a body-numbers strip, a fourth lift and the muscle map, so it scrolls
        // by design (the stage returns to full size); only LOG must still fit one screen.
        let cases = [("log.default", "log.coachLine"), ("log.tall", "log.coachLine")]
        for (device, size) in [("393x852x59", CGSize(width: 393, height: 852)), ("430x932x59", CGSize(width: 430, height: 932))] {
            for spanish in [false, true] {
                for (fixture, last) in cases {
                    let label = "\(fixture) \(device) \(spanish ? "es" : "en")"
                    let app = launch(["-ui-fixture", fixture, "-ui-fixture-device", device], spanish: spanish)
                    let element = find(last, app)
                    XCTAssertTrue(element.waitForExistence(timeout: 20), "no \(last): " + label)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.8))
                    let window = app.windows.firstMatch.frame
                    let s = min(window.width / size.width, window.height / size.height)
                    let phone = CGRect(x: window.minX, y: window.minY, width: size.width * s, height: size.height * s)
                    // The tab bar is 60 pt plus the 34 pt home-indicator strip; the page must end above it.
                    let barTop = phone.maxY - 94 * s
                    XCTAssertTrue(element.isHittable, "last element not hittable without scrolling: " + label)
                    XCTAssertTrue(phone.contains(element.frame), "\(element.frame) outside \(phone): " + label)
                    XCTAssertLessThanOrEqual(element.frame.maxY, barTop - 20 * s, "under the TRAIN key: " + label)
                    XCTAssertEqual(app.scrollViews.count, 0, "the page fell back to scrolling: " + label)
                    shoot("\(fixture)_\(device)_\(spanish ? "es" : "en")")
                    app.terminate()
                }
            }
        }
    }

    func testLibraryKeyboardGoesAwayOutsideTheField() {
        let app = launch(["-ui-fixture", "plan.libraryField", "-ui-fixture-device", "393x852x59"], spanish: false)
        let field = app.textFields["plan.library.search"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        func focused() -> Bool { (field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false }
        if !focused() { field.tap() }
        XCTAssertTrue(focused(), "the magnifier opens the field focused")
        field.typeText("row")
        shoot("library_field_typing")
        // A tap on the paper outside the field (the count sticker is not a button).
        find("plan.library.total", app).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertFalse(focused(), "a tap outside the field puts the keyboard away")
        shoot("library_field_tapped_outside")
        // Back into the field, then scroll the list.
        field.tap()
        XCTAssertTrue(focused())
        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertFalse(focused(), "scrolling the list puts the keyboard away")
        shoot("library_field_scrolled")
    }
}
