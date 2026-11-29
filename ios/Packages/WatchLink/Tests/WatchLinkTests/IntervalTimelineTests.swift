// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

@testable import WatchLink

final class IntervalTimelineTests: XCTestCase {
  func testEverySecondAgainstIndependentPhaseTable() {
    for count in [0, 1, 10, 30] {
      let tabata = count == 0
      let rounds = tabata ? 8 : count
      let cycle = tabata ? 30 : 60
      let finish = 3 + rounds * cycle
      var boundaries = [PhaseBoundary(0, .prep, 0, rounds)]
      var table = [Int: [TapKind]]()
      for round in 0..<rounds {
        let start = 3 + round * cycle
        for instant in start - 3..<start { table[instant] = [.click] }
        table[start] = [.start]
        boundaries.append(PhaseBoundary(start, .work, round + 1, rounds))
        if tabata {
          boundaries.append(PhaseBoundary(start + 20, .rest, round + 1, rounds))
          table[start + 20] = [.stop]
        }
      }
      table[finish] = [.success]
      boundaries.append(PhaseBoundary(finish, .done, rounds, rounds))
      let plan = IntervalSchedule(id: UUID(), start: epoch, boundaries: boundaries)
      var player = IntervalPlayer()
      for second in 0...finish {
        XCTAssertEqual(
          player.advance(plan, at: epoch.addingTimeInterval(Double(second))), table[second] ?? [],
          "rounds \(rounds), second \(second)")
      }
    }
  }
}
