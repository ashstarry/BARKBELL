// SPDX-License-Identifier: AGPL-3.0-only
#if WATCH_LAB
  import Foundation
  import UserNotifications
  import WatchLink
  import WatchLinkLab

  /// Lab phone: the FakeTrainingPort fixture, scenario preparation and injections, the phone's own rest
  /// notice and the Health evidence file. Everything the real app also needs lives in PhoneWatchHost.
  @MainActor final class ProbeHost: ObservableObject, PhoneWatchHostDelegate {
    let host: PhoneWatchHost
    var channel: DeviceChannel { host.channel }
    private let file = JournalFile<FakeTrainingPort>("phone-fixture-v1.json")
    private(set) var port: FakeTrainingPort { didSet { host.port = port } }
    @Published var status = "Idle"
    init() {
      let port = ProbeFixture.make(now: Date())
      self.port = port
      host = PhoneWatchHost(port: port)
      host.delegate = self
      host.labWillReceive = { [weak self] input in self?.inject(before: input) }
      host.labDidReceive = { [weak self] input, before, packets in
        self?.inject(after: input, before: before, packets: &packets)
      }
      host.labMirror = { [weak self] in
        (self?.scenario.isEmpty ?? true) || ScenarioArguments.current.contains("--exercise-health")
      }
    }
    func activate() {
      do {
        if let saved = try file.restore() { port = saved }
        if let error = host.budgetRestoreError { throw error }
      } catch {
        status = error.localizedDescription
        return
      }
      let args = ScenarioArguments.current
      if let i = args.firstIndex(of: "--live-scenario"), args.indices.contains(i + 1) {
        prepareLiveScenario(args[i + 1])
      }
      host.activate()
    }
    private var armedID: String?
    private func noticeID(_ state: WorkoutState) -> String? {
      state.restEnd.map {
        "watchlab.rest.\(state.session).\(state.restGeneration).\($0.timeIntervalSinceReferenceDate)"
      }
    }
    private var scenario = ""
    private var injected = false
    func prepareLiveScenario(_ tag: String) {
      let args = ScenarioArguments.current
      scenario =
        args.firstIndex(of: "--case").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        ?? "log-on-watch"
      // A background WC launch can restore this very fixture before simctl launches it.
      // Reuse that journal on every launch of the same run. Only the two-workout test requests a successor.
      if port.snapshot.name == tag && !args.contains("--second-workout") { return }
      host.labResetBudget()  // A fresh probe fixture represents a fresh plan store.
      injected = false
      port = ProbeFixture.make(
        now: Date(),
        running: !["start-from-phone", "start-from-watch", "widget-plan-changed"].contains(
          scenario),
        undo: scenario == "undo-accepted")
      port.edit { state in
        state.coach = .roxie
        state.name = tag
        if scenario == "offline-log-replay" { state.started = Date().addingTimeInterval(-900) }
        state.restLength = scenario == "rest-adjusted-on-both" ? 10 : 3
        if scenario == "last-set-no-rest" || scenario == "finish-all-logged" {
          state.moves = [state.moves[0]]
          state.moves[0].rows = [state.moves[0].rows[0]]
        }
        if scenario == "timed-bodyweight" {
          state.moves[0].unit = .bodyweight
          state.moves[0].amountUnit = .seconds
          state.moves[0].rows[0].amount = 40
          state.moves[0].rows[0].weight = 0
        }
        if scenario == "interval-offline" {
          state.moves = []
          let phases = [
            PhaseBoundary(0, .prep, 0, 1), PhaseBoundary(6, .work, 1, 1),
            PhaseBoundary(9, .rest, 1, 1), PhaseBoundary(12, .done, 1, 1),
          ]
          state.cardio = Cardio(
            name: "Probe interval", elapsed: 0, goal: 12,
            interval: IntervalSchedule(
              id: UUID(), start: Date().addingTimeInterval(3), boundaries: phases))
        }
        if scenario.hasPrefix("undo-") { state.restLength = 90 }
        for i in state.moves.indices { state.moves[i].rest = state.restLength }
      }
      port.today.name = tag
      port.today.coach = .roxie
      if scenario == "start-from-phone" { startToday() }
      do {
        try file.save(port)
        try channel.connectivity.publish(WireCodec.encode(.snapshot(port.snapshot)))
        if !port.snapshot.running { publishPlan() }
      } catch { status = error.localizedDescription }
    }
    func publishPlan() { host.planChanged() }
    func setToday(name: String, coach: Coach) {
      port.today.name = name
      port.today.coach = coach
      port.today.updated = Date()
      port.edit { $0.coach = coach }
      do {
        try file.save(port)
        publishPlan()
      } catch { status = error.localizedDescription }
    }
    func relay(_ moments: [Moment]) { host.relay(moments) }
    func applyCardio(_ block: Cardio?) {
      let before = port.snapshot
      port.edit { state in state.cardio = block }
      do { try file.save(port) } catch {
        status = error.localizedDescription
        return
      }
      host.phoneChangedWorkout(from: before)
    }
    func resetPhoneTest() {
      port = ProbeFixture.make(now: Date())
      do { try file.save(port) } catch { status = error.localizedDescription }
    }
    func resetFixture() {
      guard !port.snapshot.running else { return }
      port = ProbeFixture.make(now: Date())
      do {
        try file.save(port)
        publishPlan()
      } catch { status = error.localizedDescription }
    }

    // MARK: Lab injections around the host's handling of a watch message

    private func inject(before input: WireMessage) {
      if case .command(let c) = input, scenario == "both-log-same-set", case .log = c.action,
        !injected
      {
        injected = true
        let other = Command(
          device: UUID(), sequence: 1, session: c.session, revision: port.snapshot.revision,
          row: c.row, action: .log(weight: 60, amount: 5))
        _ = port.transact(other, now: Date())
      }
      let isHeartbeat: Bool =
        switch input {
        case .pulse, .heartbeat, .idleHeartbeat: true
        default: false
        }
      if isHeartbeat, !injected {
        switch scenario {
        case "edit-on-phone-shows-on-watch":
          injected = true
          port.edit { $0.moves[0].rows[0].amount = 11 }
        case "finish-on-phone":
          injected = true
          finish()
        case "widget-plan-changed":
          injected = true
          port.today.name = port.snapshot.name + "-changed"
          port.today.updated = Date()
          publishPlan()
        default: break
        }
      }
      if scenario == "stale-preview-refresh", case .command(let c) = input, case .finish = c.action,
        !injected
      {
        injected = true
        let edit = Command(
          device: UUID(), sequence: 1, session: c.session, revision: port.snapshot.revision,
          row: port.snapshot.row?.id, action: .log(weight: 60, amount: 8), at: Date())
        _ = port.transact(edit, now: Date())
      }
    }
    private func inject(after input: WireMessage, before: WorkoutState, packets: inout [WireMessage]) {
      let state = port.snapshot
      if case .command(let c) = input, case .log = c.action, before.revision < state.revision {
        if scenario == "record-and-card" {
          packets.append(
            .moments(
              [MomentKind.card, .record].map {
                Moment(
                  id: UUID(), kind: $0, coach: state.coach, tier: state.tier, timestamp: Date())
              }))
        }
        if scenario == "rest-adjusted-on-both", let deadline = state.restEnd {
          let extra = Command(
            device: UUID(), sequence: 1, session: state.session, revision: state.revision,
            row: state.row?.id, action: .adjustRest(steps: 1, deadline: deadline))
          _ = port.transact(extra, now: Date())
          packets.append(.snapshot(port.snapshot))
          try? file.save(port)
        }
      }
      status = "\(state.name) revision \(state.revision)"
      if case .saved(let session, let workout, _) = input, session == port.snapshot.session {
        if let tag = ScenarioArguments.current.firstIndex(of: "--live-scenario"),
          ScenarioArguments.current.indices.contains(tag + 1)
        {
          let result = "watch " + session.uuidString + " " + workout.uuidString
          try? Data(result.utf8).write(
            to: URL.documentsDirectory.appending(
              path: ScenarioArguments.current[tag + 1] + ".health-owner"), options: .atomic)
        }
        Instrument.note(
          "health owner=\(port.healthRecordOwner(for:session).rawValue) external=\(session) workout=\(workout)"
        )
      }
    }

    // MARK: PhoneWatchHostDelegate (in the real app: the store's save and its own rest notification service)

    func persistWatchChange() throws {
      do { try file.save(port) } catch {
        status = error.localizedDescription
        throw error
      }
    }
    func watchArmedRest(session: UUID, generation: UInt64, deadline: Date) {
      armedID = "watchlab.rest.\(session).\(generation).\(deadline.timeIntervalSinceReferenceDate)"
      if let armedID {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
          armedID
        ])
      }
      Instrument.note("E10 cancelled phone notice for armed rest generation=\(generation)")
    }
    func watchChangedWorkout(from before: WorkoutState, to state: WorkoutState) {
      rescheduleRestNotice(from: before, to: state)
    }
    private func rescheduleRestNotice(from before: WorkoutState, to state: WorkoutState) {
      guard state.restEnd != before.restEnd else { return }
      let center = UNUserNotificationCenter.current()
      if let old = noticeID(before) {
        center.removePendingNotificationRequests(withIdentifiers: [old])
      }
      if let end = state.restEnd, let identifier = noticeID(state), end.timeIntervalSinceNow > 0 {
        let content = UNMutableNotificationContent()
        content.title = "Rest"
        content.sound = .default
        content.userInfo = [
          "session": state.session.uuidString, "restGeneration": state.restGeneration,
          "deadline": end.timeIntervalSince1970,
        ]
        let request = UNNotificationRequest(
          identifier: identifier, content: content,
          trigger: UNTimeIntervalNotificationTrigger(
            timeInterval: max(1, end.timeIntervalSinceNow), repeats: false))
        Task {
          do {
            try await center.add(request)
            if armedID == identifier || noticeID(port.snapshot) != identifier {
              center.removePendingNotificationRequests(withIdentifiers: [identifier])
            }
          } catch { Instrument.note("rest notice unavailable \(error)") }
        }
      }
    }

    // MARK: Phone-side actions (the real app mutates its store, saves, then tells the host)

    func startToday() {
      let state = port.snapshot
      phoneApply(
        Command(
          device: UUID(), sequence: 1, session: state.session, revision: state.revision, row: nil,
          action: .startToday))
    }
    func finish() {
      let state = port.snapshot
      let device = UUID()
      phoneApply(
        Command(
          device: device, sequence: 1, session: state.session, revision: state.revision, row: nil,
          action: .preview(.finish)))
      phoneApply(
        Command(
          device: device, sequence: 2, session: state.session, revision: port.snapshot.revision,
          row: nil, action: .finish(.finish, confirmed: true)))
    }
    private func phoneApply(_ command: Command) {
      let before = port.snapshot
      if case .finish(let exit, let confirmed) = command.action {
        _ = port.finish(exit: exit, confirmed: confirmed, command: command, now: Date())
      } else {
        _ = port.transact(command, now: Date())
      }
      do { try file.save(port) } catch {
        status = error.localizedDescription
        return
      }
      rescheduleRestNotice(from: before, to: port.snapshot)
      host.phoneChangedWorkout(from: before)
      status = "\(port.snapshot.name) revision \(port.snapshot.revision)"
    }
  }

#endif
