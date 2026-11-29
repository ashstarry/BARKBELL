// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import SwiftData
import XCTest

@testable import BARKBELL

@MainActor final class LegacyPacksTests: XCTestCase {
  func testLegacyActiveBankShowsOneWorkoutPackBeforeAnotherSet() throws {
    var runtime = TrainingRuntime()
    runtime.banked = [.quarter, .record, .sixtyPercent, .complete]
    let restored = try JSONDecoder().decode(TrainingRuntime.self, from: JSONEncoder().encode(runtime))
    XCTAssertEqual(restored.currentPackReasons, [.workout, .record])
  }

  func testPartialAwardCountIsStableFromShelfThroughLog() throws {
    let db = try BarkbellStore.makeContainer(inMemory: true)
    let ctx = ModelContext(db)
    ctx.insert(UserProfile())
    try ctx.save()
    let store = try CardStore(container: db, seed: 99)
    for (fraction, outcome, n) in [(0.25, "unwell", 1), (0.70, "abandoned", 2)] {
      let s = WorkoutSession()
      s.startedAt = Date(timeIntervalSince1970: 1_795_622_400)
      s.endedAt = s.startedAt.addingTimeInterval(900)
      s.completionFraction = fraction
      s.outcome = outcome
      ctx.insert(s)
      let ex = ExerciseEntry()
      ex.exerciseID = "0025"
      ex.workout = s
      ctx.insert(ex)
      for i in 0..<6 {
        let row = SetEntry()
        row.position = i
        row.exercise = ex
        row.reps = 8
        row.completedAt = s.startedAt.addingTimeInterval(Double(i + 1) * 90)
        ctx.insert(row)
      }
      try ctx.save()
      let result = try store.settle(workoutID: s.id)
      let pack = try XCTUnwrap(result.packs.first { $0.reason == .workout })
      XCTAssertEqual(pack.cardCount, n)
      let reopened = try CardStore(container: db)
      XCTAssertEqual(reopened.waitingPacks.first { $0.id == pack.id }?.cardCount, n)
      let reveal = try reopened.open(packID: pack.id)
      XCTAssertEqual(reveal.cards.count, n)
      XCTAssertEqual(reveal.cards.first?.copy, pack.firstCard)
      let drop = try XCTUnwrap(reopened.workoutDrops(for: s.id).first { $0.id == pack.id })
      XCTAssertEqual(drop.cardCount, n)
      XCTAssertEqual(drop.cards?.map(\.copy), reveal.cards.map(\.copy))
    }
  }
  func testThreePersistedProgressPacksKeepTheirSizeAndIdentity() throws {
    let legacy = try JSONDecoder().decode(
      Pack.self, from: Data(#"{"type":"standard","related":[]}"#.utf8))
    XCTAssertEqual(legacy.cardCount, 3)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let workout = UUID()
    let ids = try autoreleasepool { () throws -> [UUID] in
      let db = try BarkbellStore.makeContainer(directory: dir)
      let s = try CardStore(container: db, seed: 2)
      return try s.transaction { tx in
        try [PackReason.quarter, .sixtyPercent, .complete].enumerated().map { i, reason in
          let seal = tx.opener.seal(legacy, using: &tx.journal.rng)
          return try tx.enqueue(
            seal, pack: legacy, reason: reason.rawValue, workoutID: workout,
            date: Date(timeIntervalSince1970: 1000), index: i)
        }
      }
    }
    let store = try CardStore(container: BarkbellStore.makeContainer(directory: dir))
    XCTAssertEqual(try store.workoutDrops(for: workout).map(\.id), ids)
    for id in ids { XCTAssertEqual(try store.open(packID: id).cards.count, 3) }
    let rows = try store.workoutDrops(for: workout)
    XCTAssertEqual(rows.map(\.reason), [.quarter, .sixtyPercent, .complete])
    XCTAssertEqual(rows.map(\.cardCount), [3, 3, 3])
  }
}
