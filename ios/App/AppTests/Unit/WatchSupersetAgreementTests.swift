// SPDX-License-Identifier: AGPL-3.0-only
// b34 (`docs/02` §5.57, founder: "手表的对照逻辑要改对"): the wrist predicts a superset's order and its drops on its own
// (WatchLink `WristFlow`, no OpenGymCore on the watch) while the phone runs `TrainingSupersets.swift` over OpenGymCore's
// `SupersetFlow`. These tests run both over generated workouts — pairs, triples, uneven sets, spent members, warm-ups,
// risky resets, planned and on-the-spot drops, misses, undo, GO, moves picked on the wrist, splits — and check that the
// wrist's prediction is always what the phone then sends (no jump back), in both directions, idempotently.
import BarkbellData
import Foundation
import OpenGymCore
import SwiftData
import WatchLink
import XCTest

@testable import BARKBELL

@MainActor final class WatchSupersetAgreementTests: XCTestCase {
    final class Clock {
        var date = Date(timeIntervalSince1970: 1_795_622_400)
    }

    /// A deterministic generator (the same scenarios on every run).
    struct Dice {
        var bits: UInt64
        mutating func next(_ n: Int) -> Int {
            bits = bits &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((bits >> 33) % UInt64(max(1, n)))
        }
        mutating func chance(_ p: Double) -> Bool { Double(next(10_000)) < p * 10_000 }
        mutating func pick<T>(_ list: [T]) -> T { list[next(list.count)] }
    }

    struct Plan {
        var id: String, sets: Int
        var group: String? = nil, rest = 0, gap = 0, drops = 0, percent = 20
    }

    struct Rig {
        let store: TrainingStore
        let port: TrainingWatchPort
        let clock: Clock
        var bridge: PhoneBridge { PhoneBridge(port: port) }
    }

    /// Today's routine replaced by `moves` (superset groups, rests, resets and finishers as given), started.
    private func rig(_ moves: [Plan], unit: String = "kg") throws -> Rig {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let clock = Clock()
        let cards = try CardStore(container: db, seed: 34, now: { clock.date })
        let store = try TrainingStore(container: db, cards: cards, now: { clock.date })
        var setup = try store.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.sex = "female"
        setup.trainingDays = Array(1...7)
        setup.cardioPreference = "none"
        setup.weightUnit = unit
        store.chooseVenue("gym", in: &setup)
        try store.completeSetup(setup)
        let routineID = try XCTUnwrap(store.nextWorkout?.routineID)
        let ctx = ModelContext(db)
        let routine = try XCTUnwrap(ctx.fetch(FetchDescriptor<Routine>()).first { $0.id == routineID })
        for slot in routine.exercises ?? [] { ctx.delete(slot) }
        for (i, move) in moves.enumerated() {
            let slot = RoutineExercise()
            slot.exerciseID = move.id
            slot.position = i
            slot.targetSets = move.sets
            slot.targetReps = 8
            slot.targetKg = 40
            slot.supersetGroup = move.group
            slot.supersetRestSeconds = move.rest
            slot.supersetGapSeconds = move.gap
            slot.finisherDrops = move.drops
            slot.finisherDropPercent = move.percent
            slot.routine = routine
            ctx.insert(slot)
        }
        try ctx.save()
        try store.refresh()
        try store.startToday()
        let port = TrainingWatchPort(store: store)
        port.clock = { [unowned port] in port.lastNow ?? clock.date }
        port.invalidate()
        return Rig(store: store, port: port, clock: clock)
    }

    // MARK: 1. the pure rules

    func testTheWristsSupersetStepIsOpenGymsOverRandomWorkouts() {
        var dice = Dice(bits: 26)
        var checked = 0
        for _ in 0..<4000 {
            let count = 1 + dice.next(6)
            let done = (0..<count).map { _ in (0..<dice.next(6)).map { _ in dice.chance(0.5) } }
            var units: [[Int]] = []
            var i = 0
            while i < count {
                let size = min(count - i, 1 + dice.next(3))
                units.append(Array(i..<(i + size)))
                i += size
            }
            for unit in units {
                for from in unit {
                    let phone = SupersetFlow.step(done, unit: unit, from: from)
                    let wrist = WristFlow.step(done, unit: unit, from: from)
                    XCTAssertEqual(phone?.unitDone, wrist?.unitDone, "\(done) \(unit) \(from)")
                    XCTAssertEqual(phone?.roundDone, wrist?.roundDone, "\(done) \(unit) \(from)")
                    XCTAssertEqual(phone?.nextIndex, wrist?.next, "\(done) \(unit) \(from)")
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 10_000)
    }

    func testTheWristsDropWeightsAreThePhones() throws {
        for unit in ["kg", "lb"] {
            let r = try rig([Plan(id: "0585", sets: 1)], unit: unit)
            let mass = MassUnit(rawValue: unit) ?? .kg
            XCTAssertEqual(r.store.unit, mass)
            var weight = 0.0
            while weight <= 300 {
                for percent in [0, 10, 20, 25, 33, 50] {
                    let phone = TrainingWatchPort.display(r.store.nextDropKg(Mass(weight, unit: mass).kilograms, percent: percent), mass)
                    let wrist = WristFlow.nextDrop(weight, percent: percent, pounds: unit == "lb")
                    XCTAssertEqual(phone, wrist, "\(weight) \(unit) −\(percent)%")
                    XCTAssertEqual(-phone, WristFlow.nextDrop(-weight, percent: percent, pounds: unit == "lb"))
                }
                weight += unit == "lb" ? 2.5 : 1.25
            }
        }
    }

    // MARK: 2. generated workouts through the real store, port and bridge

    /// Machine and dumbbell moves (no warm-ups), barbell compounds (warm-ups, risky pairs), body-weight and timed ones.
    static let pool = ["0585", "0586", "0868", "0334", "0294", "1323", "0576", "3593", "1060", "0025", "0027", "0662", "0463"]

    func testTheWristPredictsWhatThePhoneDoesOverGeneratedWorkouts() throws {
        var dice = Dice(bits: 34)
        var actions: [String: Int] = [:]
        for scenario in 0..<36 {
            var plans: [Plan] = []
            var ids = Self.pool
            let count = 2 + dice.next(4)
            while plans.count < count {
                let id = ids.remove(at: dice.next(ids.count))
                plans.append(Plan(id: id, sets: 1 + dice.next(4)))
            }
            // Pairs and triples (adjacent), with a round rest of their own, a reset, or neither.
            var i = 0
            var group = 0
            while i < plans.count - 1 {
                if dice.chance(0.65) {
                    let size = min(plans.count - i, dice.chance(0.25) ? 3 : 2)
                    group += 1
                    let rest = dice.pick([0, 0, 60, 150])
                    let gap = dice.pick([0, 0, 30])
                    for k in i..<(i + size) {
                        plans[k].group = "sg-\(scenario)-\(group)"
                        plans[k].rest = rest
                        plans[k].gap = gap
                    }
                    i += size
                } else {
                    i += 1
                }
            }
            for k in plans.indices where dice.chance(0.3) {
                plans[k].drops = 1 + dice.next(2)
                plans[k].percent = dice.pick([20, 25, 30])
            }
            let unit = dice.chance(0.3) ? "lb" : "kg"
            let r = try rig(plans, unit: unit)
            let device = UUID()
            var trail = ["scenario \(scenario) \(unit): " + plans.map { "\($0.id)×\($0.sets)\($0.group.map { "[\($0.suffix(1))]" } ?? "")\($0.drops > 0 ? "↘\($0.drops)" : "")" }.joined(separator: " ")]
            var split = false
            // One wrist for the whole workout (its device sequence goes on; the phone keeps every receipt).
            var link = WristLink(device: device)
            for _ in 0..<90 {
                let before = r.port.snapshot
                guard before.running, before.summary == nil else { break }
                // Now and then a pair is split for today on the phone (the wrist follows the next snapshot).
                if !split, dice.chance(0.03), let tagged = before.moves.first(where: { $0.superset != nil }),
                    let entry = r.store.active?.entries.first(where: { $0.superset != nil })
                {
                    try r.store.splitSuperset(entryID: entry.id)
                    split = true
                    trail.append("phone splits the pair of move \(tagged.id)")
                    continue
                }
                // One tap, or (offline) two or three in a row, each against the wrist's own prediction.
                link.receive(.snapshot(before))
                let taps = dice.chance(0.2) ? 2 + dice.next(2) : 1
                var sent: [Command] = []
                r.clock.date.addTimeInterval(Double(20 + dice.next(200)))
                for k in 0..<taps {
                    guard let state = link.visible, let (action, row) = choose(state, now: r.clock.date, &dice) else { break }
                    let at = r.clock.date.addingTimeInterval(Double(k - taps) * 3)
                    guard let command = link.enqueue(action, row: row, at: at) else {
                        XCTFail("not queued: \(action)\n" + trail.joined(separator: "\n"))
                        break
                    }
                    sent.append(command)
                    actions[String(describing: action).prefix { $0 != "(" }.description, default: 0] += 1
                    trail.append("tap \(action) row \(row.map(String.init) ?? "-")")
                }
                guard !sent.isEmpty, let predicted = link.visible else { break }
                let replies = r.bridge.receive(sent.count == 1 ? .command(sent[0]) : .commands(sent), now: r.clock.date)
                let after = r.port.snapshot
                var receipts: [Receipt] = []
                for reply in replies {
                    if case .receipt(let receipt) = reply { receipts.append(receipt) }
                    if case .settled(let settled, _) = reply { receipts += settled }
                }
                XCTAssertEqual(receipts.map(\.outcome), Array(repeating: .accepted, count: sent.count), trail.joined(separator: "\n"))
                agree(predicted, after, trail)
                // The phone's answer replaces the prediction without a jump back.
                for reply in replies { link.receive(reply) }
                XCTAssertTrue(link.pending.isEmpty)
                agree(predicted, try XCTUnwrap(link.visible), trail + ["(after the reply)"])
                if testRun?.failureCount ?? 0 > 0 { return }
            }
        }
        print("b34 agreement: actions \(actions.sorted { $0.key < $1.key })")
        for kind in ["log", "miss", "logDrop", "addDrop", "undo", "begin", "select"] {
            XCTAssertGreaterThan(actions[kind] ?? 0, 3, "the scenarios exercise \(kind): \(actions)")
        }
    }

    /// The wrist's next tap: the drop when one is next; sometimes the offered drop, an undo, GO or another move;
    /// otherwise the current set (now and then missed, or at a neighbouring load or amount).
    private func choose(_ s: WorkoutState, now: Date, _ dice: inout Dice) -> (Action, Int?)? {
        if let target = s.dropTarget, let open = target.row.drops?[target.drop] {
            var weight = open.weight
            if target.move.unit != .bodyweight, dice.chance(0.2), let i = target.move.loads.firstIndex(where: { $0 > open.weight }) {
                weight = target.move.loads[max(0, i - 2)]
            }
            return (.logDrop(weight: weight, amount: max(1, open.amount - dice.next(3))), target.row.id)
        }
        let resting = s.restEnd != nil
        if resting, let offer = s.dropOffer, dice.chance(0.45) { return (.addDrop, offer.row) }
        // The phone takes an undo back only while that rest still runs.
        if let end = s.restEnd, end > now.addingTimeInterval(1), s.canUndo, let last = s.lastLoggedRow, dice.chance(0.1) {
            return (.undo, last)
        }
        if resting, let end = s.restEnd, let row = s.row, dice.chance(0.25) { return (.begin(stamp: end, deadline: end), row.id) }
        if dice.chance(0.06), let move = s.moves.filter({ $0.rows.contains { $0.status == .pending } }).randomElement(using: &dice) {
            return (.select(move: move.id), nil)
        }
        guard let move = s.move, let row = s.row else { return nil }
        if dice.chance(0.08) { return (.miss, row.id) }
        var weight = row.weight
        if move.unit != .bodyweight, dice.chance(0.25), let i = move.loads.firstIndex(of: row.weight) {
            weight = move.loads[min(move.loads.count - 1, max(0, i + dice.pick([-2, -1, 1, 2])))]
        }
        return (.log(weight: weight, amount: max(1, row.amount + dice.pick([-1, 0, 0, 1]))), row.id)
    }

    /// The fields the wrist predicts must be the phone's.
    private func agree(_ p: WorkoutState, _ q: WorkoutState, _ trail: [String], file: StaticString = #filePath, line: UInt = #line) {
        let why = trail.suffix(14).joined(separator: "\n") + "\nwrist: " + Self.dump(p) + "\nphone: " + Self.dump(q)
        XCTAssertEqual(p.currentMove, q.currentMove, "current move\n" + why, file: file, line: line)
        XCTAssertEqual(p.row?.id, q.row?.id, "next row\n" + why, file: file, line: line)
        XCTAssertEqual(p.dropRow, q.dropRow, "drop row\n" + why, file: file, line: line)
        XCTAssertEqual(p.dropOffer?.row, q.dropOffer?.row, "offer\n" + why, file: file, line: line)
        XCTAssertEqual(p.dropOffer?.weight ?? 0, q.dropOffer?.weight ?? 0, accuracy: 0.0005, "offer weight\n" + why, file: file, line: line)
        XCTAssertEqual(p.restKind, q.restKind, "rest kind\n" + why, file: file, line: line)
        XCTAssertEqual(p.restEnd == nil, q.restEnd == nil, "rest\n" + why, file: file, line: line)
        if let a = p.restEnd, let b = q.restEnd {
            XCTAssertEqual(a.timeIntervalSince(b), 0, accuracy: 0.001, "rest end\n" + why, file: file, line: line)
            XCTAssertEqual(p.restLength, q.restLength, "rest length\n" + why, file: file, line: line)
            XCTAssertEqual(p.restIdentity, q.restIdentity, "rest identity\n" + why, file: file, line: line)
        }
        XCTAssertEqual(p.straightOn == true, q.straightOn == true, "straight on\n" + why, file: file, line: line)
        XCTAssertEqual(p.lastLoggedRow, q.lastLoggedRow, "last logged\n" + why, file: file, line: line)
        XCTAssertEqual(p.moves.map(\.id), q.moves.map(\.id), why, file: file, line: line)
        for (a, b) in zip(p.moves, q.moves) {
            XCTAssertEqual(a.superset, b.superset, "tag of move \(a.id)\n" + why, file: file, line: line)
            XCTAssertEqual(a.rows.map(\.id), b.rows.map(\.id), why, file: file, line: line)
            for (x, y) in zip(a.rows, b.rows) {
                XCTAssertEqual(x.status, y.status, "row \(x.id)\n" + why, file: file, line: line)
                if x.status == .logged {
                    XCTAssertEqual(x.weight, y.weight, accuracy: 0.0005, "row \(x.id) weight\n" + why, file: file, line: line)
                    XCTAssertEqual(x.amount, y.amount, "row \(x.id) amount\n" + why, file: file, line: line)
                }
                XCTAssertEqual(x.drops?.map(\.logged), y.drops?.map(\.logged), "row \(x.id) drops\n" + why, file: file, line: line)
                XCTAssertEqual(x.drops?.map(\.amount), y.drops?.map(\.amount), "row \(x.id) drop amounts\n" + why, file: file, line: line)
                for (m, n) in zip(x.drops ?? [], y.drops ?? []) {
                    XCTAssertEqual(m.weight, n.weight, accuracy: 0.0005, "row \(x.id) drop weight\n" + why, file: file, line: line)
                }
            }
        }
        let teach = CrownTeaching()
        let ps = SetScreen(state: p, teaching: teach), qs = SetScreen(state: q, teaching: teach)
        XCTAssertEqual(ps?.key, qs?.key, "page\n" + why, file: file, line: line)
        XCTAssertEqual(ps?.superset, qs?.superset, "page tag\n" + why, file: file, line: line)
        XCTAssertEqual(ps?.noRest, qs?.noRest, "NO REST\n" + why, file: file, line: line)
    }

    /// One line per state for failure messages: moves, rows (status, drops), current, rest, drop row, offer.
    static func dump(_ s: WorkoutState) -> String {
        s.moves.map { m in
            "\(m.id)\(m.superset.map { "[\($0.tag)]" } ?? ""):" + m.rows.map { r in
                "\(r.id)\(r.warmup ? "w" : "")\(["·", "✓", "✗"][r.status.rawValue])\(r.drops.map { d in "↘" + d.map { $0.logged ? "✓" : "·" }.joined() } ?? "")"
            }.joined(separator: ",")
        }.joined(separator: " ") + " cur \(s.currentMove.map(String.init) ?? "-") rest \(s.restEnd != nil) \(s.restKind?.rawValue ?? "") drop \(s.dropRow.map(String.init) ?? "-") offer \(s.dropOffer.map { "\($0.row)@\($0.weight)" } ?? "-") last \(s.lastLoggedRow.map(String.init) ?? "-")"
    }

    // MARK: 3. both directions, end to end

    func testDropsAndSupersetSetsTravelBothWaysAndReplaysApplyOnce() throws {
        // Leg extension ×2 with one planned drop, paired with leg curl ×2; a cable curl after.
        let r = try rig([Plan(id: "0585", sets: 2, group: "g", drops: 1), Plan(id: "0586", sets: 2, group: "g"), Plan(id: "0868", sets: 1)])
        let device = UUID()
        var link = WristLink(device: device)
        func sync() { link.receive(.snapshot(r.port.snapshot)) }
        sync()
        XCTAssertEqual(link.snapshot?.canDrop, true)
        XCTAssertEqual(link.snapshot?.moves.map { $0.superset?.tag }, ["A1", "A2", nil])
        XCTAssertEqual(link.snapshot?.flow?.partner, link.snapshot?.moves[1].id)

        // The phone logs A1: the wrist's next page is A2, straight on ("A2 · 1 / 2", NO REST).
        let phone = try XCTUnwrap(r.store.active)
        let a1 = try XCTUnwrap(phone.entries.first?.rows.first { !$0.isWarmup })
        r.clock.date.addTimeInterval(30)
        _ = try r.store.logSet(a1.id, kg: a1.kg, reps: a1.reps, confirmTypo: true)
        sync()
        guard case .set(let page, _, _) = ScreenProjection.main(link.visible!, now: r.clock.date, dimmed: false, teaching: CrownTeaching())
        else { return XCTFail("the set page") }
        XCTAssertEqual(page.superset, "A2")
        XCTAssertTrue(page.noRest)

        // The wrist logs A2 (round rest on both), then the phone the rest of round 2 up to A1's last set: its planned
        // drop is next on the wrist, no rest.
        r.clock.date.addTimeInterval(30)
        var sequence: UInt64 = 1
        let a2 = try XCTUnwrap(link.visible?.row)
        let logA2 = try XCTUnwrap(link.enqueue(.log(weight: a2.weight, amount: a2.amount), row: a2.id, at: r.clock.date))
        let predicted = try XCTUnwrap(link.visible)
        for reply in r.bridge.receive(.command(logA2), now: r.clock.date) { link.receive(reply) }
        XCTAssertEqual(r.store.active?.restKind, "round")
        XCTAssertEqual(link.visible?.restKind, .round)
        XCTAssertEqual(link.visible?.restEnd, predicted.restEnd)
        XCTAssertEqual(link.visible?.currentMove, predicted.currentMove)
        let lastA1 = try XCTUnwrap(r.store.active?.entries.first?.rows.last)
        r.clock.date.addTimeInterval(60)
        _ = try r.store.logSet(lastA1.id, kg: lastA1.kg, reps: lastA1.reps, confirmTypo: true)
        sync()
        let drop = try XCTUnwrap(link.visible?.dropTarget)
        XCTAssertEqual(drop.row.id, link.snapshot?.dropRow)
        XCTAssertNil(link.visible?.restEnd)
        let dropPage = try XCTUnwrap(SetScreen(state: link.visible!, teaching: CrownTeaching()))
        XCTAssertEqual(dropPage.drop, 0)
        XCTAssertEqual(dropPage.weight, TrainingWatchPort.display(try XCTUnwrap(r.store.active?.entries.first?.rows.last?.drops.first?.kg), .kg))

        // The wrist logs the drop: the phone has it logged, then A2 straight on; a replay changes nothing.
        r.clock.date.addTimeInterval(20)
        sequence += 1
        let logDrop = Command(
            device: device, sequence: sequence, session: link.snapshot!.session, revision: link.snapshot!.revision,
            row: drop.row.id, action: dropPage.log, at: r.clock.date)
        let first = r.bridge.receive(.command(logDrop), now: r.clock.date)
        guard case .receipt(let receipt)? = first.first else { return XCTFail("receipt") }
        XCTAssertEqual(receipt.outcome, .accepted)
        let revision = r.port.snapshot.revision
        XCTAssertEqual(r.store.active?.entries.first?.rows.last?.drops.map(\.done), [true])
        XCTAssertEqual(r.store.active?.current?.exerciseID, "0586", "A2 follows the drop straight on")
        let replay = r.bridge.receive(.command(logDrop), now: r.clock.date.addingTimeInterval(5))
        XCTAssertEqual(replay.first, .receipt(receipt))
        XCTAssertEqual(r.port.snapshot.revision, revision)
        XCTAssertEqual(r.store.active?.entries.first?.rows.last?.drops.count, 1)
        for reply in first { link.receive(reply) }
        XCTAssertEqual(link.visible?.moves[0].rows.last?.drops?.map(\.logged), [true])

        // A2's last set closes the superset: the drop offer stands on both while the rest runs; the phone adds the drop,
        // the wrist shows it and logs it; on the phone it is logged once.
        let a2last = try XCTUnwrap(r.port.snapshot.row)
        r.clock.date.addTimeInterval(30)
        sequence += 1
        let close = Command(
            device: device, sequence: sequence, session: r.port.snapshot.session, revision: r.port.snapshot.revision,
            row: a2last.id, action: .log(weight: a2last.weight, amount: a2last.amount), at: r.clock.date)
        for reply in r.bridge.receive(.command(close), now: r.clock.date) { link.receive(reply) }
        let offer = try XCTUnwrap(link.visible?.dropOffer)
        XCTAssertEqual(offer.row, a2last.id)
        XCTAssertEqual(offer.weight, TrainingWatchPort.display(try XCTUnwrap(r.store.active?.dropOffer?.kg), .kg))
        r.clock.date.addTimeInterval(10)
        try r.store.addDrop(rowID: try XCTUnwrap(r.store.active?.dropOffer?.rowID))
        sync()
        XCTAssertEqual(link.visible?.dropRow, a2last.id)
        XCTAssertNil(link.visible?.dropOffer)
        let spot = try XCTUnwrap(SetScreen(state: link.visible!, teaching: CrownTeaching()))
        sequence += 1
        r.clock.date.addTimeInterval(25)
        let logSpot = Command(
            device: device, sequence: sequence, session: r.port.snapshot.session, revision: r.port.snapshot.revision,
            row: a2last.id, action: spot.log, at: r.clock.date)
        func outcome(_ replies: [WireMessage]) -> Verdict? {
            guard case .receipt(let x)? = replies.first else { return nil }
            return x.outcome
        }
        XCTAssertEqual(outcome(r.bridge.receive(.command(logSpot), now: r.clock.date)), .accepted)
        XCTAssertEqual(outcome(r.bridge.receive(.command(logSpot), now: r.clock.date)), .accepted, "the replay")
        XCTAssertEqual(r.store.active?.entries[1].rows.last?.drops.map(\.done), [true])
        // A logged drop again from a stale wrist is refused, not logged twice.
        sequence += 1
        let stale = Command(
            device: device, sequence: sequence, session: r.port.snapshot.session, revision: r.port.snapshot.revision,
            row: a2last.id, action: spot.log, at: r.clock.date)
        guard case .receipt(let refused)? = r.bridge.receive(.command(stale), now: r.clock.date).first else { return XCTFail("receipt") }
        XCTAssertEqual(refused.outcome, .rejected(.alreadyLogged))
        XCTAssertEqual(r.store.active?.entries[1].rows.last?.drops.count, 1)
    }
}

extension Array {
    fileprivate func randomElement(using dice: inout WatchSupersetAgreementTests.Dice) -> Element? {
        isEmpty ? nil : self[dice.next(count)]
    }
}
