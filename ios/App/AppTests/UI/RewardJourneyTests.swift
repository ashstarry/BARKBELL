// SPDX-License-Identifier: AGPL-3.0-only
import XCTest

final class RewardJourneyTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor func testEnglishRewardJourney() throws { try playRewards(spanish: false) }
    @MainActor func testSpanishRewardJourney() throws { try playRewards(spanish: true) }

    @MainActor func testIndividualPackKeepsOtherPacksOnTheShelf() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-shell-testing"]
        app.launch()
        try tap(app.buttons["onboarding.sampleGym"], in: app)
        try tap(app.buttons["CARDS"], in: app)
        let previousShelf = app.buttons["waitingPacks"].label
        XCTAssertTrue(previousShelf.contains("1"))
        try tap(app.buttons["TRAIN"], in: app)
        try tap(app.buttons["coachSettings"], in: app)
        let imprint = app.staticTexts["debugImprint"]
        try reveal(imprint, in: app)
        imprint.press(forDuration: 1.3)
        try tap(app.buttons["debug.finishSample"], in: app)
        try tap(app.buttons["reward.workout.next"], in: app)
        try tap(app.buttons["reward.payout.next"], in: app)
        let all = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reward.loot.pack."))
        XCTAssertTrue(all.firstMatch.waitForExistence(timeout: 8))
        let awarded = all.count
        let gold = all.matching(NSPredicate(format: "label CONTAINS[c] %@", "Gold pack")).firstMatch
        try reveal(gold, in: app)
        let firstCard = gold.label.components(separatedBy: ", ").dropFirst().joined(separator: ", ")
        XCTAssertFalse(firstCard.isEmpty)
        try tap(gold, in: app)
        try tap(app.buttons["reward.pack.flip"], in: app)
        let front = app.descendants(matching: .any)["reward.pack.revealed"].firstMatch
        XCTAssertTrue(front.waitForExistence(timeout: 5))
        XCTAssertTrue(front.label.contains(firstCard))
        try tap(app.buttons["reward.close"], in: app)
        try tap(app.buttons["CARDS"], in: app)
        try tap(app.buttons["waitingPacks"], in: app)
        let unopened = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reward.shelf.pack."))
        XCTAssertTrue(unopened.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(unopened.count, awarded, "One demo pack plus all award packs except the one already opened")
        capture("12_packs_waiting", false)
    }

    @MainActor private func playRewards(spanish: Bool) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-shell-testing"]
        app.launch()
        try tap(app.buttons["onboarding.sampleGym"], in: app)
        try tap(app.buttons["coachSettings"], in: app)
        if spanish {
            try tap(app.buttons["ESPAÑOL"], in: app)
            XCTAssertTrue(app.staticTexts["Coach y ajustes"].waitForExistence(timeout: 8))
        }
        let imprint = app.staticTexts["debugImprint"]
        try reveal(imprint, in: app)
        imprint.press(forDuration: 1.3)
        try tap(app.buttons["debug.finishSample"], in: app)
        let a = app.buttons["reward.workout.next"]
        try reveal(a, in: app)
        XCTAssertTrue(app.buttons["reward.progression.accept"].waitForExistence(timeout: 5))
        capture("12A_workout", spanish)
        try tap(a, in: app)
        let b = app.buttons["reward.payout.next"]
        try reveal(b, in: app)
        capture("12B_payout", spanish)
        try tap(b, in: app)
        let all = app.buttons["reward.loot.openAll"]
        try reveal(all, in: app)
        let lootPacks = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reward.loot.pack."))
        let packCount = lootPacks.count
        XCTAssertGreaterThan(packCount, 0)
        // Each wrapper tells VoiceOver how many cards it holds ("3 cards" / "3 cartas"); the pack screens must flip
        // exactly that many. The sample finishes the whole plan, so its workout pack is full: three cards a pack.
        let advertised = (0..<packCount).map { Self.cards(in: lootPacks.element(boundBy: $0)) }
        XCTAssertEqual(advertised, Array(repeating: 3, count: packCount))
        let firstSeal = app.buttons["reward.loot.pack.0"].label.components(separatedBy: ", ").dropFirst().joined(separator: ", ")
        XCTAssertFalse(firstSeal.isEmpty)
        capture("12C_reward", spanish)
        try tap(all, in: app)

        var flips = 0, opened = 0, promotions = 0
        let flip = app.buttons["reward.pack.flip"], next = app.buttons["reward.pack.next"]
        let promote = app.buttons["reward.star.equip"], resume = app.buttons["reward.star.continue"]
        let done = app.buttons["reward.done"]
        for _ in 0..<(packCount * 12 + 8) {
            if done.exists { break }
            if flip.exists {
                if flips == 0 {
                    XCTAssertTrue(app.descendants(matching: .any)["reward.pack.torn"].firstMatch.waitForExistence(timeout: 4))
                    capture("12_rrrip", spanish)
                }
                try tap(flip, in: app)
                flips += 1
                if flips == 1 {
                    let front = app.descendants(matching: .any)["reward.pack.revealed"].firstMatch
                    XCTAssertTrue(front.waitForExistence(timeout: 4))
                    XCTAssertTrue(front.label.contains(firstSeal), "Show the precise card from the seal")
                    capture("12_first_card", spanish)
                }
            } else if next.exists {
                try tap(next, in: app)
                opened += 1
            } else if resume.exists {
                promotions += 1
                if promotions == 1 {
                    XCTAssertTrue(app.descendants(matching: .any)["reward.star.hero"].firstMatch.waitForExistence(timeout: 4))
                    capture("13B_starup", spanish)
                    if promote.isEnabled {
                        try tap(promote, in: app)
                        try reveal(app.buttons["reward.star.slot.0"], in: app)
                        capture("13B_equip", spanish)
                        try tap(app.buttons["reward.star.slot.0"], in: app)
                    }
                }
                try tap(resume, in: app)
            } else {
                XCTFail("No action in reward sequence after \(flips) flips.\n\(app.debugDescription)")
            }
        }
        XCTAssertEqual(opened, packCount)
        XCTAssertEqual(flips, advertised.reduce(0, +))
        XCTAssertGreaterThan(promotions, 0)
        try tap(done, in: app)
        XCTAssertTrue(app.staticTexts[spanish ? "ÁLBUM" : "BINDER"].waitForExistence(timeout: 8))
        capture("13A_cards", spanish)
        try tap(app.buttons["allCards"], in: app)
        try reveal(app.buttons["binderCard001"], in: app)
        capture("13A_full_binder", spanish)
        try tap(app.buttons["binderCard001"], in: app)
        try reveal(app.buttons["wishCard001"], in: app)
        capture("13A_card_detail", spanish)
    }

    /// The card count a loot or shelf wrapper announces in its accessibility value ("2 cards", "1 carta").
    @MainActor static func cards(in pack: XCUIElement) -> Int {
        let value = pack.value as? String ?? ""
        return Int(value.split(whereSeparator: { !$0.isNumber }).first ?? "") ?? 0
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication,
                                   file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "Missing \(element)", file: file, line: line)
        for _ in 0..<4 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, "Not hittable: \(element)", file: file, line: line)
    }

    @MainActor private func tap(_ element: XCUIElement, in app: XCUIApplication,
                                file: StaticString = #filePath, line: UInt = #line) throws {
        try reveal(element, in: app, file: file, line: line)
        element.tap()
    }

    @MainActor private func capture(_ stem: String, _ spanish: Bool) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = stem + (spanish ? "_es" : "")
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
