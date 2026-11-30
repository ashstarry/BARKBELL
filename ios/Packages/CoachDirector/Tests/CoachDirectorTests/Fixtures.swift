// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import XCTest
@testable import CoachDirector

final class Timebox {
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    var seconds: TimeInterval = 0
    var now: Date { start.addingTimeInterval(seconds) }
}

struct Dice: RandomNumberGenerator {
    var seed: UInt64
    mutating func next() -> UInt64 {
        seed &+= 0x9E3779B97F4A7C15
        var x = seed
        x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
        x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
        return x ^ (x >> 31)
    }
}

typealias Director = CoachDirector<Dice>
let exercise = Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla")
let seed: LinePack = try! LinePack.seed()

func row(_ id: String, _ key: Scenario = .record, _ tier: Tier = .chill, en: String? = nil, es: String? = nil,
         seconds: Double? = nil) -> [String: Any] {
    var row: [String: Any] = ["id": id, "coach": "mack", "tier": tier.rawValue, "scenario": key.rawValue,
        "forms": [key.form(for: tier).rawValue], "weight": 1, "tags": ["reviewed"], "cooldown": "standard",
        "register": key.priority == .care ? "care" : key == .exercise || key == .cry ? "warning" : "fact",
        "text": ["en": ["neutral": en ?? "Moment \(id)"], "es": ["neutral": es ?? "Momento \(id)"]]]
    if let seconds { row["audioStem"] = id; row["audioSeconds"] = seconds }
    return row
}

func data(_ rows: [[String: Any]]) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["version": 1, "lines": rows])
}

func director(_ pack: LinePack, _ time: Timebox, _ tier: Tier = .chill, state: DirectorState = .init(),
              config: DirectorConfig = .init()) -> Director {
    var settings = CoachSettings()
    settings.tier = tier
    return Director(pack: pack, settings: settings, state: state, config: config, clock: { time.now }, random: Dice(seed: 42))
}

func logged(pr: Bool = false) -> LoggedSet {
    var set = LoggedSet(exercise: exercise, kg: 62.5, reps: 8)
    set.personalRecord = pr
    return set
}

/// VOICE-003: an exercise's first line comes once the user has settled on it and the coach's beat since its last line
/// has passed: show the exercise, then let time pass second by second (the host asks the director with no event) until
/// the line comes, or `within` seconds.
func settledOpener(_ d: inout Director, _ t: Timebox, _ e: Exercise, within: Double = 30) -> CoachMoment? {
    if let m = d.handle(.exercisePreview(e)) { return m }
    let end = t.seconds + within
    while t.seconds < end {
        t.seconds += 1
        if let m = d.handle([]) { return m }
    }
    return nil
}
