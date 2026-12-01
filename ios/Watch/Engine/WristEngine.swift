// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import HealthKit
import WatchKit
import WatchLink
import WidgetKit

private struct DeferredTap: Codable {
  let action: Action, row: Int?, at: Date, restID: String?, identity: UUID
  /// The workout the tap was made in; a tap never crosses into another one.
  var session: UUID?
}
struct DeviceJournal: Codable {
  var wrist = WristLink(device: UUID())
  var teaching = CrownTeaching(), rest = RestSignal(), moments = MomentPlanner(),
    intervals = IntervalPlayer()
  var saves: [UUID: UUID] = [:]
  var finalHeartRates: [UUID: Double]?
  var session: UUID?
  fileprivate var afterRestEdit: [DeferredTap]?
  var restCrown: RestCrown?
  var lastClock: ClockOffset?
}
@MainActor final class WristEngine: WatchScreens {
  let channel = DeviceChannel()
  private let file = JournalFile<DeviceJournal>("wrist.json")
  private var journal = DeviceJournal()
  private var clock = ClockOffset(), crown = CrownGuard()
  private var loop: Task<Void, Never>?, busy = false
  private var lastCrown: Date?, lastHeard: Date?, healthSession: UUID?
  private var splashTimer: Task<Void, Never>?
  private var crownFlush: Task<Void, Never>?
  private var scheduledRest: Task<Void, Never>?
  private var scheduledWake: Date?
  private var armedRest: Date?
  private var needsPlan = true
  private var checkingStartSince: Date?
  private var startCheck: Task<Void, Never>?
  private var commandSender: Task<Void, Never>?
  private var sentThrough: UInt64 = 0
  private func flushCommands(retry: Bool) {
    guard linkEnabled, !needsPersistence, commandSender == nil, !journal.wrist.pending.isEmpty
    else { return }
    if retry { sentThrough = 0 }
    commandSender = Task {
      defer { commandSender = nil }
      while linkEnabled && !needsPersistence {
        let batch = Array(journal.wrist.pending.filter { $0.sequence > sentThrough }.prefix(32))
        guard let last = batch.last else { return }
        do { try await channel.emit(batch.count == 1 ? .command(last) : .commands(batch)) } catch {
          sentThrough = 0
          return
        }
        sentThrough = last.sequence
      }
    }
  }
  private var lastExchange = Date.distantPast
  private var previewSequence: UInt64?, previewRevision: UInt64?
  private var heldWidget: WidgetState?
  private var localMoments: [Moment] = []
  private var confirmedSession: UUID?
  private var healthReady = false
  private var switchingHealth = false
  private var draftBase: SetScreen?
  #if WATCH_LAB
    private lazy var runner = DeviceScenario()
    var scenarioPartition = false
    var scenarioHealth = false
    private(set) var recentTaps: [TapKind] = []
    private(set) var recentSplashes: [MomentKind] = []
    var teachingVisible: Bool { journal.teaching.showCrownHint }
    var currentDecisions: [UInt64: Verdict] { journal.wrist.decisions }
  #endif
  private var needsPersistence = false
  private var outgoingVitals: WireMessage?
  /// The wrist's own latest heart rate and when it arrived. The screens read this, never the value the phone
  /// echoes back: that one is this watch's own measurement, older, and absent while the phone is away.
  private var ownHeart: (bpm: Double, at: Date)?
  /// The heart rate to show: this watch's reading while its workout session runs and the reading is fresh.
  var heartRate: Double? {
    guard healthSession != nil, let ownHeart, Date().timeIntervalSince(ownHeart.at) < 30 else { return nil }
    return ownHeart.bpm
  }
  private var calendar = Calendar.current
  private(set) var reduced = false
  #if WATCH_LAB
    var confirmedState: WorkoutState? { journal.wrist.snapshot }
  #endif
  /// Taps held back behind a crown edit that still belong to the phone's current workout.
  private var heldTaps: [DeferredTap] {
    (journal.afterRestEdit ?? []).filter {
      $0.session == nil || $0.session == journal.wrist.snapshot?.session
    }
  }
  /// A confirmed finish the phone has not answered yet (the phone is away): the wrist is done with this
  /// workout, whatever the last snapshot still says.
  var finishing: WorkoutExit? {
    for action in journal.wrist.pending.map(\.action) + heldTaps.map(\.action) {
      if case .finish(let exit, true) = action { return exit }
    }
    return nil
  }
  var snapshot: WorkoutState? {
    var view = journal.wrist
    for tap in heldTaps {
      view.enqueue(tap.action, row: tap.row, at: tap.at, predictionID: tap.identity)
    }
    return view.visible.map {
      var state = journal.restCrown?.visible($0) ?? $0
      state.heartRate = heartRate
      return state
    }
  }
  var pending: Int { journal.wrist.pending.count + (journal.afterRestEdit?.count ?? 0) }
  private var linkEnabled: Bool {
    #if WATCH_LAB
      !scenarioPartition
    #else
      true
    #endif
  }
  private var healthCaptureEnabled: Bool {
    #if WATCH_LAB
      !ScenarioArguments.current.contains("--live-scenario") || scenarioHealth
    #else
      true
    #endif
  }
  var reachable: Bool {
    linkEnabled
      && (channel.connectivity.reachable
        || lastHeard.map { Date().timeIntervalSince($0) < (snapshot?.running == true ? 10 : 25) }
          == true)
  }

  private var started = false
  func activate() {
    guard !started else { return }
    refreshHealthAccess()
    do {
      if let saved = try file.restore() {
        journal = saved
        clock = saved.lastClock ?? ClockOffset()
      }
      storageFailed = false
    } catch is DecodingError {
      // An unreadable journal must not leave the watch dead: the phone holds the workout, so set the
      // file aside and begin clean. Only taps the phone never acknowledged are lost with it.
      Instrument.note("Journal unreadable; starting clean")
      file.setAside()
      journal = DeviceJournal()
      clock = ClockOffset()
    } catch {
      // The file could not be read right now; `becameActive()` tries again.
      storageFailed = true
      Instrument.note("Journal restore failed \(error)")
      return
    }
    started = true
    #if WATCH_LAB
      if let i = ScenarioArguments.current.firstIndex(of: "--case"),
        ScenarioArguments.current.indices.contains(i + 1),
        ScenarioArguments.current[i + 1] == "crown-teaching"
      {
        journal.teaching = CrownTeaching()
      }
      scenarioHealth = ScenarioArguments.current.contains("--exercise-health")
    #endif
    channel.availability = { [weak self] in self?.lastExchange = .distantPast }
    channel.receive = { [weak self] in self?.received($0) }
    channel.health.onSaved = { [weak self] session, workout, average in
      if let average {
        var averages = self?.journal.finalHeartRates ?? [:]
        averages[session] = average
        self?.journal.finalHeartRates = averages
      }
      self?.journal.saves[session] = workout
      self?.persist()
      #if WATCH_LAB
        if self?.scenarioHealth == true {
          Task { await self?.channel.health.inspect(externalID: session.uuidString) }
        }
      #endif
    }
    channel.health.onVitals = { [weak self] bpm, kcal in
      guard let self, let id = self.healthSession else { return }
      self.ownHeart = bpm.map { ($0, Date()) }
      self.outgoingVitals = .vitals(session: id, bpm: bpm, kcal: kcal)
    }
    channel.start()
    Task { await restoreHealth() }
    loop = Task {
      while !Task.isCancelled {
        tick()
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }
  func restoreHealth() async {
    guard !channel.health.recovering else { return }
    if let recovered = await channel.health.recover() { healthSession = recovered }
    healthReady = true
    if let snapshot { reconcileHealth(snapshot) }
  }
  private func reconcileHealth(_ state: WorkoutState) {
    guard healthReady, !switchingHealth else { return }
    if let current = healthSession,
      current != state.session || state.summary != nil || !state.running || finishing != nil
    {
      switchingHealth = true
      // The phone dropped this very workout without a result: nothing to keep in Health either.
      let dropped = current == state.session && !state.running && state.summary == nil
      Task {
        if dropped { await channel.health.discard() } else { await channel.health.finish() }
        healthSession = nil
        ownHeart = nil
        switchingHealth = false
        if let snapshot { reconcileHealth(snapshot) }
      }
    } else if state.running && confirmedSession == state.session && healthSession == nil
      && finishing == nil && healthCaptureEnabled
      && channel.health.store.authorizationStatus(for: .workoutType()) == .sharingAuthorized
    {
      healthSession = state.session
      switchingHealth = true
      Task {
        let config = HKWorkoutConfiguration()
        config.activityType = (state.healthActivity ?? .strength).workoutType
        await channel.health.begin(config, externalID: state.session)
        switchingHealth = false
        if let snapshot { reconcileHealth(snapshot) }
      }
    }
  }
  private func persist() {
    do {
      try file.save(journal)
      needsPersistence = false
      storageFailed = false
    } catch {
      needsPersistence = true
      storageFailed = true
    }
  }
  private func received(_ msg: WireMessage) {
    guard linkEnabled else { return }
    switch msg {
    case .clock(let sent, let phone):
      let age=Date().timeIntervalSince(sent)
      guard age>=0,age<=25 else{return}
      lastHeard = Date()
      clock.record(sent: sent, phone: phone, received: Date())
      project()
      resumeCheckedStart()
      journal.lastClock = clock
      return
    case .settled(let receipts, let state):
      for receipt in receipts { received(.receipt(receipt)) }
      received(.snapshot(state))
      return
    case .widget: break
    case .moment(let event): localMoments.append(event)
    case .moments(let events): localMoments += events
    case .savedAck(let session, let id):
      if journal.saves[session] == id {
        journal.saves.removeValue(forKey: session)
        journal.finalHeartRates?.removeValue(forKey: session)
      }
    case .receipt(let receipt):
      guard receipt.device == journal.wrist.device else { return }
      _ = journal.restCrown?.receive(receipt)
      if case .rejected(let why) = receipt.outcome,
        let command = journal.wrist.pending.first(where: { $0.sequence == receipt.sequence })
      {
        if let exit = refusalState.handle(why, action: command.action, now: Date()) {
          beginPreview(exit)
        }
        refusal = refusalState.current(at: Date())
        if refusal != nil {
          refusalClear?.cancel()
          refusalClear = Task {
            do {
              try await Task.sleep(
                for: .seconds(max(0, refusalState.expires?.timeIntervalSinceNow ?? 0)))
            } catch { return }
            refusal = refusalState.current(at: Date())
          }
        }
      }
    default: break
    }
    journal.wrist.receive(msg)
    if journal.wrist.pending.isEmpty { channel.connectivity.withdrawOffers() }
    if let s = journal.wrist.visible { journal.restCrown?.reconcile(s) }
    flushCrown()
    if case .widget(let receivedPlan) = msg, journal.wrist.widget == receivedPlan {
      needsPlan = false
      if snapshot?.running != true { writeWidget(receivedPlan) }
    }
    if case .snapshot(let state) = msg, journal.wrist.snapshot == state {
      #if WATCH_LAB
        runner.observe(state)
      #endif
      confirmedSession = state.session
      channel.preferMirror = state.running
      if journal.session != state.session {
        tutorialTick = false
        journal.session = state.session
        needsPlan = true
        journal.rest = RestSignal()
        journal.moments = MomentPlanner()
        journal.afterRestEdit = nil
        draft = nil
        finishScreen = nil
      }
      reconcileHealth(state)
    }
    if let state = journal.wrist.snapshot, let f = finishScreen, let seq = previewSequence,
      journal.wrist.decisions[seq] == .accepted, state.revision > (previewRevision ?? 0),
      state.preview != nil
    {
      finishScreen = FinishScreen(exit: f.exit, preview: state.preview, reachable: reachable)
    }
    persist()
    project()
    resumeCheckedStart()
    updatePresentation()
  }
  private func project() {
    let now = clock.phoneTime(Date())
    if let widget = journal.wrist.widget {
      today = TodayScreen(plan: widget.projected(at: now, calendar: calendar), reachable: reachable)
    }
    guard let state = snapshot else { return }
    armDeadline(state.restEnd, estimatedPhoneNow: now)
    controls = ControlsScreen(state, now: now)
    let main = ScreenProjection.main(state, now: now, dimmed: reduced, teaching: journal.teaching)
    let clock = SetClock.at(now, state: state)
    if setClock != clock { setClock = clock }
    interval = nil
    page = state.running || state.summary != nil ? main : nil
    var pose: Pose = .idle
    switch main {
    case .set(let tile, _, _):
      // b34: a drop page of the same set is a new draft (`key`), never the set's own edited numbers.
      if draft?.key != tile.key || draft == draftBase { draft = tile }
      draftBase = tile
      if state.running && !reduced && journal.teaching.appeared(workout: state.session) {
        tutorialTick = true
        local(.wristLog)
        persist()
      }
    case .rest(_, _, _, _, let p, _):
      pose = p
      draft = nil
    case .cardio(let cardio, let bpm):
      interval = cardio.interval.flatMap { IntervalScreen(schedule: $0, now: now, bpm: bpm) }
    case .go:
      pose = .shout
      draft = nil
    case .finished(let summary): pose = summary.exit == .unwell ? .care : .proud
    case .allDone: pose = .smirk
    }
    context = ScreenContext(
      state, pose: pose, waiting: pending, reachable: reachable, reduced: reduced)
    syncWidget(state, now: now, pose: pose)
  }
  private func syncWidget(_ state: WorkoutState, now: Date, pose: Pose) {
    guard var widget = journal.wrist.widget ?? today?.plan else { return }
    guard WidgetState.showsTraining(state, at: now, calendar: calendar) else {
      writeWidget(widget.projected(at: now, calendar: calendar))
      return
    }
    widget.applyTraining(state, at: now)
    widget.coach = state.coach
    widget.language = state.language
    if state.running {
      widget.mode = state.restEnd.map { now < $0 } == true ? .rest : .live
      widget.pose = pose
      widget.restDeadline = state.restEnd
      widget.name = state.name
      widget.setsDone = controls?.logged ?? 0
      widget.planned = controls?.planned ?? 0
    } else if let summary = state.summary {
      widget.mode = .done
      widget.streak = summary.streak
      widget.pose = pose
      if journal.wrist.widget?.mode != .done { widget.packsWaiting = summary.packs }
      widget.setsDone = summary.logged + summary.byPlan
      widget.planned = controls?.planned ?? widget.planned
      widget.restDeadline = nil
      widget.nextSet = ""
    }
    if state.running || state.summary != nil { widget.updated = now }
    writeWidget(widget)
  }
  private func writeWidget(_ new: WidgetState) {
    var widget = new
    guard let shared = UserDefaults(suiteName: BuildIdentity.watchGroup) else { return }
    if heldWidget == nil, let prior = shared.data(forKey: "widget-state") {
      heldWidget = try? JSONDecoder().decode(WidgetState.self, from: prior)
    }
    if let old = heldWidget, calendar.isDate(old.updated, inSameDayAs: new.updated) {
      widget.updated = old.updated
      if widget == old { return }
    }
    widget.updated = new.updated
    heldWidget = widget
    if let data = try? JSONEncoder().encode(widget) {
      shared.set(data, forKey: "widget-state")
      WidgetCenter.shared.reloadAllTimelines()
    }
  }
  private func armDeadline(_ deadline: Date?, estimatedPhoneNow now: Date) {
    guard let deadline, deadline > now else {
      scheduledRest?.cancel()
      scheduledWake = nil
      scheduledRest = nil
      return
    }
    let remaining = deadline.timeIntervalSince(now)
    let localTarget = Date().addingTimeInterval(remaining)
    if let scheduledWake, abs(scheduledWake.timeIntervalSince(localTarget)) < 0.25 { return }
    scheduledRest?.cancel()
    scheduledWake = localTarget
    scheduledRest = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
      self?.scheduledWake = nil
      self?.tick()
    }
  }
  private func updatePresentation() {
    let now = clock.phoneTime(Date())
    if let state = snapshot {
      if let schedule = state.cardio?.interval, state.row == nil {
        let ticks = journal.intervals.advance(schedule, at: now)
        // One second yields a click or a phase signal; more means the watch slept or joined late.
        if ticks.count <= 3 { ticks.forEach(play) } else if ticks.contains(.success) { play(.success) }
        if ticks.contains(.success) {
          // Commit the end with the interval cursor so an offline restart cannot send it twice.
          journal.wrist.enqueue(.completeCardio, row: nil, at: now)
        }
        if !ticks.isEmpty { persist() }
        _ = journal.moments.step(
          localMoments, now: now, lastCrown: lastCrown, reduced: reduced, connected: reachable,
          interval: true)
        splash = nil
      } else {
        if journal.rest.due(state, now: now) {
          // Woken long after the deadline (no workout session kept the app alive): the page already
          // shows the overtime; a buzz now would only be noise.
          if let end = state.restEnd, now.timeIntervalSince(end) < 20 { local(.restOver) }
          persist()
        }
        localMoments.removeAll { $0.sessionID != nil && $0.sessionID != state.session }
        let result = journal.moments.step(
          localMoments, now: now, lastCrown: lastCrown, reduced: reduced, connected: reachable,
          interval: false)
        result.haptics.forEach(play)
        if let event = result.splash, splash?.id != event.id {
          splashTimer?.cancel()
          if let duration = event.kind.duration {
            splashTimer = Task { [weak self] in
              do { try await Task.sleep(for: .seconds(duration)) } catch { return }
              self?.updatePresentation()
            }
          }
          #if WATCH_LAB
            recentSplashes.append(event.kind)
            if recentSplashes.count > 12 { recentSplashes.removeFirst() }
          #endif
        }
        splash = result.splash
      }
      if !localMoments.isEmpty { persist() }
      localMoments = []
    }
    if needsPersistence {
      persist()
      if needsPersistence { return }
    }
  }
  private func tick() {
    project()
    updatePresentation()
    flushCrown()
    #if WATCH_LAB
      runner.step(self)
    #endif
    // New taps leave at once (`enqueue`); what is still unanswered is offered again every third second.
    ticks &+= 1
    flushCommands(retry: ticks % 3 == 0)
    exchange()
  }
  private var ticks = 0
  private func exchange() {
    guard linkEnabled else { return }
    guard !needsPersistence, !busy else { return }
    // Something waits for the phone: every second. A quiet workout: every third (the phone pushes its own
    // changes; this only keeps the clock and the link honest). Idle: every fifteenth.
    let urgent = !journal.wrist.pending.isEmpty || !journal.saves.isEmpty
    let quiet: TimeInterval = urgent ? 0 : snapshot?.running == true ? 3 : 15
    if Date().timeIntervalSince(lastExchange) < quiet - 0.2 { return }
    lastExchange = Date()
    busy = true
    Task {
      defer { busy = false }
      // Each message stands alone: one that cannot travel right now must not hold back the others.
      let authoritative = journal.wrist.snapshot
      if authoritative?.running == true {
        try? await channel.emit(
          .heartbeat(
            sent: Date(), session: authoritative?.session, revision: authoritative?.revision))
      } else {
        try? await channel.emit(
          .idleHeartbeat(
            sent: Date(), session: authoritative?.session, revision: authoritative?.revision,
            planUpdated: journal.wrist.widget?.updated))
      }
      for (session, id) in journal.saves {
        try? await channel.emit(
          .saved(session: session, workout: id, average: journal.finalHeartRates?[session]))
      }
      if needsPlan || journal.wrist.snapshot == nil || journal.wrist.widget == nil {
        try? await channel.emit(.requestSnapshot)
      }
      if let state = journal.wrist.snapshot, let end = state.restEnd, end != armedRest,
        end > clock.phoneTime(Date()), healthSession != nil
      {
        do {
          try await channel.emit(
            .restArmed(session: state.session, generation: state.restGeneration, deadline: end))
          armedRest = end
        } catch { /* the phone keeps its own notice until this gets through */  }
      } else if snapshot?.restEnd == nil {
        armedRest = nil
      }
      if let m = outgoingVitals {
        outgoingVitals = nil
        try? await channel.emit(m)
      }
    }
  }
  private func local(_ kind: MomentKind) {
    guard let state = snapshot else { return }
    localMoments.append(
      Moment(
        id: UUID(), kind: kind, coach: state.coach, tier: state.tier,
        timestamp: clock.phoneTime(Date())))
  }
  private func play(_ tap: TapKind) {
    #if WATCH_LAB
      recentTaps.append(tap)
      if recentTaps.count > 24 { recentTaps.removeFirst() }
    #endif
    let type: WKHapticType =
      switch tap {
      case .start: .start
      case .stop: .stop
      case .click: .click
      case .notification: .notification
      case .directionUp: .directionUp
      case .success: .success
      case .retry: .retry
      }
    WKInterfaceDevice.current().play(type)
  }
  func luminance(_ value: Bool) {
    let raised = reduced && !value
    reduced = value
    if raised { becameActive() }
    crown.setReduced(value, now: Date())
    project()
    updatePresentation()
  }
  private var refusalState = RefusalPresentation()
  private var refusalClear: Task<Void, Never>?
  private func refreshHealthAccess() {
    guard HKHealthStore.isHealthDataAvailable() else {
      healthAccess = .unknown
      return
    }
    switch channel.health.store.authorizationStatus(for: .workoutType()) {
    case .notDetermined: healthAccess = .notAsked
    case .sharingDenied: healthAccess = .denied
    case .sharingAuthorized: healthAccess = .granted
    @unknown default: healthAccess = .unknown
    }
  }
  func requestHealthAccess() async {
    await channel.health.authorize()
    refreshHealthAccess()
    if let snapshot { reconcileHealth(snapshot) }
  }
  func becameActive() {
    guard started else {
      activate()
      return
    }
    refreshHealthAccess()
    needsPlan = true
    lastExchange = .distantPast
    Task {
      try? await channel.emit(
        .heartbeat(
          sent: Date(), session: journal.wrist.snapshot?.session,
          revision: journal.wrist.snapshot?.revision))
      try? await channel.emit(.requestSnapshot)
    }
  }
  func focus(_ tile: Tile) { draft?.select(tile) }
  func turn(_ detents: Int) {
    let localNow = Date()
    guard detents != 0, crown.allows(localNow), let state = snapshot else { return }
    switch page {
    case .set, .rest: break
    default: return
    }
    lastCrown = clock.phoneTime(localNow)
    tutorialTick = false
    let taught = journal.teaching
    journal.teaching.turned(in: state.session)
    if journal.teaching != taught { persist() }
    if case .rest = page, let base = journal.wrist.visible {
      if journal.restCrown == nil { journal.restCrown = RestCrown() }
      journal.restCrown?.turn(detents, state: base, now: clock.phoneTime(localNow))
      project()
      updatePresentation()
      persist()
      crownFlush?.cancel()
      crownFlush = Task {
        do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
        flushCrown(force: true)
      }
      flushCrown()

    } else if case .set = page {
      draft?.turn(detents, at: localNow, guard: crown)
    }
  }
  private func flushCrown(force: Bool = false) {
    defer {
      if journal.restCrown?.hasWork != true, journal.afterRestEdit?.isEmpty == false {
        let taps = heldTaps
        journal.afterRestEdit = nil
        for tap in taps {
          var action = tap.action
          if case .begin(let stamp, _) = action, let s = journal.wrist.visible,
            s.restIdentity == tap.restID, let end = s.restEnd
          {
            action = .begin(stamp: stamp, deadline: end)
          }
          let queued = journal.wrist.enqueue(
            action, row: tap.row, at: tap.at, predictionID: tap.identity)
          // The finish sheet follows the preview it asked for, not whatever was queued last.
          if case .preview = tap.action, let queued { previewSequence = queued.sequence }
        }
        persist()
        project()
        flushCommands(retry: false)
      }
    }
    let leavingRest = force || journal.afterRestEdit?.isEmpty == false
    guard let base = journal.wrist.snapshot, base.restEnd != nil,
      let action = journal.restCrown?.next(
        state: base, now: clock.phoneTime(Date()),
        force: leavingRest),
      let command = journal.wrist.enqueue(action, row: base.row?.id, at: clock.phoneTime(Date()))
    else { return }
    journal.restCrown?.sent(command)
    persist()
    flushCommands(retry: false)
  }
  private func resumeCheckedStart() {
    guard let since = checkingStartSince, Date().timeIntervalSince(since) <= 2,
      lastHeard.map({ $0 >= since }) == true, today?.canStart == true
    else { return }
    checkingStartSince = nil
    startCheck?.cancel()
    startCheck = nil
    enqueue(.startToday, row: nil, at: clock.phoneTime(since))
  }
  func submit(_ action: Action, row: Int? = nil) {
    if journal.restCrown?.hasWork == true || journal.afterRestEdit?.isEmpty == false {
      guard row.map({ $0 >= 0 }) != false else { return }
      let tap = DeferredTap(
        action: action, row: row, at: clock.phoneTime(Date()), restID: snapshot?.restIdentity,
        identity: UUID(), session: journal.wrist.snapshot?.session)
      journal.afterRestEdit = (journal.afterRestEdit ?? []) + [tap]
      persist()
      project()
      flushCrown(force: true)
      return
    }
    if action == .startToday {
      guard reachable else {
        guard startCheck == nil else { return }
        checkingStartSince = Date()
        becameActive()
        startCheck = Task {
          do { try await Task.sleep(for: .seconds(2)) } catch { return }
          checkingStartSince = nil
          startCheck = nil
        }
        return
      }
      guard today?.canStart == true else {
        needsPlan = true
        lastExchange = .distantPast
        return
      }
    }
    if case .begin(let stamp, _) = action {
      enqueue(action, row: row, at: stamp)
    } else {
      enqueue(action, row: row, at: clock.phoneTime(Date()))
    }
  }
  func enqueue(_ action: Action, row: Int?, at: Date) {
    guard journal.wrist.enqueue(action, row: row, at: at) != nil else { return }
    persist()
    project()
    flushCommands(retry: false)
  }
  func requestFinish(_ exit: WorkoutExit) {
    guard let state = snapshot else { return }
    if state.allWorkLogged && exit == .finish {
      submit(.finish(exit, confirmed: false))
      return
    }
    beginPreview(exit)
  }
  private func beginPreview(_ exit: WorkoutExit) {
    guard let state = snapshot else { return }
    finishScreen = FinishScreen(exit: exit, preview: nil, reachable: reachable)
    previewRevision = state.revision
    let held = journal.afterRestEdit?.count ?? 0
    submit(.preview(exit))
    // Held behind a crown edit: the sequence is known only once it is queued (see `flushCrown`).
    previewSequence =
      (journal.afterRestEdit?.count ?? 0) > held ? nil : journal.wrist.pending.last?.sequence
  }
  func confirmFinish() {
    guard let f = finishScreen, f.unavailable || f.preview != nil else { return }
    submit(.finish(f.exit, confirmed: true))
    finishScreen = nil
    if let snapshot { reconcileHealth(snapshot) }
  }
  func cancelFinish() { finishScreen = nil }
  func primary() {
    guard !reduced else { return }
    if splash?.kind.isNag == true, let state = snapshot, let deadline = state.restEnd {
      submit(.begin(stamp: clock.phoneTime(Date()), deadline: deadline), row: state.row?.id)
      return
    }
    switch page {
    case .set:
      if let d = draft, !d.provisional {
        local(.wristLog)
        updatePresentation()
        lastWristLog = Date()
        submit(d.log, row: d.rowID)
      }
    case .go, .rest:
      // LOG SET and GO NOW share one place and one gesture: the second tap of a double tap is not a GO.
      if let logged = lastWristLog, Date().timeIntervalSince(logged) < 1 { return }
      begin()
    case .allDone: requestFinish(.finish)
    case .cardio(let cardio, _): if cardio.interval == nil { submit(.completeCardio) }
    // A finished workout stays in the snapshot until the next one starts.
    case nil, .finished: submit(.startToday)
    }
  }
  private var lastWristLog: Date?
  private func begin() {
    switch page {
    case .go(let deadline, _, let d):
      let now = clock.phoneTime(Date())
      guard now < deadline.addingTimeInterval(15) else {
        project()
        return
      }
      submit(.begin(stamp: max(deadline, now), deadline: deadline), row: d.rowID)
    case .rest(let deadline, _, _, let d, _, _):
      submit(.begin(stamp: clock.phoneTime(Date()), deadline: deadline), row: d.rowID)
    default: break
    }
  }
}
