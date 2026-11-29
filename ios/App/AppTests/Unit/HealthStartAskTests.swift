// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
@testable import BARKBELL

/// docs/02 §5.55: the first START asks for Apple Health once, and only where the answer can matter.
final class HealthStartAskTests: XCTestCase {
    func testAsksOnceOnAFreshStartWhereTheLockedVoiceCanExist() {
        XCTAssertTrue(HealthStartAsk.due(.init()))
        // Never over a running workout, on an older system, without Health, once iOS has an answer, twice, or in tests.
        XCTAssertFalse(HealthStartAsk.due(.init(fresh: false)))
        XCTAssertFalse(HealthStartAsk.due(.init(systemSupports: false)))
        XCTAssertFalse(HealthStartAsk.due(.init(healthAvailable: false)))
        XCTAssertFalse(HealthStartAsk.due(.init(undetermined: false)))
        XCTAssertFalse(HealthStartAsk.due(.init(asked: true)))
        XCTAssertFalse(HealthStartAsk.due(.init(inert: true)))
    }

    @MainActor func testTheTestHostNeverAsks() {
        XCTAssertFalse(HealthStartAsk.due(HealthStartAsk.facts(fresh: true)))
    }
}
