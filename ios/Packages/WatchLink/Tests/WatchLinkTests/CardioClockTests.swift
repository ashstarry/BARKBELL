// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

@testable import WatchLink

/// Device report 2026-11-29: during cardio the wrist's clock stood at 0:00 while the phone's ran.
final class CardioClockTests: XCTestCase {
  private func finisher(_ cardio: Cardio) -> WorkoutState {
    var s = fixture(1, rows: 1)
    s.moves[0].rows[0].status = .logged
    s.cardio = cardio
    return s
  }
  private func shown(_ s: WorkoutState, at now: Date) -> Int? {
    guard case .cardio(let cardio, _) = ScreenProjection.main(s, now: now, dimmed: false, teaching: CrownTeaching())
    else { return nil }
    return cardio.elapsed
  }

  /// Running: the wrist counts on from the snapshot by itself, in step with the phone's own count.
  func testRunningCardioCountsOnBetweenSnapshots() {
    // 40 s run before a pause, resumed at `epoch`: the phone shows 40 then, 40 + n later.
    var cardio = Cardio(name: "Incline walk", elapsed: 40, goal: 600)
    cardio.runningSince = epoch.addingTimeInterval(-40)
    let s = finisher(cardio)
    XCTAssertEqual(shown(s, at: epoch), 40)
    XCTAssertEqual(shown(s, at: epoch.addingTimeInterval(1.4)), 41)
    XCTAssertEqual(shown(s, at: epoch.addingTimeInterval(95)), 135)
    // A snapshot written later carries the phone's larger count; it never goes back.
    var later = cardio
    later.elapsed = 136
    XCTAssertEqual(shown(finisher(later), at: epoch.addingTimeInterval(95)), 136)
  }

  /// Paused (or from an older phone that sends no start): the phone's number stands still.
  func testPausedCardioStandsStill() {
    let s = finisher(Cardio(name: "Incline walk", elapsed: 73, goal: 600))
    XCTAssertEqual(shown(s, at: epoch), 73)
    XCTAssertEqual(shown(s, at: epoch.addingTimeInterval(300)), 73)
  }

  /// The new field is optional on the wire: a snapshot without it still decodes, and one with it round-trips.
  func testTheStartTravelsAndIsOptional() throws {
    var cardio = Cardio(name: "Bike", elapsed: 12, goal: 300)
    cardio.runningSince = epoch
    let s = finisher(cardio)
    guard case .snapshot(let back) = try WireCodec.decode(WireCodec.encode(.snapshot(s))) else {
      return XCTFail("no snapshot")
    }
    XCTAssertEqual(back.cardio?.runningSince, epoch)
    struct Old: Codable { var name: String, elapsed: Int, goal: Int }
    let old = try JSONEncoder().encode(Old(name: "Bike", elapsed: 12, goal: 300))
    XCTAssertNil(try JSONDecoder().decode(Cardio.self, from: old).runningSince)
  }
}
