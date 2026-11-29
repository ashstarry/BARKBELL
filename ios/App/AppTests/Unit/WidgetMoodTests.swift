// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
@testable import BARKBELL

/// The widget's state logic (`Shared/WidgetMood.swift`) against the fixed week in `WidgetFixtures`:
/// Monday / Wednesday / Friday training, usual start 17:30, "today" Wednesday 25 November 2026.
final class WidgetMoodTests: XCTestCase {
    private let cal = Calendar.current
    private func at(_ d: Int, _ h: Int, _ m: Int = 0, month: Int = 11) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: d, hour: h, minute: m))!
    }

    /// Every state, the three time boundaries, a late-night workout, tiers and languages: one row each.
    func testStateTable() {
        struct Row {
            let name: String
            let kind: WidgetFixtures.Kind
            var tier = "drill", language = "en"
            let at: Date
            let mood: WidgetMood
            var streak: Int? = nil
            var missed: Int? = nil
            var stage: Int? = nil
            var sticker: String? = nil
            var pool: String? = nil
        }
        let rows: [Row] = [
            Row(name: "morning calm", kind: .calm, at: at(25, 9), mood: .calm, streak: 14, missed: 0, sticker: "UPPER BODY A",
                pool: "morning"),
            Row(name: "04:00 starts the day calm", kind: .calm, at: at(25, 4), mood: .calm),
            Row(name: "one minute before T−2h", kind: .calm, at: at(25, 15, 29), mood: .calm),
            Row(name: "T−2h turns impatient", kind: .calm, at: at(25, 15, 30), mood: .impatient, sticker: "TICK TOCK"),
            Row(name: "one minute before T+2h", kind: .calm, at: at(25, 19, 29), mood: .impatient),
            Row(name: "T+2h turns furious", kind: .calm, at: at(25, 19, 30), mood: .furious, sticker: "MOVE IT!"),
            Row(name: "furious until 03:59", kind: .calm, at: at(26, 3, 59), mood: .furious),
            Row(name: "04:00 is the next day (Thursday, rest)", kind: .calm, at: at(26, 4), mood: .rest, streak: 0, missed: 1),
            Row(name: "gentle tier evening", kind: .calm, tier: "chill", at: at(25, 21), mood: .furious, sticker: "STILL TIME"),
            Row(name: "trained today", kind: .done, at: at(25, 19, 40), mood: .done, streak: 15, sticker: "DONE!"),
            Row(name: "trained, after midnight still that day", kind: .done, at: at(26, 2), mood: .done, streak: 15),
            Row(name: "planned rest day", kind: .rest, at: at(26, 11), mood: .rest, streak: 13, sticker: "REST DAY"),
            Row(name: "shield up freezes the streak", kind: .shield, at: at(25, 12), mood: .shield, streak: 13, sticker: "SHIELD UP"),
            Row(name: "shield beats the evening", kind: .shield, at: at(25, 22), mood: .shield),
            Row(name: "ended early unwell", kind: .care, at: at(25, 12), mood: .care, streak: 15, sticker: "REST UP"),
            Row(name: "one day missed (the time-of-day line)", kind: .absent1, at: at(25, 10), mood: .absent, streak: 1, missed: 1,
                stage: 1, sticker: "1 DAY MISSED", pool: "morning"),
            Row(name: "four days missed", kind: .absent4, at: at(25, 10), mood: .absent, missed: 4, stage: 2,
                sticker: "4 DAYS MISSED", pool: "idle"),
            Row(name: "eight days missed", kind: .absent8, at: at(25, 10), mood: .absent, streak: 1, missed: 8, stage: 3),
            Row(name: "not onboarded", kind: .invite, at: at(25, 9), mood: .invite, streak: 0, sticker: "PICK YOUR COACH"),
            Row(name: "Spanish morning", kind: .calm, language: "es", at: at(25, 9), mood: .calm, sticker: "TREN SUPERIOR A",
                pool: "morning"),
            Row(name: "Spanish afternoon", kind: .calm, language: "es", at: at(25, 16), mood: .impatient, sticker: "TIC TAC"),
            Row(name: "Spanish missed", kind: .absent4, language: "es", at: at(25, 10), mood: .absent, sticker: "4 DÍAS SIN ENTRENAR",
                pool: "idle"),
            Row(name: "Spanish invitation", kind: .invite, language: "es", at: at(25, 9), mood: .invite, sticker: "ELIGE TU COACH"),
        ]
        for row in rows {
            let snapshot = WidgetFixtures.snapshot(row.kind, tier: row.tier, language: row.language)
            let state = WidgetPlanner(snapshot, calendar: cal).state(at: row.at)
            let look = WidgetLook(state: state)
            XCTAssertEqual(state.mood, row.mood, row.name)
            if let v = row.streak { XCTAssertEqual(state.streak, v, row.name + " streak") }
            if let v = row.missed { XCTAssertEqual(state.missed, v, row.name + " missed") }
            if let v = row.stage { XCTAssertEqual(state.cobwebStage, v, row.name + " stage") }
            if let v = row.sticker { XCTAssertEqual(look.sticker, v, row.name + " sticker") }
            if let v = row.pool {
                let pool = (snapshot.lines[v] ?? []).map { $0.replacingOccurrences(of: "{days}", with: String(state.missed)) }
                XCTAssertTrue(pool.contains(look.line ?? "-"), row.name + " line from the \(v) pool")
            }
            if row.mood == .invite {
                XCTAssertEqual(look.line, row.language == "es" ? "Cuatro coaches, una misión: sacarte del sillón. Elige el tuyo."
                               : "Four coaches, one job: get you off the couch. Pick yours.")
            }
        }
    }

    func testLooksPerTierAndMood() {
        let gentle = WidgetLook(state: WidgetFixtures.state(.furious, tier: "chill"))
        XCTAssertEqual(gentle.pose, "smirk")
        XCTAssertEqual(gentle.ground, WidgetInk.yellow)
        XCTAssertEqual(gentle.balloon, .plain)
        let loud = WidgetLook(state: WidgetFixtures.state(.furious, tier: "savage"))
        XCTAssertEqual(loud.pose, "shout")
        XCTAssertEqual(loud.ground, WidgetInk.red)
        XCTAssertEqual(loud.balloon, .yell)
        // The founder's pose map.
        let poses: [(WidgetFixtures.Kind, String)] = [(.calm, "idle"), (.impatient, "impatient"), (.done, "proud"),
                                                     (.rest, "restday"), (.shield, "care"), (.care, "care"), (.absent4, "waiting")]
        for (kind, pose) in poses { XCTAssertEqual(WidgetLook(state: WidgetFixtures.state(kind)).pose, pose, kind.rawValue) }
        // Lock screen lines.
        XCTAssertEqual(WidgetLook(state: WidgetFixtures.state(.calm)).lockLine, "TODAY · 5:30 PM")
        XCTAssertEqual(WidgetLook(state: WidgetFixtures.state(.calm, language: "es")).lockLine, "HOY · 5:30 P.M.")
        XCTAssertEqual(WidgetLook(state: WidgetFixtures.state(.rest)).lockLine, "NEXT · FRI")
        XCTAssertEqual(WidgetLook(state: WidgetFixtures.state(.rest, language: "es")).lockLine, "SIGUE · VIE")
        XCTAssertEqual(WidgetLook(state: WidgetFixtures.state(.absent4)).lockTitle, "4 DAYS MISSED")
        XCTAssertEqual(WidgetLook(state: WidgetFixtures.state(.absent4)).lockLine, "UPPER BODY A TODAY")
    }

    /// A week without opening the app: the timeline keeps counting missed days and growing the cobwebs.
    func testWeekOfAbsence() {
        let planner = WidgetPlanner(WidgetFixtures.snapshot(.calm), calendar: cal)
        let expected: [(Date, WidgetMood, Int, Int)] = [   // moment, mood, missed, streak
            (at(25, 12), .calm, 0, 14),
            (at(26, 12), .rest, 1, 0),        // Wednesday missed: the streak resets
            (at(27, 12), .absent, 1, 1),      // Friday: first web; Thursday's planned rest counted (docs/06 §6)
            (at(28, 12), .rest, 2, 0),
            (at(30, 12), .absent, 2, 2),      // Monday: still stage 1
            (at(2, 12, month: 12), .absent, 3, 1),   // Wednesday: stage 2, beyond the written window (weekly plan)
            (at(4, 12, month: 12), .absent, 4, 1),
        ]
        for (moment, mood, missed, streak) in expected {
            let s = planner.state(at: moment)
            XCTAssertEqual(s.mood, mood, "\(moment)")
            XCTAssertEqual(s.missed, missed, "\(moment)")
            XCTAssertEqual(s.streak, streak, "\(moment)")
        }
        XCTAssertEqual(planner.state(at: at(2, 12, month: 12)).cobwebStage, 2)
        XCTAssertEqual(planner.state(at: at(2, 12, month: 12)).session, "Upper body A")
    }

    func testPokeShowsAnotherLineForFifteenMinutes() {
        let snapshot = WidgetFixtures.snapshot(.calm)
        let poke = WidgetPlanner.Poke(at: at(25, 9), count: 1)
        let planner = WidgetPlanner(snapshot, calendar: cal, poke: poke)
        let plain = WidgetPlanner(snapshot, calendar: cal).state(at: at(25, 9, 5))
        let poked = planner.state(at: at(25, 9, 5))
        XCTAssertTrue(poked.poked)
        XCTAssertNotEqual(poked.line, plain.line)
        XCTAssertEqual(WidgetLook(state: poked).pose, "smirk")
        XCTAssertEqual(WidgetLook(state: poked).sticker, "HEY!")
        XCTAssertFalse(planner.state(at: at(25, 9, 15)).poked)
        XCTAssertTrue(planner.timeline(from: at(25, 9, 1)).contains { $0.date == at(25, 9, 15) && !$0.state.poked })
    }

    /// One line a day, rotating through the pool; `{days}` is filled in.
    func testLineRotation() {
        var snapshot = WidgetFixtures.snapshot(.absent4)
        snapshot.lines["idle"] = ["A {days}", "B {days}", "C {days}"]
        let planner = WidgetPlanner(snapshot, calendar: cal)
        let days = (0..<3).map { planner.line(for: .absent, on: cal.date(from: DateComponents(year: 2026, month: 11, day: 25 + $0))!, missed: 4) }
        XCTAssertEqual(Set(days.compactMap { $0 }), ["A 4", "B 4", "C 4"])
        XCTAssertEqual(planner.line(for: .absent, on: cal.date(from: DateComponents(year: 2026, month: 11, day: 28))!, missed: 4), days[0])
        XCTAssertNil(planner.line(for: .invite, on: at(25, 0), missed: 0))
    }

    func testTimeline() {
        let planner = WidgetPlanner(WidgetFixtures.snapshot(.calm), calendar: cal)
        let entries = planner.timeline(from: at(25, 9), days: 7)
        XCTAssertEqual(entries.first?.date, at(25, 9))
        XCTAssertEqual(entries.first?.state.mood, .calm)
        XCTAssertEqual(zip(entries, entries.dropFirst()).filter { $0.0.date >= $0.1.date }.count, 0, "strictly increasing")
        XCTAssertEqual(zip(entries, entries.dropFirst()).filter { $0.0.state == $0.1.state }.count, 0, "no repeated state")
        let dates = Set(entries.map(\.date))
        for moment in [at(25, 15, 30), at(25, 19, 30), at(26, 4), at(27, 4), at(27, 15, 30), at(27, 19, 30)] {
            XCTAssertTrue(dates.contains(moment), "\(moment)")
        }
        XCTAssertLessThanOrEqual(entries.count, 1 + 3 * 8)
        XCTAssertGreaterThan(entries.last!.date, at(1, 0, month: 12))
    }

    func testSnapshotRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let snapshot = WidgetFixtures.snapshot(.shield, coach: "vera", tier: "savage", language: "es")
        XCTAssertTrue(snapshot.write(to: url))
        XCTAssertEqual(CoachWidgetSnapshot.read(from: url), snapshot)
        XCTAssertNil(CoachWidgetSnapshot.read(from: url.appendingPathExtension("missing")))
        XCTAssertEqual(CoachWidgetSnapshot.invitation(preferred: ["es-MX"]).language, "es")
        XCTAssertEqual(CoachWidgetSnapshot.invitation(preferred: ["fr-FR"]).language, "en")
    }
}
