// SPDX-License-Identifier: AGPL-3.0-only
#if WATCH_LAB
  import Foundation
  import WatchLink

  /// Paired simulator driver. A pass is emitted by the watch after observing actual engine state.
  @MainActor final class DeviceScenario {
    let args = ScenarioArguments.current
    lazy var tag = argument("--live-scenario")
    lazy var name = argument("--case") ?? "log-on-watch"
    var stepNumber = 0
    private var phoneRestartObserved = false, requestedPostRestart = false
    private var lastRecoveryPull=Date.distantPast
    private var sampleRow: Int?, sampleTap: Date?
    private var latencySamples = [[Double]]()
    func observe(_ s: WorkoutState) {
      if name == "phone-app-killed-mid-workout", requestedPostRestart, s.name == tag,
        s.moves.flatMap(\.rows).filter({ $0.status == .logged }).count == 1
      {
        phoneRestartObserved = true
      }
      guard name == "log-feels-instant", s.name == tag, let id = sampleRow, let tap = sampleTap,
        s.moves.flatMap(\.rows).contains(where: { $0.id == id && $0.status == .logged })
      else { return }
      latencySamples[latencySamples.count - 1].append(Date().timeIntervalSince(tap) * 1000)
      sampleRow = nil
      sampleTap = nil
    }
    var stopped = false
    var since: Date?
    var savedDeadline: Date?
    var tapBaseline = 0
    var firstWorkout: UUID?
    var withHealth: Bool { args.contains("--exercise-health") }
    private func argument(_ key: String) -> String? {
      guard let index = args.firstIndex(of: key), args.indices.contains(index + 1) else {
        return nil
      }
      return args[index + 1]
    }
    private func finish(_ result: String) {
      guard let tag, !stopped else { return }
      stopped = true
      let dst = URL.documentsDirectory.appending(path: tag + ".verdict")
      try? Data(result.utf8).write(to: dst, options: .atomic)
      Instrument.note("scenario \(name) \(result)")
    }
    private func marker(_ suffix: String) {
      guard let tag else { return }
      try? Data([1]).write(
        to: URL.documentsDirectory.appending(path: tag + suffix), options: .atomic)
    }
    private func log(_ engine: WristEngine, _ row: SetRow) {
      engine.submit(.log(weight: row.weight, amount: 7), row: row.id)
    }
    func step(_ engine: WristEngine) {
      guard let tag, !stopped, let state = engine.snapshot, state.name == tag else { return }
      let restored = args.contains("--resume-fixture")
      let logged = state.moves.flatMap(\.rows).filter { $0.status == .logged }
      let row = state.row
      engine.scenarioHealth = withHealth
      func passed() { finish("PASS") }
      switch name {
      case "interval-offline":
        if stepNumber == 0 && engine.interval != nil {
          stepNumber = 1
          engine.scenarioPartition = true
        }
        if stepNumber == 1 && engine.recentTaps.contains(.success) {
          engine.scenarioPartition = false
          let expected: [TapKind] = [.click, .click, .click, .start, .stop, .success]
          if engine.recentTaps.suffix(expected.count).elementsEqual(expected) {
            stepNumber = 2
          } else {
            finish("FAIL interval signals")
          }
        }
        if stepNumber == 2, engine.pending == 0, case .allDone = engine.page { passed() }
      case _ where name.hasPrefix("walk-"):
        // Device report 2026-11-29: a person's taps only, as fast as the pages allow — LOG on the set page, GO NOW
        // on the rest or go page — across every move. A row the phone confirmed as logged must never come back.
        walk(engine, state)
      case "add-set-on-wrist":
        if stepNumber == 0, let target = engine.controls?.addTarget {
          stepNumber = 1
          engine.submit(.add(move: target))
        }
        if state.moves[0].rows.count == 5 && engine.pending == 0 { passed() }
      case "offline-log-replay":
        if stepNumber == 0 {
          stepNumber = 1
          engine.scenarioPartition = true
          for seconds in [0, 150, 300] {
            guard let row = engine.snapshot?.row else {
              finish("FAIL missing cached row")
              return
            }
            engine.enqueue(
              .log(weight: row.weight, amount: 8), row: row.id,
              at: state.started.addingTimeInterval(Double(seconds)))
          }
          since = Date()
        }
        if stepNumber == 1, let since, Date().timeIntervalSince(since) > 2 {
          engine.scenarioPartition = false
          stepNumber = 2
        }
        if stepNumber == 2, engine.pending == 0, logged.count == 3 {
          let times = logged.compactMap(\.loggedAt)
          guard times.count == 3, abs(times[1].timeIntervalSince(times[0]) - 150) < 1,
            abs(times[2].timeIntervalSince(times[1]) - 150) < 1,
            let end = state.restEnd, end < Date(),
            abs(end.timeIntervalSince(times[2]) - Double(state.moves[0].rest)) < 1
          else {
            finish("FAIL replay times")
            return
          }
          passed()
        }
      case "log-feels-instant":
        guard engine.pending == 0 else { return }
        if latencySamples.count == 5, sampleRow == nil {
          let data = (try? JSONEncoder().encode(latencySamples))
          try? data?.write(
            to: URL.documentsDirectory.appending(path: tag + ".timings"), options: .atomic)
          passed()
          return
        }
        if sampleRow == nil, let row {
          let instant = Date()
          sampleRow = row.id
          sampleTap = instant
          log(engine, row)
          let local = Date().timeIntervalSince(instant) * 1000
          guard case .rest = engine.page, local <= 100 else {
            finish("FAIL local rest latency")
            return
          }
          latencySamples.append([instant.timeIntervalSince1970, local])
        }
      case "offline-rest":
        if stepNumber == 0, engine.pending == 0, let row {
          stepNumber = 1
          engine.scenarioPartition = true
          since = Date()
          log(engine, row)
          guard case .rest = engine.page else {
            finish("FAIL local rest")
            return
          }
          tapBaseline = engine.recentTaps.filter { $0 == .notification }.count
        }
        if stepNumber == 1, case .go = engine.page {
          guard engine.recentTaps.filter({ $0 == .notification }).count == tapBaseline + 1 else {
            finish("FAIL offline alarm")
            return
          }
          engine.scenarioPartition = false
          stepNumber = 2
        }
        if stepNumber == 2, engine.pending == 0,
          let official = engine.confirmedState, let stamp = official.moves[0].rows[0].loggedAt,
          let since
        {
          guard abs(stamp.timeIntervalSince(since)) < 2 else {
            finish("FAIL wrist stamp")
            return
          }
          guard engine.recentTaps.filter({ $0 == .notification }).count == tapBaseline + 1 else {
            finish("FAIL repeat alarm")
            return
          }
          passed()
        }
      case "health-record-one":
        if stepNumber == 0 {
          since = Date()
          stepNumber = 1
        }
        if stepNumber == 1, let since, Date().timeIntervalSince(since) > 18 {
          stepNumber = 2
          engine.requestFinish(.finish)
        }
        if stepNumber == 2, engine.finishScreen?.preview != nil {
          stepNumber = 3
          engine.confirmFinish()
        }
        if stepNumber == 3, state.summary != nil,
          let sample = try? JournalFile<HealthEvidence>(
            "audit-" + state.session.uuidString + ".json"
          )
          .restore(),
          sample.count == 1 && sample.samples > 0
        {
          try? Data(state.session.uuidString.utf8).write(
            to: URL.documentsDirectory.appending(path: tag + ".expected-health"), options: .atomic)
          passed()
        }
      case "start-from-phone":
        if state.running { passed() }
      case "start-from-watch":
        if stepNumber == 0 && !state.running && engine.today?.canStart == true {
          engine.submit(.startToday)
          if engine.pending > 0 { stepNumber = 1 }
        }
        if stepNumber == 1 && state.running && engine.pending == 0 { passed() }
      case "log-on-watch", "adjust-then-log-on-watch", "timed-bodyweight",
        "watch-app-killed-mid-workout", "phone-app-killed-mid-workout":
        if stepNumber == 0 && !restored && logged.isEmpty, let row {
          stepNumber = 1
          if name == "adjust-then-log-on-watch" {
            engine.focus(.weight)
            engine.turn(1)
            engine.focus(.amount)
            engine.turn(-1)
            engine.primary()
          } else if name == "timed-bodyweight" {
            engine.focus(.weight)
            engine.turn(1)
            engine.primary()
          } else {
            log(engine, row)
          }
          if name.contains("killed") { marker(".restart") }
        }
        if name.hasPrefix("phone-app-killed"), !phoneRestartObserved, Date().timeIntervalSince(lastRecoveryPull)>=2,
          FileManager.default.fileExists(
            atPath: URL.documentsDirectory.appending(path: tag + ".phone-restarted").path)
        {
          lastRecoveryPull=Date()
          requestedPostRestart = true
          Task { try? await engine.channel.emit(.requestSnapshot) }
        }
        if engine.pending == 0 && logged.count == 1
          && (!name.contains("killed") || restored
            || name.hasPrefix("phone") && phoneRestartObserved)
        {
          if name == "adjust-then-log-on-watch" {
            if logged[0].weight == 62.5 && logged[0].amount == 7 { passed() }
          } else if name == "timed-bodyweight" {
            if logged[0].weight == 0 && logged[0].amount == 45 { passed() }
          } else if logged[0].amount == 7 {
            passed()
          }
        }
      case "edit-on-phone-shows-on-watch": if engine.draft?.amount == 11 { passed() }
      case "both-log-same-set":
        if stepNumber == 0, let row {
          stepNumber = 1
          log(engine, row)
        }
        if logged.first?.amount == 5
          && engine.currentDecisions.values.contains(.rejected(.alreadyLogged))
        {
          passed()
        }
      case "rest-over-and-overtime", "on-time-go", "unmarked-go", "link-drop-mid-rest",
        "nag-offline":
        if stepNumber == 0, let row {
          stepNumber = 1
          log(engine, row)
        }
        if stepNumber == 1, let deadline = state.restEnd {
          savedDeadline = deadline
          stepNumber = 2
          if name == "link-drop-mid-rest" || name == "nag-offline" {
            engine.scenarioPartition = true
          }
        }
        if stepNumber >= 2, let end = savedDeadline {
          if name == "on-time-go" {
            if case .go = engine.page, stepNumber == 2 {
              stepNumber = 3
              engine.primary()
            }
            if state.row?.onTime == true && engine.pending == 0 { passed() }
          } else if name == "link-drop-mid-rest" || name == "nag-offline" {
            if Date().timeIntervalSince(end) >= 2 && stepNumber == 2 {
              guard engine.recentTaps.contains(.notification),
                engine.recentSplashes.allSatisfy({ !$0.isNag })
              else {
                finish("FAIL offline haptics")
                return
              }
              engine.scenarioPartition = false
              stepNumber = 3
              engine.primary()
            }
            if stepNumber == 3 && engine.pending == 0 && state.row?.onTime == true { passed() }
          } else if Date().timeIntervalSince(end) >= 15 {
            if name == "unmarked-go" {
              if case .set = engine.page, stepNumber == 2 {
                stepNumber = 3
                engine.primary()
              }
              if logged.count == 2 && logged[1].startedAt == nil && engine.pending == 0 { passed() }
            } else if case .set(_, let over, _) = engine.page, over != nil {
              passed()
            }
          }
        }
      case "rest-adjusted-on-both":
        if stepNumber == 0, let row {
          stepNumber = 1
          log(engine, row)
        }
        if stepNumber == 1, let end = state.restEnd,
          end.timeIntervalSinceNow > Double(state.restLength)
        {
          savedDeadline = end
          stepNumber = 2
          for _ in 0..<10 { engine.turn(1) }
        }
        if stepNumber == 2, let original = savedDeadline, let end = engine.confirmedState?.restEnd,
          abs(end.timeIntervalSince(original) - 150) < 0.01, engine.pending == 0
        {
          passed()
        }
      case "crown-wrist-down":
        if let initial = engine.draft?.amount {
          engine.luminance(true)
          engine.turn(2)
          engine.luminance(false)
          engine.turn(1)
          if initial == engine.draft?.amount { passed() } else { finish("FAIL dim crown") }
        }
      case "record-and-card":
        if stepNumber == 0, let row {
          stepNumber = 1
          log(engine, row)
        }
        if engine.recentSplashes.suffix(2).elementsEqual([.record, .card]) {
          if !engine.recentTaps.contains(.directionUp) {
            passed()
          } else {
            finish("FAIL extra card tap")
          }
        }
      case "stale-preview-refresh":
        if stepNumber == 0 {
          stepNumber = 1
          engine.requestFinish(.finish)
        }
        if stepNumber == 1, engine.finishScreen?.preview?.counted == 0 {
          stepNumber = 2
          engine.confirmFinish()
        }
        if stepNumber == 2, engine.pending == 0, engine.finishScreen?.preview?.counted == 1 {
          guard engine.refusal == nil else {
            finish("FAIL published stale preview")
            return
          }
          passed()
        }
      case "finish-on-phone": if state.summary?.exit == .finish { passed() }
      case "finish-on-watch", "unwell-exit-on-watch", "finish-preview":
        let exit: WorkoutExit = name == "unwell-exit-on-watch" ? .unwell : .finish
        if stepNumber == 0 {
          stepNumber = 1
          engine.requestFinish(exit)
        }
        if stepNumber == 1, let preview = engine.finishScreen?.preview, preview.planned == 12 {
          stepNumber = 2
          engine.confirmFinish()
        }
        if state.summary?.exit == exit && engine.pending == 0 { passed() }
      case "finish-all-logged", "last-set-no-rest":
        if stepNumber == 0, let row {
          stepNumber = 1
          log(engine, row)
        }
        if case .allDone = engine.page, engine.pending == 0, stepNumber == 1 {
          guard state.restEnd == nil else {
            finish("FAIL final rest")
            return
          }
          stepNumber = 2
          engine.primary()
        }
        if state.summary != nil && state.preview == nil && engine.pending == 0 { passed() }
      case "undo-accepted", "undo-unavailable":
        if stepNumber == 0, let row {
          stepNumber = 1
          log(engine, row)
        }
        if stepNumber == 1, let last = state.lastLoggedRow, engine.pending == 0 {
          if name == "undo-unavailable" && engine.controls?.undoRow != nil {
            finish("FAIL undo key enabled")
            return
          }
          stepNumber = 2
          engine.submit(.undo, row: last)
        }
        if stepNumber == 2 && engine.pending == 0 {
          if name == "undo-accepted" && state.restEnd == nil && logged.isEmpty && row?.id == 0 {
            passed()
          }
          if name == "undo-unavailable"
            && engine.currentDecisions.values.contains(.rejected(.unsupported))
          {
            passed()
          }
        }
      case "crown-teaching":
        if stepNumber == 0, let model = engine.draft {
          firstWorkout = state.session
          stepNumber = 1
          engine.turn(1)
          if engine.draft?.amount != model.amount + 1 {
            finish("FAIL crown input")
            return
          }
          marker(".second-workout")
        }
        if stepNumber == 1 && state.session != firstWorkout, engine.draft != nil {
          engine.turn(1)
          if !engine.teachingVisible { passed() }
        }
      case "widget-plan-changed":
        if let data = UserDefaults(suiteName: BuildIdentity.watchGroup)?.data(
          forKey: "widget-state"),
          let widget = try? JSONDecoder().decode(WidgetState.self, from: data),
          widget.name == tag + "-changed", widget.coach == .roxie
        {
          passed()
        }
      default: finish("FAIL unknown case")
      }
    }

    private var walkTaps: [Int: Int] = [:]
    private var walkMoves: [Int] = []
    private var walkLastTap = Date.distantPast
    private var walkTrail: [String] = []
    private func walk(_ engine: WristEngine, _ state: WorkoutState) {
      let confirmed = engine.confirmedState?.moves.flatMap(\.rows) ?? []
      func verdict(_ result: String) {
        try? Data(walkTrail.joined(separator: "\n").utf8).write(
          to: URL.documentsDirectory.appending(path: (tag ?? "walk") + ".trail"), options: .atomic)
        finish(result)
      }
      func fail(_ why: String) { verdict("FAIL " + why) }
      guard let page = engine.page else { return }
      // One tap per second at most, like a thumb that waits for the page to change.
      guard Date().timeIntervalSince(walkLastTap) >= 1.1 else { return }
      let trailCount = walkTrail.count
      defer {
        if walkTrail.count != trailCount, !stopped {
          try? Data(walkTrail.joined(separator: "\n").utf8).write(
            to: URL.documentsDirectory.appending(path: (tag ?? "walk") + ".trail"), options: .atomic)
        }
      }
      switch page {
      case .set(_, _, _):
        guard let tile = engine.draft else { return }
        if walkMoves.last != tile.moveID { walkMoves.append(tile.moveID) }
        if confirmed.contains(where: { $0.id == tile.rowID && $0.status != .pending }) {
          walkTrail.append("set page offers confirmed row \(tile.rowID)")
          return fail("row \(tile.rowID) offered again after the phone logged it")
        }
        walkTaps[tile.rowID, default: 0] += 1
        if walkTaps[tile.rowID, default: 0] > 3 { return fail("row \(tile.rowID) logged \(walkTaps[tile.rowID]!) times") }
        walkTrail.append(
          "LOG move \(tile.moveID) row \(tile.rowID) \(tile.kindOrdinal)/\(tile.kindTotal) pending \(engine.pending)")
        walkLastTap = Date()
        engine.primary()
      case .rest(_, _, _, let next, _, _), .go(_, _, let next):
        // "…-go-page": GO NOW only once the rest is over (the lime GO page), never during the rest.
        if name.contains("-go-page"), case .rest = page { return }
        walkTrail.append("GO move \(next.moveID) row \(next.rowID) pending \(engine.pending)")
        walkLastTap = Date()
        engine.primary()
      case .allDone:
        guard engine.pending == 0, engine.confirmedState?.allWorkLogged == true else { return }
        let moves = Set(state.moves.map(\.id))
        guard Set(walkMoves) == moves else { return fail("moves reached \(walkMoves) of \(moves.sorted())") }
        guard confirmed.allSatisfy({ $0.status == .logged }) else { return fail("rows left open") }
        verdict("PASS")
      default: return
      }
      if let refusal = engine.refusal { walkTrail.append("refusal \(refusal)") }
    }
  }

#endif
