// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Accumulates local crown motion while a single phone mutation is outstanding.
public struct RestCrown: Codable, Sendable {
  private struct Flight: Codable, Sendable {
    let sequence: UInt64, base: Date, steps: Int, sent: Date
    var revision: UInt64?
  }
  private var key: String?
  private var waiting = 0
  private var flight: Flight?
  private var waitingBase: Date?
  public var hasWork: Bool { waiting != 0 || flight != nil }
  private var lastTurn: Date?
  public init() {}
  private func identity(_ s: WorkoutState) -> String? {
    guard let id = s.restIdentity ?? s.lastLoggedRow.map({ String($0) }) else { return nil }
    return s.session.uuidString + "/" + id
  }
  public mutating func turn(_ steps: Int, state: WorkoutState, now: Date) {
    guard state.restEnd != nil, let id = identity(state), steps != 0 else { return }
    if key != id {
      self = RestCrown()
      key = id
    }
    if waiting == 0 && flight == nil { waitingBase = state.restEnd }
    waiting += steps
    lastTurn = now
  }
  public func visible(_ state: WorkoutState) -> WorkoutState {
    guard let base = state.restEnd, key != nil, key == identity(state), let lastTurn else {
      return state
    }
    var result = state
    var end = base
    if let flight, base == flight.base {
      end = max(flight.sent, base.addingTimeInterval(Double(flight.steps) * 15))
    }
    if waiting != 0 { end = max(lastTurn, end.addingTimeInterval(Double(waiting) * 15)) }
    result.restEnd = end
    return result
  }
  public mutating func next(state: WorkoutState, now: Date, force: Bool = false) -> Action? {
    guard key == identity(state) else { return nil }
    reconcile(state)
    guard key != nil, key == identity(state), flight == nil, waiting != 0, let base = state.restEnd,
      let lastTurn
    else { return nil }
    guard force || now.timeIntervalSince(lastTurn) >= 0.4 || visible(state).restEnd! <= now else {
      return nil
    }
    return .adjustRest(steps: waiting, deadline: base)
  }
  public mutating func sent(_ command: Command) {
    guard case .adjustRest(let steps, let base) = command.action else { return }
    flight = Flight(sequence: command.sequence, base: base, steps: steps, sent: command.at)
    waiting -= steps
    waitingBase = nil
  }
  /// Returns true for this accumulator's receipt, allowing stale deadlines to settle silently.
  public mutating func receive(_ receipt: Receipt) -> Bool {
    guard flight?.sequence == receipt.sequence else { return false }
    switch receipt.outcome {
    case .accepted: flight?.revision = receipt.committedRevision
    case .rejected: self = RestCrown()
    }
    return true
  }
  public mutating func reconcile(_ state: WorkoutState) {
    if key != identity(state) || state.restEnd == nil {
      self = RestCrown()
      return
    }
    if let revision = flight?.revision, state.revision >= revision {
      flight = nil
      waitingBase = state.restEnd
    } else if flight == nil, waiting != 0, let waitingBase, waitingBase != state.restEnd {
      self = RestCrown()
    }
  }
}
