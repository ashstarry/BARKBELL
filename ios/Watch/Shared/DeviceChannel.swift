// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import WatchLink

/// Native transport adapter. An unavailable mirrored session falls through to WC for the identical encoded packet.
@MainActor final class DeviceChannel: LinkTransport {
  let health = WristWorkout()
  private(set) lazy var connectivity: WristConnectivity = WristConnectivity(
    availability: { [weak self] in
      Task { @MainActor in self?.availability?() }
    },
    contextRequest: { [weak self] packets in
      Task { @MainActor in
        guard let self, let respond = self.respond else { return }
        do {
          var replies = [WireMessage]()
          for data in packets {
            let message = try WireCodec.decode(data)
            #if WATCH_LAB
              LinkTrace.record(message, "in")
            #endif
            replies += respond(message)
          }
          #if WATCH_LAB
            for message in replies { LinkTrace.record(message, "out") }
          #endif
          try self.answerContext(replies)
        } catch { Instrument.note("Context reply deferred \(error)") }
      }
    },
    request: { [weak self] data, reply in
      Task { @MainActor in
        guard let self else {
          reply.finish(Data())
          return
        }
        do {
          let message = try WireCodec.decode(data)
          #if WATCH_LAB
            LinkTrace.record(message, "in")
          #endif
          if let respond = self.respond {
            let replies = respond(message)
            #if WATCH_LAB
              for message in replies { LinkTrace.record(message, "out") }
            #endif
            let packets = try replies.map(WireCodec.encode)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            reply.finish(try encoder.encode(packets))
          } else {
            self.receive?(message)
            reply.finish(Data())
          }
        } catch {
          reply.finish(Data())
          Instrument.note("Companion request failed \(error)")
        }
      }
    }
  ) { [weak self] data in
    Task { @MainActor in self?.decode(data) }
  }
  private func answerContext(_ packets: [WireMessage]) throws {
    try connectivity.answerContext(packets)
  }
  var availability: (() -> Void)?
  var respond: ((WireMessage) -> [WireMessage])?
  var receive: ((WireMessage) -> Void)?
  var preferMirror = false
  func start() {
    health.inbound = { [weak self] in self?.decode($0) }
    connectivity.activate()
    #if os(iOS)
      health.listen()
    #endif
  }
  private func decode(_ bytes: Data) {
    do {
      let m = try WireCodec.decode(bytes)
      #if WATCH_LAB
        LinkTrace.record(m, "in")
      #endif
      receive?(m)
    } catch { Instrument.note("Link decode error \(error)") }
  }
  func send(_ data: Data) async throws {
    let route = TransportRoute(live: preferMirror ? health : nil, companion: connectivity)
    try await route.send(data)
  }
  func emit(_ message: WireMessage) async throws {
    #if WATCH_LAB
      LinkTrace.record(message, "out")
    #endif
    #if os(watchOS)
      // A new watch process can remain WC-unreachable after the peer answered its predecessor.
      // Keep the dated request path functional without ever inventing a positive reachability signal.
      if !connectivity.reachable {
        try? connectivity.offerContext(message)
      }
    #endif
    do { try await send(WireCodec.encode(message)) } catch {
      #if os(watchOS)
        try? connectivity.offerContext(message)
      #endif
      throw error
    }
  }
}
/// Keep the journal and the associated projection in a single atomically replaced file.
struct JournalFile<Value: Codable> {
  let url: URL
  init(_ filename: String) {
    url = URL.documentsDirectory.appending(path: filename)
  }
  func restore() throws -> Value? {
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
  }
  func save(_ value: Value) throws {
    try JSONEncoder().encode(value).write(to: url, options: .atomic)
  }
  /// Keep an unreadable file for inspection under another name and free the real one.
  func setAside() {
    let spare = url.appendingPathExtension("unreadable")
    try? FileManager.default.removeItem(at: spare)
    try? FileManager.default.moveItem(at: url, to: spare)
  }
}
