// SPDX-License-Identifier: AGPL-3.0-only
// b34: OpenGymCore `SupersetFlow`, `SupersetGroups`, `DropPlan` against openGym supersetFlow.js, superset-meta.js,
// history.js and backoff.js at e4a68a94 (golden records from ios/tools/golden/superset.mjs).
import XCTest

@testable import OpenGymCore

final class SupersetTests: XCTestCase {
    private struct Case: Decodable {
        let name: String
        let args: [JSONValue]
        let expected: JSONValue
    }

    private func ints(_ v: JSONValue) -> [Int] {
        guard case .array(let a) = v else { return [] }
        return a.compactMap { if case .number(let n) = $0 { return Int(n) }; return nil }
    }
    private func done(_ v: JSONValue) -> [[Bool]] {
        guard case .array(let a) = v else { return [] }
        return a.map { row in
            guard case .array(let r) = row else { return [] }
            return r.map { $0 == .bool(true) }
        }
    }
    private func units(_ v: JSONValue) -> [[Int]] {
        guard case .array(let a) = v else { return [] }
        return a.map(ints)
    }
    private func num(_ v: JSONValue?) -> Double? { if case .number(let n)? = v { return n }; return nil }
    private func str(_ v: JSONValue?) -> String? { if case .string(let s)? = v { return s }; return nil }
    private func items(_ v: JSONValue) -> [(id: String, item: SupersetGroups.Item)] {
        guard case .array(let a) = v else { return [] }
        return a.map { ($0["id"].flatMap(str) ?? "", SupersetGroups.Item(group: str($0["sg"]), name: str($0["sgName"]), rest: num($0["sgRest"]))) }
    }
    private func json(_ list: [(id: String, item: SupersetGroups.Item)]) -> JSONValue {
        .array(list.map { row in
            var o: [String: JSONValue] = ["id": .string(row.id)]
            if let g = row.item.group { o["sg"] = .string(g) }
            if let n = row.item.name { o["sgName"] = .string(n) }
            if let r = row.item.rest { o["sgRest"] = .number(r) }
            return .object(o)
        })
    }

    func testGoldenAgainstOpenGym() throws {
        let cases = try plannerCases("superset", as: Case.self)
        XCTAssertGreaterThan(cases.count, 6000)
        var seen: [String: Int] = [:]
        for t in cases {
            let a = t.args
            let actual: JSONValue
            switch t.name {
            case "supersetFlowStep":
                actual = SupersetFlow.step(done(a[0]), unit: ints(a[1]), from: Int(num(a[2]) ?? 0)).map {
                    ["unitDone": .bool($0.unitDone), "roundDone": .bool($0.roundDone),
                     "nextIdx": $0.nextIndex.map { .number(Double($0)) } ?? .null]
                } ?? .null
            case "nextUnfinishedUnit":
                actual = SupersetFlow.nextUnfinishedUnit(done(a[0]), units: units(a[1]), from: Int(num(a[2]) ?? 0))
                    .map { .array($0.map { .number(Double($0)) }) } ?? .null
            case "stepUnitIndex":
                actual = .number(Double(SupersetFlow.stepUnitIndex(done(a[0]), units: units(a[1]), from: Int(num(a[2]) ?? 0),
                                                                   direction: Int(num(a[3]) ?? 0), skipDone: a[4] == .bool(true))))
            case "insertionIndexAfterCurrentUnit":
                actual = .number(Double(SupersetFlow.insertionIndexAfterCurrentUnit(units(a[0]), current: Int(num(a[1]) ?? 0),
                                                                                    entryCount: Int(num(a[2]) ?? 0))))
            case "restAfterSet":
                actual = .bool(SupersetFlow.restAfterSet(unitDone: a[0] == .bool(true), lastUnit: a[1] == .bool(true)))
            case "restSecFor":
                guard case .array(let targets) = a[0] else { XCTFail("targets"); continue }
                let rest = targets.map {
                    SupersetFlow.RestTarget(restSeconds: num($0["restSec"]), restOff: $0["restOff"] == .bool(true),
                                            supersetRest: num($0["sgRest"]))
                }
                actual = .number(Double(SupersetFlow.restSeconds(rest, unit: ints(a[1]), defaultSeconds: Int(num(a[2]) ?? 0))))
            case "supersetUnits":
                actual = .array(SupersetGroups.units(items(a[0]).map(\.item.group)).map { .array($0.map { .number(Double($0)) }) })
            case "pairAdjacent":
                let list = items(a[0])
                let paired = try SupersetGroups.pairAdjacent(list.map(\.item), Int(num(a[1]) ?? 0), Int(num(a[2]) ?? 0),
                                                             group: str(a[3]))
                actual = json(zip(list.map(\.id), paired).map { ($0.0, $0.1) })
            case "unpairSuperset":
                let list = items(a[0])
                let out = try SupersetGroups.unpair(list.map(\.item), Int(num(a[1]) ?? 0))
                actual = json(zip(list.map(\.id), out).map { ($0.0, $0.1) })
            case "cleanupSg":
                let list = items(a[0])
                actual = json(zip(list.map(\.id), SupersetGroups.cleanup(list.map(\.item))).map { ($0.0, $0.1) })
            case "supersetMeta":
                let m = SupersetGroups.meta(items(a[0]).map(\.item), unit: ints(a[1]))
                actual = ["name": .string(m.name), "rest": .number(Double(m.rest))]
            case "setSupersetMeta":
                let list = items(a[0])
                let out = SupersetGroups.setMeta(list.map(\.item), group: str(a[1]) ?? "", name: str(a[2]) ?? "", rest: num(a[3]) ?? 0)
                actual = json(zip(list.map(\.id), out).map { ($0.0, $0.1) })
            case "applyIntensifierPlan":
                guard case .array(let rows) = a[0] else { XCTFail("rows"); continue }
                let cfg = a[1]
                let warm = rows.map { $0["phase"] == .string("warmup") }
                let stamped = Set(DropPlan.stampedRows(warmups: warm, lastOnly: cfg["last"] == .bool(true)))
                actual = .array(rows.enumerated().map { i, row in
                    guard stamped.contains(i), case .object(var o) = row else { return row }
                    let drops = DropPlan.chain(from: num(row["w"]) ?? 0, reps: Int(num(row["r"]) ?? 0),
                                               count: Int(num(cfg["count"]) ?? 1), percent: num(cfg["pct"]), grid: num(a[2]))
                    o["type"] = .string("dropset")
                    o["drops"] = .array(drops.map { ["w": .number($0.weight), "r": .number(Double($0.reps))] })
                    return .object(o)
                })
            case "backoffAt":
                actual = .number(DropPlan.backoffAt(num(a[0]) ?? 0, Int(num(a[1]) ?? 0), step: num(a[2]) ?? 0))
            case "backoffWeights":
                actual = .array(DropPlan.backoffWeights(num(a[0]) ?? 0, Int(num(a[1]) ?? 0), step: num(a[2]) ?? 0).map(JSONValue.number))
            case "isBackoff":
                let cfg = a[0]
                actual = .bool(DropPlan.isBackoff(backoff: cfg["backoff"] == .bool(true), mode: str(cfg["mode"]),
                                                  pyramid: { if case .array(let p)? = cfg["pyramid"] { return !p.isEmpty }; return false }(),
                                                  intensifier: str(cfg["intensifier"]?["type"])))
            default:
                XCTFail("unknown case " + t.name); continue
            }
            seen[t.name, default: 0] += 1
            XCTAssertEqual(actual, t.expected, t.name + " " + String(describing: a))
        }
        XCTAssertEqual(Set(seen.keys).count, 16)
    }
}
