// SPDX-License-Identifier: AGPL-3.0-only
// Port of openGym frontend/src/lib/plates.property.test.js @ e4a68a94
import XCTest

@testable import OpenGymCore

/// An enumeration of all sums from a small rack, independent of the calculator's suffix table.
private func reachable(_ stock: [Double: Int]) -> [Int: Int] {
    var options = [0: 0]
    for (w, count) in stock {
        let prior = options
        for (sum, used) in prior {
            for k in 1...count {
                let target = sum + k * Int(w * 4)
                options[target] = min(options[target] ?? Int.max, used + k)
            }
        }
    }
    return options
}
private struct PlateRandom {
    var state: UInt64 = 1_809_473_705
    mutating func pick(_ upper: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(upper))
    }
}

final class PlatePropertyTests: XCTestCase {
    func testBoundedKnapsackAgainstExhaustiveReachability() {
        var rng = PlateRandom()
        for unit in MassUnit.allCases {
            for _ in 0..<300 {
                var inv = PlateInventory(unit, lists: [unit.rawValue: ["25": 0]])
                for size in inv.sizes where rng.pick(3) == 0 {
                    inv.setPairs(Double(1 + rng.pick(3)), of: size, timestamp: 0)
                }
                let w = Double(rng.pick(32001)) / 100
                let target = Mass(w, unit: unit)
                let calculator = PlateCalculator(inv)
                let stack = calculator.stack(for: target)
                let values = stack.plates.map { $0.value(in: unit) }
                XCTAssertEqual(values, values.sorted(by: >))
                let loaded = values.reduce(0, +)
                let missing = stack.missing.value(in: unit)
                XCTAssertEqual(loaded + missing, w, accuracy: 1e-9)
                XCTAssertLessThanOrEqual(loaded, w)
                for (size, used) in Dictionary(grouping: values, by: { $0 }) {
                    XCTAssertLessThanOrEqual(used.count, inv.pairs[size] ?? 0)
                }
                let best = reachable(inv.pairs)
                let ticks = Int(floor(w * 4))
                let heaviest = best.keys.filter { $0 <= ticks }.max()!
                XCTAssertEqual(Int(loaded * 4), heaviest)
                var greedy = ticks
                for (size, count) in inv.pairs.sorted(by: { $0.key > $1.key }) {
                    let q = Int(size * 4)
                    greedy -= min(greedy / q, count) * q
                }
                if greedy > 0 { XCTAssertEqual(values.count, best[heaviest]) }

                let newSize = inv.sizes[rng.pick(inv.sizes.count)]
                inv.setPairs(Double((inv.pairs[newSize.value(in: unit)] ?? 0) + 1), of: newSize, timestamp: 1)
                let better = PlateCalculator(inv).stack(for: target)
                XCTAssertLessThanOrEqual(better.missing.value(in: unit), missing + 1e-9)
            }
        }
    }

    func testPerSideSingleStackAndMultisetChanges() throws {
        var rng = PlateRandom()
        for unit in MassUnit.allCases {
            let inv = PlateInventory(unit)
            let calc = PlateCalculator(inv)
            let sizes = inv.sizes
            for _ in 0..<300 {
                let w = Mass(Double(rng.pick(1200) + 1) / 4, unit: unit)
                let base = Mass(Double([0, 10, 15, 20][rng.pick(4)]), unit: unit)
                let row = try XCTUnwrap(calc.row(kind: .pairs, total: w, base: base))
                if w.value(in: unit) <= base.value(in: unit) {
                    XCTAssertTrue(row.barOnly)
                } else {
                    let loaded = row.stack.plates.map { $0.value(in: unit) }.reduce(0, +)
                    XCTAssertEqual(
                        base.value(in: unit) + 2 * (loaded + row.stack.missing.value(in: unit)),
                        w.value(in: unit), accuracy: 0.020000001)
                }
                XCTAssertNil(calc.row(kind: .none, total: w, base: base))
                XCTAssertNil(calc.row(kind: .pairs, total: Mass(0, unit: unit), base: base))
                let one = try XCTUnwrap(calc.row(kind: .single, total: w, base: Mass(0, unit: unit)))
                for (size, used) in Dictionary(grouping: one.stack.plates, by: { $0.value(in: unit) }) {
                    XCTAssertLessThanOrEqual(used.count, 2 * (inv.pairs[size] ?? 0))
                }
                XCTAssertLessThanOrEqual(one.stack.missing.value(in: unit), calc.stack(for: w).missing.value(in: unit))
                let a = (0..<rng.pick(11)).map { _ in sizes[rng.pick(sizes.count)] }
                let b = (0..<rng.pick(11)).map { _ in sizes[rng.pick(sizes.count)] }
                let change = calc.delta(from: a, to: b)
                var after = a
                for plate in change.strip {
                    after.remove(at: try XCTUnwrap(after.firstIndex(of: plate)))
                    XCTAssertFalse(change.add.contains(plate))
                }
                after += change.add
                XCTAssertEqual(after.map { $0.value(in: unit) }.sorted(), b.map { $0.value(in: unit) }.sorted())
            }
        }
    }
}
