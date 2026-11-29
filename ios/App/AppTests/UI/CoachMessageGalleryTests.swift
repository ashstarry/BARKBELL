// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

/// TASK-014 Part A: the coach's texts as SpringBoard really draws them — on the lock screen, then pressed open with
/// their quick replies — from the DEBUG `-coach-message` fixture (the real messenger, the delivered lines, silent).
/// Runs only with `TEST_RUNNER_COACH_SHOTS=1`; `TEST_RUNNER_COACH_SHOTS_DIR` receives the PNGs,
/// `TEST_RUNNER_COACH_SHOTS_SET` picks the set (`full` default, `quick`).
@MainActor
final class CoachMessageGalleryTests: XCTestCase {
    private let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    func testShots() throws {
        try XCTSkipUnless(env["COACH_SHOTS"] == "1", "Gallery runs only on request")
        var runs: [(kind: String, coach: String, tier: String, lang: String)] = []
        switch env["COACH_SHOTS_SET"] ?? "full" {
        case "quick":
            runs = [("early", "mack", "drill", "en")]
        default:
            for kind in ["early", "late", "last"] { runs.append((kind, "mack", "drill", "en")) }
            for kind in ["early", "late", "last"] { runs.append((kind, "vera", "savage", "es")) }
            runs.append(("late", "roxie", "chill", "en"))
            runs.append(("forgotten", "rocco", "drill", "en"))
            runs.append(("restOver", "roxie", "drill", "es"))
        }
        for run in runs {
            let app = XCUIApplication()
            if app.state != .notRunning { app.terminate() }
            app.launchArguments = ["-shell-testing", "-training-fresh", "-coach-message", run.kind,
                                   "-coach-message-coach", run.coach, "-coach-message-tier", run.tier,
                                   "-coach-message-lang", run.lang, "-coach-message-delay", "16", "-coach-message-again", "14",
                                   "-AppleLanguages", "(\(run.lang))"]
            app.launch()
            allowAlert()
            let name = "\(run.lang)_\(run.coach)_\(run.tier)_\(run.kind)"
            // Lock, wake to the lock screen, and wait for the text.
            XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
            wait(1.2)
            XCUIDevice.shared.press(.home)
            // The text is due 16 s after launch, so it arrives on the locked screen (earlier ones go to the history).
            let cell = message(from: run.coach)
            let until = Date().addingTimeInterval(40)
            while !(cell.exists && cell.isHittable) && Date() < until { wait(0.5) }
            XCTAssertTrue(cell.exists && cell.isHittable, "No text from \(run.coach) on the lock screen")
            wait(1.2)
            print("COACH_MESSAGE_CELL \(name) label=\(cell.label) id=\(cell.identifier)")
            save(name + "_lock")
            // The same text again as a banner on the home screen, pulled open: the message with its quick replies.
            // (XCUITest's long press does not open a lock-screen notification on the simulator; pulling a banner down
            // shows the same expanded view.)
            XCUIDevice.shared.press(.home)
            wait(1)
            XCUIDevice.shared.press(.home)
            let banner = spring.descendants(matching: .any).matching(NSPredicate(
                format: "identifier == %@ AND label CONTAINS[c] %@", "NotificationShortLookView", run.coach.capitalized)).firstMatch
            XCTAssertTrue(banner.waitForExistence(timeout: 30), "No banner from \(run.coach)")
            let start = banner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 260)))
            wait(1.8)
            if ProcessInfo.processInfo.environment["COACH_SHOTS_TREE"] == "1" { print("COACH_MESSAGE_TREE\n\(spring.debugDescription)") }
            let replies = spring.buttons.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
            print("COACH_MESSAGE_REPLIES \(name) \(replies)")
            save(name + "_expanded")
            // Close it without choosing a reply.
            spring.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
            wait(0.8)
            XCUIDevice.shared.press(.home)
            wait(1)
        }
    }

    /// The notification cell: SpringBoard labels it "BARKBELL, <time>, <coach>, <line>" (an empty placeholder cell
    /// with the same identifier sits above it).
    private func message(from coach: String) -> XCUIElement {
        spring.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS[c] %@", "ListCell",
                                            coach.capitalized)).firstMatch
    }

    private func allowAlert() {
        let alert = spring.alerts.firstMatch
        if alert.waitForExistence(timeout: 4) {
            for label in ["Allow", "Permitir"] where alert.buttons[label].exists {
                alert.buttons[label].tap(); break
            }
        }
    }
    private func wait(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
    private func save(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let item = XCTAttachment(screenshot: shot)
        item.name = name
        item.lifetime = .keepAlways
        add(item)
        if let dir = env["COACH_SHOTS_DIR"] {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }
}
