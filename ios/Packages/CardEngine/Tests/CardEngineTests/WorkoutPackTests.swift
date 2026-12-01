// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

@testable import CardEngine

final class WorkoutPackTests: XCTestCase {
  private enum End { case finished, abandoned, unwell, automatic, invalid, third }
  private struct Row {
    let f: Double, end: End, record: Bool, extra: Bool, upgrade: Bool, counts: [Int]
    init(
      _ f: Double, _ end: End = .finished, record: Bool = false, extra: Bool = false,
      upgrade: Bool = false, counts: [Int]
    ) {
      self.f = f
      self.end = end
      self.record = record
      self.extra = extra
      self.upgrade = upgrade
      self.counts = counts
    }
  }
  func testAllEighteenSettlementRows() throws {
    let rows: [Row] = [
      .init(1, counts: [3]), .init(0.79, counts: [2]), .init(0.60, counts: [2]),
      .init(0.59, .abandoned, counts: [1]),
      .init(0.59, .unwell, counts: [1]), .init(0.20, .unwell, counts: [1]),
      .init(0.19, .unwell, counts: []),
      .init(0.30, .automatic, counts: [1]), .init(0.10, .automatic, counts: []),
      .init(1, record: true, counts: [3, 3]),
      .init(1, extra: true, counts: [3, 3]), .init(1, upgrade: true, counts: [3]),
      .init(0.70, upgrade: true, counts: [2]),
      .init(1, record: true, extra: true, upgrade: true, counts: [3, 3, 3]),
      .init(0.70, record: true, counts: [2, 3]),
      .init(0.59, .abandoned, record: true, extra: true, counts: [1, 3, 3]),
      .init(1, .invalid, counts: []), .init(1, .third, record: true, counts: []),
    ]
    let catalog = try CardCatalog()
    let opener = PackOpener(catalog: catalog)
    for (index, row) in rows.enumerated() {
      var w = session(row.end == .invalid ? 5 : 6)
      w.completionFraction = row.f
      w.unwellExit = row.end == .unwell
      w.sets[0].personalRecord = row.record
      let score = ScoreBreakdown(
        workout: w, base: 100, flat: 0, add: 0, times: 1, contributions: [], activeTraits: [],
        extraPackChance: row.extra ? 1 : 0, upgradeOnePack: row.upgrade)
      var ledger = RewardLedger()
      var rng = Seeded(42)
      if row.end == .third {
        for _ in 0..<2 { _ = ledger.settle(id: UUID(), score: score, exit: .finished, using: &rng) }
      }
      let exit: WorkoutExit =
        row.end == .automatic
        ? .automatic : row.end == .abandoned || row.end == .unwell ? .abandoned : .finished
      let drops = ledger.settle(id: UUID(), score: score, exit: exit, using: &rng).filter {
        $0.reason != .tier && $0.reason != .attendance
      }
      let expected: [PackType] =
        row.counts.isEmpty
        ? []
        : [row.upgrade ? .advanced : .standard] + (row.record ? [.gold] : [])
          + (row.extra ? [.standard] : [])
      XCTAssertEqual(drops.map(\.pack.type), expected, "row \(index+1)")
      XCTAssertEqual(drops.map(\.pack.cardCount), row.counts, "row \(index+1)")
      if [11, 12].contains(index) {
        let pack = try XCTUnwrap(drops.first?.pack)
        for seed in 1...500 {
          var roll = Seeded(UInt64(seed))
          let kept = opener.seal(pack, using: &roll)
          var control = Seeded(UInt64(seed))
          let original = opener.seal(Pack(.advanced, related: pack.related), using: &control)
          var expected = Array(original.prefix(pack.cardCount))
          if expected.allSatisfy({ catalog[$0.id]!.rarity == .common }) {
            expected[expected.count - 1] = try XCTUnwrap(
              original.dropFirst(pack.cardCount).first { catalog[$0.id]!.rarity != .common })
          }
          XCTAssertEqual(kept, expected)
          XCTAssertEqual(roll.next(), control.next())
          XCTAssertEqual(kept.count, pack.cardCount)
          XCTAssertTrue(kept.contains { catalog[$0.id]!.rarity != .common })
        }
      }
    }
  }
  func testIneligibleEndDoesNotSpendADailySlot() throws {
    let empty = try Deck(ids: [], collection: CardCollection(), catalog: CardCatalog())
    let id = UUID()
    var ledger = RewardLedger()
    var rng = Seeded(9)
    var w = session(6)
    w.completionFraction = 1
    _ = ledger.recordProgress(id: id, score: ScoreEngine.score(w, deck: empty))
    w.sets.removeLast()
    w.unwellExit = true
    XCTAssertTrue(
      ledger.settle(id: id, score: ScoreEngine.score(w, deck: empty), exit: .abandoned, using: &rng)
        .isEmpty)
    w = session(6)
    w.completionFraction = 1
    for _ in 0..<2 {
      XCTAssertTrue(
        ledger.settle(
          id: UUID(), score: ScoreEngine.score(w, deck: empty), exit: .finished, using: &rng
        ).contains { $0.reason == .workout })
    }
  }

  func testWishWaitsForOneCardPack() throws {
    let cat = try CardCatalog()
    let opener = PackOpener(catalog: cat)
    var binder = try CardCollection(
      holdings: [:], wishID: "001", misses: 50, starterGranted: false, catalog: cat)
    let seal = [CardCopy(id: "041", foil: true)]
    XCTAssertEqual(try opener.openSealed(seal, type: .standard, collection: &binder), seal)
    XCTAssertEqual(binder.misses, 51)
    var rng = Seeded(1)
    XCTAssertTrue(
      opener.open(Pack(.standard), collection: &binder, using: &rng).contains { $0.id == "001" })
    XCTAssertEqual(binder.misses, 0)
  }
  func testWishTakesSlotTwoOfTwoCardPack() throws {
    let cat = try CardCatalog()
    let opener = PackOpener(catalog: cat)
    var binder = try CardCollection(
      holdings: [:], wishID: "001", misses: 50, starterGranted: false, catalog: cat)
    let seal = [CardCopy(id: "041"), CardCopy(id: "024", foil: true)]
    XCTAssertEqual(
      try opener.openSealed(seal, type: .standard, collection: &binder),
      [seal[0], CardCopy(id: "001", foil: true)])
    XCTAssertEqual(binder.misses, 0)
    binder = try CardCollection(
      holdings: [:], wishID: "042", misses: 6, starterGranted: false, catalog: cat)
    XCTAssertEqual(try opener.openSealed(seal, type: .advanced, collection: &binder), seal)
    XCTAssertEqual(binder.misses, 7)
  }
}
