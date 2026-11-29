// SPDX-License-Identifier: AGPL-3.0-only
import WatchLinkLab
import XCTest

@testable import WatchLink

final class BoundaryTests: XCTestCase {
  func testAddDuringRestTargetsPreviousExerciseAndPreviewSurvivesVitals() {
    let phone = FakeTrainingPort(snapshot: fixture(2, rows: 1), today: WidgetState(updated: epoch))
    let id = UUID()
    func apply(_ n: Int, _ action: Action, _ row: Int? = nil) -> Verdict {
      phone.transact(cmd(phone.snapshot, n, action, row: row, device: id), now: epoch).outcome
    }
    XCTAssertEqual(apply(1, .log(weight: 60, amount: 8), 0), .accepted)
    XCTAssertEqual(phone.snapshot.currentMove, 1)
    XCTAssertEqual(ScreenProjection.addTarget(phone.snapshot, now: epoch), 0)
    XCTAssertEqual(apply(2, .add(move: 0)), .accepted)
    XCTAssertEqual(phone.snapshot.moves[0].rows.count, 2)
    XCTAssertEqual(apply(3, .preview(.finish)), .accepted)
    phone.updateVitals(session: phone.snapshot.session, bpm: 110, kcal: 35)
    XCTAssertEqual(apply(4, .finish(.finish, confirmed: true)), .accepted)
    phone.watchSaved(session: phone.snapshot.session, workout: UUID(), average: 100)
    XCTAssertEqual(phone.snapshot.summary?.averageHeartRate, 100)
  }
  func testStalePreviewAndUnknownUndo() {
    let phone = FakeTrainingPort(snapshot: fixture(), today: WidgetState(updated: epoch))
    let id = UUID()
    func run(_ n: Int, _ a: Action) -> Verdict {
      phone.transact(cmd(phone.snapshot, n, a, row: 0, device: id), now: epoch).outcome
    }
    XCTAssertEqual(run(1, .preview(.finish)), .accepted)
    phone.edit { $0.moves[0].rows[0].weight = 62.5 }
    XCTAssertEqual(run(2, .finish(.finish, confirmed: true)), .rejected(.stalePreview))
    XCTAssertEqual(run(3, .undo), .rejected(.unsupported))
  }
  func testFutureAndPastSplashExpiryAndRestAfterUndo() {
    var planner = MomentPlanner()
    let card = Moment(id: UUID(), kind: .card, coach: .rocco, tier: .drill, timestamp: epoch)
    XCTAssertNil(
      planner.step(
        [card], now: epoch, lastCrown: nil, reduced: true, connected: true, interval: false
      ).splash)
    XCTAssertNil(
      planner.step(
        [], now: epoch.addingTimeInterval(11), lastCrown: nil, reduced: false, connected: true,
        interval: false
      ).splash)
    var clock = RestSignal()
    var s = fixture()
    s.restEnd = epoch
    s.lastLoggedRow = 0
    s.restGeneration = 2
    XCTAssertTrue(clock.due(s, now: epoch))
    XCTAssertFalse(clock.due(s, now: epoch))
    s.restGeneration += 1
    XCTAssertTrue(clock.due(s, now: epoch))
  }
  func testAcknowledgementBeforeSnapshotKeepsNextRowVisible() {
    let state = fixture()
    let phone = FakeTrainingPort(snapshot: state, today: WidgetState(updated: epoch))
    var watch = WristLink(device: UUID())
    watch.receive(.snapshot(state))
    let command = watch.enqueue(.log(weight: 60, amount: 7), row: 0)!
    let receipt = phone.transact(command, now: epoch)
    watch.receive(.receipt(receipt))
    XCTAssertEqual(watch.visible?.row?.id, 1)
    watch.receive(.snapshot(state))
    XCTAssertEqual(watch.visible?.row?.id, 1)
    watch.receive(.snapshot(phone.snapshot))
    XCTAssertEqual(watch.visible, phone.snapshot)
  }
  func testClockSurvivesRelaunchDuringPartition() throws {
    var model = ClockOffset()
    model.record(
      sent: epoch.addingTimeInterval(3), phone: epoch.addingTimeInterval(0.1),
      received: epoch.addingTimeInterval(3.2))
    let restored = try JSONDecoder().decode(ClockOffset.self, from: JSONEncoder().encode(model))
    XCTAssertEqual(
      restored.phoneTime(epoch.addingTimeInterval(93)).timeIntervalSince(epoch), 90, accuracy: 0.001
    )
  }
  func testOldJournalWithoutNextWorkoutStillRestores() throws {
    var wrist = WristLink(device: UUID())
    let workout = fixture()
    wrist.receive(.snapshot(workout))
    wrist.receive(.widget(WidgetState(updated: epoch)))
    let pending = wrist.enqueue(.log(weight: 60, amount: 7), row: 0)
    let data = try JSONEncoder().encode(wrist)
    let restored = try JSONDecoder().decode(WristLink.self, from: data)
    XCTAssertNil(restored.widget?.nextWorkout)
    XCTAssertEqual(restored.pending.first, pending)
  }
  func testAllWidgetModesAndRollover() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let midnight = cal.startOfDay(for: epoch)
    var state = WidgetState(updated: midnight)
    state.coach = .vera
    for mode in [WidgetMode.today, .restDay, .done, .idle, .live, .rest, .late] {
      state.mode = mode
      XCTAssertEqual(
        state.projected(at: midnight.addingTimeInterval(300), calendar: cal).mode, mode)
      XCTAssertEqual(state.projected(at: midnight, calendar: cal).coach, .vera)
    }
    state.mode = .rest
    state.restDeadline = midnight.addingTimeInterval(10)
    XCTAssertEqual(state.projected(at: midnight.addingTimeInterval(10), calendar: cal).mode, .live)
  }
  func testCrownBoundaryAndLocalization() {
    var guarder = CrownGuard()
    guarder.setReduced(true, now: epoch)
    guarder.setReduced(false, now: epoch)
    XCTAssertFalse(guarder.allows(epoch.addingTimeInterval(0.59)))
    XCTAssertTrue(guarder.allows(epoch.addingTimeInterval(0.61)))
    for key in WristWord.allCases {
      XCTAssertFalse(key.text(.english).isEmpty)
      XCTAssertFalse(key.text(.spanish).isEmpty)
    }
  }
}
