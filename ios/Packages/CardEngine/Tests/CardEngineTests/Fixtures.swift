// SPDX-License-Identifier: AGPL-3.0-only

import CardEngine
import Foundation

typealias Seeded = SeededCardGenerator

extension SeededCardGenerator {
    init(_ seed: UInt64 = 42) { self.init(seed: seed) }
}

let utc = TimeZone(secondsFromGMT: 0)!
func date(_ day: Int = 2, _ hour: Int = 15, _ minute: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

func session(_ count: Int = 6) -> WorkoutSummary {
    var w = WorkoutSummary(start: date(), end: date(2, 16), timeZone: utc)
    w.sets = (0..<count).map { WorkoutSet(exerciseID: "ex-\($0)") }
    return w
}

func deck(_ ids: [String], _ stars: [Star], _ catalog: CardCatalog) throws -> Deck {
    var binder = CardCollection()
    for (id, star) in zip(ids, stars) {
        for _ in 0..<[0, 1, 3, 6][star.rawValue] { try binder.receive(CardCopy(id: id), catalog: catalog) }
    }
    return try Deck(ids: ids, collection: binder, catalog: catalog)
}

func segment(
    _ minutes: Double, _ kind: CardioKind = .other, incline: Double = 0,
    fast: Bool = false, intervals: Bool = false, bpm: Double? = nil
) -> CardioSegment {
    var c = CardioSegment(minutes: minutes)
    c.kind = kind
    c.inclinePercent = incline
    c.fast = fast
    c.intervals = intervals
    c.healthAverageBPM = bpm
    return c
}
