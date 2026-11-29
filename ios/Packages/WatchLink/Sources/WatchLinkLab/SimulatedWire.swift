// SPDX-License-Identifier: AGPL-3.0-only
#if WATCH_LAB
import Foundation
import WatchLink

/// Two Sendable endpoints share this virtual clock and the fault-injecting transport used by convergence tests.
public actor SimulatedWire {
  private var network: SimulatedTransport
  private var tick = 0
  /// Create a shared deterministic fault queue for both endpoints.
  public init(seed: UInt64) { network = SimulatedTransport(seed: seed) }
  /// Set virtual loss, duplication, delay and partition behaviour for subsequent packets.
  public func configure(loss: Int, duplicates: Int, maximumDelay: Int, partition: Bool) {
    network.lossPercent = min(100, max(0, loss))
    network.duplicatePercent = min(100, max(0, duplicates))
    network.maximumDelay = max(0, maximumDelay)
    network.partition = partition
  }
  fileprivate func offer(_ data: Data, to side: SimulatedTransport.Side) throws {
    network.send(try WireCodec.decode(data), to: side, at: tick)
  }
  /// Advance the virtual clock and return packets that became deliverable.
  public func advance(to time: Int) -> [(SimulatedTransport.Side, WireMessage)] {
    precondition(time >= tick)
    tick = time
    return network.deliver(at: time)
  }
}
/// A byte-oriented link endpoint backed by a shared virtual wire.
public struct SimulatedEndpoint: LinkTransport {
  public let wire: SimulatedWire, destination: SimulatedTransport.Side
  /// Bind outgoing encoded packets to a destination on the shared wire.
  public init(wire: SimulatedWire, destination: SimulatedTransport.Side) {
    self.wire = wire
    self.destination = destination
  }
  /// Offer encoded bytes to the virtual peer at its current simulated instant.
  public func send(_ data: Data) async throws { try await wire.offer(data, to: destination) }
}

#endif
