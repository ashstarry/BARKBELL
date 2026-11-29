// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Portable representation of watch haptic types used by the platform player.
public enum TapKind: String, Codable, Sendable {
  case start, stop, click, notification, directionUp, success, retry
}
/// Workout and connectivity events, with fixed haptic and splash policies.
public enum MomentKind: String, Codable, CaseIterable, Sendable {
  case join, wristLog, phoneLog, restOver, card, record, over30, over120, over240, halfway, lastTwo,
    finish, unwell, disconnected, connected
  public var priority: Int {
    switch self {
    case .record: 4
    case .restOver: 3
    case .card: 2
    default: 1
    }
  }
  public var tap: TapKind? {
    switch self {
    case .join: .start
    case .wristLog: .click
    case .restOver: .notification
    case .card: .directionUp
    case .record, .finish: .success
    case .over30, .over120, .over240: .retry
    default: nil
    }
  }
  public var duration: TimeInterval? {
    switch self {
    case .join: 1.2
    case .card: 1.5
    case .record, .over30, .over120, .over240: 2
    default: nil
    }
  }
  public var isNag: Bool { [.over30, .over120, .over240].contains(self) }
}
/// Deduplicable, dated phone or local event containing numbers and coach metadata.
public struct Moment: Codable, Equatable, Sendable {
  public let id: UUID, kind: MomentKind, coach: Coach, tier: Tier, timestamp: Date
  public var sessionID: UUID?
  public var value: Double?
  /// Retain the event id across retransmission; timestamp and value come from the event producer.
  public init(
    id: UUID, kind: MomentKind, coach: Coach, tier: Tier, timestamp: Date, value: Double? = nil
  ) {
    self.id = id
    self.kind = kind
    self.coach = coach
    self.tier = tier
    self.timestamp = timestamp
    self.value = value
  }
}
/// Haptics due on this update and the presently visible splash, if any.
public struct MomentOutput: Equatable, Sendable {
  public var haptics: [TapKind] = []
  public var splash: Moment?
}
/// One scheduler per workout. Radio retries and new snapshots do not replay a seen event.
public struct MomentPlanner: Codable, Sendable {
  private var seen = Set<UUID>()
  private var queue = [Moment]()
  private var lastTap: Date?
  private var until: Date?
  private var displayed: Moment?
  /// Start a new workout with empty deduplication and presentation queues.
  public init() {}
  /// Advance the transient event queue and enforce haptic spacing at the supplied time.
  public mutating func step(
    _ events: [Moment], now: Date, lastCrown: Date?, reduced: Bool, connected: Bool, interval: Bool
  ) -> MomentOutput {
    var output = MomentOutput()
    let fresh = events.filter { seen.insert($0.id).inserted && (!$0.kind.isNag || connected) }
      .sorted { $0.kind.priority > $1.kind.priority }
    if interval {
      queue.removeAll()
      displayed = nil
      until = nil
      return output
    }
    // Rest-over is a deadline signal and always fires. A simultaneous record still leads the visual queue.
    let chosen = fresh.first { $0.kind == .restOver } ?? fresh.first { $0.kind.tap != nil }
    if let chosen, let tap = chosen.kind.tap,
      chosen.kind == .restOver || lastTap.map({ now.timeIntervalSince($0) >= 2 }) != false
    {
      output.haptics = [tap]
      lastTap = now
    }
    if !connected && displayed?.kind.isNag == true {
      displayed = nil
      until = nil
    }
    queue += fresh.filter { $0.kind.duration != nil }
    queue.removeAll { now.timeIntervalSince($0.timestamp) > 10 || (!connected && $0.kind.isNag) }
    if reduced || lastCrown.map({ now.timeIntervalSince($0) < 2 }) == true { return output }
    if until.map({ now >= $0 }) != false {
      displayed = queue.isEmpty ? nil : queue.removeFirst()
      until = displayed.flatMap { $0.kind.duration }.map { now.addingTimeInterval($0) }
    }
    output.splash = displayed
    return output
  }
}
