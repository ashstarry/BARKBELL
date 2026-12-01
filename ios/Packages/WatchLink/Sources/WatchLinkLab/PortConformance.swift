// SPDX-License-Identifier: AGPL-3.0-only
#if WATCH_LAB
import Foundation
import WatchLink

/// Executable form of `ios/Watch/PHONE_PORT.md`, with `FakeTrainingPort` as the reference.
///
/// Call it from any test target (it does not import XCTest):
///
///     let report = PortConformance(makePort: { MyAdapter(...) }).report()
///     XCTAssertEqual(report.failures, [])
///     XCTAssertEqual(report.executed, PortConformance.checkNames)
///
/// Every check runs on a fresh port from the factory. Where the rule is about what the watch
/// sees, the check drives the port through `PhoneBridge.receive(_:now:)`; where it is about the
/// port alone, it calls the port directly.
///
/// ## Factory precondition
/// Each call of `makePort` must return a new, independent port (no state or receipts shared
/// with ports returned earlier) in this situation, which is verified at the start of every check
/// and reported as a "precondition not met" failure instead of running the check:
/// - `snapshot.running == true`, `snapshot.summary == nil` and `snapshot.restEnd == nil`;
/// - `snapshot.currentMove` names a move whose first three pending rows are working
///   (non-warm-up) rows, and that move's `rest` is greater than zero;
/// - every pending row can be logged: its move is `.bodyweight` (the suite logs weight 0) or
///   has a non-empty `loads` (the suite logs the row's own weight if it is one of the loads,
///   otherwise the first load); the amount logged is `max(1, row.amount)`;
/// - the port holds no receipt for the suite's devices (deterministic UUIDs, sequence numbers
///   from 1) and `healthRecordOwner(for: snapshot.session) == .phone`;
/// - the port uses only the `now:` it is handed, never the wall clock. All times the suite uses
///   are `snapshot.started` plus offsets between −3600 s and roughly +2 h.
///
/// ## Capabilities
/// Read from the starting snapshot: `canUndo`, `canAdd`, `cardio != nil`, `cardio?.interval`,
/// and whether a second move exists (for select). `.preview` counts as offered unless the port
/// refuses it as `.unsupported`. A capability that is not offered yields a `Note`, not a
/// failure; where the reference has a defined refusal for the missing capability, that refusal
/// is still checked.
public struct PortConformance {
  /// A broken rule: the check's name and the expected and actual values.
  public struct Failure: Equatable, Sendable, CustomStringConvertible {
    public let check: String
    public let message: String
    public init(check: String, message: String) {
      self.check = check
      self.message = message
    }
    public var description: String { "\(check): \(message)" }
  }
  /// A capability the port does not offer, so part of a check was not exercised.
  public struct Note: Equatable, Sendable, CustomStringConvertible {
    public let check: String
    public let message: String
    public init(check: String, message: String) {
      self.check = check
      self.message = message
    }
    public var description: String { "\(check): \(message)" }
  }
  /// Everything one run produced, in catalogue order.
  public struct Report: Equatable, Sendable {
    public let failures: [Failure]
    public let notes: [Note]
    /// Names of the checks that ran (a check whose precondition failed still counts as run).
    public let executed: [String]
  }

  private let makePort: () -> any PhoneTrainingPort

  /// Supply a factory that returns a fresh port in the documented starting situation.
  public init(makePort: @escaping () -> any PhoneTrainingPort) { self.makePort = makePort }

  /// Every check, in the order `run()` executes them.
  public static var checkNames: [String] { catalogue.map(\.name) }
  /// Every check, in the order `run()` executes them.
  public var checkNames: [String] { Self.checkNames }

  /// Run every check and return the broken rules (empty when the port conforms).
  public func run() -> [Failure] { report().failures }

  /// Run every check (or only the named ones) and return failures, notes and executed names.
  public func report(only names: [String]? = nil) -> Report {
    var failures: [Failure] = []
    var notes: [Note] = []
    var executed: [String] = []
    for (index, check) in Self.catalogue.enumerated() where names?.contains(check.name) ?? true {
      let log = Recorder(check: check.name, index: UInt64(index))
      do {
        let probe = try Probe(log, makePort)
        try check.body(probe)
      } catch {}
      failures += log.failures
      notes += log.notes
      executed.append(check.name)
    }
    return Report(failures: failures, notes: notes, executed: executed)
  }

  fileprivate static var catalogue: [Check] {
    [
      Check("receipt.replayAppliesOnce", Rules.replayAppliesOnce),
      Check("receipt.directReplayAppliesOnce", Rules.directReplayAppliesOnce),
      Check("receipt.lookupFindsCommitted", Rules.lookupFindsCommitted),
      Check("receipt.rejectionIsTerminal", Rules.rejectionIsTerminal),
      Check("receipt.batchDuplicateAppliesOnce", Rules.batchDuplicateAppliesOnce),
      Check("revision.onlyRealChangesMove", Rules.onlyRealChangesMove),
      Check("revision.futureRevisionRejected", Rules.futureRevisionRejected),
      Check("log.marksRowAndStartsRest", Rules.marksRowAndStartsRest),
      Check("log.noRestAfterLastPendingRow", Rules.noRestAfterLastPendingRow),
      Check("log.alreadyLoggedRejected", Rules.alreadyLoggedRejected),
      Check("log.unknownRowRejected", Rules.unknownRowRejected),
      Check("log.invalidValueRejected", Rules.invalidValueRejected),
      Check("time.offlineReplayKeepsSpacing", Rules.offlineReplayKeepsSpacing),
      Check("time.futureTapClampedToReceive", Rules.futureTapClampedToReceive),
      Check("time.tapBeforeStartClampedToStart", Rules.tapBeforeStartClampedToStart),
      Check("time.finishUsesTapTime", Rules.finishUsesTapTime),
      Check("begin.onTimeAtDeadline", Rules.beginOnTimeAtDeadline),
      Check("begin.onTimeWindowIs15s", Rules.beginOnTimeWindow),
      Check("begin.earlyIsNotOnTime", Rules.beginEarly),
      Check("begin.offlineReplayKeepsTapTime", Rules.beginOfflineReplay),
      Check("begin.futureTapClampedToReceive", Rules.beginFutureTap),
      Check("begin.staleDeadlineRejected", Rules.beginStaleDeadline),
      Check("begin.wrongRowRejected", Rules.beginWrongRow),
      Check("rest.adjustMoves15sPerDetent", Rules.adjustMoves15s),
      Check("rest.adjustNeverBeforeNow", Rules.adjustNeverBeforeNow),
      Check("rest.adjustStaleBaseRejected", Rules.adjustStaleBase),
      Check("rest.adjustAfterExpiryRejected", Rules.adjustAfterExpiry),
      Check("rest.adjustStepsBounded", Rules.adjustStepsBounded),
      Check("miss.marksMissedWithoutRest", Rules.missMarksMissed),
      Check("add.appendsPositiveRow", Rules.addAppendsPositiveRow),
      Check("undo.restoresPendingKeepsNumbers", Rules.undoRestores),
      Check("undo.onlyLastLoggedDuringRest", Rules.undoOnlyDuringRest),
      Check("select.changesCurrentMove", Rules.selectChangesMove),
      Check("startToday.whileRunningUnsupported", Rules.startTodayWhileRunning),
      Check("finish.openRowsNeedPreview", Rules.finishNeedsPreview),
      Check("finish.confirmWithoutPreviewIsStale", Rules.finishConfirmWithoutPreview),
      Check("finish.previewThenConfirmSettles", Rules.finishPreviewThenConfirm),
      Check("finish.laterLogMakesPreviewStale", Rules.finishLaterLogStale),
      Check("finish.vitalsDoNotStalePreview", Rules.finishVitalsKeepPreview),
      Check("finish.unwellExitAfterPreview", Rules.finishUnwell),
      Check("finish.unwellAlwaysNeedsPreview", Rules.finishUnwellAllLogged),
      Check("finish.allLoggedSettlesWithoutPreview", Rules.finishAllLogged),
      Check("finish.todayShowsDone", Rules.finishTodayDone),
      Check("finish.directCallMustMatchCommand", Rules.finishDirectMismatch),
      Check("session.otherSessionRejected", Rules.otherSession),
      Check("session.endedSessionRejected", Rules.endedSession),
      Check("bridge.heartbeatUpToDateGetsClockOnly", Rules.heartbeatUpToDate),
      Check("bridge.heartbeatBehindGetsSnapshot", Rules.heartbeatBehind),
      Check("bridge.idleHeartbeatSendsNewerPlan", Rules.idleHeartbeatPlan),
      Check("bridge.requestSnapshotAndPulseReturnState", Rules.requestSnapshotAndPulse),
      Check("health.ownerPhoneUntilWatchSaved", Rules.healthOwner),
      Check("health.repeatedSaveIsHarmless", Rules.healthRepeat),
      Check("health.savedAverageLandsInSummary", Rules.healthAverage),
      Check("vitals.onlyActiveSessionChanges", Rules.vitals),
      Check("cardio.completeStoresTapTime", Rules.cardioComplete),
      Check("cardio.intervalScheduleStable", Rules.intervalStable),
    ]
  }
}

// MARK: - Harness

fileprivate struct Check {
  let name: String
  let body: (Probe) throws -> Void
  init(_ name: String, _ body: @escaping (Probe) throws -> Void) {
    self.name = name
    self.body = body
  }
}

fileprivate struct Stop: Error {}

fileprivate final class Recorder {
  let check: String
  let index: UInt64
  var failures: [PortConformance.Failure] = []
  var notes: [PortConformance.Note] = []
  var probes: UInt64 = 0
  init(check: String, index: UInt64) {
    self.check = check
    self.index = index
  }
  func fail(_ message: String) { failures.append(.init(check: check, message: message)) }
  func note(_ message: String) { notes.append(.init(check: check, message: message)) }
}

/// What the suite learned from the starting snapshot.
fileprivate struct Baseline {
  let session: UUID
  let start: Date
  let move: Int
  let rows: [Int]
  let rest: Int
  let load: Double
  let altLoad: Double
  let amount: Int
  let canUndo: Bool
  let canAdd: Bool
  let cardio: Bool
  let interval: Bool
  let otherMove: Int?
  let missingRow: Int
  let missingMove: Int
}

fileprivate struct Unmet: Error { let reason: String }

/// Deterministic UUID (version 4 layout) so runs are reproducible.
fileprivate func stableID(_ high: UInt64, _ low: UInt64) -> UUID {
  var b = [UInt8](repeating: 0, count: 16)
  for i in 0..<8 {
    b[i] = UInt8(truncatingIfNeeded: high >> (56 - 8 * UInt64(i)))
    b[8 + i] = UInt8(truncatingIfNeeded: low >> (56 - 8 * UInt64(i)))
  }
  b[6] = (b[6] & 0x0F) | 0x40
  b[8] = (b[8] & 0x3F) | 0x80
  return UUID(
    uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13],
      b[14], b[15]))
}

/// One fresh port plus the helpers a check uses to drive and inspect it.
fileprivate final class Probe {
  let log: Recorder
  let factory: () -> any PhoneTrainingPort
  let port: any PhoneTrainingPort
  let bridge: PhoneBridge
  let device: UUID
  let otherDevice: UUID
  let otherSession: UUID
  let base: Baseline
  private var sequence: UInt64 = 0

  init(_ log: Recorder, _ factory: @escaping () -> any PhoneTrainingPort) throws {
    log.probes += 1
    self.log = log
    self.factory = factory
    let port = factory()
    self.port = port
    bridge = PhoneBridge(port: port)
    device = stableID(0xBA2C_BE11_0000_0000 | log.index, log.probes)
    otherDevice = stableID(0xBA2C_D0D0_0000_0000 | log.index, log.probes)
    let session = port.snapshot.session
    let other = stableID(0xBA2C_5E55_0000_0000 | log.index, log.probes)
    otherSession = other == session ? stableID(0xBA2C_5E56_0000_0000 | log.index, log.probes) : other
    switch Probe.baseline(port, device: device) {
    case .success(let found): base = found
    case .failure(let unmet):
      log.fail("precondition not met: \(unmet.reason)")
      throw Stop()
    }
  }

  /// Another fresh port from the same factory, reporting into the same check.
  func fresh() throws -> Probe { try Probe(log, factory) }

  static func value(_ move: Move, _ row: SetRow) -> (weight: Double, amount: Int)? {
    let amount = max(1, row.amount)
    if move.unit == .bodyweight { return (0, amount) }
    if move.loads.contains(row.weight) { return (row.weight, amount) }
    return move.loads.first.map { ($0, amount) }
  }

  private static func baseline(_ port: any PhoneTrainingPort, device: UUID) -> Result<
    Baseline, Unmet
  > {
    let s = port.snapshot
    func unmet(_ reason: String) -> Result<Baseline, Unmet> { .failure(Unmet(reason: reason)) }
    guard s.running else { return unmet("snapshot.running is false; a running workout is needed") }
    guard s.summary == nil else { return unmet("snapshot.summary is set; the workout already ended") }
    guard s.restEnd == nil else { return unmet("snapshot.restEnd is set; no rest may be running") }
    guard let move = s.move else {
      return unmet("snapshot.currentMove (\(show(s.currentMove))) does not name a move")
    }
    let pending = move.rows.filter { $0.status == .pending }
    guard pending.count >= 3, pending.prefix(3).allSatisfy({ !$0.warmup }) else {
      return unmet(
        "current move \(move.id) needs its first three pending rows to be working rows; it has "
          + "\(pending.count) pending (\(pending.prefix(3).filter(\.warmup).count) of the first three are warm-ups)"
      )
    }
    guard move.rest > 0 else { return unmet("current move \(move.id) has rest \(move.rest); need > 0") }
    for m in s.moves {
      for r in m.rows where r.status == .pending && value(m, r) == nil {
        return unmet("move \(m.id) has pending row \(r.id) but no loadable choice in `loads`")
      }
    }
    guard port.receipt(device: device, sequence: 1) == nil else {
      return unmet("the port already holds a receipt for the suite's device \(device)")
    }
    guard port.healthRecordOwner(for: s.session) == .phone else {
      return unmet("healthRecordOwner(for: session) is already .watch")
    }
    guard let first = value(move, pending[0]) else { return unmet("current row cannot be logged") }
    let alt = move.unit == .bodyweight ? 0 : (move.loads.first { $0 != first.weight } ?? first.weight)
    let ids = s.moves.flatMap(\.rows).map(\.id)
    return .success(
      Baseline(
        session: s.session, start: s.started, move: move.id, rows: pending.prefix(3).map(\.id),
        rest: move.rest, load: first.weight, altLoad: alt, amount: first.amount,
        canUndo: s.canUndo, canAdd: s.canAdd, cardio: s.cardio != nil,
        interval: s.cardio?.interval != nil, otherMove: s.moves.first { $0.id != move.id }?.id,
        missingRow: (ids.max() ?? 0) + 1000, missingMove: (s.moves.map(\.id).max() ?? 0) + 1000))
  }

  // MARK: timeline

  var state: WorkoutState { port.snapshot }
  var start: Date { base.start }
  /// The suite's "now" for most single steps: one minute into the session.
  var t0: Date { base.start.addingTimeInterval(60) }
  var rest: TimeInterval { TimeInterval(base.rest) }
  /// A short delay that still lands inside the first rest.
  var tick: TimeInterval { min(1, rest / 4) }
  func r(_ i: Int) -> Int { base.rows[i] }

  func when(_ date: Date?) -> String {
    guard let date else { return "nil" }
    let s = date.timeIntervalSince(base.start)
    return "start\(s < 0 ? "-" : "+")\(number(abs(s)))s"
  }

  // MARK: driving

  func make(
    _ action: Action, row: Int?, at: Date, session: UUID? = nil, revision: UInt64? = nil,
    predictionID: UUID? = nil
  ) -> Command {
    sequence += 1
    let s = port.snapshot
    return Command(
      device: device, sequence: sequence, session: session ?? s.session,
      revision: revision ?? s.revision, row: row, action: action, at: at,
      predictionID: predictionID)
  }

  /// Deliver one command as the watch does and return its receipt.
  func send(_ command: Command, now: Date) throws -> Receipt {
    let replies = bridge.receive(.command(command), now: now)
    guard replies.count == 2, case .receipt(let receipt) = replies[0],
      case .snapshot(let shown) = replies[1]
    else {
      log.fail("bridge reply to \(describe(command, now: now)) was \(brief(replies))")
      throw Stop()
    }
    if shown != port.snapshot {
      log.fail(
        "snapshot changed between two reads with no input: \(differences(shown, port.snapshot))")
    }
    return receipt
  }

  /// Deliver a command that must be accepted; stop the check otherwise.
  @discardableResult func commit(_ command: Command, now: Date) throws -> Receipt {
    let receipt = try send(command, now: now)
    guard receipt.outcome == .accepted else {
      log.fail("\(describe(command, now: now)): expected accepted, got \(brief(receipt.outcome))")
      throw Stop()
    }
    return receipt
  }

  @discardableResult func accept(
    _ action: Action, row: Int?, at: Date, now: Date, predictionID: UUID? = nil
  ) throws -> Command {
    let command = make(action, row: row, at: at, predictionID: predictionID)
    try commit(command, now: now)
    return command
  }

  /// Deliver a command that must be refused with `expected` and leave the workout unchanged.
  func reject(
    _ action: Action, row: Int?, at: Date, now: Date, session: UUID? = nil,
    revision: UInt64? = nil, _ expected: Rejection
  ) throws {
    let before = port.snapshot
    let command = make(action, row: row, at: at, session: session, revision: revision)
    let receipt = try send(command, now: now)
    let what = describe(command, now: now)
    let refused = receipt.outcome == .rejected(expected)
    if !refused {
      log.fail("\(what): expected rejected(\(expected.rawValue)), got \(brief(receipt.outcome))")
    }
    unchanged(since: before, what)
    if !refused { throw Stop() }
  }

  /// Ask for a preview; false (with a note) when the port refuses it as unsupported.
  func preview(_ exit: WorkoutExit, at: Date) throws -> Bool {
    let command = make(.preview(exit), row: nil, at: at)
    let receipt = try send(command, now: at)
    if receipt.outcome == .rejected(.unsupported) {
      log.note("not offered: .preview(\(exit.rawValue)) was refused as unsupported")
      return false
    }
    try require(
      receipt.outcome == .accepted,
      "\(describe(command, now: at)): expected accepted or rejected(unsupported), got \(brief(receipt.outcome))"
    )
    return true
  }

  /// Log row r(0) at t0 and return the deadline of the rest it starts.
  func openRest() throws -> Date {
    try accept(.log(weight: base.load, amount: base.amount), row: r(0), at: t0, now: t0)
    let end = t0.addingTimeInterval(rest)
    try require(
      same(state.restEnd, end),
      "setup: logging row \(r(0)) at \(when(t0)) should start a rest ending \(when(end)), got \(when(state.restEnd))"
    )
    try require(
      state.row?.id == r(1),
      "setup: after logging row \(r(0)) the current row should be \(r(1)), got \(show(state.row?.id))"
    )
    return end
  }

  /// Log every pending row of the workout, 10 s apart from `from`; return the last log time.
  @discardableResult func logEverything(from: Date) throws -> Date {
    var t = from
    var last = from
    let limit = state.moves.reduce(0) { $0 + $1.rows.count } * 2 + 8
    for _ in 0..<limit {
      let s = state
      if let move = s.move, let row = s.row {
        guard let v = Self.value(move, row) else {
          log.fail("precondition not met: row \(row.id) of move \(move.id) has no loadable value")
          throw Stop()
        }
        try accept(.log(weight: v.weight, amount: v.amount), row: row.id, at: t, now: t)
        last = t
        t = t.addingTimeInterval(10)
      } else if let next = s.moves.first(where: { $0.rows.contains { $0.status == .pending } }) {
        try accept(.select(move: next.id), row: nil, at: t, now: t)
      } else {
        return last
      }
    }
    log.fail("logging every pending row did not finish within \(limit) commands")
    throw Stop()
  }

  // MARK: inspecting

  func row(_ id: Int) -> SetRow? {
    for move in state.moves {
      if let found = move.rows.first(where: { $0.id == id }) { return found }
    }
    return nil
  }
  var loggedWorkingRows: Int {
    state.moves.flatMap(\.rows).filter { !$0.warmup && $0.status == .logged }.count
  }

  func expect(_ ok: Bool, _ message: @autoclosure () -> String) {
    if !ok { log.fail(message()) }
  }
  func require(_ ok: Bool, _ message: @autoclosure () -> String) throws {
    if !ok {
      log.fail(message())
      throw Stop()
    }
  }
  func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ what: String) {
    if actual != expected { log.fail("\(what): expected \(show(expected)), got \(show(actual))") }
  }
  func expectTime(_ actual: Date?, _ expected: Date?, _ what: String) {
    if !same(actual, expected) {
      log.fail("\(what): expected \(when(expected)), got \(when(actual))")
    }
  }
  func expectLoad(_ actual: Double?, _ expected: Double, _ what: String) {
    if let actual, abs(actual - expected) <= 0.001 { return }
    log.fail("\(what): expected \(number(expected)), got \(show(actual))")
  }
  func expectReplies(_ actual: [WireMessage], _ expected: [WireMessage], _ what: String) {
    if actual != expected {
      log.fail("\(what): expected \(brief(expected)), got \(brief(actual))")
    }
  }
  func unchanged(since before: WorkoutState, _ what: String) {
    let after = port.snapshot
    if after != before {
      log.fail("\(what) must leave the workout unchanged; changed: \(differences(before, after))")
    }
  }

  func describe(_ command: Command, now: Date) -> String {
    let action: String
    switch command.action {
    case .startToday: action = "startToday"
    case .log(let weight, let amount): action = "log(\(number(weight))×\(amount))"
    case .miss: action = "miss"
    case .select(let move): action = "select(move \(move))"
    case .add(let move): action = "add(move \(move))"
    case .undo: action = "undo"
    case .adjustRest(let steps, let deadline):
      action = "adjustRest(\(steps) detents, base \(when(deadline)))"
    case .begin(_, let deadline): action = "begin(base \(when(deadline)))"
    case .preview(let exit): action = "preview(\(exit.rawValue))"
    case .finish(let exit, let confirmed):
      action = "finish(\(exit.rawValue), confirmed: \(confirmed))"
    case .completeCardio: action = "completeCardio"
    case .logDrop(let weight, let amount): action = "logDrop(\(number(weight))×\(amount))"
    case .addDrop: action = "addDrop"
    }
    let row = command.row.map { " row \($0)" } ?? ""
    return "\(action)\(row) [seq \(command.sequence), tapped \(when(command.at)), received \(when(now))]"
  }
}

fileprivate func same(_ a: Date?, _ b: Date?) -> Bool {
  switch (a, b) {
  case (nil, nil): return true
  case (let x?, let y?): return abs(x.timeIntervalSince(y)) <= 0.001
  default: return false
  }
}

fileprivate func number(_ x: Double) -> String {
  x.isFinite && x == x.rounded() && abs(x) < 1e15 ? String(Int(x)) : String(format: "%.3f", x)
}

fileprivate func brief(_ verdict: Verdict) -> String {
  switch verdict {
  case .accepted: return "accepted"
  case .rejected(let reason): return "rejected(\(reason.rawValue))"
  }
}

fileprivate func brief(_ receipt: Receipt) -> String {
  "receipt(seq \(receipt.sequence), \(brief(receipt.outcome)), revision \(show(receipt.committedRevision)))"
}

fileprivate func brief(_ messages: [WireMessage]) -> String {
  "[" + messages.map { brief($0) }.joined(separator: ", ") + "]"
}

fileprivate func brief(_ message: WireMessage) -> String {
  switch message {
  case .clock(let sent, let phone):
    return "clock(sent \(number(sent.timeIntervalSince1970)), phone \(number(phone.timeIntervalSince1970)))"
  case .snapshot(let s): return "snapshot(revision \(s.revision))"
  case .widget(let w): return "widget(updated \(number(w.updated.timeIntervalSince1970)))"
  case .receipt(let r): return brief(r)
  case .settled(let receipts, let s):
    return "settled(\(receipts.map { brief($0) }.joined(separator: ", ")); revision \(s.revision))"
  case .savedAck(let session, let workout): return "savedAck(\(session), \(workout))"
  default: return String(String(describing: message).prefix(80))
  }
}

fileprivate func show<T>(_ value: T) -> String { showAny(value) }

fileprivate func showAny(_ value: Any) -> String {
  if let verdict = value as? Verdict { return brief(verdict) }
  if let receipt = value as? Receipt { return brief(receipt) }
  let mirror = Mirror(reflecting: value)
  if mirror.displayStyle == .optional {
    guard let inner = mirror.children.first?.value else { return "nil" }
    return showAny(inner)
  }
  if let date = value as? Date { return number(date.timeIntervalSince1970) }
  if let x = value as? Double { return number(x) }
  return String(String(describing: value).prefix(200))
}

/// Name the fields (and row ids) that differ between two projections.
fileprivate func differences(_ a: WorkoutState, _ b: WorkoutState) -> String {
  var out: [String] = []
  func render(_ value: Any) -> String {
    let mirror = Mirror(reflecting: value)
    if mirror.displayStyle == .optional {
      guard let inner = mirror.children.first?.value else { return "nil" }
      return render(inner)
    }
    if let date = value as? Date {
      let s = date.timeIntervalSince(a.started)
      return "start\(s < 0 ? "-" : "+")\(number(abs(s)))s"
    }
    return String(describing: value)
  }
  for (l, r) in zip(Mirror(reflecting: a).children, Mirror(reflecting: b).children) {
    let x = render(l.value)
    let y = render(r.value)
    guard x != y else { continue }
    let label = l.label ?? "?"
    if label == "moves" {
      var left: [Int: String] = [:]
      var right: [Int: String] = [:]
      for move in a.moves { for row in move.rows { left[row.id] = String(describing: row) } }
      for move in b.moves { for row in move.rows { right[row.id] = String(describing: row) } }
      let changed = Set(left.keys).union(right.keys).filter { left[$0] != right[$0] }.sorted()
      out.append(changed.isEmpty ? "moves" : "rows \(changed)")
    } else {
      out.append("\(label) \(x.prefix(60)) → \(y.prefix(60))")
    }
  }
  return out.isEmpty ? "(no field differs)" : out.joined(separator: "; ")
}

// MARK: - Rules

fileprivate enum Rules {
  // MARK: receipts and revision

  static func replayAppliesOnce(_ p: Probe) throws {
    let c = p.make(.log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: p.t0)
    let first = try p.commit(c, now: p.t0)
    let after = p.state
    let second = try p.send(c, now: p.t0.addingTimeInterval(30))
    p.expectEqual(second, first, "receipt for the same device/sequence delivered again")
    p.unchanged(since: after, "delivering the same device/sequence again")
  }

  static func directReplayAppliesOnce(_ p: Probe) throws {
    let c = p.make(.log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: p.t0)
    let first = p.port.transact(c, now: p.t0)
    try p.require(
      first.outcome == .accepted,
      "transact(\(p.describe(c, now: p.t0))): expected accepted, got \(brief(first.outcome))")
    let after = p.state
    let second = p.port.transact(c, now: p.t0.addingTimeInterval(30))
    p.expectEqual(second, first, "transact called again with the same device/sequence")
    p.unchanged(since: after, "transact called again with the same device/sequence")
  }

  static func lookupFindsCommitted(_ p: Probe) throws {
    let c = p.make(.log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: p.t0)
    let receipt = try p.commit(c, now: p.t0)
    p.expectEqual(
      p.port.receipt(device: c.device, sequence: c.sequence), receipt,
      "receipt(device:sequence:) after the command committed")
    p.expectEqual(
      receipt.committedRevision, p.state.revision, "committedRevision of the accepted receipt")
    p.expect(
      p.port.receipt(device: c.device, sequence: c.sequence + 1000) == nil,
      "receipt(device:sequence:) for a sequence never sent must be nil")
    p.expect(
      p.port.receipt(device: p.otherDevice, sequence: c.sequence) == nil,
      "receipt(device:sequence:) for another device must be nil")
  }

  static func rejectionIsTerminal(_ p: Probe) throws {
    // Base deadline that will exist once row 0 is logged at t0; refused now, valid later.
    let future = p.t0.addingTimeInterval(p.rest)
    let early = p.make(.adjustRest(steps: 1, deadline: future), row: nil, at: p.t0)
    let refused = try p.send(early, now: p.t0)
    try p.require(
      refused.outcome == .rejected(.staleRestDeadline),
      "\(p.describe(early, now: p.t0)) with no rest running: expected rejected(staleRestDeadline), got \(brief(refused.outcome))"
    )
    let end = try p.openRest()
    try p.require(same(end, future), "setup: rest should end \(p.when(future))")
    let after = p.state
    let replay = try p.send(early, now: p.t0.addingTimeInterval(p.tick))
    p.expectEqual(replay, refused, "replayed refused command must return its stored receipt")
    p.unchanged(since: after, "replaying a refused command")
  }

  static func batchDuplicateAppliesOnce(_ p: Probe) throws {
    let v = (p.base.load, p.base.amount)
    let first = p.make(.log(weight: v.0, amount: v.1), row: p.r(0), at: p.t0)
    let second = p.make(
      .log(weight: v.0, amount: v.1), row: p.r(1), at: p.t0.addingTimeInterval(100))
    let batch = WireMessage.commands([first, second, first])
    let now = p.t0.addingTimeInterval(200)
    let replies = p.bridge.receive(batch, now: now)
    guard replies.count == 1, case .settled(let receipts, let shown) = replies[0] else {
      return p.expect(false, "bridge reply to a batch was \(brief(replies))")
    }
    try p.require(receipts.count == 3, "settled carries \(receipts.count) receipts for 3 commands")
    p.expectEqual(receipts[0].outcome, .accepted, "first log in the batch")
    p.expectEqual(receipts[1].outcome, .accepted, "second log in the batch")
    p.expectEqual(receipts[2], receipts[0], "receipt of the duplicate inside the batch")
    p.expect(shown == p.state, "settled snapshot differs from port.snapshot: \(differences(shown, p.state))")
    p.expectTime(p.row(p.r(0))?.loggedAt, p.t0, "row \(p.r(0)) loggedAt (applied once)")
    p.expectTime(p.row(p.r(1))?.loggedAt, p.t0.addingTimeInterval(100), "row \(p.r(1)) loggedAt")
    let after = p.state
    let again = p.bridge.receive(batch, now: now.addingTimeInterval(60))
    p.expectReplies(again, replies, "the same batch delivered again")
    p.unchanged(since: after, "the same batch delivered again")
  }

  static func onlyRealChangesMove(_ p: Probe) throws {
    let before = p.state
    _ = p.bridge.receive(
      .heartbeat(sent: p.t0, session: before.session, revision: before.revision), now: p.t0)
    _ = p.bridge.receive(.pulse(sent: p.t0), now: p.t0)
    _ = p.bridge.receive(.requestSnapshot, now: p.t0)
    p.unchanged(since: before, "heartbeat, pulse and requestSnapshot")
    try p.reject(
      .log(weight: p.base.load, amount: p.base.amount), row: p.base.missingRow, at: p.t0,
      now: p.t0, .setGone)
    let c = p.make(.log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: p.t0)
    let receipt = try p.commit(c, now: p.t0)
    p.expect(
      p.state.revision > before.revision,
      "an accepted log must move the revision past \(before.revision), got \(p.state.revision)")
    p.expectEqual(receipt.committedRevision, p.state.revision, "committedRevision of the log")
    let after = p.state
    _ = try p.send(c, now: p.t0.addingTimeInterval(5))
    p.unchanged(since: after, "a replay")
  }

  static func futureRevisionRejected(_ p: Probe) throws {
    try p.reject(
      .log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: p.t0, now: p.t0,
      revision: p.state.revision + 5, .staleRevision)
  }

  // MARK: logging

  static func marksRowAndStartsRest(_ p: Probe) throws {
    let before = p.state
    let amount = p.base.amount + 1
    let prediction = stableID(0xBA2C_9EED_0000_0000 | p.log.index, 1)
    let c = try p.accept(
      .log(weight: p.base.altLoad, amount: amount), row: p.r(0), at: p.t0, now: p.t0,
      predictionID: prediction)
    let s = p.state
    guard let row = p.row(p.r(0)) else { return p.expect(false, "row \(p.r(0)) disappeared") }
    p.expectEqual(row.status, .logged, "row status after log")
    p.expectLoad(row.weight, p.base.altLoad, "logged weight")
    p.expectEqual(row.amount, amount, "logged amount")
    p.expectTime(row.loggedAt, p.t0, "loggedAt")
    p.expectEqual(s.lastLoggedRow, p.r(0), "lastLoggedRow")
    p.expectTime(s.restEnd, p.t0.addingTimeInterval(p.rest), "restEnd (completion + move rest)")
    p.expectEqual(s.restLength, p.base.rest, "restLength (the move's rest)")
    p.expectEqual(s.restIdentity, c.restIdentity, "restIdentity (the causing command's)")
    p.expect(
      s.restGeneration > before.restGeneration,
      "restGeneration must advance when a rest starts (was \(before.restGeneration), now \(s.restGeneration))"
    )
    p.expectEqual(s.currentMove, p.base.move, "currentMove while the move has pending rows")
    p.expectEqual(s.row?.id, p.r(1), "current row after logging")
  }

  static func noRestAfterLastPendingRow(_ p: Probe) throws {
    let last = try p.logEverything(from: p.t0)
    p.expect(p.state.row == nil, "after logging every pending row a current row remains")
    p.expectTime(p.state.restEnd, nil, "restEnd after logging the last pending row at \(p.when(last))")
  }

  static func alreadyLoggedRejected(_ p: Probe) throws {
    try p.accept(.log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: p.t0, now: p.t0)
    let later = p.t0.addingTimeInterval(p.tick)
    try p.reject(
      .log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: later, now: later,
      .alreadyLogged)
  }

  static func unknownRowRejected(_ p: Probe) throws {
    let log = Action.log(weight: p.base.load, amount: p.base.amount)
    try p.reject(log, row: p.base.missingRow, at: p.t0, now: p.t0, .setGone)
    try p.reject(log, row: nil, at: p.t0, now: p.t0, .setGone)
  }

  static func invalidValueRejected(_ p: Probe) throws {
    try p.reject(.log(weight: p.base.load, amount: 0), row: p.r(0), at: p.t0, now: p.t0, .invalidValue)
    try p.reject(
      .log(weight: .nan, amount: p.base.amount), row: p.r(0), at: p.t0, now: p.t0, .invalidValue)
    guard let move = p.state.move else { return }
    let odd = move.unit == .bodyweight ? 20 : (move.loads.max() ?? 0) + 1234.5
    try p.reject(
      .log(weight: odd, amount: p.base.amount), row: p.r(0), at: p.t0, now: p.t0, .invalidValue)
  }

  // MARK: tap times

  static func offlineReplayKeepsSpacing(_ p: Probe) throws {
    let offsets: [TimeInterval] = [0, 150, 300]
    let commands = offsets.enumerated().map { i, offset in
      p.make(
        .log(weight: p.base.load, amount: p.base.amount), row: p.r(i),
        at: p.t0.addingTimeInterval(offset))
    }
    let replies = p.bridge.receive(.commands(commands), now: p.t0.addingTimeInterval(900))
    guard replies.count == 1, case .settled(let receipts, _) = replies[0] else {
      return p.expect(false, "bridge reply to a batch was \(brief(replies))")
    }
    try p.require(
      receipts.map(\.outcome) == [.accepted, .accepted, .accepted],
      "offline batch outcomes: expected 3 × accepted, got \(receipts.map { brief($0.outcome) })")
    for (i, offset) in offsets.enumerated() {
      p.expectTime(
        p.row(p.r(i))?.loggedAt, p.t0.addingTimeInterval(offset),
        "loggedAt of row \(p.r(i)) tapped offline and delivered at \(p.when(p.t0.addingTimeInterval(900)))"
      )
    }
    let expected = p.state.row == nil ? nil : p.t0.addingTimeInterval(300 + p.rest)
    p.expectTime(p.state.restEnd, expected, "restEnd anchored to the last offline completion")
  }

  static func futureTapClampedToReceive(_ p: Probe) throws {
    try p.accept(
      .log(weight: p.base.load, amount: p.base.amount), row: p.r(0),
      at: p.t0.addingTimeInterval(600), now: p.t0)
    p.expectTime(p.row(p.r(0))?.loggedAt, p.t0, "loggedAt of a tap stamped 600 s after receipt")
    p.expectTime(p.state.restEnd, p.t0.addingTimeInterval(p.rest), "restEnd of that log")
  }

  static func tapBeforeStartClampedToStart(_ p: Probe) throws {
    try p.accept(
      .log(weight: p.base.load, amount: p.base.amount), row: p.r(0),
      at: p.start.addingTimeInterval(-3600), now: p.t0)
    p.expectTime(p.row(p.r(0))?.loggedAt, p.start, "loggedAt of a tap stamped before session start")
    p.expectTime(p.state.restEnd, p.start.addingTimeInterval(p.rest), "restEnd of that log")
  }

  static func finishUsesTapTime(_ p: Probe) throws {
    let tap = try p.logEverything(from: p.t0).addingTimeInterval(30)
    try p.accept(.finish(.finish, confirmed: false), row: nil, at: tap, now: tap.addingTimeInterval(600))
    p.expectEqual(
      p.state.summary?.elapsed, Int(tap.timeIntervalSince(p.start)),
      "summary.elapsed of a finish tapped \(p.when(tap)) and delivered 600 s later")
  }

  // MARK: begin (GO)

  static func beginOnTimeAtDeadline(_ p: Probe) throws {
    let end = try p.openRest()
    try p.accept(.begin(stamp: end, deadline: end), row: p.r(1), at: end, now: end)
    let row = p.row(p.r(1))
    p.expectTime(row?.startedAt, end, "startedAt of a GO at the deadline")
    p.expectEqual(row?.onTime, true, "onTime of a GO at the deadline")
    p.expectEqual(row?.status, .pending, "status of the begun row")
    p.expectTime(p.state.restEnd, nil, "restEnd after GO")
    p.expectEqual(p.state.row?.id, p.r(1), "current row after GO")
  }

  static func beginOnTimeWindow(_ p: Probe) throws {
    for (offset, onTime) in [(14.0, true), (15.0, false)] {
      let q = try (offset == 14 ? p : p.fresh())
      let end = try q.openRest()
      let go = end.addingTimeInterval(offset)
      try q.accept(.begin(stamp: go, deadline: end), row: q.r(1), at: go, now: go)
      q.expectEqual(q.row(q.r(1))?.onTime, onTime, "onTime of a GO \(number(offset)) s after the deadline")
      q.expectTime(q.row(q.r(1))?.startedAt, go, "startedAt of that GO")
    }
  }

  static func beginEarly(_ p: Probe) throws {
    let end = try p.openRest()
    let go = end.addingTimeInterval(-min(5, p.rest / 2))
    try p.accept(.begin(stamp: go, deadline: end), row: p.r(1), at: go, now: go)
    p.expectEqual(p.row(p.r(1))?.onTime, false, "onTime of a GO before the deadline")
    p.expectTime(p.row(p.r(1))?.startedAt, go, "startedAt of an early GO")
    p.expectTime(p.state.restEnd, nil, "restEnd after an early GO")
  }

  static func beginOfflineReplay(_ p: Probe) throws {
    let end = try p.openRest()
    let go = end.addingTimeInterval(3)
    try p.accept(.begin(stamp: go, deadline: end), row: p.r(1), at: go, now: end.addingTimeInterval(600))
    p.expectTime(p.row(p.r(1))?.startedAt, go, "startedAt of a GO delivered 597 s late")
    p.expectEqual(p.row(p.r(1))?.onTime, true, "onTime judged on the tap time, not the delivery")
  }

  static func beginFutureTap(_ p: Probe) throws {
    let end = try p.openRest()
    let received = end.addingTimeInterval(5)
    try p.accept(
      .begin(stamp: end.addingTimeInterval(60), deadline: end), row: p.r(1),
      at: end.addingTimeInterval(60), now: received)
    p.expectTime(p.row(p.r(1))?.startedAt, received, "startedAt of a GO stamped after receipt")
    p.expectEqual(p.row(p.r(1))?.onTime, true, "onTime of that GO (receive time inside the window)")
  }

  static func beginStaleDeadline(_ p: Probe) throws {
    let guess = p.t0.addingTimeInterval(p.rest)
    try p.reject(.begin(stamp: p.t0, deadline: guess), row: p.r(0), at: p.t0, now: p.t0, .staleRestDeadline)
    let end = try p.openRest()
    try p.reject(
      .begin(stamp: end, deadline: end.addingTimeInterval(1)), row: p.r(1), at: end, now: end,
      .staleRestDeadline)
  }

  static func beginWrongRow(_ p: Probe) throws {
    let end = try p.openRest()
    try p.reject(.begin(stamp: end, deadline: end), row: p.r(2), at: end, now: end, .setGone)
    try p.reject(.begin(stamp: end, deadline: end), row: p.base.missingRow, at: end, now: end, .setGone)
  }

  // MARK: rest adjustment

  static func adjustMoves15s(_ p: Probe) throws {
    let end = try p.openRest()
    let identity = p.state.restIdentity
    let now = p.t0.addingTimeInterval(p.tick)
    try p.accept(.adjustRest(steps: 2, deadline: end), row: nil, at: now, now: now)
    p.expectTime(p.state.restEnd, end.addingTimeInterval(30), "restEnd after +2 detents")
    p.expectEqual(p.state.restIdentity, identity, "restIdentity after a retiming")
    p.expectEqual(p.state.restLength, p.base.rest, "restLength after a retiming")
    let later = now.addingTimeInterval(p.tick)
    try p.accept(.adjustRest(steps: -1, deadline: end.addingTimeInterval(30)), row: nil, at: later, now: later)
    p.expectTime(p.state.restEnd, end.addingTimeInterval(15), "restEnd after a further −1 detent")
  }

  static func adjustNeverBeforeNow(_ p: Probe) throws {
    let end = try p.openRest()
    let steps = -min(1000, p.base.rest / 15 + 4)
    let now = p.t0.addingTimeInterval(p.tick)
    try p.accept(.adjustRest(steps: steps, deadline: end), row: nil, at: p.t0, now: now)
    let expected = max(now, end.addingTimeInterval(Double(steps) * 15))
    p.expectTime(p.state.restEnd, expected, "restEnd after \(steps) detents (clamped to receive time)")
  }

  static func adjustStaleBase(_ p: Probe) throws {
    try p.reject(
      .adjustRest(steps: 1, deadline: p.t0.addingTimeInterval(p.rest)), row: nil, at: p.t0,
      now: p.t0, .staleRestDeadline)
    let end = try p.openRest()
    let now = p.t0.addingTimeInterval(p.tick)
    try p.reject(
      .adjustRest(steps: 1, deadline: end.addingTimeInterval(15)), row: nil, at: now, now: now,
      .staleRestDeadline)
    try p.reject(
      .adjustRest(steps: -1, deadline: end.addingTimeInterval(-15)), row: nil, at: now, now: now,
      .staleRestDeadline)
  }

  static func adjustAfterExpiry(_ p: Probe) throws {
    let end = try p.openRest()
    try p.reject(.adjustRest(steps: 1, deadline: end), row: nil, at: end, now: end, .staleRestDeadline)
    let late = end.addingTimeInterval(5)
    try p.reject(.adjustRest(steps: 1, deadline: end), row: nil, at: late, now: late, .staleRestDeadline)
  }

  static func adjustStepsBounded(_ p: Probe) throws {
    let end = try p.openRest()
    let now = p.t0.addingTimeInterval(p.tick)
    try p.reject(.adjustRest(steps: 1001, deadline: end), row: nil, at: now, now: now, .invalidValue)
    try p.reject(.adjustRest(steps: -1001, deadline: end), row: nil, at: now, now: now, .invalidValue)
  }

  // MARK: miss, add, undo, select, start

  static func missMarksMissed(_ p: Probe) throws {
    _ = try p.openRest()
    guard let before = p.row(p.r(1)) else { return p.expect(false, "row \(p.r(1)) missing") }
    let tap = p.t0.addingTimeInterval(10)
    try p.accept(.miss, row: p.r(1), at: tap, now: p.t0.addingTimeInterval(400))
    let row = p.row(p.r(1))
    p.expectEqual(row?.status, .missed, "row status after miss")
    p.expectTime(row?.loggedAt, tap, "loggedAt of a miss tapped 390 s before delivery")
    p.expectLoad(row?.weight, before.weight, "weight of a missed row (unchanged)")
    p.expectEqual(row?.amount, before.amount, "amount of a missed row (unchanged)")
    p.expectTime(p.state.restEnd, nil, "restEnd after a miss")
  }

  static func addAppendsPositiveRow(_ p: Probe) throws {
    guard p.base.canAdd else {
      try p.reject(.add(move: p.base.move), row: nil, at: p.t0, now: p.t0, .unsupported)
      return p.log.note("not offered: snapshot.canAdd is false; verified .add is refused as unsupported")
    }
    let before = p.state
    guard let move = before.move, let last = move.rows.last else { return }
    let ids = Set(before.moves.flatMap(\.rows).map(\.id))
    let c = try p.accept(.add(move: move.id), row: nil, at: p.t0, now: p.t0)
    guard let grown = p.state.moves.first(where: { $0.id == move.id }) else {
      return p.expect(false, "move \(move.id) disappeared after add")
    }
    p.expectEqual(grown.rows.count, move.rows.count + 1, "row count of move \(move.id) after add")
    guard let added = grown.rows.first(where: { $0.addedBy == c.restIdentity }) else {
      return p.expect(false, "no row of move \(move.id) has addedBy == \(c.restIdentity)")
    }
    p.expect(added.id > 0, "added row id must be positive, got \(added.id)")
    p.expect(!ids.contains(added.id), "added row id \(added.id) reuses an existing row id")
    let all = p.state.moves.flatMap(\.rows).map(\.id)
    p.expect(Set(all).count == all.count, "row ids are not unique after add: \(all)")
    p.expectEqual(added.status, .pending, "status of the added row")
    p.expectLoad(added.weight, last.weight, "weight of the added row (copied from the last row)")
    p.expectEqual(added.amount, last.amount, "amount of the added row (copied from the last row)")
    try p.reject(.add(move: p.base.missingMove), row: nil, at: p.t0, now: p.t0, .setGone)
  }

  static func undoRestores(_ p: Probe) throws {
    let amount = p.base.amount + 1
    try p.accept(.log(weight: p.base.altLoad, amount: amount), row: p.r(0), at: p.t0, now: p.t0)
    let now = p.t0.addingTimeInterval(p.tick)
    guard p.base.canUndo else {
      try p.reject(.undo, row: p.r(0), at: now, now: now, .unsupported)
      return p.log.note("not offered: snapshot.canUndo is false; verified .undo is refused as unsupported")
    }
    try p.accept(.undo, row: p.r(0), at: now, now: now)
    let row = p.row(p.r(0))
    p.expectEqual(row?.status, .pending, "status of the undone row")
    p.expectLoad(row?.weight, p.base.altLoad, "weight of the undone row (kept)")
    p.expectEqual(row?.amount, amount, "amount of the undone row (kept)")
    p.expectTime(row?.loggedAt, nil, "loggedAt of the undone row")
    p.expectTime(row?.startedAt, nil, "startedAt of the undone row")
    p.expectEqual(row?.onTime, false, "onTime of the undone row")
    p.expectTime(p.state.restEnd, nil, "restEnd after undo")
    p.expectEqual(p.state.lastLoggedRow, nil, "lastLoggedRow after undo")
    p.expectEqual(p.state.currentMove, p.base.move, "currentMove after undo")
    p.expectEqual(p.state.row?.id, p.r(0), "current row after undo")
  }

  static func undoOnlyDuringRest(_ p: Probe) throws {
    guard p.base.canUndo else {
      return p.log.note("not offered: snapshot.canUndo is false")
    }
    let end = try p.openRest()
    let now = p.t0.addingTimeInterval(p.tick)
    try p.reject(.undo, row: p.r(1), at: now, now: now, .setGone)
    try p.reject(.undo, row: p.r(0), at: end, now: end, .setGone)
  }

  static func selectChangesMove(_ p: Probe) throws {
    try p.reject(.select(move: p.base.missingMove), row: nil, at: p.t0, now: p.t0, .setGone)
    guard let other = p.base.otherMove else {
      try p.accept(.select(move: p.base.move), row: nil, at: p.t0, now: p.t0)
      p.expectEqual(p.state.currentMove, p.base.move, "currentMove after selecting it")
      return p.log.note("not offered: the workout has one move, so switching moves was not exercised")
    }
    try p.accept(.select(move: other), row: nil, at: p.t0, now: p.t0)
    p.expectEqual(p.state.currentMove, other, "currentMove after select(move \(other))")
    try p.accept(.select(move: p.base.move), row: nil, at: p.t0, now: p.t0)
    p.expectEqual(p.state.currentMove, p.base.move, "currentMove after selecting back")
    p.expectEqual(p.state.row?.id, p.r(0), "current row after selecting back")
  }

  static func startTodayWhileRunning(_ p: Probe) throws {
    try p.reject(.startToday, row: nil, at: p.t0, now: p.t0, .unsupported)
  }

  // MARK: finish

  static func finishNeedsPreview(_ p: Probe) throws {
    try p.reject(.finish(.finish, confirmed: false), row: nil, at: p.t0, now: p.t0, .needsPreview)
  }

  static func finishConfirmWithoutPreview(_ p: Probe) throws {
    try p.reject(.finish(.finish, confirmed: true), row: nil, at: p.t0, now: p.t0, .stalePreview)
  }

  static func finishPreviewThenConfirm(_ p: Probe) throws {
    try p.accept(.log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: p.t0, now: p.t0)
    let at = p.t0.addingTimeInterval(p.tick)
    guard try p.preview(.finish, at: at) else { return }
    p.expectEqual(p.state.preview, p.port.finishPreview(), "published preview vs finishPreview()")
    let confirm = at.addingTimeInterval(p.tick)
    try p.accept(.finish(.finish, confirmed: true), row: nil, at: confirm, now: confirm)
    let s = p.state
    p.expect(s.summary != nil, "summary after a confirmed finish")
    p.expectEqual(s.running, false, "running after a confirmed finish")
    p.expectEqual(s.summary?.exit, .finish, "summary.exit")
    p.expectEqual(s.summary?.logged, p.loggedWorkingRows, "summary.logged (logged working rows)")
    p.expectTime(s.restEnd, nil, "restEnd after finish")
  }

  static func finishLaterLogStale(_ p: Probe) throws {
    guard try p.preview(.finish, at: p.t0) else { return }
    let at = p.t0.addingTimeInterval(p.tick)
    try p.accept(.log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: at, now: at)
    let confirm = at.addingTimeInterval(p.tick)
    try p.reject(.finish(.finish, confirmed: true), row: nil, at: confirm, now: confirm, .stalePreview)
    p.expectEqual(p.state.running, true, "running after a refused stale confirm")
  }

  static func finishVitalsKeepPreview(_ p: Probe) throws {
    guard try p.preview(.finish, at: p.t0) else { return }
    _ = p.bridge.receive(.vitals(session: p.base.session, bpm: 118, kcal: 35), now: p.t0)
    let confirm = p.t0.addingTimeInterval(p.tick)
    try p.accept(.finish(.finish, confirmed: true), row: nil, at: confirm, now: confirm)
    p.expect(p.state.summary != nil, "summary after confirming a preview that only vitals followed")
  }

  static func finishUnwell(_ p: Probe) throws {
    try p.reject(.finish(.unwell, confirmed: false), row: nil, at: p.t0, now: p.t0, .needsPreview)
    guard try p.preview(.finish, at: p.t0) else { return }
    try p.reject(.finish(.unwell, confirmed: true), row: nil, at: p.t0, now: p.t0, .stalePreview)
    guard try p.preview(.unwell, at: p.t0) else { return }
    p.expectEqual(p.state.preview?.voidPack, false, "preview.voidPack for the unwell exit")
    let confirm = p.t0.addingTimeInterval(p.tick)
    try p.accept(.finish(.unwell, confirmed: true), row: nil, at: confirm, now: confirm)
    p.expectEqual(p.state.summary?.exit, .unwell, "summary.exit after the unwell exit")
    p.expectEqual(p.state.running, false, "running after the unwell exit")
  }

  static func finishUnwellAllLogged(_ p: Probe) throws {
    let at = try p.logEverything(from: p.t0).addingTimeInterval(10)
    try p.reject(.finish(.unwell, confirmed: false), row: nil, at: at, now: at, .needsPreview)
  }

  static func finishAllLogged(_ p: Probe) throws {
    let at = try p.logEverything(from: p.t0).addingTimeInterval(10)
    try p.accept(.finish(.finish, confirmed: false), row: nil, at: at, now: at)
    let s = p.state
    p.expect(s.summary != nil, "summary after finishing a fully logged workout")
    p.expectEqual(s.running, false, "running after finish")
    p.expectEqual(s.summary?.exit, .finish, "summary.exit")
    p.expectEqual(s.summary?.logged, p.loggedWorkingRows, "summary.logged (logged working rows)")
    p.expectTime(s.restEnd, nil, "restEnd after finish")
  }

  static func finishTodayDone(_ p: Probe) throws {
    let at = try p.logEverything(from: p.t0).addingTimeInterval(10)
    try p.accept(.finish(.finish, confirmed: false), row: nil, at: at, now: at)
    p.expectEqual(p.port.today.mode, .done, "today.mode after finish")
  }

  static func finishDirectMismatch(_ p: Probe) throws {
    let before = p.state
    let c = p.make(.log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: p.t0)
    let receipt = p.port.finish(exit: .finish, confirmed: true, command: c, now: p.t0)
    p.expectEqual(
      receipt.outcome, .rejected(.invalidValue),
      "finish(exit:confirmed:command:now:) with a command whose action is not that finish")
    p.unchanged(since: before, "a mismatched finish call")
  }

  // MARK: sessions

  static func otherSession(_ p: Probe) throws {
    try p.reject(
      .log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: p.t0, now: p.t0,
      session: p.otherSession, .sessionEnded)
    try p.reject(
      .finish(.finish, confirmed: false), row: nil, at: p.t0, now: p.t0, session: p.otherSession,
      .sessionEnded)
  }

  static func endedSession(_ p: Probe) throws {
    let at = try p.logEverything(from: p.t0).addingTimeInterval(10)
    try p.accept(.finish(.finish, confirmed: false), row: nil, at: at, now: at)
    let later = at.addingTimeInterval(5)
    let actions: [(Action, Int?)] = [
      (.select(move: p.base.move), nil), (.log(weight: p.base.load, amount: p.base.amount), p.r(0)),
      (.miss, p.r(0)), (.add(move: p.base.move), nil), (.undo, p.r(0)),
      (.adjustRest(steps: 1, deadline: later), nil), (.completeCardio, nil),
      (.finish(.finish, confirmed: true), nil),
    ]
    for (action, row) in actions {
      try p.reject(action, row: row, at: later, now: later, .sessionEnded)
    }
  }

  // MARK: bridge replies

  static func heartbeatUpToDate(_ p: Probe) throws {
    let s = p.state
    let sent = p.t0.addingTimeInterval(-0.25)
    let reply = p.bridge.receive(.heartbeat(sent: sent, session: s.session, revision: s.revision), now: p.t0)
    p.expectReplies(reply, [.clock(sent: sent, phone: p.t0)], "heartbeat from an up-to-date watch")
  }

  static func heartbeatBehind(_ p: Probe) throws {
    let old = p.state.revision
    try p.accept(.log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: p.t0, now: p.t0)
    let s = p.state
    let expected: [WireMessage] = [.clock(sent: p.t0, phone: p.t0), .snapshot(s)]
    p.expectReplies(
      p.bridge.receive(.heartbeat(sent: p.t0, session: s.session, revision: old), now: p.t0),
      expected, "heartbeat from a watch at an older revision")
    p.expectReplies(
      p.bridge.receive(.heartbeat(sent: p.t0, session: nil, revision: nil), now: p.t0), expected,
      "heartbeat from a watch with no workout")
    p.expectReplies(
      p.bridge.receive(.heartbeat(sent: p.t0, session: p.otherSession, revision: s.revision), now: p.t0),
      expected, "heartbeat from a watch holding another session")
  }

  static func idleHeartbeatPlan(_ p: Probe) throws {
    let today = p.port.today
    let s = p.state
    let clock = WireMessage.clock(sent: p.t0, phone: p.t0)
    func idle(_ revision: UInt64, _ plan: Date?) -> [WireMessage] {
      p.bridge.receive(
        .idleHeartbeat(sent: p.t0, session: s.session, revision: revision, planUpdated: plan), now: p.t0)
    }
    p.expectReplies(idle(s.revision, today.updated), [clock], "idle heartbeat, workout and plan current")
    p.expectReplies(
      idle(s.revision, today.updated.addingTimeInterval(-86400)), [clock, .widget(today)],
      "idle heartbeat holding an older plan date")
    p.expectReplies(idle(s.revision, nil), [clock, .widget(today)], "idle heartbeat holding no plan")
    let old = s.revision
    try p.accept(.log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: p.t0, now: p.t0)
    let now = p.state
    let plan = p.port.today
    p.expectReplies(
      p.bridge.receive(
        .idleHeartbeat(
          sent: p.t0, session: now.session, revision: old,
          planUpdated: plan.updated.addingTimeInterval(-86400)), now: p.t0),
      [clock, .snapshot(now), .widget(plan)], "idle heartbeat behind on both workout and plan")
  }

  static func requestSnapshotAndPulse(_ p: Probe) throws {
    p.expectReplies(
      p.bridge.receive(.requestSnapshot, now: p.t0), [.snapshot(p.state), .widget(p.port.today)],
      "requestSnapshot")
    p.expectReplies(
      p.bridge.receive(.pulse(sent: p.t0), now: p.t0.addingTimeInterval(1)),
      [.clock(sent: p.t0, phone: p.t0.addingTimeInterval(1)), .snapshot(p.state)], "pulse")
  }

  // MARK: health and vitals

  static func healthOwner(_ p: Probe) throws {
    let session = p.base.session
    let workout = stableID(0xBA2C_4EA1_0000_0000 | p.log.index, 1)
    let before = p.state
    let reply = p.bridge.receive(.saved(session: session, workout: workout), now: p.t0)
    p.expectReplies(reply, [.savedAck(session: session, workout: workout)], "reply to .saved")
    p.expectEqual(p.port.healthRecordOwner(for: session), .watch, "healthRecordOwner after watchSaved")
    p.expectEqual(
      p.port.healthRecordOwner(for: p.otherSession), .phone,
      "healthRecordOwner of a session the watch never saved")
    p.unchanged(since: before, "a watch save during a running workout")
  }

  static func healthRepeat(_ p: Probe) throws {
    let session = p.base.session
    let workout = stableID(0xBA2C_4EA1_0000_0000 | p.log.index, 1)
    _ = p.bridge.receive(.saved(session: session, workout: workout), now: p.t0)
    let after = p.state
    let again = p.bridge.receive(.saved(session: session, workout: workout), now: p.t0.addingTimeInterval(5))
    p.expectReplies(again, [.savedAck(session: session, workout: workout)], "reply to a repeated .saved")
    p.expectEqual(p.port.healthRecordOwner(for: session), .watch, "owner after a repeated save")
    let other = stableID(0xBA2C_4EA1_0000_0000 | p.log.index, 2)
    _ = p.bridge.receive(.saved(session: session, workout: other), now: p.t0.addingTimeInterval(6))
    p.expectEqual(p.port.healthRecordOwner(for: session), .watch, "owner after a second workout id")
    p.unchanged(since: after, "repeated watch saves")
  }

  static func healthAverage(_ p: Probe) throws {
    let at = try p.logEverything(from: p.t0).addingTimeInterval(10)
    try p.accept(.finish(.finish, confirmed: false), row: nil, at: at, now: at)
    let session = p.base.session
    let workout = stableID(0xBA2C_4EA1_0000_0000 | p.log.index, 3)
    _ = p.bridge.receive(.saved(session: session, workout: workout, average: 131), now: at)
    p.expectEqual(p.state.summary?.averageHeartRate, 131, "summary.averageHeartRate after the save")
    let after = p.state
    _ = p.bridge.receive(.saved(session: session, workout: workout, average: 131), now: at)
    p.unchanged(since: after, "the same save with the same average repeated")
  }

  static func vitals(_ p: Probe) throws {
    let reply = p.bridge.receive(.vitals(session: p.base.session, bpm: 121, kcal: 42), now: p.t0)
    p.expectReplies(reply, [], "reply to .vitals")
    p.expectEqual(p.state.heartRate, 121, "heartRate after vitals")
    p.expectEqual(p.state.activeEnergyKcal, 42, "activeEnergyKcal after vitals")
    let after = p.state
    _ = p.bridge.receive(.vitals(session: p.base.session, bpm: 121, kcal: 42), now: p.t0)
    p.unchanged(since: after, "identical vitals repeated")
    _ = p.bridge.receive(.vitals(session: p.otherSession, bpm: 90, kcal: 5), now: p.t0)
    p.unchanged(since: after, "vitals for another session")
  }

  // MARK: cardio

  static func cardioComplete(_ p: Probe) throws {
    guard p.base.cardio else {
      try p.reject(.completeCardio, row: nil, at: p.t0, now: p.t0, .unavailable)
      return p.log.note(
        "not offered: the starting snapshot has no cardio; verified .completeCardio is refused as unavailable")
    }
    let c = try p.accept(.completeCardio, row: nil, at: p.t0, now: p.t0.addingTimeInterval(400))
    p.expectTime(p.state.cardioCompletedAt, p.t0, "cardioCompletedAt of a finisher delivered 400 s late")
    p.expect(p.state.cardio == nil, "cardio must be cleared by completeCardio")
    let after = p.state
    _ = try p.send(c, now: p.t0.addingTimeInterval(500))
    p.unchanged(since: after, "a replayed completeCardio")
    let q = try p.fresh()
    try q.accept(.completeCardio, row: nil, at: q.t0.addingTimeInterval(900), now: q.t0)
    q.expectTime(q.state.cardioCompletedAt, q.t0, "cardioCompletedAt of a tap stamped after receipt")
    let r = try p.fresh()
    try r.accept(.completeCardio, row: nil, at: r.start.addingTimeInterval(-100), now: r.t0)
    r.expectTime(r.state.cardioCompletedAt, r.start, "cardioCompletedAt of a tap before session start")
  }

  static func intervalStable(_ p: Probe) throws {
    guard p.base.interval, let schedule = p.state.cardio?.interval else {
      return p.log.note("not offered: the starting snapshot has no cardio.interval schedule")
    }
    let offsets = schedule.boundaries.map(\.offset)
    p.expect(!offsets.isEmpty, "interval schedule has no boundaries")
    p.expect(offsets.allSatisfy { $0 >= 0 }, "interval boundary offsets must be ≥ 0, got \(offsets)")
    p.expect(
      zip(offsets, offsets.dropFirst()).allSatisfy { $0 <= $1 },
      "interval boundary offsets must be ordered, got \(offsets)")
    try p.accept(.log(weight: p.base.load, amount: p.base.amount), row: p.r(0), at: p.t0, now: p.t0)
    p.expectEqual(
      p.state.cardio?.interval, schedule, "interval schedule after an unrelated log (same id, origin, boundaries)")
    let at = p.t0.addingTimeInterval(p.tick)
    try p.accept(.completeCardio, row: nil, at: at, now: at)
    p.expect(p.state.cardio?.interval == nil, "interval schedule must be gone after completeCardio")
  }
}

#endif
