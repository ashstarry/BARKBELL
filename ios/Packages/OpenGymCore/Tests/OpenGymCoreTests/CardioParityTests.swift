// SPDX-License-Identifier: AGPL-3.0-only
// Ported scenario and oracle tests for openGym cardio/health modules at e4a68a94.
import Foundation
import XCTest

@testable import OpenGymCore

private typealias J = JSONValue
private struct Call: Decodable {
    let test: String
    let op: String
    let args: [J]
    let result: J
    let custom: [J]?
    let changed: [String: J]?
    subscript(_ i: Int) -> J { args.indices.contains(i) ? args[i] : .null }
    func text(_ i: Int) -> String { self[i].cvText ?? "" }
    func number(_ i: Int) -> Double { self[i].cvNumber }
    var label: String { op + " — " + test }
}
private let fixtureNow = 1795629600000.0
private let fixtureZone = TimeZone(identifier: "America/Los_Angeles")!
private func num(_ v: Double?) -> J { v.map(J.number) ?? .null }
private func str(_ v: String?) -> J { v.map(J.string) ?? .null }
private func array(_ v: [String]) -> J { .array(v.map(J.string)) }
private func spans(_ v: J) -> [[Double]] { v.cvArray.map { $0.cvArray.map(\.cvNumber) } }
private func matrix(_ v: [[Double]]) -> J { .array(v.map { .array($0.map(J.number)) }) }
private func object(_ v: [String: Double]) -> J { .object(v.mapValues(J.number)) }
private func unknown(_ c: Call) -> J {
    XCTFail("Unexpected fixture operation " + c.op)
    return .null
}
private func compare(_ actual: J, _ expected: J, _ label: String) {
    switch (actual, expected) {
    case (.number(let a), .number(let b)):
        if b.rounded() == b {
            XCTAssertEqual(a, b, label)
        } else {
            XCTAssertEqual(a, b, accuracy: max(1, abs(b)) * 1e-13, label)
        }
    case (.object(let a), .object(let b)):
        XCTAssertEqual(Set(a.keys), Set(b.keys), label)
        for (key, v) in b { if let x = a[key] { compare(x, v, label + "." + key) } }
    case (.array(let a), .array(let b)):
        XCTAssertEqual(a.count, b.count, label)
        for (x, y) in zip(a, b) { compare(x, y, label) }
    default: XCTAssertEqual(actual, expected, label)
    }
}
private func verify(_ module: String, _ f: (Call) throws -> J) throws {
    let url = try XCTUnwrap(Bundle.module.url(forResource: module, withExtension: "json", subdirectory: "Golden"))
    let rows = try JSONDecoder().decode([Call].self, from: Data(contentsOf: url))
    XCTAssertFalse(rows.isEmpty)
    for c in rows { compare(try f(c), c.result, c.label) }
}
private func mutations(_ c: Call, index: Int, actual: J) {
    compare(actual, c.changed?[String(index)] ?? c[index], c.label + " mutated input")
}

final class CardioParityTests: XCTestCase {
    func testVitals() throws {
        try verify("vitals") { c in
            switch c.op {
            case "unionOf": return matrix(Vitals.union(spans(c[0])))
            case "minus": return matrix(Vitals.subtract(spans(c[0]), spans(c[1])))
            case "sleepByDay": return object(Vitals.sleepByDay(c[0].cvArray, timeZone: fixtureZone))
            case "mergeVitals":
                return Vitals.merge(
                    c[0], raw: c[1], from: c[2]["from"]?.cvText, today: c[2]["today"]!.cvText!, timeZone: fixtureZone)
            case "vitalsSummary": return Vitals.summary(c[0], today: c.text(1), timeZone: fixtureZone)
            case "sleepHoursOn": return num(Vitals.sleepHours(c[0], day: c.text(1)))
            default: return unknown(c)
            }
        }
    }
    func testHeartRate() throws {
        let engine = try HeartRate()
        func reading(_ r: HeartRate.Reading?) -> J {
            r.map { ["avg": num(Double($0.avg)), "max": num(Double($0.max))] } ?? .null
        }
        try verify("heart-rate") { c in
            switch c.op {
            case "sanitizeHr": return reading(HeartRate.sanitize(c[0]))
            case "hrLabel": return .string(HeartRate.label(c[0]))
            case "cleanSamples": return matrix(HeartRate.cleanSamples(c[0]))
            case "hrFromSamples":
                let r = engine.summarize(c[0], samples: c[1])
                let sets: [String: J] = r.sets.mapValues { s in
                    var v = [String: J]()
                    if let hr = s.hr { v["hr"] = reading(hr) }
                    if let hr = s.restHr { v["restHr"] = reading(hr) }
                    return .object(v)
                }
                return ["session": reading(r.session), "n": num(Double(r.n)), "sets": .object(sets)]
            default: return unknown(c)
            }
        }
    }
    func testDefaultActivityMinutesAndExplicitFormatter() throws {
        let activities = try Activities()
        let row: JSONValue = ["sport":"run", "min":42.5, "km":8.1]
        XCTAssertEqual(try activities.line(row), "Run · 42.5 min · 8.1 km")
        XCTAssertEqual(try activities.line(row, distance: { _ in "5 mi" }), "Run · 42.5 min · 5 mi")
        XCTAssertEqual(try activities.line(row, translate: { key, minutes in
            if minutes != nil { return "42,5 minutos" }
            return key == "Run" ? "Carrera" : key
        }), "Carrera · 42,5 minutos · 8.1 km")
    }

    func testActivities() throws {
        let a = try Activities()
        try verify("activities") { c in
            switch c.op {
            case "readActivity": return try a.read(c[0])
            case "activitiesOf": return try .array(a.all(in: c[0]))
            case "activitiesOn": return try .array(a.on(c.text(1), in: c[0]))
            case "activityDays": return try array(a.days(in: c[0]).sorted(by: >))
            case "activityName": return try .string(a.name(c[0]))
            case "activityLine": return try .string(a.line(c[0]))
            case "activityCountsStreak": return try .bool(a.countsStreak(in: c[0]))
            case "activityTotals": return try a.totals(in: c[0], from: c.text(1), to: c.text(2))
            case "withActivity": return try a.replacing(c[0], id: c.text(1), activity: c[2], now: c.number(3))
            case "activityStimuli": return try .array(a.stimuli(in: c[0], now: c.number(1)))
            case "activityFromHealth": return try a.fromHealth(c[0], profile: c[1], source: c.text(2), now: c.number(3))
            case "isOwnRecord": return try .bool(a.isOwnRecord(c[0]))
            case "healthActivityId": return try .string(a.healthID(c[0], source: c.text(1)))
            case "hkSportName": return try .string(a.sport(healthType: c.text(0)))
            case "sportOfName": return try str(a.sport(name: c.text(0)))
            case "activitiesFromHealthExport": return try .array(a.fromHealthExport(c.text(0)))
            case "splitSportWorkouts": return try a.split(c[0].cvArray, names: c[1].cvObject.mapValues { $0.cvText! })
            case "mergeHealthActivities":
                var s = c[0]
                let added = try a.mergeHealth(
                    c[1].cvArray, into: &s, source: c[2]["src"]!.cvText!, now: c[2].cvNum("now"))
                mutations(c, index: 0, actual: s)
                return array(added)
            case "mergeImportedActivities":
                var s = c[0]
                let n = try a.mergeImported(c[1].cvArray, into: &s, now: c.number(2))
                mutations(c, index: 0, actual: s)
                return num(Double(n))
            default: return unknown(c)
            }
        }
    }
    func testRecovery() throws {
        var custom = [J]()
        var engine = try Recovery()
        try verify("recovery") { c in
            if custom != (c.custom ?? []) {
                custom = c.custom ?? []
                engine = try Recovery(customExercises: custom)
            }
            let opts = c.args.count > 2 ? c[2] : [:]
            switch c.op {
            case "fatigueOf": return try object(engine.fatigue(c[0].cvArray, now: c.number(1), options: opts))
            case "strengthOf": return try object(engine.strength(c[0].cvArray, now: c.number(1), options: opts))
            case "fatiguedMuscles":
                return try array(engine.fatiguedMuscles(c[0].cvArray, now: c.number(1), options: opts))
            case "detrainedMuscles":
                return try array(engine.detrainedMuscles(c[0].cvArray, now: c.number(1), options: opts))
            case "anchorsByWorkout":
                return try .array(
                    engine.anchors(c[0].cvArray, options: c.args.count > 1 ? c[1] : [:]).map {
                        object($0.mapValues(\.kilograms))
                    })
            case "resolveSetRir":
                return try engine.resolveEffort(
                    row: c[0], set: c[1], entry: c[2], workout: c[3],
                    anchors: c[4].cvObject.mapValues { .kilograms($0.cvNumber) },
                    options: c[5])
            case "estimateSetRir":
                return try engine.estimateEffort(
                    set: c[0], anchor: .kilograms(c.number(1)), unit: c[2].cvText.flatMap(MassUnit.init(rawValue:)))
            case "halfLifeDecay": return try num(engine.decay(age: c.number(0), halfLife: c.number(1)))
            case "fatigueHalfLifeOf": return try num(engine.halfLife(muscle: c.text(0)))
            case "rirWeightFor": return try num(engine.weightForEffort(c[0] == .null ? nil : c.number(0)))
            default: return unknown(c)
            }
        }
    }
    func testCardioGoals() throws {
        let g = try CardioGoals()
        try verify("cardio-goals") { c in
            switch c.op {
            case "kindOfName": return str(CardioKind.classify(name: c[0].cvText, equipment: c[1].cvText)?.rawValue)
            case "kindOfSport": return str(CardioGoals.kind(sport: c.text(0)))
            case "kindOfEntry": return str(g.kind(entry: c[0], profile: c[1]))
            case "cardioWeekTotals":
                return .array(g.weeklyTotals(c[0], today: c[1]["today"]!.cvText!, timeZone: fixtureZone))
            case "goalValue": return num(CardioGoals.value(week: c[0], goal: c[1]))
            case "cardioGoalsOf": return .array(CardioGoals.goals(c[0]))
            case "readGoal": return CardioGoals.read(c[0])
            case "unitsOf": return array(CardioGoals.units(kind: c.text(0)))
            case "withCardioGoals":
                let p = CardioGoals.replacing(in: c[0], goals: c[1].cvArray)
                mutations(c, index: 0, actual: p)
                return p
            case "shownUnit": return str(CardioGoals.shownUnit(goal: c[0], profile: c[1]))
            case "fromShown": return num(CardioGoals.fromShown(c.number(0), unit: c.text(1)))
            case "toShown": return num(CardioGoals.toShown(c.number(0), unit: c.text(1)))
            case "suggestedShown": return num(CardioGoals.suggested(kind: c.text(0), unit: c.text(1)))
            case "entryCardio":
                let (m, k) = g.entryCardio(c[0])
                return ["min": num(m), "km": num(k)]
            default: return unknown(c)
            }
        }
    }
    func testForgottenWorkout() throws {
        typealias F = ForgottenWorkout
        try verify("forgotten-workout") { c in
            switch c.op {
            case "decideForgotten":
                let d = c[0]
                return F.decide(
                    d["A"], now: d["now"]?.cvNumber ?? fixtureNow, preferences: .init(d["prefs"] ?? [:]),
                    leaveGym: d.cvFlag("leaveGym"), leftAt: d["leftAt"]?.cvNumber ?? 0,
                    askedAt: d["askedAt"]?.cvNumber ?? 0, snoozeAt: d["snoozeAt"]?.cvNumber ?? 0,
                    activeAt: d["activeAt"]?.cvNumber ?? 0, resting: d.cvFlag("resting"),
                    rest: d["restSec"]?.cvNumber ?? 90)
            case "keepGoingPatch": return F.keepGoing(now: c.number(0))
            case "leaveGymOn": return .bool(F.Preferences(c[0]).leaveEnabled(reminderOn: c[1].cvTruthy))
            case "honestEnd":
                return num(
                    F.honestEnd(c[0], rest: c[1]["restSec"]?.cvNumber ?? 90, now: c[1]["now"]?.cvNumber ?? fixtureNow))
            case "usualRestSec": return num(F.usualRest(last: c[0], default: c.number(1)))
            case "lastSetOf": return F.lastSet(c[0])
            case "idleSince": return num(F.idleSince(c[0]))
            case "readForgottenPrefs": return F.DeviceState(c[0].cvObject).preferences.record
            case "writeForgottenPrefs":
                var s = F.DeviceState(c[1].cvObject)
                let r = s.writePreferences(c[0]).record
                mutations(c, index: 1, actual: .object(s.values))
                return r
            case "forgottenForWatch": return F.Preferences(c[0]).watchSnapshot(reminderOn: c[1].cvTruthy)
            case "writeForgottenState":
                var s = F.DeviceState(c[2].cvObject)
                let r = s.writeReminder(for: c[0], patch: c[1])
                mutations(c, index: 2, actual: .object(s.values))
                return r
            case "readForgottenState": return F.DeviceState(c[1].cvObject).reminderState(for: c[0])
            case "reopenRecord":
                return F.reopenRecord(
                    profile: c[0], active: c[1], saved: c[2], now: c[3].cvNum("now"),
                    reason: c[3]["reason"]?.cvText ?? "idle")
            case "saveReopen":
                var s = F.DeviceState(c[1].cvObject)
                s.saveReopen(c[0])
                mutations(c, index: 1, actual: .object(s.values))
                return .null
            case "readReopen": return F.DeviceState(c[0].cvObject).reopen(now: c.number(1))
            case "canReopen": return .bool(F.canReopen(c[0], record: c[1], now: c.number(2)))
            case "applyReopen":
                var s = c[0]
                let changed = F.applyReopen(profile: &s, record: c[1], now: c.args.count > 2 ? c.number(2) : fixtureNow)
                mutations(c, index: 0, actual: s)
                return .bool(changed)
            default: return unknown(c)
            }
        }
    }
}

extension CardioParityTests {
    func testCircuit() throws {
        let engine = try Circuit()
        typealias C = CircuitClock
        try verify("circuit") { c in
            let i = { (j: Int) in Int(c.number(j)) }
            let indices = { (x: J) in x.cvArray.map { Int($0.cvNumber) } }
            switch c.op {
            case "cleanCircuit": return try engine.clean(c[0])
            case "defaultCircuit": return try engine.defaults(mode: c.text(0))
            case "setCircuit":
                let out = try J.array(engine.setConfig(c[2], group: c.text(1), entries: c[0].cvArray))
                mutations(c, index: 0, actual: out)
                return out
            case "circuitOf":
                return try engine.config(in: c[0].cvArray, indices: indices(c[1]), onTarget: c[2].cvFlag("onTarget"))
            case "roundsPerStation": return try num(Double(engine.roundsPerStation(config: c[0], stations: i(1))))
            case "stationsOf": return try .array(engine.stations(entries: c[0].cvArray, indices: indices(c[1])))
            case "stepCount":
                let n = C.count(config: c[0], stations: i(1))
                return n.isInfinite ? "Infinity" : num(n)
            case "stepAt": return C.step(config: c[0], stations: c[1].cvArray, index: i(2))
            case "plannedLength": return num(C.plannedLength(config: c[0], stations: c[1].cvArray))
            case "nextWorkAfter": return C.nextWork(config: c[0], stations: c[1].cvArray, after: i(2))
            case "startRun":
                let o = c[0]
                return try engine.start(
                    config: o["cfg"]!, stations: o.cvRows("stations"), indices: indices(o["unit"] ?? []),
                    workoutID: o["wid"], group: o["sg"], roundRest: o["roundRest"]?.cvNumber ?? 0, now: c.number(1))
            case "tickRun": return C.advance(c[0], action: .tick, now: c.number(1))
            case "leftOf": return num(C.left(c[0], now: c.number(1)))
            case "doneStep": return C.advance(c[0], action: .done, now: c.number(1))
            case "runStep": return C.step(c[0])
            case "stopRun": return C.advance(c[0], action: .stop, now: c.number(1))
            case "runResult":
                return try engine.result(c[0], partialReps: c[1].cvInt("partialReps"), name: c[1]["name"]?.cvText ?? "")
            case "pauseRun": return C.advance(c[0], action: .pause, now: c.number(1))["run"]!
            case "resumeRun": return C.advance(c[0], action: .resume, now: c.number(1))["run"]!
            case "skipStep": return C.advance(c[0], action: .skip, now: c.number(1))
            case "logStation":
                let out = try engine.logStation(entries: c[0].cvArray, station: c[1], round: i(2), work: c[3])
                mutations(c, index: 0, actual: .array(out))
                return .null
            case "trimUnlogged":
                let out = try engine.trimUnlogged(entries: c[0].cvArray, indices: indices(c[1]))
                mutations(c, index: 0, actual: .array(out))
                return .null
            case "nextProgram": return try engine.nextProgram(config: c[0], result: c[1])
            case "programAdvance": return try engine.programAdvance(config: c[0], result: c[1], routineID: c[2])
            case "applyProgramAdvances":
                var rs = c[0].cvArray
                let n = try engine.applyAdvances(routines: &rs, circuits: c[1].cvArray)
                mutations(c, index: 0, actual: .array(rs))
                return num(Double(n))
            case "withoutAdvances": return try .array(engine.withoutAdvances(c[0].cvArray))
            case "previousResult":
                return try engine.previousResult(workouts: c[0].cvArray, result: c[1], excluding: c[2])
            case "compareResult": return try engine.compare(c[0], previous: c[1])
            case "stationSuggestions": return try .array(engine.suggestions(run: c[0], entries: c[1].cvArray))
            case "lockCues":
                return C.lockCues(c[0]) { s, id in
                    guard let s else { return "Time" }
                    return (s["k"] == "work" ? "Go " : "Rest ") + (c[1][id ?? ""]?.cvText ?? "")
                }
            case "rememberRegular", "restoreRegular":
                let out =
                    try c.op == "rememberRegular"
                    ? engine.rememberRegular(c[0].cvArray) : engine.restoreRegular(c[0].cvArray)
                mutations(c, index: 0, actual: .array(out))
                return .array(out)
            case "circuitClock": return C.clock(c[0], now: c.number(1))
            case "elapsedOf": return num(C.elapsed(c[0], now: c.number(1)))
            case "stepEndsAt": return num(C.endsAt(c[0]))
            case "stationNow": return C.station(c[0], index: i(1))
            case "finishedAsPlanned": return .bool(engine.finishedAsPlanned(c[0]))
            default: return unknown(c)
            }
        }
    }
}
