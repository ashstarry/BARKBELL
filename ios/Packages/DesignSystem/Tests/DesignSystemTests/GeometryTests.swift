// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
import SwiftUI
@testable import DesignSystem

final class GeometryTests: XCTestCase {
    func testBalloonTailExtendsOnlyTowardsItsSpeaker() {
        let rect = CGRect(x: 30, y: 50, width: 140, height: 60)
        for tail in BBBalloonTail.allCases {
            let path = BalloonOutline(tail: tail, radius: 16).path(in: rect)
            var expected = rect
            switch tail {
            case .bottomLeading, .bottomTrailing: expected.size.height += 12
            case .topLeading, .topTrailing: expected.origin.y -= 12; expected.size.height += 12
            case .leading: expected.origin.x -= 12; expected.size.width += 12
            case .trailing: expected.size.width += 12
            case .none: break
            }
            XCTAssertEqual(path.boundingRect, expected, "\(tail)")
            XCTAssertTrue(path.contains(CGPoint(x: rect.midX, y: rect.midY)))
        }
        let left = BalloonOutline(tail: .bottomLeading, radius: 16).path(in: rect)
        let right = BalloonOutline(tail: .bottomTrailing, radius: 16).path(in: rect)
        let leftTail = CGPoint(x: rect.minX + 20, y: rect.maxY + 6)
        XCTAssertTrue(left.contains(leftTail))
        XCTAssertFalse(right.contains(leftTail))
    }

    func testBurstScalesAndTranslatesWithoutCuttingOffItsCenter() {
        let rect = CGRect(x: 18, y: 22, width: 120, height: 50)
        let burst = BBBurstShape().path(in: rect)
        XCTAssertEqual(burst.boundingRect, rect)
        XCTAssertFalse(burst.contains(CGPoint(x: rect.minX, y: rect.minY)))
        XCTAssertTrue(burst.contains(CGPoint(x: rect.midX, y: rect.midY)))
    }

    func testFoilKeepsItsDiagonalWithClampedOrMissingSensorData() {
        let invalid = FoilTilt(x: .nan, y: .infinity)
        XCTAssertEqual(invalid, FoilTilt())
        let tilt = FoilTilt(x: 10, y: -8)
        XCTAssertEqual(tilt.start.x, 0.55, accuracy: 0.001)
        XCTAssertEqual(tilt.end.y, 0.5, accuracy: 0.001)
        XCTAssertGreaterThan(tilt.end.x, tilt.start.x)
        XCTAssertNotEqual(tilt.start, FoilTilt().start)
    }

    func testDirectorCanReplayPlacementWithSeedAndReachEveryEntryEdge() {
        struct Generator: RandomNumberGenerator {
            var seed: UInt64 = 123
            mutating func next() -> UInt64 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return seed
            }
        }
        var first = Generator(), second = Generator()
        let composition = (0..<100).map { _ in BBInterruptPlacement.random(using: &first) }
        XCTAssertEqual(composition, (0..<100).map { _ in BBInterruptPlacement.random(using: &second) })
        XCTAssertEqual(Set(composition.map(\.edge)), Set(BBInterruptPlacement.Edge.allCases))
        XCTAssertTrue(composition.allSatisfy { (2...6).contains(abs($0.angle)) })
        XCTAssertTrue(composition.contains { $0.angle < 0 })
        XCTAssertTrue(composition.contains { $0.angle > 0 })
    }

    func testPrototypePaletteAndPrintDimensions() {
        let environment = EnvironmentValues()
        let samples: [(Color, Int)] = [
            (BBColor.ink, 0x09090B), (BBColor.lime, 0xB8FF00), (BBColor.paper, 0xF3EBD3),
            (BBColor.red, 0xFF2424), (BBColor.yellow, 0xFFD400), (BBColor.dim, 0x9A9BA8)
        ]
        for (color, rgb) in samples {
            let actual = color.resolve(in: environment)
            XCTAssertEqual(actual.red, Float((rgb >> 16) & 255) / 255, accuracy: 0.001)
            XCTAssertEqual(actual.green, Float((rgb >> 8) & 255) / 255, accuracy: 0.001)
            XCTAssertEqual(actual.blue, Float(rgb & 255) / 255, accuracy: 0.001)
            XCTAssertEqual(actual.opacity, 1)
        }
        XCTAssertEqual(BBMetric.Shadow.action, CGSize(width: 0, height: 6))
        XCTAssertEqual(BBMetric.Radius.panel, 16)
        XCTAssertEqual(BBMetric.Tilt.chip.degrees, -2, accuracy: 0.0001)
    }

    func testTrainOccupiesMiddleOfApprovedNavigationOrder() {
        XCTAssertEqual(BBTab.allCases.map(\.rawValue), ["plan", "cards", "train", "log", "body"])
    }
}
