// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

final class AuthorizationTests: XCTestCase {
  @MainActor func testHealthSheet() throws { try check(first: false) }
  @MainActor func testFirstHealthAccess() throws { try check(first: true) }
  @MainActor private func check(first: Bool) throws {
    let app = XCUIApplication()
    app.launchArguments = ["--authorize"]
    app.launch()
    let spring = XCUIApplication(bundleIdentifier: "com.apple.Carousel")
    let review = spring.buttons["UIA.Health.WatchAuthSheet.ReviewButton"]
    if review.waitForExistence(timeout: 8) { review.tap() }
    for _ in 0..<24 where spring.alerts.firstMatch.exists {
      print("AUTH_STAGE", spring.alerts.firstMatch.debugDescription)
      let scope = spring.cells.matching(
        NSPredicate(format: "label IN %@", ["过去30天及后续数据", "Past 30 Days and Future Data"])
      ).firstMatch
      if scope.exists && scope.isHittable { scope.tap() }
      let enable = spring.buttons.matching(
        NSPredicate(
          format: "identifier CONTAINS[c] 'TurnOnAll' OR label IN %@",
          ["全部打开", "全部开启", "Turn On All", "允许全部", "全部允许"])
      ).firstMatch
      if enable.exists && enable.isHittable { enable.tap() }
      for toggle in spring.switches.allElementsBoundByIndex
      where toggle.isHittable && (toggle.value as? String) == "0" { toggle.tap() }
      let proceed = spring.descendants(matching: .any).matching(
        NSPredicate(
          format: "label IN %@",
          [
            "允许", "完成", "下一步", "继续", "存储", "好", "全部数据", "所有历史数据", "Allow", "Done", "Next",
            "Continue", "Save", "All available data",
          ])
      ).firstMatch
      if proceed.exists && proceed.isHittable { proceed.tap() } else { spring.swipeUp() }
    }
    print("AUTH_END", spring.debugDescription)
    app.terminate()
    app.launchArguments = ["--inspect-health"]
    app.launch()
    let query = app.descendants(matching: .any)
    if first {
      XCTAssertTrue(
        query["transition-notAsked-granted"].waitForExistence(timeout: 12), app.debugDescription)
    } else {
      let granted = query.matching(
        NSPredicate(
          format: "identifier BEGINSWITH 'transition-' AND identifier ENDSWITH '-granted'")
      ).firstMatch
      XCTAssertTrue(granted.waitForExistence(timeout: 12), app.debugDescription)
    }
  }
}
