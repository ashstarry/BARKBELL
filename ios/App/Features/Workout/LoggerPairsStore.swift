// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import SwiftData

/// b34: two small reads of the live workout the logger needs and `TrainingSessionView` does not carry.
extension TrainingStore {
  /// The reset (seconds) between the members of the superset `entryID` belongs to (0: no rest between them).
  func pairGap(entryID: UUID) -> Int {
    let ctx = ModelContext(container)
    guard let s = try? running(ctx) else { return 0 }
    let entries = ordered(s)
    guard let index = entries.firstIndex(where: { $0.id == entryID }),
          let unit = supersetUnits(entries).first(where: { $0.contains(index) }), unit.count > 1 else { return 0 }
    return unit.map { entries[$0].supersetGapSeconds }.max() ?? 0
  }

  /// The live workout's length in minutes when the quick builder made it (its name says "20-minute workout" /
  /// "Sesión de 20 min" and it follows no plan day), nil otherwise.
  func quickMinutes() -> Int? {
    let ctx = ModelContext(container)
    guard let s = try? running(ctx), s.routineID == nil else { return nil }
    let digits = s.name.filter(\.isNumber)
    return digits.isEmpty ? nil : Int(digits)
  }
}
