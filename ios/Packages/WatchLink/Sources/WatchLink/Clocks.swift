// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// NTP midpoint correction; use the lowest RTT among recent exchanges.
public struct ClockOffset: Codable, Sendable {
  private struct Sample: Codable, Sendable {
    let received: Date
    let delay, offset: TimeInterval
  }
  private var samples: [Sample] = []
  /// Start with zero clock correction pending the first valid exchange.
  public init() {}
  /// Add one clock exchange, using local send/receive instants and the remote phone timestamp.
  public mutating func record(sent: Date, phone: Date, received: Date) {
    let delay = received.timeIntervalSince(sent)
    guard delay >= 0 && delay <= 10 else { return }
    samples.removeAll { received.timeIntervalSince($0.received) > 60 }
    samples.append(
      Sample(
        received: received, delay: delay,
        offset: (sent...received).contains(phone)
          ? 0 : phone.timeIntervalSince(sent.addingTimeInterval(delay / 2))))
    if samples.count > 60 { samples.removeFirst() }
  }
  /// Translate a local date onto the phone clock using the best recent exchange.
  public func phoneTime(_ local: Date) -> Date {
    local.addingTimeInterval(samples.min(by: { $0.delay < $1.delay })?.offset ?? 0)
  }
}
/// Presentation at a phone-clock instant: remaining rest, the 15-second GO window, or the normal set page.
public enum RestPhase: Equatable, Sendable {
  case rest(seconds: Int, pose: Pose)
  case go(seconds: Int)
  case set(overtime: Int?)
  /// Classify an instant against the authoritative deadline, including the exclusive end of GO.
  public static func at(_ now: Date, deadline: Date?) -> Self {
    guard let deadline else { return .set(overtime: nil) }
    let left = deadline.timeIntervalSince(now)
    if left > 0 { return .rest(seconds: Int(ceil(left)), pose: left <= 10 ? .shout : .waiting) }
    if left > -15 { return .go(seconds: Int(ceil(15 + left))) }
    return .set(overtime: Int(-left))
  }
}
/// Persistent tutorial state keyed by workout identity; repeated turns in the same workout count once.
public struct CrownTeaching: Codable, Equatable, Sendable {
  private var turned = Set<UUID>()
  private var taught: UUID?
  public var showCrownHint: Bool { turned.count < 2 }
  /// Begin with no taught workout or counted turns.
  public init() {}
  /// Return true once per eligible workout to request the teaching animation and click.
  public mutating func appeared(workout: UUID) -> Bool {
    guard showCrownHint, taught != workout else { return false }
    taught = workout
    return true
  }
  /// Count a deliberate crown turn towards the two-distinct-workout teaching limit.
  public mutating func turned(in workout: UUID) { if showCrownHint { turned.insert(workout) } }
}
/// Device-local guard for reduced luminance and the short wake-up settling period.
public struct CrownGuard: Sendable {
  private var reduced = false
  private var resumed: Date?
  /// Create an active-display guard before the first luminance transition.
  public init() {}
  /// Update the display state and remember the instant it returned to normal luminance.
  public mutating func setReduced(_ value: Bool, now: Date) {
    if reduced && !value { resumed = now }
    reduced = value
  }
  /// Return whether a detent at this local instant may alter workout values.
  public func allows(_ now: Date) -> Bool {
    !reduced && (resumed.map { now.timeIntervalSince($0) >= 0.6 } ?? true)
  }
}
/// Phone-authored phase names interpreted without recomputing an interval workout on the wrist.
public enum IntervalPhase: String, Codable, Sendable { case prep, work, rest, done }
/// One phase transition, expressed in elapsed workout seconds and a one-based round number.
public struct PhaseBoundary: Codable, Equatable, Sendable {
  public var offset: Int, phase: IntervalPhase, round: Int, total: Int
  /// Create a transition at a whole-second offset from the supplied block start.
  public init(_ offset: Int, _ phase: IntervalPhase, _ round: Int, _ total: Int) {
    self.offset = offset
    self.phase = phase
    self.round = round
    self.total = total
  }
}
/// Authoritative interval timeline. Pause freezes elapsed offset; resume shifts the origin.
public struct IntervalSchedule: Codable, Equatable, Sendable {
  /// Same id across pauses/resumes; offsets stay in workout time.
  public var id: UUID, start: Date, pausedOffset: Int?, boundaries: [PhaseBoundary]
  /// Use a stable id for the block, a phone-clock origin and an ordered boundary list.
  public init(id: UUID, start: Date, boundaries: [PhaseBoundary]) {
    self.id = id
    self.start = start
    self.boundaries = boundaries
  }
  /// Return elapsed whole seconds from the supplied origin, or the frozen pause offset.
  public func offset(at now: Date) -> Int {
    pausedOffset ?? Int(floor(now.timeIntervalSince(start)))
  }
  /// Return the last applicable phone boundary with seconds until the next boundary.
  public func current(at now: Date) -> (PhaseBoundary, Int)? {
    let elapsed = offset(at: now)
    guard let i = boundaries.lastIndex(where: { $0.offset <= elapsed }) else { return nil }
    return (
      boundaries[i], i + 1 < boundaries.count ? max(0, boundaries[i + 1].offset - elapsed) : 0
    )
  }
}
/// Persisted cursor over the supplied interval schedule. Each due boundary is consumed once.
public struct IntervalPlayer: Codable, Sendable {
  private var id: UUID?
  private var lastOffset = -1
  /// Start before the first boundary of a new schedule.
  public init() {}
  /// Emit interval signals crossed since the last processed offset, including count-in clicks.
  public mutating func advance(_ schedule: IntervalSchedule, at now: Date) -> [TapKind] {
    if id != schedule.id {
      id = schedule.id
      lastOffset = -1
    }
    let through = schedule.offset(at: now)
    guard through > lastOffset else { return [] }
    let after = lastOffset
    lastOffset = through
    var output = [(Int, TapKind)]()
    for step in schedule.boundaries {
      if step.phase == .work {
        for t in step.offset - 3..<step.offset where t >= 0 && t > after && t <= through {
          output.append((t, .click))
        }
      }
      guard step.offset > after, step.offset <= through else { continue }
      switch step.phase {
      case .work: output.append((step.offset, .start))
      case .rest: output.append((step.offset, .stop))
      case .done: output.append((step.offset, .success))
      case .prep: break
      }
    }
    return output.sorted { $0.0 < $1.0 }.map(\.1)
  }
}
