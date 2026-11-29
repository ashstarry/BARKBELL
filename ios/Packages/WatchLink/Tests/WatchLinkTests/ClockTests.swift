// SPDX-License-Identifier: AGPL-3.0-only
import WatchLinkLab
import XCTest

@testable import WatchLink

final class RestClockTests: XCTestCase {
  func testFastCrown() {
    var s = fixture()
    var c = RestCrown()
    let base = epoch.addingTimeInterval(90)
    s.restEnd = base
    s.restIdentity = "a"
    s.lastLoggedRow = 0
    var last = base
    var commands = 0
    for i in 0..<12 {
      let now = epoch.addingTimeInterval(Double(i) * 0.06)
      c.turn(1, state: s, now: now)
      XCTAssertGreaterThan(c.visible(s).restEnd!, last)
      last = c.visible(s).restEnd!
      XCTAssertNil(c.next(state: s, now: now))
    }
    let now = epoch.addingTimeInterval(1.1)
    guard let a = c.next(state: s, now: now), case .adjustRest(let steps, let deadline) = a else {
      return XCTFail("missing coalesced command")
    }
    let command = Command(
      device: UUID(), sequence: 1, session: s.session, revision: s.revision, row: 0, action: a,
      at: now)
    c.sent(command)
    commands += 1
    XCTAssertEqual(steps, 12)
    XCTAssertEqual(deadline, base)
    XCTAssertNil(c.next(state: s, now: now, force: true))
    s.revision += 1
    s.restEnd = deadline.addingTimeInterval(Double(steps) * 15)
    XCTAssertEqual(c.visible(s).restEnd, last)
    _ = c.receive(Receipt(command, .accepted, revision: s.revision))
    c.reconcile(s)
    XCTAssertEqual(commands, 1)
    XCTAssertEqual(c.visible(s).restEnd, base.addingTimeInterval(180))
  }
  func testCrownRacesThePhone() {
    for seed in 0..<1000 {
      var rng = Seed(bits: UInt64(seed))
      var s = fixture()
      var c = RestCrown()
      var feedback = RefusalPresentation()
      let base = epoch.addingTimeInterval(900)
      s.restEnd = base
      s.restIdentity = "a"
      var delta = 0
      for n in 1...8 {
        let now = epoch.addingTimeInterval(Double(n))
        let steps = rng.take(7) - 3
        c.turn(steps, state: s, now: now)
        guard let a = c.next(state: s, now: now, force: true), case .adjustRest(let w, let old) = a
        else { continue }
        let cmd = Command(
          device: UUID(), sequence: UInt64(n), session: s.session, revision: s.revision, row: nil,
          action: a, at: now)
        c.sent(cmd)
        if rng.take(2) == 0 { c.turn(1, state: s, now: now) }
        if rng.take(2) == 0 {
          let p = rng.take(2) == 0 ? -1 : 1
          s.restEnd = s.restEnd!.addingTimeInterval(Double(p) * 15)
          delta += p
          s.revision += 1
        }
        if old == s.restEnd {
          delta += w
          s.restEnd = old.addingTimeInterval(Double(w) * 15)
          s.revision += 1
          _ = c.receive(Receipt(cmd, .accepted, revision: s.revision))
        } else {
          _ = c.receive(Receipt(cmd, .rejected(.staleRestDeadline)))
          _ = feedback.handle(.staleRestDeadline, action: a, now: now)
        }
        c.reconcile(s)
      }
      let now = epoch.addingTimeInterval(10)
      if let a = c.next(state: s, now: now, force: true), case .adjustRest(let w, let d) = a {
        let cmd = Command(
          device: UUID(), sequence: 9, session: s.session, revision: s.revision, row: nil,
          action: a, at: now)
        c.sent(cmd)
        delta += w
        s.restEnd = d.addingTimeInterval(Double(w) * 15)
        s.revision += 1
        _ = c.receive(Receipt(cmd, .accepted, revision: s.revision))
        c.reconcile(s)
      }
      XCTAssertNil(feedback.current(at: now))
      XCTAssertEqual(s.restEnd, base.addingTimeInterval(Double(delta) * 15))
      XCTAssertEqual(c.visible(s).restEnd, s.restEnd, "seed \\(seed)")
    }
  }
  func testUnsentDetentsRespectTheirBase() {
    var s = fixture()
    var c = RestCrown()
    s.restEnd = epoch.addingTimeInterval(90)
    s.lastLoggedRow = 0
    c.turn(2, state: s, now: epoch)
    s.restEnd = epoch.addingTimeInterval(105)
    s.revision += 1
    c.reconcile(s)
    XCTAssertNil(c.next(state: s, now: epoch.addingTimeInterval(1)))
    XCTAssertEqual(c.visible(s).restEnd, s.restEnd)
  }
  func testCrownBelowZeroFlushesWithoutDebounce() {
    var s = fixture()
    var c = RestCrown()
    s.restEnd = epoch.addingTimeInterval(4)
    s.lastLoggedRow = 0
    c.turn(-1, state: s, now: epoch)
    XCTAssertEqual(RestPhase.at(epoch, deadline: c.visible(s).restEnd), .go(seconds: 15))
    XCTAssertNotNil(c.next(state: s, now: epoch))
  }

  func testDriftAndDeadlines() {
    for skew in [-3.0, 0, 3] {
      var clock = ClockOffset()
      clock.record(
        sent: epoch.addingTimeInterval(skew), phone: epoch.addingTimeInterval(0.1),
        received: epoch.addingTimeInterval(skew + 0.2))
      let deadline = epoch.addingTimeInterval(42)
      for t in 0..<61 {
        let corrected = clock.phoneTime(epoch.addingTimeInterval(Double(t) + skew))
        XCTAssertEqual(corrected.timeIntervalSince(epoch), Double(t), accuracy: 0.001)
        let result = RestPhase.at(corrected, deadline: deadline)
        if t == 42 { XCTAssertEqual(result, .go(seconds: 15)) }
        if t == 57 { XCTAssertEqual(result, .set(overtime: 15)) }
      }
    }
  }
  func testAdjustAndBegin() {
    let d = UUID()
    let port = FakeTrainingPort(snapshot: fixture(), today: WidgetState(updated: epoch))
    func apply(_ a: Action, _ n: Int, _ date: Date) -> Verdict {
      port.transact(cmd(port.snapshot, n, a, row: port.snapshot.row?.id, device: d), now: date)
        .outcome
    }
    XCTAssertEqual(apply(.log(weight: 60, amount: 8), 1, epoch), .accepted)
    let end = port.snapshot.restEnd!
    XCTAssertEqual(apply(.adjustRest(steps: -1, deadline: end), 2, epoch), .accepted)
    XCTAssertEqual(port.snapshot.restEnd, end.addingTimeInterval(-15))
    XCTAssertEqual(
      apply(.adjustRest(steps: 2, deadline: end), 3, epoch), .rejected(.staleRestDeadline))
    XCTAssertEqual(
      apply(.adjustRest(steps: 1, deadline: port.snapshot.restEnd!), 4, epoch), .accepted)
    XCTAssertEqual(apply(.begin(stamp: end, deadline: end), 5, end), .accepted)
    XCTAssertNil(port.snapshot.restEnd)
    XCTAssertEqual(port.snapshot.row?.onTime, true)
  }
}
final class HapticPlanTests: XCTestCase {
  func testAllKinds() {
    let expected: [MomentKind: TapKind] = [
      .join: .start, .wristLog: .click, .restOver: .notification, .card: .directionUp,
      .record: .success, .over30: .retry, .over120: .retry, .over240: .retry, .finish: .success,
    ]
    for kind in MomentKind.allCases { XCTAssertEqual(kind.tap, expected[kind]) }
  }
  func testSeededCollisions() {
    var rng = Seed(bits: 7)
    var planner = MomentPlanner()
    var previous: Date?
    for step in 0..<2000 {
      let now = epoch.addingTimeInterval(Double(step) * 0.7)
      let events = (0..<3).map { _ in
        Moment(
          id: UUID(), kind: MomentKind.allCases[rng.take(MomentKind.allCases.count)], coach: .vera,
          tier: .savage, timestamp: now)
      }
      let out = planner.step(
        events, now: now, lastCrown: nil, reduced: false, connected: true, interval: false)
      let due = events.contains { $0.kind == .restOver }
      if due {
        XCTAssertEqual(out.haptics, [.notification])
      } else if let p = previous, now.timeIntervalSince(p) < 2 {
        XCTAssertTrue(out.haptics.isEmpty)
      } else {
        let eligible = events.sorted { $0.kind.priority > $1.kind.priority }.compactMap(\.kind.tap)
        XCTAssertEqual(out.haptics.first, eligible.first)
      }
      if !out.haptics.isEmpty { previous = now }
    }
  }
  func testRecordCardAndDisplayGate() {
    let moments = [MomentKind.card, .record].map {
      Moment(id: UUID(), kind: $0, coach: .vera, tier: .drill, timestamp: epoch)
    }
    var planner = MomentPlanner()
    let a = planner.step(
      moments, now: epoch, lastCrown: epoch, reduced: false, connected: true, interval: false)
    XCTAssertNil(a.splash)
    XCTAssertEqual(a.haptics, [.success])
    let b = planner.step(
      moments, now: epoch.addingTimeInterval(2), lastCrown: nil, reduced: false, connected: true,
      interval: false)
    XCTAssertEqual(b.splash?.kind, .record)
    XCTAssertTrue(b.haptics.isEmpty)
    XCTAssertEqual(
      planner.step(
        [], now: epoch.addingTimeInterval(4), lastCrown: nil, reduced: false, connected: true,
        interval: false
      ).splash?.kind, .card)
    var signal = RestSignal()
    var state = fixture()
    state.restEnd = epoch
    state.lastLoggedRow = 0
    XCTAssertTrue(signal.due(state, now: epoch))
    XCTAssertFalse(signal.due(state, now: epoch.addingTimeInterval(3)))
  }
}
final class IntervalPlanTests: XCTestCase {
  func testWholeBlocksAnd1000Pauses() {
    for rounds in [0, 1, 10, 30] {
      var steps = [PhaseBoundary(0, .prep, 0, max(rounds, 8))]
      var expected: [TapKind] = []
      let n = rounds == 0 ? 8 : rounds
      var stop = 3
      for i in 1...n {
        steps.append(PhaseBoundary(stop, .work, i, n))
        expected += [.click, .click, .click, .start]
        stop += rounds == 0 ? 20 : 60
        if rounds == 0 {
          steps.append(PhaseBoundary(stop, .rest, i, n))
          expected.append(.stop)
          stop += 10
        }
      }
      steps.append(PhaseBoundary(stop, .done, n, n))
      expected.append(.success)
      var seed = Seed(bits: UInt64(n))
      for _ in 0..<1000 {
        let at = seed.take(stop + 1)
        var plan = IntervalSchedule(id: UUID(), start: epoch, boundaries: steps)
        var player = IntervalPlayer()
        var taps = player.advance(plan, at: epoch.addingTimeInterval(Double(at)))
        plan.pausedOffset = at
        XCTAssertTrue(player.advance(plan, at: epoch.addingTimeInterval(Double(at + 13))).isEmpty)
        plan.pausedOffset = nil
        plan.start = epoch.addingTimeInterval(13)
        taps += player.advance(plan, at: plan.start.addingTimeInterval(Double(stop)))
        XCTAssertEqual(taps, expected)
      }
    }
  }
}
final class WidgetStateTests: XCTestCase {
  func testFinishedSessionCannotRepublishYesterdaysWidget() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let midnight = calendar.startOfDay(for: epoch)
    var state = fixture()
    state.started = midnight.addingTimeInterval(-600)
    state.running = false
    var summary = Summary()
    summary.elapsed = 500
    state.summary = summary
    XCTAssertTrue(
      WidgetState.showsTraining(state, at: midnight.addingTimeInterval(-1), calendar: calendar))
    XCTAssertFalse(WidgetState.showsTraining(state, at: midnight, calendar: calendar))
    summary.elapsed = 601
    state.summary = summary
    XCTAssertTrue(
      WidgetState.showsTraining(state, at: midnight.addingTimeInterval(2), calendar: calendar))
  }
  func testStructuredNextSetAcrossModesAndMidnight() throws {
    var s = fixture()
    s.moves[0].rows[0].warmup = true
    s.moves[0].rows[0].status = .logged
    var widget = WidgetState(updated: epoch)
    widget.mode = .live
    widget.applyTraining(s, at: epoch)
    XCTAssertEqual(widget.nextMove, s.moves[0].name)
    XCTAssertEqual(widget.nextWeight, 60)
    XCTAssertEqual(widget.nextUnit, .kg)
    XCTAssertEqual(widget.nextAmount, 8)
    XCTAssertEqual(widget.nextAmountUnit, .reps)
    XCTAssertEqual(widget.elapsedStart, epoch)
    let screen = SetScreen(state: s, teaching: CrownTeaching())!
    XCTAssertEqual(
      [screen.ordinal, screen.total, screen.kindOrdinal, screen.kindTotal], [2, 4, 1, 3])
    s.moves[0].unit = .bodyweight
    s.moves[0].amountUnit = .seconds
    s.restEnd = epoch.addingTimeInterval(45)
    s.restLength = 45
    widget.mode = .rest
    widget.applyTraining(s, at: epoch)
    XCTAssertNil(widget.nextWeight)
    XCTAssertEqual(widget.restLength, 45)
    XCTAssertEqual(widget.nextUnit, .bodyweight)
    XCTAssertEqual(widget.nextAmountUnit, .seconds)
    s.running = false
    var summary = Summary()
    summary.cards = 3
    s.summary = summary
    widget.mode = .done
    widget.applyTraining(s, at: epoch)
    XCTAssertEqual(widget.cardsRevealed, 3)
    XCTAssertNil(widget.elapsedStart)
    XCTAssertEqual(widget.nextMove, "")
    let next = widget.projected(at: epoch.addingTimeInterval(86400), calendar: .current)
    XCTAssertEqual(next.cardsRevealed, 0)
    XCTAssertEqual(next.nextAmount, 0)
    XCTAssertEqual(next.restLength, 0)
    let legacy = try JSONDecoder().decode(WidgetState.self, from: Data(#"{"updated":0}"#.utf8))
    XCTAssertNil(legacy.nextWeight)
    XCTAssertEqual(legacy.nextMove, "")
  }

  func testSixtyDailySituations() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    var seed = Seed(bits: 13)
    for i in 0..<60 {
      let day = cal.startOfDay(for: epoch).addingTimeInterval(Double(i) * 86400)
      var widget = WidgetState(updated: day)
      widget.mode = .today
      let late = day.addingTimeInterval(Double(8 + seed.take(12)) * 3600)
      widget.lateAt = late
      XCTAssertEqual(widget.projected(at: late, calendar: cal).mode, .today)
      XCTAssertEqual(widget.projected(at: late.addingTimeInterval(1), calendar: cal).mode, .late)
      XCTAssertEqual(widget.projected(at: day.addingTimeInterval(86400), calendar: cal).mode, .idle)
      var budget = WidgetPushBudget()
      for j in 0..<36 {
        widget.streak = j
        XCTAssertEqual(budget.shouldPublish(widget, now: day, calendar: cal), j < 30)
      }
      XCTAssertTrue(budget.shouldPublish(widget, now: day.addingTimeInterval(86400), calendar: cal))
    }
  }
}
