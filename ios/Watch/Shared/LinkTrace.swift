// SPDX-License-Identifier: AGPL-3.0-only
#if WATCH_LAB
  import Foundation
  import WatchLink

  /// Opt-in capture of real probe traffic. A fresh run receives a unique scenario tag.
  @MainActor enum LinkTrace {
    static func record(_ message: WireMessage, _ direction: String) {
      let args = ScenarioArguments.current
      guard let index = args.firstIndex(of: "--live-scenario"), args.indices.contains(index + 1)
      else { return }
      let tag = args[index + 1]
      guard tag.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return }
      let kind = String(describing: message).prefix(while: { $0 != "(" })
      var event: [String: Any] = [
        "time": Date().timeIntervalSince1970, "direction": direction, "kind": String(kind),
        "revision": NSNull(), "transport": "device",
      ]
      if case .snapshot(let s) = message {
        event["revision"] = s.revision
        event["session"] = s.session.uuidString
        event["name"] = s.name
        event["restEnd"] = s.restEnd?.timeIntervalSince1970
        event["startedAt"] = s.row?.startedAt?.timeIntervalSince1970
        event["onTime"] = s.row?.onTime
        event["logged"] = s.moves.flatMap(\.rows).filter { $0.status == .logged }.count
      }
      if case .receipt(let r) = message { event["verdict"] = String(describing: r.outcome) }
      if case .command(let c) = message {
        event["revision"] = c.revision
        event["session"] = c.session.uuidString
        event["sequence"] = c.sequence
        if case .begin(_, let deadline) = c.action {
          event["action"] = "begin"
          event["at"] = c.at.timeIntervalSince1970
          event["base"] = deadline.timeIntervalSince1970
        }
        if case .preview = c.action { event["action"] = "preview" }
        if case .log = c.action {
          event["action"] = "log"
          event["at"] = c.at.timeIntervalSince1970
        }
      }
      let url = URL.documentsDirectory.appending(path: tag + ".jsonl")
      do {
        var line = try JSONSerialization.data(withJSONObject: event, options: .sortedKeys)
        line.append(10)
        if !FileManager.default.fileExists(atPath: url.path) {
          try line.write(to: url, options: .atomic)
          return
        }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: line)
      } catch { Instrument.note("Trace failure \(error)") }
    }
  }

#endif
