// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import WatchLink
import WatchLinkLab

struct Failure: Error, CustomStringConvertible {
  let description: String
  init(_ text: String) { description = text }
}
func check(_ predicate: @autoclosure () -> Bool, _ reason: String) throws {
  if !predicate() { throw Failure(reason) }
}

/// Single-process fallback when the paired simulator's mirroring data channel returns HKError 300.
/// Both endpoints use the actual codec, phone bridge and wrist journal.
final class Pair {
  var port: FakeTrainingPort
  var wrist = WristLink(device: UUID())
  var transport = SimulatedTransport(seed: 7)
  let epoch = Date(timeIntervalSince1970: 1_795_700_000)
  var tick = 0
  var phoneLog = Data(), wristLog = Data()
  var now: Date { epoch.addingTimeInterval(Double(tick)) }
  init(undo: Bool = false) {
    port = ProbeFixture.make(now: epoch, running: true, undo: undo)
    transport.heal()
  }
  func record(_ side: SimulatedTransport.Side, _ direction: String, _ message: WireMessage) throws {
    let kind = String(describing: message).prefix(while: { $0 != "(" })
    let rev: UInt64 =
      switch side {
      case .phone: port.snapshot.revision
      case .wrist: wrist.snapshot?.revision ?? 0
      }
    let obj: [String: Any] = [
      "time": now.timeIntervalSince1970, "direction": direction, "kind": String(kind),
      "revision": rev, "transport": "simulated",
    ]
    var line = try JSONSerialization.data(withJSONObject: obj, options: .sortedKeys)
    line.append(10)
    switch side {
    case .phone: phoneLog.append(line)
    case .wrist: wristLog.append(line)
    }
  }
  func send(_ m: WireMessage, from source: SimulatedTransport.Side) throws {
    try record(source, "out", m)
    let packet = try WireCodec.decode(WireCodec.encode(m))
    transport.send(packet, to: source == .wrist ? .phone : .wrist, at: tick)
  }
  func flush() throws {
    for _ in 0..<200 {
      let messages = transport.deliver(at: tick)
      if messages.isEmpty { return }
      for (side, m) in messages {
        try record(side, "in", m)
        switch side {
        case .wrist: wrist.receive(m)
        case .phone:
          for r in PhoneBridge(port: port).receive(m, now: now) { try send(r, from: .phone) }
        }
      }
    }
    throw Failure("message cycle")
  }
  func sync() throws {
    try send(.requestSnapshot, from: .wrist)
    try flush()
  }
  func action(_ a: Action, row: Int? = nil) throws -> Verdict? {
    guard let c = wrist.enqueue(a, row: row ?? wrist.visible?.row?.id) else {
      throw Failure("missing snapshot")
    }
    try send(.command(c), from: .wrist)
    try flush()
    return wrist.decisions[c.sequence]
  }
  func phone(_ a: Action) throws {
    let s = port.snapshot
    let c = Command(
      device: UUID(), sequence: 1, session: s.session, revision: s.revision, row: s.row?.id,
      action: a)
    try check(port.transact(c, now: now).outcome == .accepted, "phone action rejected")
    try send(.snapshot(port.snapshot), from: .phone)
    try flush()
  }
  func success(_ action: Action, row: Int? = nil) throws {
    let v = try self.action(action, row: row)
    try check(v == .accepted, "unexpected \(String(describing:v)) for \(action)")
  }
}

let names = [
  "start-from-phone", "start-from-watch", "log-on-watch", "adjust-then-log-on-watch",
  "edit-on-phone-shows-on-watch", "both-log-same-set", "rest-over-and-overtime",
  "rest-adjusted-on-both", "link-drop-mid-rest", "watch-app-killed-mid-workout",
  "phone-app-killed-mid-workout", "finish-on-watch", "finish-on-phone", "unwell-exit-on-watch",
  "on-time-go", "unmarked-go", "crown-wrist-down", "record-and-card", "nag-offline",
  "finish-preview", "finish-all-logged", "undo-accepted", "undo-unavailable", "last-set-no-rest",
  "timed-bodyweight", "crown-teaching", "widget-plan-changed",
]
func run(_ name: String, _ p: Pair) throws {
  let port = p.port
  try p.sync()
  func log() throws { try p.success(.log(weight: 60, amount: 8)) }
  switch name {
  case "start-from-phone", "start-from-watch":
    p.port = ProbeFixture.make(now: p.epoch, running: false)
    p.wrist = WristLink(device: UUID())
    try p.sync()
    if name == "start-from-watch" { try p.success(.startToday) } else { try p.phone(.startToday) }
    try check(p.wrist.snapshot?.running == true, "session not started")
  case "log-on-watch", "adjust-then-log-on-watch":
    var model = SetScreen(state: port.snapshot, teaching: CrownTeaching())!
    if name.hasPrefix("adjust") {
      model.select(.weight)
      model.turn(1, at: p.now, guard: CrownGuard())
      model.select(.amount)
      model.turn(-1, at: p.now, guard: CrownGuard())
    }
    try p.success(model.log, row: model.rowID)
    let row = port.snapshot.moves[0].rows[0]
    try check(
      row.weight == model.weight && row.amount == model.amount && row.status == .logged,
      "stored values")
  case "edit-on-phone-shows-on-watch":
    port.edit { $0.moves[0].rows[0].amount = 12 }
    try p.sync()
    try check(p.wrist.visible?.row?.amount == 12, "phone edit")
  case "both-log-same-set":
    p.transport.partition = true
    let c = p.wrist.enqueue(.log(weight: 60, amount: 8), row: 0)!
    try p.phone(.log(weight: 60, amount: 7))
    p.transport.heal()
    try p.send(.command(c), from: .wrist)
    try p.flush()
    try check(
      p.wrist.decisions[c.sequence] == .rejected(.alreadyLogged)
        && port.snapshot.moves[0].rows[0].amount == 7, "double log")
  case "rest-over-and-overtime", "link-drop-mid-rest", "on-time-go", "unmarked-go":
    try log()
    let end = port.snapshot.restEnd!
    p.transport.partition = name == "link-drop-mid-rest"
    p.tick = 90
    var signal = RestSignal()
    try check(signal.due(p.wrist.snapshot!, now: p.now), "rest notification missing")
    try check(!signal.due(p.wrist.snapshot!, now: p.now), "repeat")
    try check(RestPhase.at(p.now, deadline: end) == .go(seconds: 15), "go deadline")
    if name == "on-time-go" {
      p.tick += 7
      try p.success(.begin(stamp: p.now, deadline: end))
      try check(port.snapshot.row?.onTime == true, "on time")
    } else {
      p.tick += 15
      try check(RestPhase.at(p.now, deadline: end) == .set(overtime: 15), "overtime")
      p.transport.heal()
      try log()
      try check(port.snapshot.moves[0].rows[1].startedAt == nil, "fabricated start")
    }
  case "rest-adjusted-on-both":
    try log()
    let end = port.snapshot.restEnd!
    try p.phone(.adjustRest(steps: 1, deadline: end))
    let stale = try p.action(.adjustRest(steps: 1, deadline: end))
    try check(stale == .rejected(.staleRestDeadline), "stale rest accepted")
    try p.success(.adjustRest(steps: -1, deadline: port.snapshot.restEnd!))
    try check(port.snapshot.restEnd == end, "deadline mismatch")
  case "watch-app-killed-mid-workout", "phone-app-killed-mid-workout":
    let c = p.wrist.enqueue(.log(weight: 60, amount: 8), row: 0)!
    _ = port.transact(c, now: p.now)
    let enc = JSONEncoder()
    let dec = JSONDecoder()
    if name.hasPrefix("watch") {
      p.wrist = try dec.decode(WristLink.self, from: enc.encode(p.wrist))
    } else {
      p.port = try dec.decode(FakeTrainingPort.self, from: enc.encode(p.port))
    }
    try p.send(.command(c), from: .wrist)
    try p.flush()
    try check(p.port.snapshot.revision == 1 && p.wrist.pending.isEmpty, "restart applied twice")
  case "finish-on-watch", "unwell-exit-on-watch", "finish-preview", "finish-on-phone":
    try log()
    let exit: WorkoutExit = name.hasPrefix("unwell") ? .unwell : .finish
    let device = UUID()
    if name == "finish-on-phone" {
      for (i, a) in [Action.preview(exit), .finish(exit, confirmed: true)].enumerated() {
        let s = port.snapshot
        let c = Command(
          device: device, sequence: UInt64(i + 1), session: s.session, revision: s.revision,
          row: nil, action: a)
        try check(port.transact(c, now: p.now).outcome == .accepted, "finish failed")
      }
      try p.sync()
    } else {
      let v = try p.action(.finish(exit, confirmed: false))
      try check(v == .rejected(.needsPreview), "confirmation missing")
      try p.success(.preview(exit))
      try check(p.wrist.snapshot?.preview?.counted == 1, "preview count")
      try p.success(.finish(exit, confirmed: true))
    }
    try check(p.wrist.snapshot?.summary?.exit == exit, "finish exit")
  case "last-set-no-rest", "finish-all-logged":
    while port.snapshot.row != nil { try log() }
    try check(port.snapshot.restEnd == nil && port.snapshot.allWorkLogged, "last rest")
    try p.success(.finish(.finish, confirmed: false))
  case "crown-wrist-down":
    var m = SetScreen(state: port.snapshot, teaching: CrownTeaching())!
    var guarder = CrownGuard()
    guarder.setReduced(true, now: p.now)
    m.turn(2, at: p.now, guard: guarder)
    try check(m.amount == 8, "dim crown")
    guarder.setReduced(false, now: p.now)
    m.turn(1, at: p.now.addingTimeInterval(0.59), guard: guarder)
    try check(m.amount == 8, "wake guard")
  case "record-and-card", "nag-offline":
    let kinds: [MomentKind] = name == "nag-offline" ? [.over30] : [.card, .record]
    let events = kinds.map {
      Moment(id: UUID(), kind: $0, coach: .mack, tier: .savage, timestamp: p.now)
    }
    var planner = MomentPlanner()
    let r = planner.step(
      events, now: p.now, lastCrown: nil, reduced: false, connected: name != "nag-offline",
      interval: false)
    if name == "nag-offline" {
      try check(r.haptics.isEmpty && r.splash == nil, "offline nag")
    } else {
      try check(r.haptics == [.success] && r.splash?.kind == .record, "record priority")
      p.tick += 2
      let r = planner.step(
        [], now: p.now, lastCrown: nil, reduced: false, connected: true, interval: false)
      try check(r.haptics.isEmpty && r.splash?.kind == .card, "card queue")
    }
  case "undo-accepted", "undo-unavailable":
    let before = port.snapshot.row
    port.supportsUndo = name == "undo-accepted"
    try log()
    let v = try p.action(.undo, row: 0)
    if port.supportsUndo {
      try check(
        v == .accepted && port.snapshot.row == before && p.wrist.snapshot?.restEnd == nil,
        "undo mismatch")
    } else {
      try check(v == .rejected(.unsupported) && !port.snapshot.canUndo, "undo availability")
    }
  case "timed-bodyweight":
    port.edit {
      $0.moves[0].unit = .bodyweight
      $0.moves[0].amountUnit = .seconds
      $0.moves[0].rows[0].weight = 0
      $0.moves[0].rows[0].amount = 40
    }
    try p.sync()
    var model = SetScreen(state: port.snapshot, teaching: CrownTeaching())!
    model.select(.weight)
    model.turn(1, at: p.now, guard: CrownGuard())
    try p.success(model.log)
    try check(port.snapshot.moves[0].rows[0].amount == 45 && model.focus == .amount, "timed crown")
  case "crown-teaching":
    var hint = CrownTeaching()
    let id = port.snapshot.session
    try check(hint.appeared(workout: id) && !hint.appeared(workout: id), "tutorial repeats")
    hint.turned(in: id)
    hint.turned(in: id)
    try check(hint.showCrownHint, "same workout")
    hint.turned(in: UUID())
    try check(!hint.showCrownHint, "two workouts")
  case "widget-plan-changed":
    port.edit { $0.running = false }
    port.today.mode = .today
    port.today.name = "Push"
    port.today.coach = .vera
    port.today.updated = p.now.addingTimeInterval(3)
    try p.send(.widget(port.today), from: .phone)
    try p.flush()
    try check(p.wrist.widget == port.today, "shared widget state")
  default: throw Failure("unknown scenario")
  }
  try p.sync()
  try check(p.wrist.snapshot == p.port.snapshot, "final projection differs")
}
let output = URL(
  fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "ios/build/watch", isDirectory: true)
var failed = false
for name in names {
  let station = Pair()
  do {
    try run(name, station)
    let path = output.appending(path: name)
    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
    for (side, bytes) in [("phone", station.phoneLog), ("watch", station.wristLog)] {
      try bytes.write(to: path.appending(path: side + ".simulated.jsonl"), options: .atomic)
      let result = try? String(
        contentsOf: path.appending(path: "device-result.txt"), encoding: .utf8)
      let native = path.appending(path: side + ".device.jsonl")
      let chosen =
        result?.trimmingCharacters(in: .whitespacesAndNewlines) == "PASS"
        ? (try? Data(contentsOf: native)) : nil
      try (chosen ?? bytes).write(to: path.appending(path: side + ".jsonl"), options: .atomic)
    }
    print("PASS", name)
  } catch {
    failed = true
    print("FAIL", name, error)
  }
}
if failed { exit(1) }
