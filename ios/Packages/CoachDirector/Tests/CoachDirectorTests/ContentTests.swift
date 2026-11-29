// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

final class ContentTests: XCTestCase {
    func testSeedIntegrityAndPlayableScenarioMatrix() throws {
        XCTAssertEqual(seed.lines.filter { $0.id.hasPrefix("e") }.count, 240)
        XCTAssertEqual(Set(seed.lines.compactMap(\.exercise)).count, 24)
        XCTAssertEqual(seed.lines.count, Set(seed.lines.map(\.id)).count)
        let cells = Coverage.cells(seed)
        let base = cells.filter { $0.selector == nil }
        XCTAssertEqual(base.count, 4 * 3 * Scenario.allCases.count)
        XCTAssertEqual(seed.lines.count, 3303, "Production copy belongs exclusively to the synced edition")
        // The low-sleep choices and (TASK-033) the set talk come with the synced edition only, never with the seed.
        let later: [Scenario] = [.lowSleepRest, .lowSleepPush, .hype, .cue]
        let original = base.filter { !later.contains($0.scenario) }
        XCTAssertEqual(original.count, 61 * 4 * 3)
        XCTAssertTrue(original.allSatisfy { $0.count > 0 }, "\(original.filter { $0.count == 0 })")
        XCTAssertTrue(base.filter { later.contains($0.scenario) }.allSatisfy { $0.count == 0 })
        XCTAssertTrue(base.contains { $0.scenario == .ambient && $0.count < $0.target })
        XCTAssertEqual(cells.filter { $0.selector != nil }.count, 12 * (24 + 7))
        XCTAssertTrue(cells.filter { $0.selector != nil }.allSatisfy { $0.count > 0 })
    }

    func testStrictPathsAndMalformedRecords() throws {
        let original = row("pr")
        for (badKey, value) in [("coach", "coach5" as Any), ("tier", "easy"), ("forms", []), ("weight", 0),
                                ("unknown", 1), ("audioStem", "../a"), ("id", NSNull())] {
            var record = original
            record[badKey] = value
            XCTAssertThrowsError(try LinePack.load(data([record])), badKey)
        }
        var valid = original
        valid["text"] = ["en": ["neutral": "Okay", "x": "extra"], "es": ["neutral": "Va"]]
        XCTAssertThrowsError(try LinePack.load(data([valid]))) { XCTAssertTrue($0.localizedDescription.contains(".en.x")) }
        valid["text"] = ["en": ["neutral": "Hello"]]
        XCTAssertTrue(try CoachLint.check(data: data([valid])).first!.detail.contains("es"))
        XCTAssertThrowsError(try LinePack.load(data([original,original])))
        XCTAssertThrowsError(try LinePack.load(Data(#"{"version":2,"lines":[]}"#.utf8)))
        XCTAssertThrowsError(try LinePack.load(data([])))
    }

    func testRedLinesAreCheckedInBothLanguagesAndVariants() throws {
        var f = row("fact", .ambient, en: "You were scrolling", es: "Adult {days}")
        f["tags"] = ["reviewed","claimPR","observedForm","disabilityMockery"]
        let rules = Set(try CoachLint.check(data: data([f])).map(\.rule))
        XCTAssertTrue(["unsupported-claim","banned","token-mismatch","placeholder","red-line-tag"].allSatisfy(rules.contains))
        let terms = ["17+", "Adult", "Uncensored", "openGym", "App Store review", "graffiti calendar", "Tarkov", "Balatro", "TFT"]
        for term in terms {
            var v = row("term")
            v["text"] = ["en": ["neutral": "Hello", "male": "Hey", "female": term], "es": ["neutral": "Hola"]]
            XCTAssertTrue(try CoachLint.check(data: data([v])).contains { $0.rule == "banned" }, term)
        }
        let screen = row("screen", .over30, en: "You were on your phone.", es: "Estabas en el celular.")
        XCTAssertEqual(try CoachLint.check(data: data([screen])).filter { $0.rule == "unsupported-claim" }.count,2)
        let overlong = row("long", en: Array(repeating: "rep", count: 22).joined(separator: " "))
        XCTAssertEqual(Set(try CoachLint.check(data: data([overlong])).map(\.rule)), ["length","text-only"])
        let malformed = row("bad", en: "{bad", es: "{bad")
        XCTAssertTrue(try CoachLint.check(data: data([malformed])).contains { $0.rule == "placeholder" })
    }

    func testAddressAndVariableResolutionAndAudioPath() throws {
        var r = row("localized", seconds: 2)
        r["text"] = ["en": ["neutral": "{exercise} {weight} {reps}", "male": "Sir {reps} {weight} {exercise}",
                             "female": "Ma'am {reps} {weight} {exercise}"],
                     "es": ["neutral": "{exercise} {weight} {reps}", "male": "Señor {reps} {weight} {exercise}",
                             "female": "Señora {reps} {weight} {exercise}"]]
        let pack = try LinePack.load(data([r]))
        for language in Language.allCases {
            for address in Address.allCases {
                var d = director(pack, Timebox())
                d.settings.language = language
                d.settings.address = address
                _ = d.handle(.workoutStarted(id: "1"))
                let m = try XCTUnwrap(d.handle(.setLogged(logged(pr: true))))
                XCTAssertTrue(m.text.contains(language == .en ? "Back squat" : "Sentadilla"))
                XCTAssertTrue(m.text.contains("62.5 kg"))
                XCTAssertTrue(m.text.contains("8"))
                let expected = language == .en ? ["Back squat","Sir","Ma'am"] : ["Sentadilla","Señor","Señora"]
                XCTAssertTrue(m.text.hasPrefix(expected[Address.allCases.firstIndex(of: address)!]))
                let suffix = address == .neutral ? "" : ".\(address)"
                if address == .neutral {
                    XCTAssertNil(m.audioStem, "Two gendered takes, neutral uses its caption")
                } else {
                    XCTAssertEqual(m.audioStem, "audio/mack/\(language)/localized.\(language)\(suffix)")
                }
                XCTAssertEqual(m.duckAudio,address != .neutral)
            }
        }
    }

    func testCoverageReportsExactSelectorAndTarget() throws {
        let cells = Coverage.cells(try LinePack.load(data([row("only")])))
        let record = try XCTUnwrap(cells.first { $0.coach == .mack && $0.tier == .chill && $0.scenario == .record })
        XCTAssertEqual(record.count, 1)
        XCTAssertEqual(record.target, 6)
        XCTAssertTrue(cells.contains { $0.scenario == .exercise && $0.selector == "hinge" && $0.count == 0 && $0.target == 6 })
        XCTAssertTrue(cells.contains { $0.scenario == .exercise && $0.selector == "deadlift" && $0.target == 3 })
    }
}
