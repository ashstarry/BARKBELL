// SPDX-License-Identifier: AGPL-3.0-only
import WatchLink
import WatchLinkLab
import XCTest

private let fullSession = UUID(uuidString: "6B1D0C2E-1F00-4A00-8000-000000000001")!
private let minimalSession = UUID(uuidString: "6B1D0C2E-1F00-4A00-8000-000000000002")!
private let blockID = UUID(uuidString: "6B1D0C2E-1F00-4A00-8000-0000000000B1")!

/// Three moves of four rows, undo on, a custom rest, and an interval cardio finisher.
private func fullPort() -> FakeTrainingPort {
  var state = fixture(3, rows: 4)
  state.session = fullSession
  state.moves[0].rest = 75
  state.cardio = Cardio(
    name: "Bike intervals", elapsed: 0, goal: 600,
    interval: IntervalSchedule(
      id: blockID, start: epoch.addingTimeInterval(3600),
      boundaries: [
        PhaseBoundary(0, .prep, 0, 2), PhaseBoundary(3, .work, 1, 2), PhaseBoundary(23, .rest, 1, 2),
        PhaseBoundary(33, .work, 2, 2), PhaseBoundary(53, .done, 2, 2),
      ]))
  return FakeTrainingPort(snapshot: state, today: WidgetState(updated: epoch), supportsUndo: true)
}

/// One move of three rows, no undo, no add, no cardio.
private func minimalPort() -> FakeTrainingPort {
  var state = fixture(1, rows: 3)
  state.session = minimalSession
  state.canAdd = false
  state.moves[0].rest = 45
  return FakeTrainingPort(snapshot: state, today: WidgetState(updated: epoch), supportsUndo: false)
}

/// Forwards everything to the reference; each mutant breaks exactly one rule.
private class Relay: PhoneTrainingPort {
  let inner: FakeTrainingPort
  init(_ inner: FakeTrainingPort) { self.inner = inner }
  var snapshot: WorkoutState { inner.snapshot }
  var today: WidgetState { inner.today }
  func receipt(device: UUID, sequence: UInt64) -> Receipt? {
    inner.receipt(device: device, sequence: sequence)
  }
  func transact(_ command: Command, now: Date) -> Receipt { inner.transact(command, now: now) }
  func finishPreview() -> FinishPreview { inner.finishPreview() }
  func finish(exit: WorkoutExit, confirmed: Bool, command: Command, now: Date) -> Receipt {
    inner.finish(exit: exit, confirmed: confirmed, command: command, now: now)
  }
  func watchSaved(session: UUID, workout: UUID, average: Double?) {
    inner.watchSaved(session: session, workout: workout, average: average)
  }
  func healthRecordOwner(for session: UUID) -> HealthRecordOwner {
    inner.healthRecordOwner(for: session)
  }
  func updateVitals(session: UUID, bpm: Double?, kcal: Double?) {
    inner.updateVitals(session: session, bpm: bpm, kcal: kcal)
  }
  func copy(_ c: Command, sequence: UInt64? = nil, action: Action? = nil, at: Date? = nil)
    -> Command
  {
    Command(
      device: c.device, sequence: sequence ?? c.sequence, session: c.session, revision: c.revision,
      row: c.row, action: action ?? c.action, at: at ?? c.at)
  }
}

/// Forgets its receipts: a replayed command is applied again.
private final class Forgetful: Relay {
  private var renumbered: UInt64 = 1 << 40
  override func receipt(device: UUID, sequence: UInt64) -> Receipt? { nil }
  override func transact(_ command: Command, now: Date) -> Receipt {
    renumbered += 1
    let result = inner.transact(copy(command, sequence: renumbered), now: now)
    return Receipt(command, result.outcome, revision: result.committedRevision)
  }
}

/// Ignores `Command.at` and stamps the receive time.
private final class WallClock: Relay {
  override func transact(_ command: Command, now: Date) -> Receipt {
    inner.transact(copy(command, at: now), now: now)
  }
}

/// Applies a rest adjustment to the current deadline whatever base the watch saw.
private final class LaxRest: Relay {
  override func transact(_ command: Command, now: Date) -> Receipt {
    if case .adjustRest(let steps, _) = command.action, let end = inner.snapshot.restEnd {
      return inner.transact(copy(command, action: .adjustRest(steps: steps, deadline: end)), now: now)
    }
    return inner.transact(command, now: now)
  }
}

/// Publishes added sets under negative row ids.
private final class NegativeRows: Relay {
  override var snapshot: WorkoutState {
    var state = inner.snapshot
    for m in state.moves.indices {
      state.moves[m].rows = state.moves[m].rows.map { row in
        guard row.addedBy != nil else { return row }
        var copy = SetRow(id: -abs(row.id), weight: row.weight, amount: row.amount)
        copy.warmup = row.warmup
        copy.status = row.status
        copy.loggedAt = row.loggedAt
        copy.addedBy = row.addedBy
        copy.onTime = row.onTime
        copy.startedAt = row.startedAt
        return copy
      }
    }
    return state
  }
}

/// Moves the revision even when it refuses a command.
private final class RevisionOnRefusal: Relay {
  override func transact(_ command: Command, now: Date) -> Receipt {
    let result = inner.transact(command, now: now)
    if case .rejected = result.outcome { inner.edit { _ in } }
    return result
  }
}

final class PortConformanceTests: XCTestCase {
  private func failing(_ make: @escaping () -> any PhoneTrainingPort) -> Set<String> {
    Set(PortConformance(makePort: make).run().map(\.check))
  }

  func testReferencePortConformsWithEveryCapability() {
    let report = PortConformance(makePort: fullPort).report()
    XCTAssertEqual(report.failures, [], report.failures.map(\.description).joined(separator: "\n"))
    XCTAssertEqual(report.notes, [], report.notes.map(\.description).joined(separator: "\n"))
    XCTAssertEqual(report.executed, PortConformance.checkNames)
    XCTAssertEqual(Set(PortConformance.checkNames).count, PortConformance.checkNames.count)
    XCTAssertGreaterThanOrEqual(PortConformance.checkNames.count, 40)
  }

  func testReferencePortWithoutCapabilitiesConformsWithNotes() {
    let report = PortConformance(makePort: minimalPort).report()
    XCTAssertEqual(report.failures, [], report.failures.map(\.description).joined(separator: "\n"))
    XCTAssertEqual(report.executed, PortConformance.checkNames)
    XCTAssertEqual(
      Set(report.notes.map(\.check)),
      [
        "add.appendsPositiveRow", "undo.restoresPendingKeepsNumbers", "undo.onlyLastLoggedDuringRest",
        "select.changesCurrentMove", "cardio.completeStoresTapTime", "cardio.intervalScheduleStable",
      ])
    XCTAssertTrue(report.notes.allSatisfy { $0.message.hasPrefix("not offered") })
  }

  func testUnmetPreconditionIsReportedPerCheck() {
    let report = PortConformance(makePort: {
      var state = fixture(1, rows: 2)
      state.running = false
      return FakeTrainingPort(snapshot: state, today: WidgetState(updated: epoch))
    }).report()
    XCTAssertEqual(report.executed, PortConformance.checkNames)
    XCTAssertEqual(report.failures.map(\.check), PortConformance.checkNames)
    XCTAssertTrue(report.failures.allSatisfy { $0.message.hasPrefix("precondition not met") })
  }

  func testMutantThatForgetsReceiptsIsCaught() {
    let failed = failing { Forgetful(fullPort()) }
    XCTAssertTrue(failed.contains("receipt.replayAppliesOnce"), "\(failed.sorted())")
    XCTAssertTrue(failed.contains("receipt.directReplayAppliesOnce"), "\(failed.sorted())")
    XCTAssertTrue(failed.contains("receipt.batchDuplicateAppliesOnce"), "\(failed.sorted())")
  }

  func testMutantThatStampsReceiveTimeIsCaught() {
    let failed = failing { WallClock(fullPort()) }
    XCTAssertTrue(failed.contains("time.offlineReplayKeepsSpacing"), "\(failed.sorted())")
    XCTAssertTrue(failed.contains("begin.offlineReplayKeepsTapTime"), "\(failed.sorted())")
  }

  func testMutantThatAcceptsStaleRestBaseIsCaught() {
    let failed = failing { LaxRest(fullPort()) }
    XCTAssertTrue(failed.contains("rest.adjustStaleBaseRejected"), "\(failed.sorted())")
  }

  func testMutantWithNegativeAddedRowIsCaught() {
    let failed = failing { NegativeRows(fullPort()) }
    XCTAssertTrue(failed.contains("add.appendsPositiveRow"), "\(failed.sorted())")
  }

  func testMutantThatMovesRevisionOnRefusalIsCaught() {
    let failed = failing { RevisionOnRefusal(fullPort()) }
    XCTAssertTrue(failed.contains("revision.onlyRealChangesMove"), "\(failed.sorted())")
  }
}
