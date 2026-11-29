// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData

/// One earned pack in settlement order. Cards are frozen at reveal time.
struct WorkoutPackDrop: Identifiable {
  let id: UUID
  let type: PackType
  let reason: PackReason?
  let cardCount: Int
  let opened: Bool
  /// Nil until opened, or when an old imported pack has no recoverable reveal receipt.
  let cards: [CardRevealItem]?
}

extension CardStore {
  /// Read-only LOG query. Joins to the earning workout even if the pack was opened on another date.
  func workoutDrops(for workoutID: UUID) throws -> [WorkoutPackDrop] {
    let context = ModelContext(container)
    let packs = try context.fetch(
      FetchDescriptor<CardPack>(predicate: #Predicate { $0.workoutID == workoutID }))
    guard !packs.isEmpty else { return [] }
    let ids = packs.map(\.id)
    let receipts = try context.fetch(
      FetchDescriptor<CardPackReceipt>(predicate: #Predicate { ids.contains($0.id) }))
    var byID: [UUID: CardPackReceipt] = [:]
    for receipt in receipts {
      guard byID.updateValue(receipt, forKey: receipt.id) == nil else {
        throw CardStoreError.invalidState
      }
    }
    let decoder = JSONDecoder()
    return try CardInventoryTransaction.inAwardOrder(packs, receipts: byID).map { pack in
      guard let type = PackType(rawValue: pack.kind) else { throw CardStoreError.invalidState }
      let cards = try byID[pack.id]?.opened.map {
        try decoder.decode([CardRevealItem].self, from: $0)
      }
      let n: Int
      if let cards {
        n = cards.count
      } else if let sealed = byID[pack.id]?.sealed, !sealed.isEmpty {
        n = try decoder.decode([CardCopy].self, from: sealed).count
      } else {
        // Imported rows from before sealed receipts were always three-card packs.
        n = 3
      }
      return WorkoutPackDrop(
        id: pack.id, type: type, reason: PackReason(rawValue: pack.source),
        cardCount: n, opened: cards != nil || pack.state == "opened", cards: cards)
    }
  }
}
