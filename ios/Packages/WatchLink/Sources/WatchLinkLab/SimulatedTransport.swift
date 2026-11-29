// SPDX-License-Identifier: AGPL-3.0-only
#if WATCH_LAB
import Foundation
import WatchLink

/// Deterministic bidirectional transport. Delivery goes through the same message handlers as device channels.
public struct SimulatedTransport {
  /// Receiving endpoint of a packet in the fault simulator.
  public enum Side: Sendable { case phone, wrist }
  public var seed: UInt64
  public var partition = false
  public var lossPercent = 30, duplicatePercent = 20
  public var maximumDelay = 5
  private var queue: [(Side, Int, WireMessage)] = []
  /// Use a repeatable fault stream so a failing seed can be replayed.
  public init(seed: UInt64) { self.seed = seed }
  private mutating func draw(_ bound: Int) -> Int {
    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return Int((seed >> 32) % UInt64(bound))
  }
  /// Schedule a datagram, applying seeded loss, duplication and delivery delay.
  public mutating func send(_ message: WireMessage, to side: Side, at instant: Int) {
    guard !partition, draw(100) >= lossPercent else { return }
    let copies = draw(100) < duplicatePercent ? 2 : 1
    for _ in 0..<copies { queue.append((side, instant + draw(maximumDelay + 1), message)) }
  }
  /// Remove packets due by this simulated instant, including reordered duplicates.
  public mutating func deliver(at instant: Int) -> [(Side, WireMessage)] {
    let ready = queue.filter { $0.1 <= instant }
    queue.removeAll { $0.1 <= instant }
    guard !partition else { return [] }
    return ready.reversed().map { ($0.0, $0.2) }
  }
  /// Restore a lossless connected link with zero additional delay.
  public mutating func heal() {
    partition = false
    lossPercent = 0
    duplicatePercent = 0
    maximumDelay = 0
  }
}

#endif
