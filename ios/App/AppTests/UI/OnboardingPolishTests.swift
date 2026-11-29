// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// TASK-020 on the simulator: the pact fits one screen (no scrolling: the stamp, the headline and the terms line are
/// all inside the phone's frame and the stamp is hittable without a swipe), the terms line's two sheets, and the
/// tap on the splash picture. Screenshots go to `ios/build/ui/onboarding_polish/uitest/` and the test report.
@MainActor final class OnboardingPolishTests: XCTestCase {
    private static let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("build/ui/onboarding_polish/uitest")

    override func setUpWithError() throws { continueAfterFailure = true }

    private func launch(_ extra: [String], spanish: Bool, size: String = "UICTContentSizeCategoryL") -> XCUIApplication {
        let app = XCUIApplication()
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-shell-testing", "-training-fresh", "-AppleLanguages", spanish ? "(es)" : "(en)",
                               "-AppleLocale", spanish ? "es_ES" : "en_US",
                               "-UIPreferredContentSizeCategoryName", size] + extra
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

    /// Every tier, both languages, the default text size and the two above it, on the real screen (iPhone 18 Pro
    /// Max, 440 × 956) and laid out at the iPhone 15 Pro's 393 × 852 with its 59 pt status bar (the fixture's
    /// device override, scaled to fit). Nothing is swiped: the stamp must be hittable and inside the phone's frame,
    /// with the headline and the terms line also on screen.
    func testPactFitsOneScreen() {
        let sizes = [("default", "UICTContentSizeCategoryL"), ("xl", "UICTContentSizeCategoryXL"), ("xxl", "UICTContentSizeCategoryXXL")]
        for device in ["native", "393x852x59"] {
            for spanish in [false, true] {
                for (sizeName, size) in sizes {
                    var extra = ["-ui-fixture", "onboarding.pact"]
                    if device != "native" { extra += ["-ui-fixture-device", device] }
                    let app = launch(extra, spanish: spanish, size: size)
                    let stamp = find("onboarding.pact.stamp", app)
                    XCTAssertTrue(stamp.waitForExistence(timeout: 20), "no pact: \(device) \(sizeName)")
                    let window = app.windows.firstMatch.frame
                    let phone: CGRect
                    if device == "native" {
                        phone = window
                    } else {
                        let s = min(window.width / 393, window.height / 852)
                        phone = CGRect(x: window.minX, y: window.minY, width: 393 * s, height: 852 * s)
                    }
                    for tier in ["chill", "drill", "savage"] {
                        let label = "\(device) \(spanish ? "es" : "en") \(sizeName) \(tier)"
                        let key = find("onboarding.tier." + tier, app)
                        XCTAssertTrue(key.isHittable, "tier key: " + label)
                        key.tap()
                        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                        XCTAssertTrue(stamp.isHittable, "stamp not hittable without scrolling: " + label)
                        XCTAssertTrue(phone.insetBy(dx: -1, dy: -1).contains(stamp.frame),
                                      "stamp \(stamp.frame) outside \(phone): " + label)
                        let terms = find("onboarding.pact.terms", app)
                        XCTAssertTrue(terms.exists && phone.contains(terms.frame), "terms line \(terms.frame): " + label)
                        let header = find("onboarding.tier.chill", app)
                        XCTAssertGreaterThanOrEqual(header.frame.minY, phone.minY, "header pushed up: " + label)
                        if tier == "savage" || sizeName == "default" {
                            shoot("pact_\(device)_\(spanish ? "es" : "en")_\(sizeName)_mack_\(tier)")
                        }
                    }
                    app.terminate()
                }
            }
        }
    }

    /// The terms line: each name opens its sheet over the pact; closing it returns to the pact.
    func testPactTermsSheets() {
        for spanish in [false, true] {
            let app = launch(["-ui-fixture", "onboarding.pact"], spanish: spanish)
            XCTAssertTrue(find("onboarding.pact.stamp", app).waitForExistence(timeout: 20))
            let lang = spanish ? "es" : "en"
            for (name, id) in [(spanish ? "Términos de uso" : "Terms of Use", "pact.legal.terms"),
                               (spanish ? "Política de privacidad" : "Privacy Policy", "pact.legal.privacy")] {
                let link = app.links[name].firstMatch
                XCTAssertTrue(link.waitForExistence(timeout: 5), "no link \(name): " + app.debugDescription)
                link.tap()
                let close = app.buttons["pact.legal.close"].firstMatch
                XCTAssertTrue(close.waitForExistence(timeout: 5), "no sheet for \(name)")
                XCTAssertTrue(find(id, app).exists, "sheet \(id)")
                RunLoop.current.run(until: Date().addingTimeInterval(0.8))
                shoot("terms_sheet_\(lang)_\(id.split(separator: ".").last!)")
                close.tap()
                XCTAssertTrue(find("onboarding.pact.stamp", app).waitForExistence(timeout: 5), "back to the pact")
                RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            }
            app.terminate()
        }
    }

    /// A tap on the splash picture kicks the door in, like the key. VoiceOver still sees one action (the key):
    /// the picture is not a button.
    func testSplashPictureTap() {
        let app = launch([], spanish: false)
        let enter = find("onboarding.enter", app)
        XCTAssertTrue(enter.waitForExistence(timeout: 30), "no splash")
        shoot("splash_before_tap")
        XCTAssertFalse(app.buttons["onboarding.hero"].exists, "the picture must not be a second button")
        let hero = find("onboarding.hero", app)
        XCTAssertTrue(hero.exists)
        hero.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        XCTAssertTrue(find("onboarding.coach.mack", app).waitForExistence(timeout: 8), "the tap did not open the coach step")
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        shoot("splash_after_tap_coach_step")
        // Leave the saved setup draft on the opening step, as a fresh install has it (other tests launch without
        // `-training-fresh` and expect the splash).
        find("onboarding.back", app).tap()
        XCTAssertTrue(find("onboarding.enter", app).waitForExistence(timeout: 8))
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        app.terminate()
    }
}
