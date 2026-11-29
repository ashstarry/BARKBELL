// SPDX-License-Identifier: AGPL-3.0-only
import CardEngine
import Foundation
import XCTest

private struct SequenceRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var x = state
        x = (x ^ (x >> 30)) &* 0xbf58476d1ce4e5b9
        x = (x ^ (x >> 27)) &* 0x94d049bb133111eb
        return x ^ (x >> 31)
    }
}

final class EngineInvariantTests: XCTestCase {
    private let catalog = try! CardCatalog()
    private let seeds = 1...2000
    private struct Draw {
        let step: Int, pack: Pack, copies: [CardCopy], binder: CardCollection
    }
    private func openings(seed: Int, withWish: Bool = true, inspect: (Draw) -> Void) throws {
        var rng = SequenceRNG(state:UInt64(seed)), binder = CardCollection()
        let opener = PackOpener(catalog:catalog)
        if withWish { binder.wish(for:catalog.cards.randomElement(using:&rng)) }
        for step in 1...40 {
            let pack = Pack(PackType.allCases.randomElement(using:&rng)!,related:[Trait.allCases.randomElement(using:&rng)!])
            let seal = opener.seal(pack,using:&rng)
            let copies = try opener.openSealed(seal,type:pack.type,collection:&binder)
            inspect(.init(step:step,pack:pack,copies:copies,binder:binder))
        }
    }
    func testPackSize() throws {
        let opener = PackOpener(catalog:catalog)
        for seed in seeds {
            var rng = SequenceRNG(state:UInt64(seed)), binder = CardCollection()
            for step in 0..<40 {
                let workout = step.isMultiple(of:2)
                let n = workout ? Int.random(in:1...3,using:&rng) : 3
                let type = workout ? [.standard,.advanced].randomElement(using:&rng)! : PackType.allCases.randomElement(using:&rng)!
                let pack = Pack(type,cardCount:n)
                let sealed = opener.seal(pack,using:&rng)
                let cards = try opener.openSealed(sealed,type:type,collection:&binder)
                XCTAssertEqual(cards.count,n)
                XCTAssertTrue(cards.allSatisfy { catalog[$0.id] != nil })
            }
        }
    }
    func testPackFloors() throws {
        for seed in seeds {
            try openings(seed: seed, withWish: seed.isMultiple(of: 2)) { draw in
                let ranks = draw.copies.compactMap { catalog[$0.id]?.rarity }
                switch draw.pack.type {
                case .gold:
                    XCTAssertFalse(ranks.contains(.common), "seed \(seed), pack \(draw.step)")
                    XCTAssertTrue(ranks.contains(.epic) || ranks.contains(.legendary))
                case .advanced:
                    XCTAssertTrue(ranks.contains { $0 != .common })
                case .standard:
                    break
                }
            }
        }
    }
    func testStarsFromCopies() throws {
        var failures = 0
        for seed in seeds {
            var counts: [String:Int] = [:]
            try openings(seed:seed) { draw in
                for copy in draw.copies { counts[copy.id,default:0] += 1 }
                for c in catalog.cards {
                    let n = counts[c.id,default:0], actual = draw.binder.progress(c.id)
                    let expected: Star? = n == 0 ? nil : n < 3 ? .one : n < 6 ? .two : .three
                    if actual.copies != n || actual.star != expected { failures += 1 }
                }
            }
        }
        XCTAssertEqual(failures,0)
    }
    func testWishGuarantee() throws {
        let opener = PackOpener(catalog:catalog)
        var failed = 0
        for seed in seeds {
            var rng = SequenceRNG(state:UInt64(seed)), binder = CardCollection()
            let rarity = Rarity.allCases[(seed-1)/500]
            let limit = [6,12,25,50][(seed-1)/500]
            let wish = try XCTUnwrap(catalog.cards.filter { $0.rarity == rarity }.randomElement(using:&rng))
            binder.wish(for:wish)
            var misses = 0
            // Bound the random trace but always finish with an eligible pack.
            for step in 0...(limit + 40) {
                let type = step == limit + 40 ? PackType.standard : PackType.allCases.randomElement(using:&rng)!
                let eligible = type != .gold || rarity != .common
                let seal = opener.seal(Pack(type),using:&rng)
                let got = try opener.openSealed(seal,type:type,collection:&binder)
                let hit = got.contains { $0.id == wish.id }
                if !eligible && hit { failed += 1 }
                if eligible && misses >= limit && !hit { failed += 1 }
                misses = hit ? 0 : misses + 1
                if binder.misses != misses { failed += 1 }
            }
        }
        XCTAssertEqual(failed,0)
    }
    func testTradableCopies() throws {
        var failures = 0
        for seed in seeds {
            var counts: [String:Int] = [:]
            try openings(seed:seed) { draw in
                for copy in draw.copies { counts[copy.id,default:0] += 1 }
                for c in catalog.cards {
                    let n = counts[c.id,default:0]
                    let kept = n == 0 ? 0 : n < 3 ? 1 : n < 6 ? 3 : 6
                    let actual = draw.binder.progress(c.id).spares
                    if actual < 0 || actual != n-kept { failures += 1 }
                }
            }
        }
        XCTAssertEqual(failures,0)
    }
    func testDeterminism() throws {
        for seed in seeds {
            var first: [[CardCopy]] = [], second: [[CardCopy]] = []
            try openings(seed:seed) { first.append($0.copies) }
            try openings(seed:seed) { second.append($0.copies) }
            XCTAssertEqual(first,second,"seed \(seed)")
        }
    }
    func testWorkoutPackLimits() throws {
        let equipped = try deck(["001","008","041"],[.three,.three,.three],catalog)
        var violations = 0
        let base = date()
        for seed in seeds {
            var rng = SequenceRNG(state:UInt64(seed)), ledger = RewardLedger()
            var golds: [Int:Int] = [:], ranks: [Int:Int] = [:], eligibleToday = 0
            var weeklyScore: [Int: Double] = [:]
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = utc
            for step in 0..<40 {
                let day = step/3, ordinal = step%3
                if ordinal == 0 { eligibleToday = 0 }
                let count = Int.random(in:1...12,using:&rng), minutes = Int.random(in:0...15,using:&rng)
                var workout = session(count)
                workout.start = base.addingTimeInterval(Double(day*86400 + ordinal*3600))
                workout.end = workout.start.addingTimeInterval(3000)
                workout.completionFraction = 1
                workout.sets[0].personalRecord = Bool.random(using:&rng)
                workout.cardio = [segment(Double(minutes))]
                for i in workout.sets.indices { workout.sets[i].restOffsetSeconds=0; workout.sets[i].reps=8 }
                let score = ScoreEngine.score(workout,deck:equipped)
                let id = UUID(uuid:(0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,UInt8(step)))
                let rewards = ledger.settle(id:id,score:score,exit:.finished,using:&rng)
                let records = rewards.filter { $0.reason == .record }
                let rankCount = rewards.filter { $0.reason == .tier }.count
                let drops = rewards.filter { $0.reason != .tier && $0.reason != .attendance }
                ranks[day/7,default:0] += rankCount
                golds[day/7,default:0] += records.count
                if drops.count > 3 || records.count > 1 || golds[day/7,default:0] > 2 ||
                    ranks[day/7,default:0] > 5 || records.contains(where: { $0.pack.type != .gold }) { violations += 1 }
                if count < 6 && minutes < 10 {
                    if !rewards.isEmpty || score.final != 0 { violations += 1 }
                } else {
                    if eligibleToday >= 2 && rewards.contains(where: { $0.reason != .tier }) { violations += 1 }
                    if eligibleToday < 2 && !drops.contains(where: { $0.reason == .workout }) { violations += 1 }
                    weeklyScore[day/7, default: 0] += score.final
                    if ledger.settledPoints(for:id) != score.final ||
                        ledger.weeklyPoints(at:workout.end, calendar:calendar) != weeklyScore[day/7] { violations += 1 }
                    eligibleToday += 1
                }
            }
        }
        XCTAssertEqual(violations,0)
    }

    func testInvalidWorkoutScoresNothing() throws {
        let equipped = try deck(["041"], [.three], catalog)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        var rng = SequenceRNG(state: 7), ledger = RewardLedger()
        let valid = session(6)
        _ = ledger.settle(id: UUID(), score: ScoreEngine.score(valid,deck:equipped), exit:.finished, using:&rng)
        let before = ledger.weeklyPoints(at:valid.end,calendar:calendar)
        XCTAssertGreaterThan(before, 0)
        for sets in 0..<6 {
            var short = session(sets)
            short.completionFraction = 1
            short.cardio = [segment(9.99)]
            let rewards = ledger.settle(id:UUID(),score:ScoreEngine.score(short,deck:equipped),exit:.finished,using:&rng)
            XCTAssertTrue(rewards.isEmpty)
            XCTAssertEqual(ledger.weeklyPoints(at:short.end,calendar:calendar),before)
        }
    }
}
