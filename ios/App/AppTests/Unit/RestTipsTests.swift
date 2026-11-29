// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import XCTest

@testable import BARKBELL

/// TASK-036: which rest tip is due, the lifetime and 7-day rules, the skips, and giving way to the coach.
final class RestTipsTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 786_000_000)
    private let day: TimeInterval = 86_400

    /// A moment that lets a tip through: 30 s into a 90 s rest of a later workout, nothing else going on.
    private var ready: RestTipMoment {
        var m = RestTipMoment()
        m.resting = true
        m.onScreen = true
        m.elapsed = 30
        m.remaining = 60
        m.rest = 3
        return m
    }

    func testTheMomentGivesWayToTheCoachAndToCareDays() {
        XCTAssertTrue(RestTips.open(ready))
        var m = ready
        m.elapsed = 21.9
        XCTAssertFalse(RestTips.open(m), "not before the rest-chatter slot has passed")
        m.elapsed = RestTips.showAfter
        XCTAssertTrue(RestTips.open(m))
        XCTAssertEqual(RestTips.showAfter, 22)
        m.remaining = 9.9
        XCTAssertFalse(RestTips.open(m), "the rest is nearly over")
        m.remaining = 10
        XCTAssertTrue(RestTips.open(m))
        let changes: [(String, (inout RestTipMoment) -> Void)] = [
            ("no rest (a set under way)", { $0.resting = false }),
            ("off screen", { $0.onScreen = false }),
            ("a coach line is in the balloon", { $0.coachBusy = true }),
            ("the coach is speaking", { $0.speaking = true }),
            ("shield day", { $0.shieldDay = true }),
            ("low-sleep gentle day", { $0.gentleDay = true }),
            ("UI tests and fixtures", { $0.testRun = true }),
        ]
        for (why, change) in changes {
            var blocked = ready
            change(&blocked)
            XCTAssertFalse(RestTips.open(blocked), why)
            XCTAssertNil(RestTips.due(blocked, RestTipFacts(), RestTipMemory(), workout: "w", now: now), why)
        }
        // The very first workout: its first two rests stay plain, the third may carry a tip.
        m = ready
        m.firstWorkout = true
        m.rest = 2
        XCTAssertFalse(RestTips.open(m))
        m.rest = 3
        XCTAssertTrue(RestTips.open(m))
        m.firstWorkout = false
        m.rest = 1
        XCTAssertTrue(RestTips.open(m), "a later workout's first rest is fine")
    }

    func testTheTipTakesTheBalloonWhenItIsFree() {
        var facts = RestTipFacts()
        facts.watchPaired = true
        let memory = RestTipMemory()
        // 22 s in, a coach line is up (Chatty talks in every rest): no tip yet. The balloon frees up at 30 s: the tip.
        var m = ready
        m.elapsed = 22
        m.coachBusy = true
        XCTAssertNil(RestTips.due(m, facts, memory, workout: "w", now: now))
        m.coachBusy = false
        m.speaking = true
        XCTAssertNil(RestTips.due(m, facts, memory, workout: "w", now: now), "its clip still plays")
        m.speaking = false
        m.elapsed = 30
        XCTAssertEqual(RestTips.due(m, facts, memory, workout: "w", now: now), .lock)
        // A keyless tip needs 10 s of the rest left, a keyed one 12 s.
        m.remaining = 10
        XCTAssertEqual(RestTips.due(m, facts, memory, workout: "w", now: now), .lock)
        var keyed = memory
        keyed.record(.lock, workout: "old", at: now)
        XCTAssertEqual(RestTips.next(keyed, facts, now: now), .swap)
        XCTAssertNil(RestTips.due(m, facts, keyed, workout: "w", now: now), "SWAP needs 12 s left")
        m.remaining = 12
        XCTAssertEqual(RestTips.due(m, facts, keyed, workout: "w", now: now), .swap)
    }

    func testATipCutShortDoesNotCountAndComesBack() {
        XCTAssertEqual(RestTips.countAfter, 3)
        XCTAssertFalse(RestTips.counts(upFor: 2.9, userActed: false), "a coach line took the balloon within 3 s")
        XCTAssertTrue(RestTips.counts(upFor: 3, userActed: false))
        XCTAssertTrue(RestTips.counts(upFor: 0.5, userActed: true), "tapped (or its key): seen")
        var facts = RestTipFacts()
        facts.cameBackThisWorkout = true
        var memory = RestTipMemory()
        // Cut short: nothing recorded, so the same tip is due again in the same rest once the balloon is free.
        XCTAssertEqual(RestTips.due(ready, facts, memory, workout: "w", now: now), .awake)
        var later = ready
        later.elapsed = 50
        XCTAssertEqual(RestTips.due(later, facts, memory, workout: "w", now: now), .awake)
        // Counted: not again in this workout, even in a later rest.
        memory.record(.awake, workout: "w", at: now)
        XCTAssertNil(RestTips.due(later, facts, memory, workout: "w", now: now))
        XCTAssertEqual(RestTips.due(later, facts, memory, workout: "next", now: now.addingTimeInterval(day)), .lock)
    }

    func testOrdinaryTipsComeOnceEachInOrderAndOnePerWorkout() {
        var memory = RestTipMemory()
        var facts = RestTipFacts()
        facts.watchPaired = true
        var seen: [RestTip] = []
        for n in 0..<20 {
            let workout = "w\(n)"
            guard let tip = RestTips.due(ready, facts, memory, workout: workout, now: now) else { break }
            seen.append(tip)
            memory.record(tip, workout: workout, at: now)
            XCTAssertNil(RestTips.due(ready, facts, memory, workout: workout, now: now), "at most one tip per workout")
        }
        XCTAssertEqual(seen, RestTip.ordinary, "each once, in order; then no more tips")
        XCTAssertNil(RestTips.next(memory, facts, now: now.addingTimeInterval(365 * day)))
    }

    func testSkips() {
        let all = RestTipFacts(screenAwakeOn: false, cameBackThisWorkout: false, lockKeyUsed: false,
                               liveActivitiesAllowed: true, platesOnScreen: true, moreRestUsed: false,
                               talkChanged: false, watchPaired: true, widgetInstalled: false, shieldRaised: false)
        XCTAssertTrue(RestTip.ordinary.allSatisfy { !all.skips($0) })
        let cases: [(RestTip, (inout RestTipFacts) -> Void)] = [
            (.lock, { $0.lockKeyUsed = true }),
            (.lock, { $0.liveActivitiesAllowed = false }),
            (.order, { $0.canReorder = false }),
            (.plates, { $0.platesOnScreen = false }),
            (.more, { $0.moreRestUsed = true }),
            (.talk, { $0.talkChanged = true }),
            (.watch, { $0.watchPaired = false }),
            (.widget, { $0.widgetInstalled = true }),
            (.shield, { $0.shieldRaised = true }),
        ]
        for (tip, change) in cases {
            var facts = all
            change(&facts)
            XCTAssertTrue(facts.skips(tip), tip.rawValue)
            XCTAssertEqual(RestTip.ordinary.filter { facts.skips($0) }, [tip], "only \(tip) is skipped")
            // The next tip passes over it without spending it.
            var memory = RestTipMemory()
            for earlier in RestTip.ordinary.prefix { $0 != tip } { memory.record(earlier, workout: "old", at: now) }
            let next = RestTips.next(memory, facts, now: now)
            XCTAssertNotEqual(next, tip)
            XCTAssertTrue(memory.times(tip).isEmpty)
        }
        // Situational skips come back: no plates on this exercise, plates on the next.
        var facts = all
        var memory = RestTipMemory()
        memory.record(.lock, workout: "a", at: now)
        memory.record(.swap, workout: "b", at: now)
        memory.record(.order, workout: "c", at: now)
        facts.platesOnScreen = false
        XCTAssertEqual(RestTips.next(memory, facts, now: now), .more)
        facts.platesOnScreen = true
        XCTAssertEqual(RestTips.next(memory, facts, now: now), .plates)
        // The packs tip is never skipped.
        XCTAssertFalse(RestTipFacts(liveActivitiesAllowed: false, platesOnScreen: false).skips(.packs))
    }

    func testFeaturesSeenInUseAreSkipped() {
        var memory = RestTipMemory()
        var facts = RestTipFacts()
        facts.watchPaired = true
        memory.used = [.lock, .swap, .more, .watch, .shield]
        var seen: [RestTip] = []
        while let tip = RestTips.next(memory, facts, now: now) {
            seen.append(tip)
            memory.record(tip, workout: tip.rawValue, at: now)
        }
        XCTAssertEqual(seen, [.order, .plates, .talk, .widget, .packs])
    }

    func testKeepScreenOnTipIsBehaviouralThreeTimesSevenDaysApart() {
        var facts = RestTipFacts()
        facts.cameBackThisWorkout = true
        var memory = RestTipMemory()
        // Not without a trip out of the app this workout; never with the switch on.
        XCTAssertEqual(RestTips.next(memory, RestTipFacts(), now: now), .lock)
        var on = facts
        on.screenAwakeOn = true
        XCTAssertEqual(RestTips.next(memory, on, now: now), .lock)
        // Due: it goes before the ordinary tips.
        XCTAssertEqual(RestTips.due(ready, facts, memory, workout: "w1", now: now), .awake)
        memory.record(.awake, workout: "w1", at: now)
        // Six days later: not yet (the next ordinary tip instead); seven days: again.
        XCTAssertEqual(RestTips.next(memory, facts, now: now.addingTimeInterval(6 * day)), .lock)
        XCTAssertEqual(RestTips.next(memory, facts, now: now.addingTimeInterval(7 * day)), .awake)
        memory.record(.awake, workout: "w2", at: now.addingTimeInterval(7 * day))
        memory.record(.awake, workout: "w3", at: now.addingTimeInterval(14 * day))
        XCTAssertFalse(RestTips.awakeDue(memory, facts, now: now.addingTimeInterval(60 * day)), "three times in a lifetime")
        // Once the switch has been seen on, never again even when it is off later.
        memory = RestTipMemory()
        memory.observe(on)
        XCTAssertTrue(memory.awakeRetired)
        XCTAssertFalse(RestTips.awakeDue(memory, facts, now: now))
        // Its key retires it too (the logger sets `awakeRetired`).
        memory = RestTipMemory()
        memory.awakeRetired = true
        XCTAssertEqual(RestTips.next(memory, facts, now: now), .lock)
    }

    func testTheMemoryIsDeviceOnlyDefaults() throws {
        let suite = "RestTipsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let ledger = RestTipLedger(defaults: defaults)
        XCTAssertEqual(ledger.load(), RestTipMemory())
        ledger.update { $0.record(.lock, workout: "w", at: self.now) }
        ledger.noteUsed(.swap)
        ledger.noteUsed(.swap)
        let memory = ledger.load()
        XCTAssertEqual(memory.times(.lock), [now])
        XCTAssertEqual(memory.lastWorkout, "w")
        XCTAssertEqual(memory.used, [.swap])
        XCTAssertTrue(RestTipLedger.key.hasPrefix("tips."))
        XCTAssertTrue(DeviceOnlyState.all.contains { item in
            if case .defaults(let keys) = item.storage { return keys.contains("tips.*") }
            return false
        }, "listed as device-only state")
        ledger.reset()
        XCTAssertEqual(ledger.load(), RestTipMemory())
    }

    func testEveryTipHasItsCopy() {
        for language in ["en", "es"] {
            let locale = Locale(identifier: language)
            for tip in RestTip.allCases {
                XCTAssertNotEqual(WorkoutCopy.text(tip.textKey, locale), tip.textKey, "\(tip) \(language)")
                if tip.hasKey { XCTAssertNotEqual(WorkoutCopy.text(tip.keyKey, locale), tip.keyKey, "\(tip) key \(language)") }
                if tip.answersInPlace { XCTAssertNotEqual(WorkoutCopy.text(tip.doneKey, locale), tip.doneKey) }
            }
        }
    }
}
