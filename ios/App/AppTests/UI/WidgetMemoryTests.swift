// SPDX-License-Identifier: AGPL-3.0-only
import Darwin
import XCTest

/// Device report 2026-11-28: iOS killed the widget extension (`BarkbellWidgets`) for going over its memory limit
/// (JetsamEvent `per-process-limit`, 1920 pages of 16 KB: about 30 MB on an iPhone 15 Pro) while it drew the
/// workout's Live Activity: first the card's keys seemed dead (the card kept its last picture), later the card never
/// appeared. The simulator has no such limit, so nothing else in the suite notices.
///
/// These tests put the heaviest states on the real lock screen and in the island, then read the extension process's
/// highest physical footprint from the kernel (`ri_lifetime_max_phys_footprint`, the figure jetsam checks). The
/// simulator's figure is not the phone's: an extension that draws nothing already sits near 15 MB here. It moves with
/// what our views cost, though: before the fix the same states peaked at 65–80 MB here and were killed on the phone;
/// the working card (about 27–30 MB here) was drawn on the phone. After the fix a fresh process peaks at 22–26 MB per
/// state here, and one long-lived process that has drawn several states and the island reaches about 31 MB. The
/// budget sits above that and far below the 60–75 MB the extension reached before the fix.
@MainActor
final class WidgetMemoryTests: XCTestCase {
    private let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// The simulator's peak (MB) the long-lived extension process may not reach.
    static let budget: Double = 34

    /// The heaviest fixture states (the first set's clock, the rest's full ladder of looks, red, paused, done), in
    /// both languages, on the lock screen and in the island.
    func testFixtureStatesStayUnderBudget() throws {
        continueAfterFailure = true
        var measured = 0
        for (state, lang, tier) in [("first", "en", "drill"), ("resting", "en", "drill"), ("late", "en", "savage"),
                                    ("paused", "en", "drill"), ("resting", "es", "chill"), ("first", "es", "drill"),
                                    ("done", "es", "drill")] {
            show(state, lang: lang, tier: tier)
            // The first state shown after an install may come before the extension has started: not a failure, as
            // long as most states were measured (the peak only grows).
            if check("\(state) \(lang)", required: false) { measured += 1 }
        }
        XCTAssertGreaterThanOrEqual(measured, 5, "The extension's memory could be read for \(measured) states only")
    }

    /// Updates, not single states: a real workout on the lock screen, LOG → resting, +15, GO → lifting, LOG → resting,
    /// then paused in the app and RESUME on the lock screen.
    func testUpdateSequenceStaysUnderBudget() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-shell-testing", "-training-fresh", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        for id in ["onboarding.enter", "onboarding.coach.next", "onboarding.tier.drill"] { press(id, app) }
        let stamp = app.descendants(matching: .any)["onboarding.pact.stamp"].firstMatch
        XCTAssertTrue(stamp.waitForExistence(timeout: 8))
        if !stamp.isHittable { app.swipeUp() }
        stamp.press(forDuration: 2.8)
        let alert = spring.alerts.firstMatch
        if alert.waitForExistence(timeout: 2), alert.buttons["Allow"].exists { alert.buttons["Allow"].tap() }
        for id in ["onboarding.skip", "onboarding.skip.next", "onboarding.week.finish", "reward.close", "home.start"] {
            press(id, app)
        }
        XCTAssertTrue(app.buttons["logger.nextSet"].firstMatch.waitForExistence(timeout: 10))
        lock()
        XCTAssertTrue(key("lock.log", "Log ").waitForExistence(timeout: 15), "No workout card on the lock screen")
        check("1 first set")
        tap("lock.log", "Log ", then: ("lock.go", "Start the next set"))
        check("2 LOG → resting")
        tap("lock.rest.more", "15 seconds more rest", then: nil)
        check("3 +15")
        tap("lock.go", "Start the next set", then: ("lock.log", "Log "))
        check("4 GO → lifting")
        tap("lock.log", "Log ", then: ("lock.go", "Start the next set"))
        check("5 LOG → resting")
        XCUIDevice.shared.press(.home)
        wait(1)
        app.activate()
        press("logger.pause", app)
        wait(1)
        lock()
        check("6 paused")
        tap("lock.resume", "Resume", then: nil)
        check("7 RESUME")
    }

    // MARK: Steps

    private func show(_ state: String, lang: String, tier: String) {
        let app = XCUIApplication()
        if app.state != .notRunning { app.terminate() }
        app.launchArguments = ["-shell-testing", "-lock-fixture", state, "-lock-coach", "rocco", "-lock-lang", lang,
                               "-lock-tier", tier, "-AppleLanguages", "(\(lang))"]
        app.launch()
        _ = app.buttons["onboarding.enter"].waitForExistence(timeout: 40)
        wait(2)
        lock()
        // The island: compact over the home screen, then expanded.
        XCUIDevice.shared.press(.home)
        wait(1)
        app.terminate()
        wait(2.5)
        spring.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).press(forDuration: 0.9)
        wait(2)
        spring.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).tap()
        wait(0.5)
    }

    private func lock() {
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        wait(1.2)
        XCUIDevice.shared.press(.home)
        wait(4)
    }

    @discardableResult private func check(_ step: String, required: Bool = true) -> Bool {
        var pid = Self.extensionPID()
        for _ in 0..<10 where pid == nil {
            wait(1)
            pid = Self.extensionPID()
        }
        guard let pid, let peak = Self.peakFootprint(pid) else {
            print("WIDGETMEM \(step): no extension process to read")
            if required { XCTFail("No BarkbellWidgets process of this simulator to read (\(step))") }
            return false
        }
        let mb = peak / 1_048_576
        print("WIDGETMEM \(step): peak \(String(format: "%.1f", mb)) MB")
        XCTAssertLessThan(mb, Self.budget, "The widget extension peaked at \(String(format: "%.1f", mb)) MB (\(step)); "
                          + "the phone kills it at about 30 MB")
        return true
    }

    private func key(_ id: String, _ label: String) -> XCUIElement {
        spring.buttons.matching(NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@", id, label)).firstMatch
    }

    private func tap(_ id: String, _ label: String, then next: (String, String)?) {
        let element = key(id, label)
        XCTAssertTrue(element.waitForExistence(timeout: 15), id)
        element.tap()
        if let next { XCTAssertTrue(key(next.0, next.1).waitForExistence(timeout: 15), "\(next.0) after \(id)") }
        wait(4)
    }

    private func press(_ id: String, _ app: XCUIApplication) {
        let element = app.buttons[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 8), id)
        if !element.isHittable { app.swipeUp() }
        element.tap()
    }

    private func wait(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    // MARK: The kernel's numbers

    @_silgen_name("proc_listallpids") private nonisolated static func listPIDs(_ buffer: UnsafeMutableRawPointer?, _ size: Int32) -> Int32
    @_silgen_name("proc_pidpath") private nonisolated static func pidPath(_ pid: Int32, _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> Int32
    @_silgen_name("proc_pid_rusage") private nonisolated static func rusage(_ pid: Int32, _ flavor: Int32, _ buffer: UnsafeMutableRawPointer) -> Int32

    /// The extension process of this simulator (simulated processes are host processes, and other simulators may run
    /// the same extension, so the executable's path must lie in this device's folder). The newest one if several.
    static func extensionPID() -> Int32? {
        let device = ProcessInfo.processInfo.environment["SIMULATOR_UDID"] ?? ""
        var pids = [Int32](repeating: 0, count: 8192)
        let n = pids.withUnsafeMutableBytes { listPIDs($0.baseAddress, Int32($0.count)) }
        guard n > 0 else { return nil }
        var path = [CChar](repeating: 0, count: 4096)
        var found: [Int32] = []
        for pid in pids.prefix(Int(n)) where pid > 0 {
            let len = path.withUnsafeMutableBytes { pidPath(pid, $0.baseAddress!, UInt32($0.count)) }
            guard len > 0 else { continue }
            let text = String(cString: path)
            if text.hasSuffix("/BarkbellWidgets.appex/BarkbellWidgets"), device.isEmpty || text.contains(device) {
                found.append(pid)
            }
        }
        // The extension may run as two processes (one only answers timelines); the one that drew is the heavier.
        return found.max { (peakFootprint($0) ?? 0) < (peakFootprint($1) ?? 0) }
    }

    /// The highest footprint the process has reached, in bytes: its memory rises while it encodes the card and falls
    /// back after, and the phone kills it at the top.
    static func peakFootprint(_ pid: Int32) -> Double? {
        var info = rusage_info_v4()
        let result = withUnsafeMutableBytes(of: &info) { rusage(pid, RUSAGE_INFO_V4, $0.baseAddress!) }
        return result == 0 ? Double(info.ri_lifetime_max_phys_footprint) : nil
    }
}
