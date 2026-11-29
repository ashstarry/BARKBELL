// SPDX-License-Identifier: AGPL-3.0-only
// openGym plates, bar, bw-load, warmup-ramp, warmup-snap tests @ e4a68a94
import Foundation
import XCTest

@testable import OpenGymCore

private typealias J = JSONValue
private struct Fixture: Decodable {
    let operation: String
    let input, expected: J
}
private struct BadOperation: Error { let name: String }

private func movement(_ ex: J?) -> ExerciseMovement {
    ExerciseMovement(
        id: ex?["id"]?.cvText ?? "", name: ex?["n"]?.cvText ?? "",
        bodyPart: ex?["bp"]?.cvText ?? "", equipment: ex?["eq"]?.cvText ?? "",
        category: ex?["cat"]?.cvText ?? "")
}
private func mass(_ v: J?, _ unit: MassUnit) -> Mass? {
    guard let v, v != .null, let n = v.loadNumber else { return nil }
    return Mass(n, unit: unit)
}
private func json(_ v: Mass?, _ unit: MassUnit) -> J { v.map { .number($0.value(in: unit)) } ?? .null }
private func masses(_ a: [Mass], _ unit: MassUnit) -> J { .array(a.map { json($0, unit) }) }
private func grid(_ v: J?, _ unit: MassUnit) -> LoadGrid {
    if v?["floorToTen"] == true {
        return .custom { w in Mass(floor(w.value(in: unit) / 10) * 10, unit: unit) }
    }
    if let profile = v?["profile"] {
        return LoadingProfile(record: profile).grid(for: movement(v?["ex"]), slot: v?["slot"] ?? [:])
    }
    if case .array(let a) = v { return .owned(a.compactMap { mass($0, unit) }) }
    return .step(mass(v, unit))
}
private func inventory(_ S: J, _ unit: MassUnit) -> PlateInventory {
    PlateInventory(unit, lists: S["plates"]?.cvObject.mapValues(\.cvObject) ?? [:])
}
private func bar(_ S: J, _ unit: MassUnit) -> BarSettings {
    BarSettings(
        unit: unit,
        defaults: S["barDefaults"]?.cvObject.mapValues { $0.cvObject.compactMapValues(\.loadNumber) } ?? [:],
        overrides: S["barWeights"]?.cvObject.compactMapValues(\.loadNumber) ?? [:])
}
private func encoded<T: Encodable>(_ x: T) throws -> J {
    try JSONDecoder().decode(J.self, from: JSONEncoder().encode(x))
}
private func toRung(_ r: J) -> WarmupRung {
    WarmupRung(
        percent: r["wb"] == true ? nil : r["wp"]?.loadNumber ?? 0,
        reps: Int(r["r"]?.loadNumber ?? 1))
}
private func rungJSON(_ r: WarmupRung) -> J {
    var fields: [String: J] = ["r": .number(Double(r.reps))]
    if let pct = r.percent { fields["wp"] = .number(pct) } else { fields["wb"] = true }
    return .object(fields)
}
private func sourceJSON(_ s: WarmupRamp.Source) -> J {
    switch s {
    case .none: return ["kind": "none"]
    case .count: return ["kind": "count"]
    case .auto: return ["kind": "auto"]
    case .own(let rows): return ["kind": "own", "rows": .array(rows.map(rungJSON))]
    }
}
private func rowJSON(_ row: PlateCalculator.Row?, _ unit: MassUnit) -> J {
    guard let row else { return .null }
    var obj: [String: J] = [
        "kind": .string(row.kind.rawValue), "perSide": json(row.perSide, unit), "barOnly": .bool(row.barOnly),
        "plates": masses(row.stack.plates, unit), "missing": json(row.stack.missing, unit),
    ]
    if let bar = row.underBar {
        obj["underBar"] = true
        obj["bar"] = json(bar, unit)
    }
    return .object(obj)
}

final class LoadingGoldenTests: XCTestCase {
    private func compare(_ module: String, using run: (Fixture) throws -> J) throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: module, withExtension: "json", subdirectory: "Golden"))
        let cases = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url))
        XCTAssertFalse(cases.isEmpty)
        for (index, item) in cases.enumerated() {
            let actual = try item.operation == "upstream" ? originalCall(item.input) : run(item)
            if actual != item.expected {
                XCTFail(
                    "\(module)[\(index)] \(item.operation), input \(item.input)\nexpected \(item.expected)\nactual \(actual)"
                )
                return
            }
        }
    }

    func testBar() throws {
        try compare("bar") { c in
            let p = c.input
            let S = p["S"] ?? [:]
            let unit = MassUnit(rawValue: (S["unit"] ?? p["unit"])?.cvText ?? "") ?? .kg
            if c.operation == "split" {
                guard let total = mass(p["total"], unit) else { return .null }
                return json(BarSettings.split(total: total, bar: mass(p["base"], unit)), unit)
            }
            guard c.operation == "profile" else { throw BadOperation(name: c.operation) }
            let bars = bar(S, unit)
            let eq = p["eq"]!.cvText!
            let id = p["id"]!.cvText!
            var edit = bars
            var reset = bars
            edit.setDefault(bars.overrides[id].map { Mass($0, unit: unit) }, equipment: eq)
            reset.restoreDefaults()
            return [
                "effective": json(bars.weight(for: id, equipment: eq), unit), "base": json(bars.typeWeight(eq), unit),
                "builtIn": json(bars.standard(eq), unit), "uses": .bool(BarSettings.types.contains(eq)),
                "has": .bool((bars.overrides[id] ?? -1) >= 0), "noBar": .bool(bars.overrides[id] == 0),
                "picks": masses(bars.quickPicks, unit), "edit": try encoded(edit.defaults),
                "reset": try encoded(reset.defaults),
            ]
        }
    }

    func testPlates() throws {
        try compare("plates") { c in
            let p = c.input
            let S = p["S"] ?? [:]
            let unit = MassUnit(rawValue: S["unit"]?.cvText ?? "") ?? .kg
            let inv = inventory(S, unit)
            let calc = PlateCalculator(inv)
            let w = p["w"]?.loadNumber ?? 0
            let weight = Mass(w, unit: unit)
            switch c.operation {
            case "editor":
                var edit = inv
                var remove = inv
                var reset = inv
                edit.setPairs(2.6, of: weight, timestamp: 10)
                remove.remove(weight, timestamp: 11)
                reset.reset(timestamp: 12)
                let stock: [J] = inv.pairs.sorted { $0.key > $1.key }.map {
                    ["w": .number($0.key), "n": .number(Double($0.value))]
                }
                return [
                    "inventory": .array(stock), "owns": .bool(inv.isCustom), "sizes": masses(inv.sizes, unit),
                    "valid": .bool(PlateInventory.accepts(weight)), "pairs": .number(Double(inv.pairs[w] ?? 0)),
                    "standard": .bool(PlateInventory(unit).sizes.contains(weight)), "changed": try encoded(edit.lists),
                    "removed": try encoded(remove.lists), "reset": try encoded(reset.lists),
                ]
            case "stack":
                let s = calc.stack(for: weight)
                return ["plates": masses(s.plates, unit), "missing": json(s.missing, unit)]
            case "row":
                let base = mass(p["base"], unit)!
                let kind = PlateLoading(rawValue: p["kind"]!.cvText!)!
                let row = calc.row(kind: kind, total: weight, base: base)
                let next = calc.row(kind: kind, total: Mass(w + 5, unit: unit), base: base)
                let d = calc.delta(from: row?.stack.plates ?? [], to: next?.stack.plates ?? [])
                return [
                    "row": rowJSON(row, unit), "same": .bool(row?.sameLoad(as: next) ?? false),
                    "delta": ["strip": masses(d.strip, unit), "add": masses(d.add, unit)],
                ]
            case "kind":
                let choice = PlateLoading.stored(p["override"])
                let k = PlateLoading.resolve(
                    equipment: movement(p["ex"]).equipment, bodyweight: p["cfg"]?["bodyweight"]?.loadBool,
                    override: choice)
                return [
                    "kind": .string(k.rawValue), "choice": choice.map { .string($0.rawValue) } ?? .null,
                    "updated": PlateLoading.setting(choice, timestamp: 25),
                ]
            case "profileGrid":
                let profile = LoadingProfile(record: S)
                let g = profile.grid(for: movement(p["ex"]), slot: p["cfg"]!)
                if case .step(let s) = g { return ["step": json(s, unit)] }
                return ["load": json(g.dropLoad(at: weight), unit)]
            case "drop":
                let ex = movement(p["ex"])
                let base = bar(S, unit).base(for: ex.id, equipment: ex.equipment)
                let drop = LoadGrid.forExercise(
                    owned: nil, plates: calc, kind: .resolve(equipment: ex.equipment), base: base,
                    increment: mass(p["inc"], unit)!)
                switch drop {
                case .step(let s): return ["step": json(s, unit)]
                case .plates(let rack, let kind, let b):
                    return ["load": json(rack.dropLoad(weight, kind: kind, base: b), unit)]
                case .owned, .custom: throw BadOperation(name: c.operation)
                }
            default: throw BadOperation(name: c.operation)
            }
        }
    }

    func testWarmupSnap() throws {
        try compare("warmup-snap") { c in
            let p = c.input
            let unit = MassUnit(rawValue: p["unit"]?.cvText ?? "") ?? .kg
            if c.operation == "marker" { return .bool(WarmupRung.isMarked(p["row"]!)) }
            let x = mass(p["x"], unit)!
            let g = grid(p["grid"], unit)
            switch c.operation {
            case "snap": return json(g.snapDown(x), unit)
            case "rung": return json(toRung(p["rung"]!).weight(work: x, grid: g, base: mass(p["base"], unit)), unit)
            default: throw BadOperation(name: c.operation)
            }
        }
    }

    func testWarmupRamp() throws {
        try compare("warmup-ramp") { c in
            let p = c.input
            let unit = MassUnit(rawValue: p["unit"]?.cvText ?? "") ?? .kg
            let ex = movement(p["ex"])
            switch c.operation {
            case "rungs":
                let r = WarmupRamp.rungs(
                    work: mass(p["w"], unit)!, bar: mass(p["bar"], unit), compound: p["compound"] == true,
                    bodyweight: p["bw"] == true, assisted: p["assisted"] == true)
                return .array(r.map(rungJSON))
            case "insert":
                let cfg = p["cfg"]!
                let mode = WarmupRamp.LoggingMode(rawValue: p["mode"]!.cvText!)!
                return .array(
                    WarmupRamp.inserting(
                        in: p.cvRows("rows"), mode: mode, slot: cfg, unit: unit,
                        grid: grid(p["step"], unit), assisted: cfg["assisted"] == true))
            case "reramp":
                return .array(
                    WarmupRamp.reramp(
                        p.cvRows("rows"), unit: unit, grid: grid(p["step"], unit),
                        assisted: p["assisted"] == true, live: p["live"] == true))
            case "summary":
                return .string(WarmupRamp.summary(p.cvRows("rows").map(toRung), barLabel: p["label"]!.cvText!))
            case "same": return .bool(WarmupRamp.sameSavedRows(p.cvRows("a"), p.cvRows("b")))
            case "compound": return .bool(WarmupRamp.isCompound(ex))
            case "session":
                let slot = p["cfg"]!
                let session = p.cvRows("rows")
                let opts = p["opts"]!
                let setting = WarmupRamp.Setting(rawValue: p["S"]!["warmupAuto"]!.cvText!) ?? .off
                let s = WarmupRamp.source(for: ex, slot: slot, setting: setting)
                let block = WarmupRamp.block(
                    for: ex, slot: slot, rows: session, setting: setting, unit: unit,
                    grid: grid(opts["grid"], unit), base: mass(opts["floor"], unit))
                return [
                    "source": sourceJSON(s), "block": block.map(J.array) ?? .null,
                    "applied": .array(WarmupRamp.applying(block, to: session)),
                ]
            case "rows":
                let base = mass(p["floor"], unit)
                let w = mass(p["w"], unit)!
                let rows = WarmupRamp.rows(
                    p.cvRows("rungs").map(toRung), work: w, grid: grid(p["grid"], unit),
                    base: base, perSide: p["perSide"] == true)
                let saved = WarmupRamp.saved(from: rows + [["w": p["w"]!, "r": 5]], unit: unit, base: base)
                return ["rows": .array(rows), "saved": saved.map { .array($0.map(rungJSON)) } ?? .null]
            case "clean": return WarmupRamp.clean(p["value"]!).map(rungJSON) ?? .null
            default: throw BadOperation(name: c.operation)
            }
        }
    }

    func testBodyweight() throws {
        try compare("bw-load") { c in
            let p = c.input
            let ex = movement(p["ex"])
            let unit = MassUnit(rawValue: p["unit"]?.cvText ?? "") ?? .kg
            switch c.operation {
            case "enabled": return .bool(BodyweightLoad.enabled(in: ["volumeBodyweight": p["flag"]!]))
            case "exercise": return try encoded(BodyweightLoad.contribution(for: ex))
            case "weighIn":
                let s = p["session"]!
                let weights = BodyweightLoad.Timeline(
                    records: p.cvRows("records"), unit: unit, timeZone: TimeZone(identifier: "America/Los_Angeles")!)
                let start = s["start"]?.loadNumber.map { Date(timeIntervalSince1970: $0 / 1000) }
                return json(weights.weight(checkIn: mass(s["bw"], unit), start: start, day: s["d"]?.cvText), unit)
            case "volume":
                let S = p["S"]!
                let s = p["session"]!
                let entry = s.cvRows("entries")[0]
                return .number(
                    BodyweightLoad.volume(
                        entry: entry, exercise: ex,
                        bodyweight: S["volumeBodyweight"] == true ? mass(s["bw"], unit) : nil, unit: unit,
                        includeWarmups: S["volumeWarmups"] == true))
            default: throw BadOperation(name: c.operation)
            }
        }
    }
}

// Replay inputs captured while the original Vitest suites exercised the module boundaries.
// The test oracle stays in the generated JSON. Adapters only translate old record shapes to the public API.
private func originalCall(_ input: J) throws -> J {
    let args = input.cvRows("args")
    func arg(_ i: Int) -> J { args.indices.contains(i) ? args[i] : .null }
    let a = arg(0)
    let b = arg(1)
    let c = arg(2)
    let d = arg(3)
    let unit = MassUnit(rawValue: (a["unit"] ?? b)?.cvText ?? "") ?? .kg
    let profile = LoadingProfile(record: a)
    let ex = movement(input["ex"])
    let name = input["name"]!.cvText!
    let stamp = 1795608000000.0
    func weight(_ value: J) -> Mass { mass(value, unit) ?? Mass(0, unit: unit) }
    func number(_ v: Mass?) -> J { json(v, unit) }
    func rack(_ raw: J) -> PlateCalculator {
        var counts: [String: J] = ["25": 0]
        for item in raw.cvArray { counts[String(item.cvNum("w"))] = item["n"] }
        return PlateCalculator(PlateInventory(unit, lists: [unit.rawValue: counts]))
    }
    func decodedRow(_ row: J) -> PlateCalculator.Row? {
        guard let kind = PlateLoading(rawValue: row["kind"]?.cvText ?? "") else { return nil }
        return .init(
            kind: kind, barOnly: row["barOnly"] == true, underBar: mass(row["bar"], unit),
            perSide: weight(row["perSide"] ?? 0),
            stack: .init(plates: row.cvRows("plates").map(weight), missing: weight(row["missing"] ?? 0)))
    }
    var bars = profile.bars
    var inv = profile.calculator.inventory
    let id = b.cvText ?? ""
    let setting = WarmupRamp.setting(in: a)
    switch name {
    case "usesBar": return .bool(BarSettings.types.contains(ex.equipment))
    case "defaultBarWeight": return number(BarSettings(unit: unit).standard(a.cvText ?? ""))
    case "barWeightFor": return number(bars.weight(for: ex.id, equipment: ex.equipment))
    case "hasBarOverride": return .bool(bars.hasOverride(id))
    case "isNoBar": return .bool(bars.hasNoBar(id))
    case "ownBarDefault": return number(bars.ownDefault(id))
    case "barTypeWeight": return number(bars.typeWeight(id))
    case "withBarDefault":
        bars.setDefault(mass(c, unit), equipment: id)
        return try encoded(bars.defaults)
    case "withStandardBars":
        bars.restoreDefaults()
        return try encoded(bars.defaults)
    case "plateSplit": return number(BarSettings.split(total: weight(a), bar: mass(b, unit)))
    case "inventoryFor":
        return .array(
            inv.pairs.sorted { $0.key > $1.key }.map { ["w": .number($0.key), "n": .number(Double($0.value))] })
    case "pairsOf": return .number(Double(inv.pairs[b.loadNumber ?? 0] ?? 0))
    case "ownsPlates": return .bool(inv.isCustom)
    case "plateSizesFor": return masses(inv.sizes, unit)
    case "isPlateSize": return .bool(PlateInventory.accepts(weight(a)))
    case "withPlatePairs":
        inv.setPairs(c.loadNumber ?? 0, of: weight(b), timestamp: args.count < 4 ? stamp : d.cvNumber)
        return try encoded(inv.lists)
    case "withoutPlateSize":
        inv.remove(weight(b), timestamp: args.count < 3 ? stamp : c.cvNumber)
        return try encoded(inv.lists)
    case "withStandardPlates":
        inv.reset(timestamp: args.count < 2 ? stamp : b.cvNumber)
        return try encoded(inv.lists)
    case "withLoadKind":
        var map = a.cvObject
        map[id] = PlateLoading.setting(.stored(c), timestamp: d.cvNumber)
        return .object(map)
    case "loadKindOf": return PlateLoading.stored(a).map { .string($0.rawValue) } ?? .null
    case "plateStack":
        let stack = rack(b).stack(for: weight(a))
        return ["plates": masses(stack.plates, unit), "missing": number(stack.missing)]
    case "plateDelta":
        let delta = profile.calculator.delta(from: a.cvArray.map(weight), to: b.cvArray.map(weight))
        return ["strip": masses(delta.strip, unit), "add": masses(delta.add, unit)]
    case "loadKindFor": return .string(profile.kind(for: ex, slot: b).rawValue)
    case "baseWeightFor": return number(bars.base(for: ex.id, equipment: ex.equipment))
    case "rowLoad":
        guard let kind = PlateLoading(rawValue: a.cvText ?? "") else { return .null }
        return rowJSON(rack(d).row(kind: kind, total: weight(b), base: weight(c)), unit)
    case "sameLoad": return .bool(decodedRow(a)?.sameLoad(as: decodedRow(b)) ?? false)
    case "dropGrid":
        let g = profile.grid(for: ex, slot: b)
        let target = weight(input["at"] ?? 0)
        switch g {
        case .step(let s): return number(s)
        case .plates(let p, let kind, let base): return number(p.dropLoad(target, kind: kind, base: base))
        default: return number(g.snapDown(target))
        }
    case "bodyLoadOf": return try encoded(BodyweightLoad.contribution(for: ex))
    case "bodyweightFor":
        let timeline = BodyweightLoad.Timeline(
            records: b.cvRows("bodyweight"), unit: unit, timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        let start = a["start"]?.loadNumber.map { Date(timeIntervalSince1970: $0 / 1000) }
        return number(timeline.weight(checkIn: mass(a["bw"], unit), start: start, day: a["d"]?.cvText))
    case "countsBodyweight": return .bool(BodyweightLoad.enabled(in: a))
    case "isCompoundEx": return .bool(WarmupRamp.isCompound(ex))
    case "warmupAutoOf": return .string(setting.rawValue)
    case "warmupModeOf": return WarmupRamp.mode(of: a).map { .string($0.rawValue) } ?? .null
    case "warmupSource": return sourceJSON(WarmupRamp.source(for: ex, slot: b, setting: setting))
    case "ownRowsOf": return .array(WarmupRamp.ownRows(of: a).map(rungJSON))
    case "ownRowsFromSession":
        return WarmupRamp.saved(from: a.cvArray, unit: unit, base: mass(b, unit)).map { .array($0.map(rungJSON)) }
            ?? .null
    case "cleanOwnRow": return WarmupRamp.clean(a).map(rungJSON) ?? .null
    case "warmupBlock", "withWarmupBlock":
        let u = MassUnit(rawValue: d["unit"]?.cvText ?? "") ?? .kg
        let block = WarmupRamp.block(
            for: ex, slot: b, rows: c.cvArray, setting: setting, unit: u,
            grid: grid(d["grid"], u), base: mass(d["floor"], u))
        if name == "warmupBlock" { return block.map(J.array) ?? .null }
        return .array(WarmupRamp.applying(block, to: c.cvArray))
    case "rungRows":
        return .array(
            WarmupRamp.rows(
                a.cvArray.map(toRung), work: weight(b["work"]!), grid: grid(b["grid"], unit),
                base: mass(b["floor"], unit), perSide: b["perSide"] == true))
    case "autoRungs":
        return .array(
            WarmupRamp.rungs(
                work: weight(a["work"]!), bar: mass(a["bar"], unit), compound: a["compound"] == true,
                bodyweight: a["bw"] == true, assisted: a["assisted"] == true
            ).map(rungJSON))
    case "rungWeight": return number(toRung(a).weight(work: weight(b), grid: grid(c, unit), base: mass(d, unit)))
    case "snapDown": return number(grid(b, unit).snapDown(weight(a)))
    case "isRungRow": return .bool(WarmupRung.isMarked(a))
    default: throw BadOperation(name: name)
    }
}
