// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import WatchConnectivity
import WatchLink

/// Real-device experiment endpoint. Echoed sequence numbers measure round-trip time.
final class WristConnectivity: NSObject, WCSessionDelegate, LinkTransport, @unchecked Sendable {
  private let session = WCSession.default

  struct Reply: @unchecked Sendable {
    let finish: (Data) -> Void
  }
  private let contextRequest: @Sendable ([Data]) -> Void
  private let request: @Sendable (Data, Reply) -> Void
  let inbound: @Sendable (Data) -> Void
  private let availability: @Sendable () -> Void
  init(
    availability: @escaping @Sendable () -> Void = {},
    contextRequest: @escaping @Sendable ([Data]) -> Void,
    request: @escaping @Sendable (Data, Reply) -> Void,
    inbound: @escaping @Sendable (Data) -> Void = { _ in }
  ) {
    self.contextRequest = contextRequest
    self.request = request
    self.availability = availability
    self.inbound = inbound
  }
  var reachable: Bool {
    #if WATCH_LAB
      if ScenarioArguments.current.contains("--context-only") { return false }
    #endif
    return session.isReachable
  }
  func send(_ bytes: Data) async throws {
    #if WATCH_LAB
      if ScenarioArguments.current.contains("--context-only") { throw Rejection.unavailable }
    #endif
    guard session.activationState == .activated else {
      throw Rejection.unavailable
    }
    let response: Data = try await withCheckedThrowingContinuation { continuation in
      session.sendMessageData(
        bytes, replyHandler: { continuation.resume(returning: $0) },
        errorHandler: { continuation.resume(throwing: $0) })
    }
    if !response.isEmpty {
      let packets = try PropertyListDecoder().decode([Data].self, from: response)
      for bytes in packets { inbound(bytes) }
    }
  }
  /// The durable journal owns commands. These slots carry the latest pull and an unacknowledged
  /// batch separately so a heartbeat cannot overwrite a command during a reachability change.
  func offerContext(_ message: WireMessage) throws {
    var c = session.applicationContext
    switch message {
    case .heartbeat, .idleHeartbeat, .pulse:
      c["pull"] = try WireCodec.encode(message)
    case .requestSnapshot:
      c["pull"] = try WireCodec.encode(.pulse(sent: Date()))
      c["request"] = try WireCodec.encode(message)
    case .command, .commands:
      c["commands"] = try WireCodec.encode(message)
    default: return
    }
    try session.updateApplicationContext(c)
  }
  /// Everything offered through the context has been answered: stop offering the old batch again.
  func withdrawOffers() {
    var c = session.applicationContext
    guard c["commands"] != nil || c["request"] != nil else { return }
    c.removeValue(forKey: "commands")
    c.removeValue(forKey: "request")
    try? session.updateApplicationContext(c)
  }
  func answerContext(_ replies: [WireMessage]) throws {
    var c = session.applicationContext
    c.removeValue(forKey: "packet")
    var answers = [Data]()
    for r in replies {
      switch r {
      case .snapshot: c["snapshot"] = try WireCodec.encode(r)
      case .widget: c["widget"] = try WireCodec.encode(r)
      default: answers.append(try WireCodec.encode(r))
      }
    }
    c["answers"] = answers
    try session.updateApplicationContext(c)
  }
  func publishPlan(_ plan: WidgetState, workout: WorkoutState) throws {
    try session.updateApplicationContext([
      "snapshot": try WireCodec.encode(.snapshot(workout)),
      "widget": try WireCodec.encode(.widget(plan)),
    ])
  }
  func publish(_ bytes: Data) throws {
    var context = session.applicationContext
    context.removeValue(forKey: "packet")
    switch try WireCodec.decode(bytes) {
    case .widget: context["widget"] = bytes
    case .snapshot: context["snapshot"] = bytes
    default: throw Rejection.unsupported
    }
    try session.updateApplicationContext(context)
  }
  #if WATCH_LAB
    func queueExperiment() {
      let run = UUID().uuidString
      for n in [0, 1, 1, 2, 3] {
        session.transferUserInfo(["probe": run, "sequence": n])
        do { try session.updateApplicationContext(["probe": run, "sequence": n]) } catch {
          Instrument.note("context error \(error)")
        }
      }
      Instrument.note("submitted userInfo and contexts run=\(run), sequence 0,1,1,2,3")
    }
  #endif
  func activate() {
    guard WCSession.isSupported() else {
      Instrument.note("WC unsupported")
      return
    }
    session.delegate = self
    session.activate()
  }

  #if WATCH_LAB
    func run() async {
      Instrument.note(
        "WC reachability=\(session.isReachable) activation=\(session.activationState.rawValue)")
      do {
        try session.updateApplicationContext(["probe": Date().timeIntervalSince1970])
        let transfer = session.transferUserInfo(["probe": "queued"])
        Instrument.note("WC context submitted; userInfo transferring=\(transfer.isTransferring)")
      } catch { Instrument.note("WC background error \(error)") }
      var samples = [Double]()
      for sequence in 0..<200 {
        let data = Data(String(sequence).utf8)
        let start = Date()
        do {
          let reply: Data = try await withCheckedThrowingContinuation { continuation in
            session.sendMessageData(
              data, replyHandler: { continuation.resume(returning: $0) },
              errorHandler: { continuation.resume(throwing: $0) })
          }
          guard reply == data else {
            Instrument.note("WC echo mismatch")
            return
          }
          samples.append(Date().timeIntervalSince(start) * 1000)
        } catch {
          Instrument.note("WC echo \(sequence) error \(error)")
          break
        }
      }
      if samples.count == 200 {
        samples.sort()
        Instrument.note(
          "WC 200 RTT ms median=\(samples[99]) p95=\(samples[189]) max=\(samples[199])")
      }
    }

  #endif
  func session(
    _ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?
  ) {
    availability()
    Instrument.note(
      "WC activated state=\(state.rawValue) error=\(String(describing: error)) peerReachable=\(session.isReachable)"
    )
  }
  func sessionReachabilityDidChange(_ session: WCSession) {
    availability()
    Instrument.note("WC reachable=\(session.isReachable)")
  }
  func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
    let pulls = ["commands", "pull", "request"].compactMap { context[$0] as? Data }
    if !pulls.isEmpty {
      contextRequest(pulls)
      return
    }
    let keys =
      context["snapshot"] != nil || context["widget"] != nil ? ["snapshot", "widget"] : ["packet"]
    let packets = keys.compactMap { context[$0] as? Data } + (context["answers"] as? [Data] ?? [])
    if packets.isEmpty {
      Instrument.note("WC received context \(context)")
    } else {
      packets.forEach(inbound)
    }
  }
  func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) {
    Instrument.note("WC received userInfo \(info)")
  }
  func session(
    _ session: WCSession, didReceiveMessageData data: Data, replyHandler: @escaping (Data) -> Void
  ) {
    if data.first == 1 || data.first == 2 {
      request(data, Reply(finish: replyHandler))
    } else {
      #if WATCH_LAB
        replyHandler(data)
      #else
        replyHandler(Data())
      #endif
    }
  }
  #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    /// Paired, unpaired, watch app installed or removed while the phone app runs: the same "look again" as a
    /// reachability change, so the plan publisher and the phone's watch presence see it at once.
    func sessionWatchStateDidChange(_ session: WCSession) {
      availability()
      Instrument.note("WC watch state paired=\(session.isPaired) installed=\(session.isWatchAppInstalled)")
    }
  #endif
}
