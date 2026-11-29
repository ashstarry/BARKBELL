// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

final class ProbeSurfaceTests: XCTestCase {
  @MainActor func testOwnedRestNotification() throws {
    let app = XCUIApplication()
    app.launchArguments = ["--notif-settings"]
    app.launch()
    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    if settings.wait(for: .runningForeground, timeout: 5) {
      print("PROBE_NOTIFICATION_SETTINGS", settings.debugDescription)
      let allow = settings.switches.matching(
        NSPredicate(
          format: "label IN %@ OR identifier == %@", ["Allow Notifications", "允许通知"],
          "ALLOW_NOTIFICATIONS_ID")
      ).firstMatch
      if allow.exists && (allow.value as? String) == "0" { allow.tap() }
    }
    app.terminate()
    app.launchArguments = ["--rest-surfaces", "--watch-owns-rest"]
    app.launch()
    let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let allow = system.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "允许"]))
      .firstMatch
    if allow.waitForExistence(timeout: 8) { allow.tap() }
    let result = app.staticTexts["probe-result"]
    XCTAssertTrue(
      NSPredicate(format: "label == %@", "notice cancelled").evaluate(with: result)
        || XCTWaiter.wait(
          for: [
            XCTNSPredicateExpectation(
              predicate: NSPredicate(format: "label == %@", "notice cancelled"), object: result)
          ], timeout: 8) == .completed
    )
  }
  @MainActor func testPhoneAloneFinishes() {
    let app = XCUIApplication()
    app.launchArguments = ["--g4-reset"]
    app.launch()
    app.buttons["Start today's workout"].tap()
    XCTAssertEqual(app.staticTexts["probe-result"].label, "running")
    app.buttons["Finish workout"].tap()
    XCTAssertTrue(app.staticTexts["probe-result"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["probe-result"].label, "finish")
  }
  @MainActor func testPhoneHealthAuthorization() {
    let app = XCUIApplication()
    app.launchArguments = ["--authorize"]
    app.launch()
    let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    for surface in [app, spring] {
      let all = surface.buttons["UIA.Health.AuthSheet.AllCategoryButton"]
      if all.waitForExistence(timeout: 4) { all.tap() }
      let allow = surface.buttons["UIA.Health.Allow.Button"]
      if allow.exists { allow.tap() }
      let period = surface.cells.matching(
        NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "过去30天", "Past 30 Days")
      ).firstMatch
      if period.exists && period.isHittable { period.tap() }
      if allow.exists && allow.isHittable { allow.tap() }
      print("PHONE_AUTH", surface.debugDescription)
    }
  }
}
