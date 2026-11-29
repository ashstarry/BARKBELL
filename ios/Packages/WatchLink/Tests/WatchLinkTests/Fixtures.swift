// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import WatchLink

let epoch = Date(timeIntervalSince1970: 1_780_000_000)
struct Seed {
  var bits: UInt64
  mutating func take(_ n: Int) -> Int {
    bits = bits &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return Int((bits >> 32) % UInt64(n))
  }
}
func fixture(_ count: Int = 4, rows: Int = 4) -> WorkoutState {
  let moves = (0..<count).map { e in
    Move(
      id: e, name: "Barbell exercise \(e)", unit: .kg, amountUnit: .reps,
      loads: [55, 57.5, 60, 62.5],
      rows: (0..<rows).map { SetRow(id: e * 100 + $0, weight: 60, amount: 8) })
  }
  return WorkoutState(session: UUID(), name: "Leg day", coach: .roxie, started: epoch, moves: moves)
}
func cmd(_ state: WorkoutState, _ seq: Int, _ a: Action, row: Int?, device: UUID) -> Command {
  Command(
    device: device, sequence: UInt64(seq), session: state.session, revision: state.revision,
    row: row, action: a)
}
