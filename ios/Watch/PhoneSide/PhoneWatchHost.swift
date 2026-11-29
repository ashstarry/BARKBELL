// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import WatchConnectivity
import HealthKit
import WatchLink

/// What the phone app does when the watch changed something. All calls arrive on the main actor.
@MainActor protocol PhoneWatchHostDelegate: AnyObject {
  /// Make the port's state durable. Called after a command, batch, saved or vitals message and before
  /// the reply leaves; throwing drops the reply so the watch retries.
  func persistWatchChange() throws
  /// The watch signals the end of this rest itself: withdraw the phone's own pending notice for exactly this deadline.
  func watchArmedRest(session: UUID, generation: UInt64, deadline: Date)
  /// A watch message changed the workout (the app refreshes its screens, its Live Activity, its own rest notice…).
  func watchChangedWorkout(from before: WorkoutState, to after: WorkoutState)
}

/// Phone side of the watch link: transport, bridge, durable replies, coach moments, watch wake,
/// mirroring preference and today's plan under the push budget. The phone stays the source of truth.
@MainActor final class PhoneWatchHost {
  /// The training store seam. Replaceable; every message reads the current value.
  var port: any PhoneTrainingPort
  weak var delegate: PhoneWatchHostDelegate?
  let channel = DeviceChannel()
  /// Set when the persisted plan budget could not be read; the host then starts with a fresh budget.
  private(set) var budgetRestoreError: (any Error)?
  private let budgetFile: JournalFile<WidgetPushBudget>
  private var budget = WidgetPushBudget()
  private var wokenSession: UUID?
  /// The workout the watch has shown it is running (see `WatchWake.proves`): the wake stops being repeated.
  private var joinedSession: UUID?
  private var waker: Task<Void, Never>?
  private var producer: Task<Void, Never>?

  init(port: any PhoneTrainingPort, budgetFile: String = "plan-budget.json") {
    self.port = port
    self.budgetFile = JournalFile(budgetFile)
    do {
      if let saved = try self.budgetFile.restore() { budget = saved }
    } catch {
      budgetRestoreError = error
      Instrument.note("Plan budget unreadable \(error)")
    }
  }

  /// Once at launch: start the transport, publish the first plan, then republish at every local midnight.
  func activate() {
    guard producer == nil else { return }
    channel.availability = { [weak self] in self?.planChanged() }
    channel.respond = { [weak self] message in
      var replies = [WireMessage]()
      self?.receive(message, reply: { replies = $0 })
      return replies
    }
    channel.receive = { [weak self] message in self?.receive(message, reply: nil) }
    channel.start()
    producer = Task { [weak self] in
      while !Task.isCancelled {
        self?.planChanged()
        let now = Date()
        let cal = Calendar.current
        guard let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))
        else { return }
        do { try await Task.sleep(for: .seconds(max(1, midnight.timeIntervalSince(now)))) } catch {
          return
        }
      }
    }
  }

  /// The app itself changed the workout (start, log, edit, finish on the phone) and already saved it.
  func phoneChangedWorkout(from before: WorkoutState) {
    let state = port.snapshot
    var packets: [WireMessage] = [.snapshot(state)]
    transition(from: before, to: state, packets: &packets)
    channel.preferMirror = prefersMirror(state)
    send(packets, reply: nil)
  }

  /// Today's plan, coach, streak or language changed, the app came to the foreground or the clock jumped.
  /// Never publishes while a workout runs; identical plans and more than 30 a day are skipped.
  func planChanged() {
    // The running check first: with the real store, reading today's plan costs database reads on every call.
    guard !port.snapshot.running else { return }
    let plan = port.today
    var next = budget
    guard next.shouldPublish(plan, now: Date(), calendar: .current) else { return }
    do {
      try channel.connectivity.publishPlan(plan, workout: port.snapshot)
      try budgetFile.save(next)
      budget = next
    } catch { Instrument.note("Plan publish deferred \(error)") }
  }

  /// Coach-director output for the wrist, stamped with the current coach, tier and session.
  func relay(_ moments: [Moment]) {
    guard !moments.isEmpty else { return }
    if let batch = PhoneBridge(port: port).moments(moments) {
      Task { try? await channel.emit(batch) }
    }
  }

  #if WATCH_LAB
    // LAB HOOKS: scenario fault injection only; never set outside the probe.
    /// Runs before the bridge sees a watch message.
    var labWillReceive: ((WireMessage) -> Void)?
    /// Runs after the bridge, the save and the moments, before the packets are stamped and sent.
    var labDidReceive: ((WireMessage, WorkoutState, inout [WireMessage]) -> Void)?
    /// Overrides whether a running workout prefers the mirrored session.
    var labMirror: (() -> Bool)?
    /// Forget published plans in memory, as a fresh plan store would; saved with the next publication.
    func labResetBudget() { budget = WidgetPushBudget() }
  #endif

  private func receive(_ input: WireMessage, reply: (([WireMessage]) -> Void)?) {
    if port.snapshot.running, WatchWake.proves(input, session: port.snapshot.session) { joinedSession = port.snapshot.session }
    #if WATCH_LAB
      labWillReceive?(input)
    #endif
    if case .restArmed(let session, let generation, let deadline) = input,
      port.snapshot.session == session && port.snapshot.restGeneration == generation
        && port.snapshot.restEnd == deadline
    {
      delegate?.watchArmedRest(session: session, generation: generation, deadline: deadline)
    }
    let before = port.snapshot
    let replies = PhoneBridge(port: port).receive(input, now: Date())
    switch input {
    case .command, .commands, .saved, .vitals:
      do { try delegate?.persistWatchChange() } catch {
        Instrument.note("Watch change not saved; reply dropped \(error)")
        return
      }
    default: break
    }
    let state = port.snapshot
    if state != before { delegate?.watchChangedWorkout(from: before, to: state) }
    var packets = replies
    transition(from: before, to: state, packets: &packets)
    #if WATCH_LAB
      labDidReceive?(input, before, &packets)
    #endif
    channel.preferMirror = prefersMirror(state)
    send(packets, reply: reply)
  }

  /// Join on start (and wake the watch once per workout); finish or unwell on a new summary, then the next plan.
  private func transition(from before: WorkoutState, to state: WorkoutState, packets: inout [WireMessage]) {
    if state.running && !before.running {
      packets.append(
        .moment(
          Moment(id: UUID(), kind: .join, coach: state.coach, tier: state.tier, timestamp: Date())))
      if wokenSession != state.session {
        wokenSession = state.session
        keepWaking(state.session, state.healthActivity ?? .strength)
      }
    } else if state.summary != nil && before.summary == nil {
      waker?.cancel()
      packets.append(
        .moment(
          Moment(
            id: UUID(), kind: state.summary?.exit == .unwell ? .unwell : .finish,
            coach: state.coach, tier: state.tier, timestamp: Date())))
      planChanged()
    }
  }

  private func prefersMirror(_ state: WorkoutState) -> Bool {
    #if WATCH_LAB
      if let labMirror { return state.running && labMirror() }
    #endif
    return state.running
  }

  /// Stamp moments, then answer through the interactive reply or push; an unsent snapshot goes to the context.
  private func send(_ packets: [WireMessage], reply: (([WireMessage]) -> Void)?) {
    let outgoing: [WireMessage] = packets.compactMap { packet in
      switch packet {
      case .moment(let moment): PhoneBridge(port: port).moments([moment])
      case .moments(let moments): PhoneBridge(port: port).moments(moments)
      default: packet
      }
    }
    if let reply {
      reply(outgoing)
      return
    }
    Task {
      for response in outgoing {
        do { try await channel.emit(response) } catch {
          if case .snapshot = response {
            try? channel.connectivity.publish(WireCodec.encode(response))
          }
          Instrument.note("Watch send deferred \(error)")
        }
      }
    }
  }

  /// Wake the watch app until it has joined the workout. One call is not enough (founder, on a real watch,
  /// 2026-11-29): a locked watch, the usual state before a workout, refuses the launch, and nothing tells the phone
  /// when it is unlocked; the app then never came up by itself. So the wake is repeated while the workout runs and
  /// the watch has not shown it is running it (`WatchWake`): a handful of small calls spread over five minutes, and
  /// only when a watch with the app on it is paired (kept light on purpose: founder, 2026-11-29).
  private func keepWaking(_ session: UUID, _ activity: HealthActivity) {
    waker?.cancel()
    waker = Task { [weak self] in
      var attempt = 0
      while !Task.isCancelled {
        guard let self else { return }
        await self.wake(activity)
        guard WCSession.isSupported(), WCSession.default.isPaired, WCSession.default.isWatchAppInstalled,
          let pause = WatchWake.pause(after: attempt)
        else { return }
        attempt += 1
        try? await Task.sleep(for: .seconds(pause))
        let now = self.port.snapshot
        guard now.running, now.session == session, self.joinedSession != session else { return }
      }
    }
  }

  private func wake(_ activity: HealthActivity) async {
    let config = HKWorkoutConfiguration()
    config.activityType = activity.workoutType
    do { try await channel.health.store.startWatchApp(toHandle: config) } catch {
      Instrument.note("Watch wake unavailable \(error)")
    }
  }
}

/// When the phone repeats the watch wake, and what ends it.
enum WatchWake {
  /// The waits between attempts: close together at first (someone strapping the watch on and typing its passcode),
  /// then further apart; eight attempts over five minutes, then it gives up.
  static let pauses: [Double] = [5, 10, 15, 30, 60, 60, 120]
  /// Seconds to wait after attempt `attempt` (0-based) before the next one; nil: give up.
  static func pause(after attempt: Int) -> Double? { pauses.indices.contains(attempt) ? pauses[attempt] : nil }

  /// Whether a message from the watch shows it is running this workout (so its app is up, or comes up with the
  /// wrist): something only the live workout sends for this session. A bare request for the snapshot or an idle
  /// heartbeat does not: a watch app launched in the background sends those too.
  static func proves(_ message: WireMessage, session: UUID) -> Bool {
    switch message {
    case .heartbeat(_, let id, _): id == session
    case .vitals(let id, _, _), .restArmed(let id, _, _): id == session
    case .command, .commands: true
    default: false
    }
  }
}
