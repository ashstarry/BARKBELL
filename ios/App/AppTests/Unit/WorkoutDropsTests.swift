// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

@MainActor final class WorkoutDropsTests: XCTestCase {
  private let day = Date(timeIntervalSince1970: 1_795_622_400)
  private func gym(directory: URL? = nil) throws -> CardStore {
    let db = try BarkbellStore.makeContainer(inMemory: directory == nil, directory: directory)
    let context = ModelContext(db)
    if try context.fetchCount(FetchDescriptor<UserProfile>()) == 0 {
      context.insert(UserProfile())
      try context.save()
    }
    return try CardStore(container: db, seed: 501, now: { self.day })
  }
  private func check(_ drop: WorkoutPackDrop, _ reveal: CardPackReveal) throws {
    let cards = try XCTUnwrap(drop.cards)
    XCTAssertTrue(drop.opened)
    XCTAssertEqual(drop.id, reveal.pack.id)
    XCTAssertEqual(cards.map(\.copy), reveal.cards.map(\.copy))
    XCTAssertEqual(cards.map(\.star), reveal.cards.map(\.star))
  }
  func testWorkoutAndRecordOpenInAwardOrder() throws {
    let s = try gym()
    let id = try s.makeSampleWorkout()
    let initial = try s.workoutDrops(for: id)
    XCTAssertEqual(initial.map(\.reason), [.workout, .record])
    XCTAssertEqual(initial.map(\.type), [.standard, .gold])
    let first = try s.open(packID: initial[1].id)
    let halfway = try s.workoutDrops(for:id)
    XCTAssertFalse(halfway[0].opened); XCTAssertNil(halfway[0].cards)
    XCTAssertEqual(halfway.map(\.cardCount),[3,3])
    let second = try s.open(packID: initial[0].id)
    // Later acquisitions must not rewrite the star that LOG displays for an earlier reveal.
    let number = try XCTUnwrap(Int(second.cards[0].copy.id))
    let context = ModelContext(s.container)
    let ownership = try XCTUnwrap(
      context.fetch(
        FetchDescriptor<CardOwnership>(predicate: #Predicate { $0.cardNumber == number })
      ).first)
    ownership.copies = 6
    try context.save()
    try s.refresh()
    XCTAssertEqual(s.collection.progress(second.cards[0].copy.id).star, .three)
    XCTAssertNotEqual(second.cards[0].star, .three)
    let after = try s.workoutDrops(for: id)
    XCTAssertEqual(after.map(\.id), initial.map(\.id))
    try check(after[0], second)
    try check(after[1], first)
    XCTAssertEqual(after.count,2)
  }
  func testLaterRevealKeepsOriginalWorkout() throws {
    let s = try gym()
    let id = try s.makeSampleWorkout()
    let pack = try XCTUnwrap(s.workoutDrops(for: id).last)
    let later = try CardStore(
      container: s.container, seed: 818, now: { self.day.addingTimeInterval(2 * 86400) })
    let other = try later.makeSampleWorkout()
    let reveal = try later.open(packID: pack.id)
    try check(XCTUnwrap(later.workoutDrops(for: id).last), reveal)
    XCTAssertFalse(try later.workoutDrops(for: other).contains { $0.id == pack.id })
  }
  func testStarterGiftHasNoWorkout() throws {
    let s = try gym()
    let starter = try s.grantStarterGift()
    let id = try s.makeSampleWorkout()
    _ = try s.open(packID: XCTUnwrap(starter.first).id)
    XCTAssertTrue(starter.allSatisfy { $0.workoutID == nil })
    XCTAssertTrue(Set(try s.workoutDrops(for: id).map(\.id)).isDisjoint(with: starter.map(\.id)))
  }
  func testNoDropsForIneligibleWorkout() throws {
    let s = try gym()
    let context = ModelContext(s.container)
    let session = WorkoutSession()
    session.startedAt = day
    session.endedAt = day.addingTimeInterval(60)
    session.outcome = "completed"
    context.insert(session)
    try context.save()
    XCTAssertTrue(try s.settle(workoutID: session.id).packs.isEmpty)
    XCTAssertTrue(try s.workoutDrops(for: session.id).isEmpty)
  }
  func testDiskReopenPreservesReveal() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let (id, reveal) = try autoreleasepool { () -> (UUID, CardPackReveal) in
      let s = try gym(directory: folder)
      let id = try s.makeSampleWorkout()
      let pack = try XCTUnwrap(s.workoutDrops(for: id).first)
      return (id, try s.open(packID: pack.id))
    }
    let s = try gym(directory: folder)
    let rows = try s.workoutDrops(for: id)
    XCTAssertEqual(rows.count, 2)
    try check(XCTUnwrap(rows.first), reveal)
    XCTAssertTrue(rows.dropFirst().allSatisfy { $0.cards == nil })
  }
}
