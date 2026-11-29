// SPDX-License-Identifier: AGPL-3.0-only
import UIKit
import XCTest

/// TASK-016: logging from the locked phone. The workout Live Activity's keys run in the suspended app (App Intents)
/// and the app shows the same workout when it is opened again. Every wait is on a state, never on a margin.
@MainActor
final class LockLoggerTests: XCTestCase {
    private let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// Start a workout, lock, LOG on the activity → the rest clock appears there; +15; GO; LOG again; unlock → the
    /// app shows two sets logged and is resting.
    func testLogFromLockScreen() throws {
        continueAfterFailure = false
        let app = try startWorkout()
        lockAndWake()
        keep("1-working")
        try tapKey("lock.log", label: "Log ")
        XCTAssertTrue(key("lock.go", label: "Start the next set").waitForExistence(timeout: 15), "No rest clock after LOG")
        keep("2-resting")
        try tapKey("lock.rest.more", label: "15 seconds more rest")
        try tapKey("lock.go", label: "Start the next set")
        XCTAssertTrue(key("lock.log", label: "Log ").waitForExistence(timeout: 15), "No LOG key after GO")
        keep("3-working-again")
        try tapKey("lock.log", label: "Log ")
        XCTAssertTrue(key("lock.go", label: "Start the next set").waitForExistence(timeout: 15))
        keep("4-resting-again")
        unlock(app)
        XCTAssertTrue(app.buttons["logger.rest.next"].waitForExistence(timeout: 10), "The app is not resting")
        let summary = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "2 sets done")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5), "The app does not show two sets logged")
        keep("5-app")
    }

    /// LOG then UNDO on the lock screen: the activity is back on the same set, and the app shows nothing logged.
    func testUndoFromLockScreen() throws {
        continueAfterFailure = false
        let app = try startWorkout()
        lockAndWake()
        try tapKey("lock.log", label: "Log ")
        let undo = key("lock.undo", label: "Undo ")
        XCTAssertTrue(undo.waitForExistence(timeout: 15), "No UNDO while resting")
        keep("undo-1-resting")
        try tapKey("lock.undo", label: "Undo ")
        XCTAssertTrue(key("lock.log", label: "Log ").waitForExistence(timeout: 15), "No LOG key after UNDO")
        XCTAssertFalse(key("lock.go", label: "Start the next set").exists)
        keep("undo-2-working")
        unlock(app)
        XCTAssertTrue(app.buttons["logger.nextSet"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["logger.rest.next"].exists, "The app still rests after the undo")
        let none = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "0 sets done")).firstMatch
        XCTAssertTrue(none.waitForExistence(timeout: 5), "The app still shows a logged set")
    }

    // MARK: Journey

    private func startWorkout() throws -> XCUIApplication {
        let app = XCUIApplication()
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-shell-testing", "-training-fresh", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        press("onboarding.enter", app)
        press("onboarding.coach.next", app)
        press("onboarding.tier.drill", app)
        let stamp = app.descendants(matching: .any)["onboarding.pact.stamp"].firstMatch
        XCTAssertTrue(stamp.waitForExistence(timeout: 8))
        if !stamp.isHittable { app.swipeUp() }
        stamp.press(forDuration: 2.8)
        allowAlert()
        press("onboarding.skip", app)
        press("onboarding.skip.next", app)
        press("onboarding.week.finish", app)
        press("reward.close", app)
        press("home.start", app)
        XCTAssertTrue(app.buttons["logger.nextSet"].firstMatch.waitForExistence(timeout: 10))
        return app
    }

    private func lockAndWake() {
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        wait(1.2)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(spring.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(key("lock.log", label: "Log ").waitForExistence(timeout: 15), "No workout activity on the lock screen")
    }

    private func unlock(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        wait(1)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    }

    // MARK: Helpers

    /// A key of the activity in SpringBoard, by identifier or (on systems that do not pass identifiers) label.
    private func key(_ id: String, label: String) -> XCUIElement {
        spring.buttons.matching(NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@", id, label)).firstMatch
    }
    private func tapKey(_ id: String, label: String) throws {
        let element = key(id, label: label)
        XCTAssertTrue(element.waitForExistence(timeout: 15), id)
        let tree = XCTAttachment(string: spring.debugDescription)
        tree.name = "tree-before-" + id
        tree.lifetime = .keepAlways
        add(tree)
        print("LOCKKEY \(id) frame=\(element.frame) hittable=\(element.isHittable)")
        element.tap()
    }
    private func press(_ id: String, _ app: XCUIApplication) {
        let element = app.buttons[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 8), id)
        if !element.isHittable { app.swipeUp() }
        element.tap()
    }
    private func allowAlert() {
        let alert = spring.alerts.firstMatch
        if alert.waitForExistence(timeout: 2) {
            for label in ["Allow", "Permitir", "允许", "允許"] where alert.buttons[label].exists {
                alert.buttons[label].tap(); break
            }
        }
    }
    private func wait(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
    private func keep(_ name: String) {
        let item = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        item.name = name
        item.lifetime = .keepAlways
        add(item)
    }
}

/// Screenshots of every state of the activity on the real lock screen and island, from the DEBUG fixture
/// (`-lock-fixture`). Runs only with `TEST_RUNNER_LOCK_SHOTS=1`; `TEST_RUNNER_LOCK_SHOTS_DIR` receives the PNGs,
/// `TEST_RUNNER_LOCK_SHOTS_TAG` names the run (e.g. the text size), `TEST_RUNNER_LOCK_SHOTS_SET` picks the set.
@MainActor
final class LockLoggerGalleryTests: XCTestCase {
    private let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    func testShots() throws {
        try XCTSkipUnless(env["LOCK_SHOTS"] == "1", "Gallery runs only on request")
        let tag = env["LOCK_SHOTS_TAG"] ?? "default"
        let all = ["working", "warmup", "timed", "longest", "resting", "nextLift", "over", "complete", "done", "cardioReady", "cardioRunning"]
        var runs: [(String, String, String, String)] = []
        switch env["LOCK_SHOTS_SET"] ?? "full" {
        case "large":
            for s in ["working", "resting", "complete", "done", "longest"] { runs.append((s, "mack", "en", "drill")); runs.append((s, "vera", "es", "chill")) }
        case "quick":
            runs = [("working", "mack", "en", "drill"), ("resting", "mack", "en", "drill"), ("done", "mack", "en", "drill")]
        case "flip":
            runs = [("overSoon", "mack", "en", "drill"), ("overSoon", "vera", "es", "chill")]
        case "task027":
            // TASK-027: the clock's ladder, the paused workout, and the system switch from lime to white.
            for s in ["resting", "liftSoon", "lifting", "runningLate", "late", "paused"] {
                runs.append((s, "mack", "en", "drill")); runs.append((s, "vera", "es", "chill"))
            }
        case "task030":
            // TASK-030: the first set's clock beside LOG (counting down, past zero, the system switch to "+"), paused.
            for s in ["first", "firstSoon", "firstOver", "paused"] {
                runs.append((s, "mack", "en", "drill")); runs.append((s, "vera", "es", "chill"))
            }
        default:
            for s in all { runs.append((s, "mack", "en", "drill")) }
            for s in all { runs.append((s, "vera", "es", "chill")) }
            runs.append(("over", "mack", "en", "chill"))
            runs.append(("over", "roxie", "en", "savage"))
            runs.append(("over", "vera", "es", "savage"))
            runs.append(("resting", "rocco", "en", "drill"))
        }
        for (state, coach, lang, tier) in runs {
            let app = XCUIApplication()
            if app.state != .notRunning { app.terminate() }
            app.launchArguments = ["-shell-testing", "-lock-fixture", state, "-lock-coach", coach, "-lock-lang", lang,
                                   "-lock-tier", tier, "-AppleLanguages", "(\(lang))"]
            app.launch()
            // The fixture asks for the activity once the app's first screen is up; wait for that screen, not a margin.
            _ = app.buttons["onboarding.enter"].waitForExistence(timeout: 40)
            wait(2)
            let name = "\(tag)_\(lang)_\(coach)_\(tier)_\(state)"
            // Island: compact over the home screen, then expanded.
            XCUIDevice.shared.press(.home)
            wait(1.5)
            save("\(name)_island_compact")
            spring.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).press(forDuration: 0.9)
            wait(0.9)
            save("\(name)_island_expanded")
            spring.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).tap()
            wait(0.5)
            // Lock screen.
            XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
            wait(1.2)
            XCUIDevice.shared.press(.home)
            wait(1.6)
            save("\(name)_lock")
            if state == "overSoon" || state == "liftSoon" || state == "firstSoon" {
                wait(10)
                save("\(name)_lock_after_deadline")
            }
            XCUIDevice.shared.press(.home)
            wait(1)
        }
    }

    private func wait(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
    private func save(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        if let dir = env["LOCK_SHOTS_DIR"] {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        let item = XCTAttachment(screenshot: shot)
        item.name = name
        item.lifetime = .keepAlways
        add(item)
    }
}
