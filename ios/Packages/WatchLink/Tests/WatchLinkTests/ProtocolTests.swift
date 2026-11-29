// SPDX-License-Identifier: AGPL-3.0-only
import WatchLinkLab
import XCTest

@testable import WatchLink

final class CodecTests: XCTestCase {
  func testReadsPreviousReceiptAndMoveSchema() throws {
    let device = UUID()
    let old = try JSONSerialization.data(withJSONObject: [
      "device": device.uuidString, "sequence": 3, "verdict": ["accepted": [:]],
      "committedRevision": 4,
    ])
    XCTAssertEqual(try JSONDecoder().decode(Receipt.self, from: old).outcome, .accepted)
    let legacyMove = try JSONSerialization.data(withJSONObject: [
      "id": 1, "name": "Squat", "unit": "kg", "amountUnit": "reps", "loads": [60.0], "rows": [],
    ])
    XCTAssertEqual(try JSONDecoder().decode(Move.self, from: legacyMove).rest, 90)
    var encoded = try WireCodec.encode(.requestSnapshot)
    XCTAssertEqual(encoded.first, 2)
    encoded[0] = 1
    XCTAssertEqual(try WireCodec.decode(encoded), .requestSnapshot)
  }
  func testOfflineReplayKeepsTapTimes() throws {
    let s = fixture(1, rows: 4)
    let p = FakeTrainingPort(snapshot: s, today: WidgetState(updated: epoch))
    var w = WristLink(device: UUID())
    w.receive(.snapshot(s))
    for i in 0..<3 {
      let tap = epoch.addingTimeInterval(Double(i) * 150)
      let c = w.enqueue(.log(weight: 60, amount: 7), row: i, at: tap)!
      XCTAssertEqual(try WireCodec.decode(WireCodec.encode(.command(c))), .command(c))
    }
    let replay = epoch.addingTimeInterval(900)
    for msg in PhoneBridge(port: p).receive(w.nextTransmission!, now: replay) { w.receive(msg) }
    let times = w.snapshot!.moves[0].rows.compactMap(\.loggedAt)
    XCTAssertEqual(times, [epoch, epoch.addingTimeInterval(150), epoch.addingTimeInterval(300)])
    XCTAssertEqual(w.snapshot?.restEnd, epoch.addingTimeInterval(390))
    XCTAssertLessThan(w.snapshot!.restEnd!, replay)
    let old = w.enqueue(.miss, row: 3, at: epoch.addingTimeInterval(-86400))!
    XCTAssertEqual(p.transact(old, now: replay).outcome, .accepted)
    XCTAssertEqual(p.snapshot.moves[0].rows[3].loggedAt, epoch)
  }

  func testMessagesSizeAndFuzz() throws {
    let s = fixture(12)
    let d = UUID()
    let c = cmd(s, 1, .miss, row: 0, device: d)
    let messages: [WireMessage] = [
      .snapshot(s), .command(c), .receipt(Receipt(c, .rejected(.setGone))),
      .widget(WidgetState(updated: epoch)), .pulse(sent: epoch), .clock(sent: epoch, phone: epoch),
      .requestSnapshot,
      .moment(
        Moment(id: d, kind: .record, coach: .vera, tier: .savage, timestamp: epoch, value: 62.5)),
      .saved(session: s.session, workout: d), .vitals(session: s.session, bpm: 110, kcal: 42),
    ]
    let actions: [Action] = [
      .startToday, .log(weight: 60, amount: 8), .miss, .select(move: 1), .add(move: 1), .undo,
      .adjustRest(steps: -1, deadline: epoch), .begin(stamp: epoch, deadline: epoch),
      .preview(.unwell), .finish(.unwell, confirmed: true), .completeCardio,
    ]
    let rest: [WireMessage] = [
      .commands([c]), .settled([Receipt(c, .accepted)], s),
      .heartbeat(sent: epoch, session: s.session, revision: s.revision),
      .restArmed(session: s.session, generation: 1, deadline: epoch),
      .savedAck(session: s.session, workout: d),
      .moments([Moment(id: d, kind: .card, coach: .mack, tier: .chill, timestamp: epoch)]),
    ]
    for m in messages + rest + actions.map({ .command(cmd(s, 55, $0, row: 0, device: d)) }) {
      XCTAssertEqual(try WireCodec.decode(WireCodec.encode(m)), m)
    }
    let size = try WireCodec.encode(.snapshot(s)).count
    print("12 exercises x 4 sets, snapshot bytes", size)
    XCTAssertLessThanOrEqual(size, 4096)
    XCTAssertThrowsError(try WireCodec.decode(Data([3]))) {
      XCTAssertEqual($0 as? CodecError, .version(3))
    }
    var rng = Seed(bits: 39)
    for i in 0..<10000 {
      var bytes = Data((0..<rng.take(128)).map { _ in UInt8(rng.take(256)) })
      if i % 2 == 0 { bytes.insert(1, at: 0) }
      _ = try? WireCodec.decode(bytes)
    }
  }
}
final class ReplayTests: XCTestCase {
  func testOlderSessionNeverWins() {
    for i in 0..<1000 {
      var seed = Seed(bits: UInt64(i))
      let older = fixture()
      var latest = WorkoutState(
        session: UUID(), name: "latest", coach: .vera, started: older.started.addingTimeInterval(1),
        moves: older.moves)
      var delayed = older
      delayed.started = latest.started.addingTimeInterval(90)
      latest.revision = 2
      var link = WristLink(device: UUID())
      if seed.take(2) == 0 { link.receive(.snapshot(older)) }
      link.receive(.snapshot(latest))
      var current = WidgetState(updated: epoch)
      current.sessionID = latest.session
      link.receive(.widget(current))
      var stale = current
      stale.sessionID = older.session
      stale.updated = epoch.addingTimeInterval(360)
      for _ in 0..<8 {
        link.receive(.snapshot(seed.take(2) == 0 ? delayed : latest))
        link.receive(.widget(stale))
        XCTAssertEqual(link.snapshot, latest)
        XCTAssertEqual(link.widget, current)
      }
    }
  }
  func testRestartOnBothSidesBetweenCommitAndReply() throws {
    let port = FakeTrainingPort(snapshot: fixture(), today: WidgetState(updated: epoch))
    var wrist = WristLink(device: UUID())
    wrist.receive(.snapshot(port.snapshot))
    let command = wrist.enqueue(.log(weight: 60, amount: 7), row: 0)!
    XCTAssertEqual(port.transact(command, now: epoch).outcome, .accepted)
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    let restored = try decoder.decode(FakeTrainingPort.self, from: encoder.encode(port))
    wrist = try decoder.decode(WristLink.self, from: encoder.encode(wrist))
    let both = PhoneBridge(port: restored).receive(.command(command), now: epoch)
    both.reversed().forEach { wrist.receive($0) }
    XCTAssertEqual(restored.snapshot.revision, 1)
    XCTAssertEqual(wrist.snapshot, restored.snapshot)
    XCTAssertTrue(wrist.pending.isEmpty)
    XCTAssertEqual(wrist.decisions[1], .accepted)
    XCTAssertEqual(restored.healthRecordOwner(for: command.session), .phone)
    restored.watchSaved(session: command.session, workout: UUID())
    XCTAssertEqual(restored.healthRecordOwner(for: command.session), .watch)
  }
}
final class ConvergenceTests: XCTestCase {
  func test5000WorkoutsUnderFaults() {
    for seed in 0..<5000 { run(seed: seed) }
  }
  private func run(seed: Int) {
    var rng = Seed(bits: UInt64(seed))
    let start = fixture(3 + rng.take(6))
    var healthy = WristLink(device: UUID())
    healthy.receive(.snapshot(start))
    let checking = FakeTrainingPort(snapshot: start, today: WidgetState(updated: epoch))
    let tap = healthy.enqueue(.log(weight: 60, amount: 8), row: start.row!.id, at: epoch)!
    let predicted = healthy.visible!.restEnd!
    for m in PhoneBridge(port: checking).receive(.command(tap), now: epoch.addingTimeInterval(0.23))
    { healthy.receive(m) }
    XCTAssertLessThan(abs(healthy.visible!.restEnd!.timeIntervalSince(predicted)), 0.5)
    let port = FakeTrainingPort(
      snapshot: start, today: WidgetState(updated: epoch), supportsUndo: true)
    let phone = PhoneBridge(port: port)
    let phoneID = UUID()
    var wrist = WristLink(device: UUID())
    var net = SimulatedTransport(seed: UInt64(seed) + 1)
    wrist.receive(.snapshot(start))
    let partitionStart = rng.take(12)
    let duration = rng.take(61)
    var applied = Set<UInt64>()
    var issued = Set<UInt64>()
    func route(_ to: SimulatedTransport.Side, _ m: WireMessage, _ now: Int) {
      switch to {
      case .wrist: wrist.receive(m)
      case .phone:
        let before = port.snapshot.revision
        let commands: [Command] =
          switch m {
          case .command(let c): [c]
          case .commands(let list): list
          default: []
          }
        let fresh = commands.filter {
          port.receipt(device: $0.device, sequence: $0.sequence) == nil
        }
        let replies = phone.receive(m, now: epoch.addingTimeInterval(Double(now)))
        let committed = fresh.filter {
          port.receipt(device: $0.device, sequence: $0.sequence)?.outcome == .accepted
        }
        XCTAssertEqual(
          port.snapshot.revision - before, UInt64(committed.count),
          "unexpected mutation seed \(seed)")
        for c in committed {
          XCTAssertTrue(applied.insert(c.sequence).inserted, "duplicate seed \(seed)")
        }
        for r in replies { net.send(r, to: .wrist, at: now) }
      }
    }
    func pump(_ clock: Int) {
      for message in wrist.outbound(at: epoch.addingTimeInterval(Double(clock))) {
        net.send(message, to: .phone, at: clock)
      }
      for _ in 0..<12 {
        let ready = net.deliver(at: clock)
        if ready.isEmpty { break }
        for (side, message) in ready { route(side, message, clock) }
        // Acknowledgement releases the next pending head in the same network turn.
        if let next = wrist.pending.first, net.maximumDelay == 0 {
          net.send(.command(next), to: .phone, at: clock)
        }
      }
    }
    for instant in 0..<75 {
      net.partition = (partitionStart..<partitionStart + duration).contains(instant)
      let phoneState = port.snapshot
      if instant % 3 == 0 {
        let visible = wrist.visible!
        let a: Action
        switch rng.take(5) {
        case 0: a = .miss
        case 1: a = .add(move: visible.currentMove ?? -1)
        case 2: a = .select(move: rng.take(start.moves.count))
        case 3 where visible.restEnd != nil: a = .adjustRest(steps: 1, deadline: visible.restEnd!)
        default: a = .log(weight: 60, amount: 8)
        }
        if let c = wrist.enqueue(a, row: visible.row?.id) {
          issued.insert(c.sequence)
          net.send(.command(c), to: .phone, at: instant)
        }
      }
      if instant % 4 == 0 {
        let a: Action
        switch rng.take(8) {
        case 0: a = .log(weight: 60, amount: 7)
        case 1: a = .miss
        case 2: a = .add(move: phoneState.currentMove ?? 0)
        case 3: a = .select(move: rng.take(start.moves.count))
        case 4 where phoneState.restEnd != nil:
          a = .adjustRest(steps: -1, deadline: phoneState.restEnd!)
        case 5 where instant >= 60:
          _ = port.transact(
            cmd(phoneState, instant + 100, .preview(.finish), row: nil, device: phoneID), now: epoch
          )
          a = .finish(.finish, confirmed: true)
        default:
          let index = rng.take(port.snapshot.moves.count)
          port.edit { state in
            state.moves[index].name = "Swap \(instant)"
            if let row = state.moves[index].rows.indices.first {
              state.moves[index].rows[row].amount = 6
            }
          }
          a = .select(move: index)
        }
        _ = port.transact(
          cmd(port.snapshot, instant, a, row: port.snapshot.row?.id, device: phoneID),
          now: epoch.addingTimeInterval(Double(instant)))
        net.send(.snapshot(port.snapshot), to: .wrist, at: instant)
      }
      pump(instant)
    }
    net.heal()
    for t in 75...85 { pump(t) }
    XCTAssertEqual(wrist.visible, port.snapshot, "visible seed \(seed)")
    XCTAssertEqual(wrist.snapshot, port.snapshot, "seed \(seed)")
    XCTAssertEqual(Set(wrist.decisions.keys), issued, "lost seed \(seed)")
    XCTAssertEqual(
      Set(wrist.decisions.filter { $0.value == .accepted }.keys), applied,
      "application mismatch seed \(seed)")
  }
}
