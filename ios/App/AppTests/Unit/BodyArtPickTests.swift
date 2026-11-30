// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import UIKit
import XCTest

@testable import BARKBELL

/// Founder 2026-11-30: a BODY state with several pictures shows one per calendar day — the same all day, a different one
/// the next day, every picture in turn, and nothing stored.
final class BodyArtPickTests: XCTestCase {
    func testOnePictureIsAlwaysTheFirst() {
        for day in -5...40 { XCTAssertEqual(BodyArt.pick(count: 1, day: day), 0) }
    }

    func testNeverTheSamePictureTwoDaysRunning() {
        for count in 2...6 {
            for salt in 0..<12 {
                var previous = BodyArt.pick(count: count, day: -400, salt: salt)
                for day in -399...1_500 {
                    let today = BodyArt.pick(count: count, day: day, salt: salt)
                    XCTAssertTrue((0..<count).contains(today))
                    XCTAssertNotEqual(today, previous, "count \(count) salt \(salt) day \(day)")
                    previous = today
                }
            }
        }
    }

    func testEveryPictureShowsInEachRoundOfDays() {
        for count in 2...6 {
            for start in stride(from: -60, through: 600, by: count) {
                let shown = Set((start..<start + count).map { BodyArt.pick(count: count, day: $0, salt: 3) })
                XCTAssertEqual(shown.count, count, "count \(count) from day \(start)")
            }
        }
    }

    func testTheOrderIsShuffledNotAFixedRotation() {
        let rounds = Set((0..<20).map { round in (0..<4).map { BodyArt.pick(count: 4, day: round * 4 + $0) } })
        XCTAssertGreaterThan(rounds.count, 3)
    }

    func testTheDayChangesAtMidnightOnly() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let morning = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 0, minute: 5)))
        let night = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 23, minute: 55)))
        XCTAssertEqual(BodyArt.day(morning, calendar: calendar), BodyArt.day(night, calendar: calendar))
        // Across the spring clock change (a 23-hour day) the next days still count up by one.
        for step in 1...3 {
            let later = try XCTUnwrap(calendar.date(byAdding: .day, value: step, to: night))
            XCTAssertEqual(BodyArt.day(later, calendar: calendar), BodyArt.day(night, calendar: calendar) + step)
        }
    }

    @MainActor func testEveryStateNamesItsBundledPictures() {
        for mood in BodyModel.Mood.allCases {
            for female in [false, true] {
                let pictures = BodyArt.pictures(mood, female: female)
                XCTAssertEqual(pictures.count, BodyArt.variants(mood) + 1)
                XCTAssertEqual(Set(pictures.map(\.name)).count, pictures.count)
                // Variants carry no board: nothing is lettered on them.
                XCTAssertTrue(pictures.dropFirst().allSatisfy { $0.width == 0 })
                for picture in pictures { XCTAssertNotNil(UIImage(named: picture.name), picture.name) }
                for day in 0..<10 {
                    XCTAssertTrue(pictures.indices.contains(BodyArt.picture(mood, day: day)))
                }
            }
        }
    }
}
