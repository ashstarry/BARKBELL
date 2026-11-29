// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Persist this whole value after enqueue, before transmission, and after handling responses.
/// Only the head is transmitted so commands authored offline retain wrist order.
public struct WristLink: Codable, Sendable {
  public private(set) var snapshot: WorkoutState?
  public private(set) var pending: [Command] = []
  public private(set) var decisions: [UInt64: Verdict] = [:]
  public private(set) var widget: WidgetState?
  public let device: UUID
  private var sequence: UInt64 = 0
  private struct Applied: Codable, Sendable {
    let command: Command
    let revision: UInt64
  }
  private var applied: [Applied]?
  private var retired: Set<UUID> = []
  /// Use a stable per-install device identifier for sequences persisted with this journal.
  public init(device: UUID) { self.device = device }
  /// Assign the next device sequence and retain the command until a terminal acknowledgement.
  @discardableResult public mutating func enqueue(
    _ action: Action, row: Int?, at: Date = Date(), predictionID: UUID? = nil
  ) -> Command? {
    guard let snapshot, row.map({ $0 >= 0 }) != false else { return nil }
    sequence += 1
    let command = Command(
      device: device, sequence: sequence, session: snapshot.session, revision: snapshot.revision,
      row: row, action: action, at: at, predictionID: predictionID)
    pending.append(command)
    return command
  }
  /// Keep replay order; one reply can acknowledge and refresh a disconnected backlog at once.
  public var nextTransmission: WireMessage? {
    guard let first = pending.first else { return nil }
    return pending.count == 1 ? .command(first) : .commands(Array(pending.prefix(32)))
  }
  /// Produce a clock/revision heartbeat and any ordered pending transmission.
  public func outbound(at date: Date) -> [WireMessage] {
    [.heartbeat(sent: date, session: snapshot?.session, revision: snapshot?.revision)]
      + (nextTransmission.map { [$0] } ?? [])
  }
  /// Merge a non-stale projection or resolve queued commands from a receipt.
  public mutating func receive(_ message: WireMessage) {
    switch message {
    case .settled(let receipts, let state):
      receive(.snapshot(state))
      for receipt in receipts { receive(.receipt(receipt)) }
    case .snapshot(let new):
      if let old = snapshot {
        if new.session == old.session {
          guard new.revision >= old.revision else { return }
        } else {
          let newKey = (new.createdAt ?? new.started, new.session.uuidString)
          let oldKey = (old.createdAt ?? old.started, old.session.uuidString)
          guard !retired.contains(new.session), newKey > oldKey else { return }
          retired.insert(old.session)
        }
      }
      if let id = widget?.sessionID, id != new.session { widget = nil }
      snapshot = new
      applied?.removeAll { $0.command.session != new.session || $0.revision <= new.revision }
    case .receipt(let result):
      guard result.device == device,
        let index = pending.firstIndex(where: { $0.sequence == result.sequence })
      else { return }
      let command = pending.remove(at: index)
      if result.outcome == .accepted, let revision = result.committedRevision, let state = snapshot,
        state.session == command.session, revision > state.revision
      {
        if applied == nil { applied = [] }
        applied?.append(Applied(command: command, revision: revision))
      }
      decisions[result.sequence] = result.outcome
      // Only recent outcomes are ever read (the finish preview's); the journal must not grow for ever.
      if decisions.count > 64 {
        for old in decisions.keys.sorted().dropLast(64) { decisions.removeValue(forKey: old) }
      }
    case .widget(let new):
      if let id = new.sessionID,
        retired.contains(id) || (snapshot != nil && snapshot?.session != id)
      {
        return
      }
      if widget.map({ $0.sessionID != new.sessionID || $0.updated <= new.updated }) != false {
        widget = new
      }
    default: break
    }
  }
  /// Optimistic row navigation is display-only. Score, reward and Health ownership stay on the phone.
  public var visible: WorkoutState? {
    guard var result = snapshot else { return nil }
    let touched = ((applied?.map(\.command) ?? []) + pending).sorted { $0.sequence < $1.sequence }
      .filter { $0.session == result.session }
    for command in touched {
      switch command.action {
      case .completeCardio: result.cardio = nil
      case .select(let id): result.currentMove = id
      case .begin where result.row?.id == command.row:
        // The set's window starts at the GO, as long as the rest's window was (the phone confirms it).
        if let end = result.restEnd, let setEnd = result.setEnd, setEnd >= end {
          result.setEnd = command.at.addingTimeInterval(setEnd.timeIntervalSince(end))
        } else if result.restEnd != nil {
          result.setEnd = nil
        }
        result.restEnd = nil
      case .add(let move) where result.canAdd:
        if let i = result.moves.firstIndex(where: { $0.id == move }),
          let last = result.moves[i].rows.last,
          !result.moves[i].rows.contains(where: { $0.addedBy == command.restIdentity })
        {
          var added = SetRow(
            id: -Int(clamping: command.sequence), weight: last.weight, amount: last.amount)
          added.addedBy = command.restIdentity
          result.moves[i].rows.append(added)
          if result.row == nil { result.currentMove = move }
        }
      case .undo where result.canUndo:
        if result.lastLoggedRow == command.row, let id = command.row {
          for e in result.moves.indices {
            if let i = result.moves[e].rows.firstIndex(where: { $0.id == id }) {
              result.moves[e].rows[i].status = .pending
              result.moves[e].rows[i].startedAt = nil
              result.moves[e].rows[i].loggedAt = nil
              result.moves[e].rows[i].onTime = false
              result.currentMove = result.moves[e].id
              result.lastLoggedRow = nil
              result.restEnd = nil
              result.setEnd = nil
              result.restIdentity = nil
            }
          }
        }
      case .log, .miss:
        for e in result.moves.indices {
          if let i = result.moves[e].rows.firstIndex(where: {
            $0.id == command.row && $0.status == .pending
          }) {
            switch command.action {
            case .log(let weight, let amount):
              result.moves[e].rows[i].weight = weight
              result.moves[e].rows[i].amount = amount
              result.moves[e].rows[i].status = .logged
            default: result.moves[e].rows[i].status = .missed
            }
            result.moves[e].rows[i].loggedAt = max(command.at, result.started)
            // The next set's window is the phone's to say (its length depends on the move).
            result.setEnd = nil
            result.currentMove = result.moves[e].id
            if result.row == nil {
              result.currentMove =
                result.moves.first(where: { $0.rows.contains(where: { $0.status == .pending }) })?
                .id
            }
            if case .log = command.action, result.row != nil {
              result.restLength = result.moves[e].rest
              result.restEnd = max(command.at, result.started).addingTimeInterval(
                Double(result.restLength))
              result.restIdentity = command.restIdentity
              result.lastLoggedRow = command.row
            } else {
              result.restEnd = nil
              result.lastLoggedRow = nil
            }
          }
        }
      default: break
      }
    }
    return result
  }
}
