// SPDX-License-Identifier: AGPL-3.0-only
#if WATCH_LAB
import Foundation
import WatchLink

/// Probe store. Receipt and workout persist in one Codable image; a real adapter must commit both atomically.
public final class FakeTrainingPort: PhoneTrainingPort, Codable {
  public private(set) var snapshot: WorkoutState
  public var today: WidgetState
  public var supportsUndo: Bool { didSet { snapshot.canUndo = supportsUndo } }
  private var ledger: [UUID: [UInt64: Receipt]] = [:]
  private var healthRecords: [UUID: UUID] = [:]
  /// Averages that arrived before their workout was settled (the watch may save first).
  private var earlyAverages: [UUID: Double]?
  private var allocatedRow: Int
  private var undoRow: Int?
  private struct PreviewStamp: Codable {
    let serial: UInt64
    let exit: WorkoutExit
  }
  private var trainingSerial: UInt64 = 0
  private var previews: [UUID: PreviewStamp] = [:]
  /// Initialize an isolated store with its workout, dated plan and undo capability.
  public init(snapshot: WorkoutState, today: WidgetState, supportsUndo: Bool = false) {
    self.snapshot = snapshot
    self.today = today
    self.today.sessionID = snapshot.session
    self.supportsUndo = supportsUndo
    self.snapshot.canUndo = supportsUndo
    allocatedRow = snapshot.moves.flatMap(\.rows).map(\.id).max() ?? 0
  }
  /// Look up the previously committed result of this exact device/sequence pair.
  public func receipt(device: UUID, sequence: UInt64) -> Receipt? { ledger[device]?[sequence] }
  /// Record the confirmed Health UUID idempotently and attach the final measured average.
  public func watchSaved(session: UUID, workout: UUID, average: Double? = nil) {
    if let old = healthRecords[session], old != workout { return }
    healthRecords[session] = workout
    guard session == snapshot.session, let average, average.isFinite, average > 0 else { return }
    if snapshot.summary == nil {
      earlyAverages = (earlyAverages ?? [:]).merging([session: average]) { _, new in new }
    } else if snapshot.summary?.averageHeartRate != average {
      snapshot.summary?.averageHeartRate = average
      snapshot.revision += 1
    }
  }
  /// Return watch ownership only for a confirmed saved workout.
  public func healthRecordOwner(for session: UUID) -> HealthRecordOwner {
    healthRecords[session] == nil ? .phone : .watch
  }
  /// Apply live measurements only to the corresponding active session.
  public func updateVitals(session: UUID, bpm: Double?, kcal: Double?) {
    guard session == snapshot.session, snapshot.summary == nil else { return }
    guard snapshot.heartRate != bpm || snapshot.activeEnergyKcal != kcal else { return }
    snapshot.heartRate = bpm
    snapshot.activeEnergyKcal = kcal
    snapshot.revision += 1
  }
  /// Simulates an edit or reordering on the authoritative phone.
  public func edit(_ body: (inout WorkoutState) -> Void) {
    body(&snapshot)
    snapshot.revision += 1
    trainingSerial += 1
    allocatedRow = max(allocatedRow, snapshot.moves.flatMap(\.rows).map(\.id).max() ?? 0)
  }
  private func location(_ id: Int?) -> (Int, Int)? {
    for (e, move) in snapshot.moves.enumerated() {
      if let i = move.rows.firstIndex(where: { $0.id == id }) { return (e, i) }
    }
    return nil
  }
  /// Commit a validated mutation and its replayable receipt in the same state image.
  public func transact(_ command: Command, now: Date) -> Receipt {
    if let cached = receipt(device: command.device, sequence: command.sequence) { return cached }
    let rejection: Rejection?
    if command.session != snapshot.session || snapshot.summary != nil {
      rejection = .sessionEnded
    } else if !snapshot.running && command.action != .startToday {
      rejection = .unavailable
    } else if command.revision > snapshot.revision {
      rejection = .staleRevision
    } else {
      rejection = apply(command, now)
    }
    if rejection == nil {
      snapshot.revision += 1
      let totals = finishPreview()
      snapshot.packProgress = PackProgress(
        fraction: Double(totals.counted) / Double(max(1, totals.planned)), revealed: totals.cards,
        goldPending: snapshot.summary?.goldPack == true)
      if case .preview = command.action {} else { trainingSerial += 1 }
    }
    let result = Receipt(
      command, rejection.map(Verdict.rejected) ?? .accepted, revision: snapshot.revision)
    ledger[command.device, default: [:]][command.sequence] = result
    return result
  }

  private func apply(_ command: Command, _ now: Date) -> Rejection? {
    let event = command.eventTime(start: snapshot.started, received: now)
    switch command.action {
    case .startToday:
      guard !snapshot.running && [.today, .late].contains(today.mode) else { return .unsupported }
      snapshot.running = true
      snapshot.started = now
      today.mode = .live
      today.updated = now
    case .log(let weight, let amount):
      return mark(
        command.row, weight: weight, amount: amount, missed: false, now: event,
        identity: command.restIdentity)
    case .miss:
      return mark(
        command.row, weight: 0, amount: 0, missed: true, now: event, identity: command.restIdentity)
    case .select(let id):
      guard snapshot.moves.contains(where: { $0.id == id }) else { return .setGone }
      snapshot.currentMove = id
    case .add(let id):
      guard snapshot.canAdd else { return .unsupported }
      guard let e = snapshot.moves.firstIndex(where: { $0.id == id }),
        let base = snapshot.moves[e].rows.last
      else { return .setGone }
      allocatedRow += 1
      snapshot.moves[e].rows.append(
        SetRow(id: allocatedRow, weight: base.weight, amount: base.amount))
      snapshot.moves[e].rows[snapshot.moves[e].rows.count - 1].addedBy = command.restIdentity
      if snapshot.row == nil { snapshot.currentMove = id }
    case .undo:
      guard supportsUndo else { return .unsupported }
      guard let id = undoRow, command.row == id, snapshot.canUndo,
        snapshot.restEnd.map({ now < $0 }) == true, let (e, i) = location(id)
      else { return .setGone }
      snapshot.moves[e].rows[i].status = .pending
      snapshot.moves[e].rows[i].startedAt = nil
      snapshot.moves[e].rows[i].loggedAt = nil
      snapshot.moves[e].rows[i].onTime = false
      snapshot.currentMove = snapshot.moves[e].id
      snapshot.restEnd = nil
      snapshot.lastLoggedRow = nil
      snapshot.canUndo = supportsUndo
      undoRow = nil
    case .adjustRest(let steps, let deadline):
      guard let end = snapshot.restEnd, end == deadline, now < end else {
        return .staleRestDeadline
      }
      guard (-1000...1000).contains(steps) else { return .invalidValue }
      snapshot.restEnd = max(now, end.addingTimeInterval(Double(steps) * 15))
    case .begin(_, let deadline):
      let stamp = event
      guard snapshot.restEnd == deadline else { return .staleRestDeadline }
      guard let (e, i) = location(command.row), snapshot.row?.id == command.row else {
        return .setGone
      }
      guard stamp >= snapshot.started && stamp <= now.addingTimeInterval(1) else {
        return .invalidValue
      }
      snapshot.moves[e].rows[i].onTime = stamp >= deadline && stamp.timeIntervalSince(deadline) < 15
      snapshot.moves[e].rows[i].startedAt = stamp
      snapshot.restEnd = nil
      snapshot.canUndo = supportsUndo
    case .preview(let exit):
      var result = finishPreview()
      if exit == .unwell { result.voidPack = false }
      snapshot.preview = result
      previews[command.device] = PreviewStamp(serial: trainingSerial, exit: exit)
    case .finish(let exit, let confirmed):
      if !snapshot.allWorkLogged || exit == .unwell {
        guard confirmed else { return .needsPreview }
        guard
          previews[command.device]?.serial == trainingSerial
            && previews[command.device]?.exit == exit
        else { return .stalePreview }
      }
      let rows = snapshot.moves.flatMap(\.rows).filter { !$0.warmup && $0.status == .logged }
      let preview = finishPreview()
      var result = Summary()
      result.exit = exit
      result.logged = rows.count
      result.elapsed = max(0, Int(event.timeIntervalSince(snapshot.started)))
      result.cards = exit == .finish && preview.voidPack ? 0 : preview.cards
      result.packs = result.cards == 0 ? 0 : 1
      result.volume = snapshot.moves.filter { $0.amountUnit == .reps }.flatMap(\.rows).filter {
        !$0.warmup && $0.status == .logged
      }.reduce(0) { $0 + $1.weight * Double($1.amount) }
      result.streak = today.streak
      snapshot.running = false
      snapshot.summary = result
      if let average = earlyAverages?.removeValue(forKey: snapshot.session) {
        snapshot.summary?.averageHeartRate = average
      }
      today.mode = .done
      today.pose = exit == .unwell ? .care : .proud
      today.packsWaiting += result.packs
      snapshot.restEnd = nil
      snapshot.canUndo = supportsUndo
    case .logDrop, .addDrop:
      // b34: this stand-in never offers drops (`canDrop` stays nil), so a wrist never sends these to it.
      return .unsupported
    case .completeCardio:
      guard snapshot.cardio != nil else { return .unavailable }
      snapshot.cardioCompletedAt = event
      snapshot.cardio = nil
    }
    return nil
  }
  private func mark(
    _ id: Int?, weight: Double, amount: Int, missed: Bool, now: Date, identity: String
  ) -> Rejection? {
    guard let (e, i) = location(id) else { return .setGone }
    let move = snapshot.moves[e]
    guard move.rows[i].status == .pending else { return .alreadyLogged }
    guard
      missed
        || (weight.isFinite && amount > 0
          && (move.unit == .bodyweight ? weight == 0 : move.loads.contains(weight)))
    else { return .invalidValue }
    snapshot.moves[e].rows[i].loggedAt = now
    snapshot.moves[e].rows[i].status = missed ? .missed : .logged
    if !missed {
      snapshot.moves[e].rows[i].weight = weight
      snapshot.moves[e].rows[i].amount = amount
    }
    snapshot.currentMove =
      snapshot.moves[e].rows.contains(where: { $0.status == .pending })
      ? move.id
      : snapshot.moves.first(where: { $0.rows.contains(where: { $0.status == .pending }) })?.id
    snapshot.restIdentity = identity
    snapshot.restLength = move.rest
    snapshot.restGeneration += 1
    snapshot.lastLoggedRow = id
    snapshot.restEnd =
      snapshot.row == nil || missed ? nil : now.addingTimeInterval(Double(snapshot.restLength))
    undoRow = missed ? nil : id
    snapshot.canUndo = supportsUndo
    return nil
  }
  /// Dispatch a confirmed or direct finish through the same idempotent transaction path.
  public func finish(exit: WorkoutExit, confirmed: Bool, command: Command, now: Date) -> Receipt {
    guard command.action == .finish(exit, confirmed: confirmed) else {
      return Receipt(command, .rejected(.invalidValue))
    }
    return transact(command, now: now)
  }
  /// Project counts, pending cards and voidness using the probe's logged-only fallback.
  public func finishPreview() -> FinishPreview {
    let rows = snapshot.moves.flatMap(\.rows).filter { !$0.warmup }
    let count = rows.filter { $0.status == .logged }.count
    let ratio = Double(count) / Double(max(rows.count, 1))
    return FinishPreview(
      counted: count, planned: rows.count, cards: [0.20, 0.60, 0.80].filter { ratio >= $0 }.count,
      voidPack: false)
  }
}

#endif
