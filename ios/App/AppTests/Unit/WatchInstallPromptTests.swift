// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import XCTest

@testable import BARKBELL

/// b20 part B: the Apple Watch install suggestion's gates.
final class WatchInstallPromptTests: XCTestCase {
    private let launch = Date(timeIntervalSince1970: 1_795_622_400)
    private var later: Date { launch.addingTimeInterval(WatchInstallPrompt.grace) }

    private func facts(_ edit: (inout WatchInstallPrompt.Facts) -> Void = { _ in }) -> WatchInstallPrompt.Facts {
        var f = WatchInstallPrompt.Facts(paired: true, installed: false, firstLaunch: launch, now: later)
        edit(&f)
        return f
    }

    func testThePureGates() {
        XCTAssertTrue(WatchInstallPrompt.sheetDue(facts()))
        XCTAssertTrue(WatchInstallPrompt.stripShown(facts()))
        // No paired watch, or the app is on it, or it was ever seen there: nothing anywhere.
        for f in [facts { $0.paired = false }, facts { $0.installed = true }, facts { $0.everInstalled = true }] {
            XCTAssertFalse(WatchInstallPrompt.sheetDue(f))
            XCTAssertFalse(WatchInstallPrompt.stripShown(f))
        }
        // The grace after the first launch: nothing for 3 minutes, and nothing before the launch is known.
        let early = facts { $0.now = self.launch.addingTimeInterval(WatchInstallPrompt.grace - 1) }
        XCTAssertFalse(WatchInstallPrompt.sheetDue(early))
        XCTAssertFalse(WatchInstallPrompt.stripShown(early))
        XCTAssertFalse(WatchInstallPrompt.sheetDue(facts { $0.firstLaunch = nil }))
        // The paper: three times in a lifetime, once a calendar day.
        XCTAssertTrue(WatchInstallPrompt.sheetDue(facts { $0.shown = 2 }))
        XCTAssertFalse(WatchInstallPrompt.sheetDue(facts { $0.shown = 3 }))
        XCTAssertFalse(WatchInstallPrompt.sheetDue(facts { $0.shownToday = true }))
        // The strip: until "×"; the paper's count does not touch it, and "×" does not touch the paper.
        XCTAssertTrue(WatchInstallPrompt.stripShown(facts { $0.shown = 3 }))
        XCTAssertFalse(WatchInstallPrompt.stripShown(facts { $0.dismissed = true }))
        XCTAssertTrue(WatchInstallPrompt.sheetDue(facts { $0.dismissed = true }))
    }

    func testTheMemory() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "watch-install-\(UUID().uuidString)"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        let memory = WatchInstallMemory(defaults: defaults, calendar: calendar)
        // The first read is the first launch; the grace runs from it and the date never moves.
        XCTAssertFalse(WatchInstallPrompt.sheetDue(memory.facts(paired: true, installed: false, now: launch)))
        XCTAssertEqual(memory.noteLaunch(later.addingTimeInterval(999)), launch)
        var now = later
        XCTAssertTrue(WatchInstallPrompt.sheetDue(memory.facts(paired: true, installed: false, now: now)))
        // Shown once: not again today; tomorrow yes. HOW never calls noteShown, so it never counts.
        memory.noteShown(now)
        XCTAssertFalse(WatchInstallPrompt.sheetDue(memory.facts(paired: true, installed: false, now: now)))
        XCTAssertFalse(WatchInstallPrompt.sheetDue(memory.facts(paired: true, installed: false, now: now.addingTimeInterval(3600))))
        for _ in 0..<2 {
            now = calendar.date(byAdding: .day, value: 1, to: now)!
            XCTAssertTrue(WatchInstallPrompt.sheetDue(memory.facts(paired: true, installed: false, now: now)))
            memory.noteShown(now)
        }
        // Three in a lifetime.
        now = calendar.date(byAdding: .day, value: 1, to: now)!
        XCTAssertFalse(WatchInstallPrompt.sheetDue(memory.facts(paired: true, installed: false, now: now)))
        XCTAssertTrue(WatchInstallPrompt.stripShown(memory.facts(paired: true, installed: false, now: now)))
        // "×" hides the strip for good.
        memory.dismiss()
        XCTAssertFalse(WatchInstallPrompt.stripShown(memory.facts(paired: true, installed: false, now: now)))
    }

    func testSeenInstalledOnceIsForGood() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "watch-install-\(UUID().uuidString)"))
        let memory = WatchInstallMemory(defaults: defaults)
        memory.noteLaunch(launch)
        XCTAssertTrue(WatchInstallPrompt.stripShown(memory.facts(paired: true, installed: false, now: later)))
        // The system installed it (or the user did): the strip goes at once, and stays gone after a removal.
        XCTAssertFalse(WatchInstallPrompt.stripShown(memory.facts(paired: true, installed: true, now: later)))
        XCTAssertFalse(WatchInstallPrompt.stripShown(memory.facts(paired: true, installed: false, now: later)))
        XCTAssertFalse(WatchInstallPrompt.sheetDue(memory.facts(paired: true, installed: false, now: later)))
    }

    func testTheStripIsARowOnlyWhereTheHomeStillFits() {
        // The 17e's Spanish home fills its scroll view exactly: no room for a 51 pt row, the balloon carries it.
        XCTAssertFalse(WatchInstallPrompt.stripFits(contentWithoutRow: 700, row: 51, viewport: 700))
        XCTAssertTrue(WatchInstallPrompt.stripFits(contentWithoutRow: 700, row: 51, viewport: 751))
        XCTAssertFalse(WatchInstallPrompt.stripFits(contentWithoutRow: 700, row: 51, viewport: 750))
        // Nothing measured yet: the variant without extra height.
        XCTAssertFalse(WatchInstallPrompt.stripFits(contentWithoutRow: 0, row: 51, viewport: 900))
        XCTAssertFalse(WatchInstallPrompt.stripFits(contentWithoutRow: 600, row: 51, viewport: 0))
    }

    func testTheCourtesyWatchHintWaitsWhileTheStripCanShow() {
        // Pending: paired, not installed, never seen installed, not dismissed; the grace counts as "still can show".
        XCTAssertTrue(WatchInstallPrompt.stripPending(facts()))
        XCTAssertTrue(WatchInstallPrompt.stripPending(facts { $0.now = self.launch }))
        XCTAssertTrue(WatchInstallPrompt.stripPending(facts { $0.firstLaunch = nil }))
        XCTAssertFalse(WatchInstallPrompt.stripPending(facts { $0.dismissed = true }))
        XCTAssertFalse(WatchInstallPrompt.stripPending(facts { $0.installed = true }))
        XCTAssertFalse(WatchInstallPrompt.stripPending(facts { $0.everInstalled = true }))
        XCTAssertFalse(WatchInstallPrompt.stripPending(facts { $0.paired = false }))
        // The hint's own rule otherwise unchanged.
        var f = CourtesyFacts(now: later)
        f.watch = .available
        f.finishedWorkouts = 1
        XCTAssertTrue(CourtesyRules.hints(CourtesyState(), f).contains(.watch))
        f.watchInstallPromptPending = true
        XCTAssertFalse(CourtesyRules.hints(CourtesyState(), f).contains(.watch))
    }

    func testTheMemoryIsDeviceOnly() {
        for key in [WatchInstallMemory.firstLaunchKey, WatchInstallMemory.shownKey, WatchInstallMemory.lastDayKey,
                    WatchInstallMemory.dismissedKey, WatchInstallMemory.seenKey] {
            XCTAssertTrue(key.hasPrefix("watch.install."), key)
        }
        XCTAssertTrue(DeviceOnlyState.all.contains { item in
            if case .defaults(let keys) = item.storage { return keys.contains("watch.install.*") }
            return false
        }, "listed as device-only state")
    }
}
