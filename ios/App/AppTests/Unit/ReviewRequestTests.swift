// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import SwiftData
import XCTest

@testable import BARKBELL

/// Founder 2026-11-29: Apple's rating prompt after a good, properly finished workout, at most once per version.
final class ReviewRequestTests: XCTestCase {
    /// A properly finished first workout with nothing special, never asked before.
    private func facts(_ edit: (inout ReviewRequestFacts) -> Void = { _ in }) -> ReviewRequestFacts {
        var f = ReviewRequestFacts()
        f.finishedWorkouts = 1
        f.finishedProperly = true
        f.appVersion = "1.0.1"
        edit(&f)
        return f
    }

    func testEachGoodMomentAsks() {
        let rows: [(String, ReviewRequestFacts, Bool)] = [
            ("first workout, nothing special", facts(), false),
            ("second workout", facts { $0.finishedWorkouts = 2 }, true),
            ("a later workout", facts { $0.finishedWorkouts = 40 }, true),
            ("first workout with a record", facts { $0.personalRecord = true }, true),
            ("first workout with a foil card", facts { $0.foilPulled = true }, true),
        ]
        for (name, f, asks) in rows { XCTAssertEqual(ReviewRequestRule.shouldRequest(f), asks, name) }
    }

    func testExclusionsBeatEveryGoodMoment() {
        let good: (inout ReviewRequestFacts) -> Void = {
            $0.finishedWorkouts = 5; $0.personalRecord = true; $0.foilPulled = true
        }
        let rows: [(String, (inout ReviewRequestFacts) -> Void)] = [
            ("ended early or abandoned", { $0.finishedProperly = false }),
            ("a Rest Shield day", { $0.shieldDay = true }),
            ("imported history", { $0.imported = true }),
        ]
        XCTAssertTrue(ReviewRequestRule.shouldRequest(facts(good)))
        for (name, exclude) in rows {
            XCTAssertFalse(ReviewRequestRule.shouldRequest(facts { good(&$0); exclude(&$0) }), name)
        }
    }

    func testOncePerVersion() {
        let good: (inout ReviewRequestFacts) -> Void = { $0.finishedWorkouts = 3 }
        XCTAssertFalse(ReviewRequestRule.shouldRequest(facts { good(&$0); $0.lastRequestedVersion = "1.0.1" }))
        XCTAssertTrue(ReviewRequestRule.shouldRequest(facts { good(&$0); $0.lastRequestedVersion = "1.0" }))
    }

    /// The request is taken once and the version remembered; the next version may ask again.
    @MainActor func testTakeRemembersTheVersion() throws {
        let suite = "review.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let container = try BarkbellStore.makeContainer(inMemory: true)
        let id = try finished(in: container, count: 2)

        let prompt = ReviewPrompt(defaults: defaults, version: "1.0.1")
        prompt.resultClosed(workout: id, container: container, shieldDay: false)
        XCTAssertTrue(prompt.pending)
        XCTAssertTrue(prompt.take())
        XCTAssertEqual(defaults.string(forKey: ReviewPrompt.versionKey), "1.0.1")
        XCTAssertFalse(prompt.take(), "taken once")
        prompt.resultClosed(workout: id, container: container, shieldDay: false)
        XCTAssertFalse(prompt.pending, "the same version never asks again")

        let next = ReviewPrompt(defaults: defaults, version: "1.0.2")
        next.resultClosed(workout: id, container: container, shieldDay: true)
        XCTAssertFalse(next.pending, "not on a shield day")
        next.resultClosed(workout: id, container: container, shieldDay: false)
        XCTAssertTrue(next.pending, "a new version may ask")

        // A launch that may not ask (tests, fixtures, admin) never has a request due.
        let off = ReviewPrompt(defaults: defaults, version: "1.0.3", enabled: false)
        off.resultClosed(workout: id, container: container, shieldDay: false)
        XCTAssertFalse(off.pending)
        XCTAssertFalse(off.take())
    }

    /// The store's reading: finished means the whole plan done, imported history never counts.
    @MainActor func testReadCountsOnlyProperlyFinishedTrackedWorkouts() throws {
        let container = try BarkbellStore.makeContainer(inMemory: true)
        let context = container.mainContext
        func add(_ outcome: String) -> UUID {
            let w = WorkoutSession()
            w.outcome = outcome
            w.endedAt = Date()
            context.insert(w)
            return w.id
        }
        let first = add("completed")
        let early = add("abandoned")
        _ = add("imported")
        _ = add("automatic")
        try context.save()
        var f = ReviewPrompt.read(first, in: context)
        XCTAssertEqual(f.finishedWorkouts, 1)
        XCTAssertTrue(f.finishedProperly)
        f = ReviewPrompt.read(early, in: context)
        XCTAssertFalse(f.finishedProperly)
    }

    func testNeverInTestsFixturesOrScreenshots() {
        XCTAssertTrue(ReviewPrompt.allowed(arguments: ["app"], environment: [:]))
        XCTAssertFalse(ReviewPrompt.allowed(arguments: ["app", "-shell-testing"], environment: [:]))
        XCTAssertFalse(ReviewPrompt.allowed(arguments: ["app", "-ui-fixture", "home.default"], environment: [:]))
        XCTAssertFalse(ReviewPrompt.allowed(arguments: ["app"], environment: ["XCTestConfigurationFilePath": "/x"]))
    }

    /// `count` properly finished workouts; returns the last.
    @MainActor private func finished(in container: ModelContainer, count: Int) throws -> UUID {
        var last = UUID()
        for _ in 0..<count {
            let w = WorkoutSession()
            w.outcome = "completed"
            w.endedAt = Date()
            container.mainContext.insert(w)
            last = w.id
        }
        try container.mainContext.save()
        return last
    }
}
