// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import XCTest

final class WeeklyTierTests: XCTestCase {
  func testLadderV2Thresholds() {
    XCTAssertEqual(
      WeeklyTier.allCases.map(\.threshold), [0, 60_000, 300_000, 750_000, 1_500_000, 5_000_000])
    let cases: [(Double, WeeklyTier)] = [
      (59_999, .bronze), (60_000, .silver), (299_999, .silver), (300_000, .gold),
      (749_999, .gold), (750_000, .platinum), (1_499_999, .platinum), (1_500_000, .diamond),
      (4_999_999, .diamond), (5_000_000, .legend),
    ]
    for (points, rank) in cases { XCTAssertEqual(WeeklyTier.current(points: points), rank) }
  }
}
