// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Try the live workout transport first, then offer precisely the same envelope to the companion transport.
public struct TransportRoute: LinkTransport {
  public let live: (any LinkTransport)?
  public let companion: any LinkTransport
  /// Supply the active mirrored channel when available and the companion channel for fallback.
  public init(live: (any LinkTransport)?, companion: any LinkTransport) {
    self.live = live
    self.companion = companion
  }
  /// Try the live channel, falling back to the companion channel on a delivery error.
  public func send(_ data: Data) async throws {
    if let live {
      do {
        try await live.send(data)
        return
      } catch is CancellationError { throw CancellationError() } catch {}
    }
    try await companion.send(data)
  }
}
