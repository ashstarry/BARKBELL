// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import CoachDirector
import DesignSystem
import OpenGymCore
import ActivityKit
import SwiftData
import SwiftUI

struct WorkoutLoggerView: View {
  let workoutID: UUID
  @Environment(TrainingStore.self) private var store
  @Environment(CardStore.self) private var cards
  @Environment(CoachSession.self) private var coach
  @Environment(RestSession.self) private var rest
  @Environment(TrainingNavigation.self) private var navigation
  @Environment(\.locale) private var locale
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.modelContext) private var context
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @SoundFX private var effects
  @Query private var profiles: [UserProfile]
  @State private var sheet: Sheet?
  @State private var editField: LoggerEditField = .weight
  @State private var values = LoggerDraft()
  @State private var warnings: [TypoWarning] = []
  @State private var warningWasFailure = false
  @State private var note = ""
  @State private var choices: [CatalogueExercise] = []
  @State private var removing = false
  @State private var replacement: String?
  @State private var problem = false
  @State private var stamp = ""
  @State private var punch = 0
  @State private var plates: PlateCalculator.Row?
  /// What ending now would count as (`TrainingStore.finishPreview()`), read when the finish sheet opens.
  @State private var preview: FinishPreview?
  /// TASK-025: the START entrance playing over the logger (a fresh start only), and its phases.
  @State private var entrance: WorkoutEntranceCard?
  @State private var entranceCovered = false
  @State private var entranceSlam = 0
  @State private var slam = SlamPose()
  /// TASK-025: FINISH confirmed — the panel closing over the logger before the result.
  @State private var finishing: TrainingExit?
  /// TASK-036: the rest tip in the coach's balloon.
  @State private var tip: RestTipShowing?
  /// b34: a short coach line of the superset / drop features in the strip row (text only, never voiced).
  @State private var stripLine: LoggerStripLine?
  /// b34: the pair's split for today is being offered (the A1 / A2 tag was tapped).
  @State private var splitting = false
  /// b34: the page flips to the superset partner (the comic wipe).
  @State private var flips = 0

  init(workoutID: UUID) {
    self.workoutID = workoutID
    _entrance = State(initialValue: WorkoutEntrance.peek(workoutID))
  }
  private enum Sheet: String, Identifiable {
    case edit, typo, failed, swap, confirmSwap, note, exercises, exit
    /// b34: the number sheet for a drop ("LOG THE DROP").
    case drop
    /// TASK-036: the talk tip's key (Settings › Sound over the workout) and the widget tip's how-to paper.
    case sound, tipWidget, watchAsleep
    var id: String { rawValue }
    var paper: Bool { [.swap, .exercises, .tipWidget, .watchAsleep].contains(self) }
  }
  /// Every sheet except the paper sheets goes through the system sheet.
  private var systemSheet: Binding<Sheet?> {
    Binding(get: { sheet?.paper == true ? nil : sheet }, set: { sheet = $0 })
  }
  private var profile: UserProfile? { profiles.first }
  private var session: TrainingSessionView? {
    store.active.flatMap { $0.id == workoutID ? $0 : nil }
  }
  private var entry: TrainingEntryView? { session?.current }
  private var completedFraction: Double { session?.score?.workout.completionFraction ?? 0 }
  private var nextRow: TrainingSetView? {
    entry?.rows.first { $0.completedAt == nil && !$0.isFailed }
  }

  var body: some View {
    logger
      // TASK-025: the cover is presented without the system slide on a fresh START; until the entrance's panel has
      // closed, the home must show through, so the presentation itself is clear (the logger draws its own black).
      .presentationBackground(.clear)
      .overlay {
        if let card = entrance {
          WorkoutEntranceView(
            card: card,
            covered: { entranceCovered = true },
            opening: {
              // The bell has just rung: the panel opens in the hand only (the founder, 2026-11-27: no second sound).
              effects.touch(.panelWipe)
              entranceSlam += 1
            },
            done: endEntrance)
        }
      }
      .overlay {
        if finishing != nil {
          ComicWipeReveal(startsCovered: false, covered: completeFinish)
        }
      }
      .overlay {
        // b34: after a superset member's set the page flips to its partner (and back after the round).
        if flips > 0 {
          ComicWipeReveal(startsCovered: false).id(flips)
        }
      }
      .onAppear { WorkoutEntrance.clear(workoutID) }
      // 2026-11-29: the workout music plays while the logger (or the cardio workbench) is up.
      .workoutMusicScreen("logger")
  }

  /// The entrance is over (or skipped by a tap): the logger is there.
  private func endEntrance() {
    guard entrance != nil else { return }
    entranceCovered = true
    entrance = nil
  }

  private var logger: some View {
    ZStack {
      BBColor.background.ignoresSafeArea()
      if let session, let entry {
        LoggerSurface(model: model(session, entry), actions: actions(entry)) {
          if sheet == nil {
            if let said = coach.keyLine {
              // 2026-11-29: the coach answers a press on the three-state speaker key, words only, for a few seconds;
              // the line or tip under it comes back after.
              LoggerCoachBubble(coach: profile?.coachID ?? "mack", text: WorkoutCopy.text(said.notice.copyKey, locale))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: WorkoutCopy.text(said.notice.copyKey, locale)))
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("logger.sound.said")
                .transition(RestTipBalloon.transition(reduceMotion: reduceMotion))
                .id(said.id)
            } else {
              // VOICE-003 (device report 2026-11-30): a line now stays up until its clip is over, so the CHILL
              // overtime banner no longer floats over the header (it covered FINISH, pause and the speaker key for
              // seconds): it takes the coach's row under the header, like every other line.
              LoggerChillBanner(nextSet: beginNext)
              LoggerCoachLine(nextSet: beginNext)
              if coach.current == nil, let line = stripLine {
                LoggerCoachBubble(coach: profile?.coachID ?? "mack", text: line.text)
                  .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: line.text))
                  .accessibilityIdentifier("logger.coach.strip")
                  .transition(RestTipBalloon.transition(reduceMotion: reduceMotion))
                  .id(line.id)
                  .task(id: line.id) {
                    try? await Task.sleep(for: .seconds(RestTips.readTime))
                    if !Task.isCancelled, stripLine?.id == line.id { withAnimation(.easeOut(duration: 0.25)) { stripLine = nil } }
                  }
              } else if coach.current == nil, let tip { tipBalloon(tip, entry: entry) }
            }
          }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("logger.screen")
        .task(id: entry.id) {
          effects.prepare([.setLog, .prHit, .restBell])
          if let data = store.catalogue[entry.exerciseID] {
            // VOICE-003: the user arrived on the exercise. Its first line comes only once they settle on it and the
            // coach's own beat since its last line has passed (the director decides: browsing says nothing).
            coach.send(.exercisePreview(CoachSession.exercise(data)))
          }
        }
        .task(id: "\(entry.id)-\(nextRow?.kg ?? entry.targetKg)") {
          plates = try? store.plates(
            kg: nextRow?.kg ?? entry.targetKg, exerciseID: entry.exerciseID)
        }
        // TASK-036: a few seconds into each rest, the tip's turn (`RestTips`).
        .task(id: tipCheck(session)) { await offerTip(entry) }
        // TASK-025: when the entrance opens, the first exercise card slams in.
        // Device report 2026-11-29 (iPhone 15 Pro): the page stayed 6 % too large and tilted for the whole workout,
        // its top bar under the Dynamic Island: the keyframe animator this used to be had frozen on its first frame.
        // The pose is plain state now, and the last step puts it back to rest without an animation, whatever
        // happened to the steps before it.
        .scaleEffect(slam.scale).rotationEffect(.degrees(slam.angle))
        .task(id: entranceSlam) {
          guard entranceSlam > 0, !reduceMotion else { slam = SlamPose(); return }
          slam = SlamPose(scale: 1.06, angle: 1.2)
          withAnimation(.snappy(duration: 0.14)) { slam = SlamPose(scale: 0.98, angle: -0.4) }
          try? await Task.sleep(for: .milliseconds(140))
          withAnimation(.spring(duration: 0.12)) { slam = SlamPose() }
          try? await Task.sleep(for: .milliseconds(300))
          slam = SlamPose()
        }
        .onChange(of: scenePhase) { _, _ in slam = SlamPose() }
        // b34: the strip lines of supersets and drop sets.
        .task(id: session.id) {
          // After the START entrance has opened onto the logger.
          while entrance != nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)) }
          if let session = self.session { sayQuickPairs(session) }
        }
        .onChange(of: entry.id, initial: true) { sayHeavyPair() }
        .onChange(of: session.dropRow) { _, row in if row != nil { sayPlannedDrops() } }
        .onChange(of: session.dropOffer?.rowID) { _, row in if row != nil { inviteDrop() } }
        .confirmationDialog(
          Text(verbatim: WorkoutCopy.text("logger.superset.split", locale)), isPresented: $splitting, titleVisibility: .visible
        ) {
          Button(WorkoutCopy.text("logger.superset.splitYes", locale)) {
            perform { try store.splitSuperset(entryID: entry.id) }
          }
          .accessibilityIdentifier("logger.superset.splitYes")
          Button(WorkoutCopy.text("logger.superset.splitNo", locale), role: .cancel) {}
        }
      } else {
        VStack {
          Text("No active sets").font(BBFont.display)
          BBOutlinedButton("Back to training", action: navigation.close)
        }.padding()
      }
    }
    // Under the entrance's closing panel the home must still show: the logger appears once the panel covers.
    .opacity(entrance == nil || entranceCovered ? 1 : 0)
    .workoutInterrupt(
      enabled: sheet == nil && session != nil,
      safeArtFraction: WorkoutArtProtection.fraction(entry?.exerciseID), nextSet: beginNext,
      extraRest: heavyExtension
    )
    .foregroundStyle(BBColor.text)
    .sheet(item: systemSheet, onDismiss: { coach.send(.inputChanged(editing: false)) }) { selected in
      sheetContent(selected)
    }
    // b26b: the watch app is installed and has not joined this workout: the coach's paper says so.
    .task(id: session?.startedAt) { await offerWatchPaper() }
    // The swap and the exercise list are full-width paper sheets (`.swap-sheet`, LoggerSwapSheet.swift).
    .loggerPaperSheet(isPresented: sheet?.paper == true, onDismiss: { sheet = nil }) {
      if let selected = sheet, selected.paper { sheetContent(selected) }
    }
    .alert("Couldn't update the workout.", isPresented: $problem) { Button("Close") {} }
    // TASK-036: a coach line takes the balloon from a tip at once; a new rest starts clean; the tip leaves with its rest.
    .onChange(of: coach.current?.line.id) { _, id in if id != nil { tip = nil; stripLine = nil } }
    .onChange(of: session?.lastLoggedAt) { tip = nil }
    .onChange(of: session?.restDeadline) { if tip?.done != true { tip = nil } }
    .onChange(of: scenePhase) { _, phase in
      // The keep-screen-on tip's fact: during this workout the app came back after a lock or a trip out of it.
      if phase == .background { RestTipReturns.left(workoutID) }
      if phase == .active { RestTipReturns.returned(workoutID) }
    }
  }

  // MARK: TASK-036 rest tips

  /// Re-runs the tip's watch for each rest (and when the pause or the scene changes).
  private func tipCheck(_ session: TrainingSessionView) -> String {
    "\(session.lastLoggedAt?.timeIntervalSinceReferenceDate ?? 0)-\(session.restDeadline?.timeIntervalSinceReferenceDate ?? 0)"
      + "-\(session.pausedAt != nil)-\(scenePhase == .active)-\(sheet == nil)"
  }

  private static var tipsAllowedInThisRun: Bool {
    let args = ProcessInfo.processInfo.arguments
    let testing = args.contains("-shell-testing") || args.contains { $0.hasPrefix("-ui-fixt") }
    return !testing || args.contains("-rest-tips-on")
  }

  /// Ten seconds into the workout (`WatchNudge.after`), then for half a minute until no other sheet is up: the paper,
  /// if it is due. Not in UI-test runs (the same switch as the rest tips).
  private func offerWatchPaper() async {
    guard let started = session?.startedAt, Self.tipsAllowedInThisRun else { return }
    let wait = WatchNudge.after - AppClock.now().timeIntervalSince(started)
    if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
    for _ in 0..<15 {
      // Joined, no watch, or no watch app: nothing to say. Up but not heard from yet: keep watching.
      if Task.isCancelled || !WatchNudge.mayStillApply(WatchPresence.current.state) { return }
      if sheet == nil, WatchNudge.due(started: started, now: AppClock.now()) {
        WatchNudge.shown(started: started)
        sheet = .watchAsleep
        return
      }
      try? await Task.sleep(for: .seconds(2))
    }
  }

  /// From 22 s into the rest, watches once a second for the balloon to be free and shows the tip that is due
  /// (`RestTips.due`). Ends with the rest, or once this workout's tip has counted.
  private func offerTip(_ entry: TrainingEntryView) async {
    guard let s = session, let start = s.lastLoggedAt, s.restDeadline != nil, s.pausedAt == nil,
          Self.tipsAllowedInThisRun else { return }
    let wait = start.addingTimeInterval(RestTips.showAfter).timeIntervalSince(AppClock.now())
    if wait > 0 {
      try? await Task.sleep(for: .seconds(wait))
      if Task.isCancelled { return }
    }
    // What changes slowly is read once for this rest.
    let finished = ((try? context.fetch(FetchDescriptor<BarkbellData.WorkoutSession>())) ?? [])
      .contains { $0.endedAt != nil && !$0.isImported }
    var facts = RestTipFacts()
    facts.cameBackThisWorkout = RestTipReturns.cameBack(workoutID)
    let trace = LockKeyTrace.lines
    facts.lockKeyUsed = !trace.isEmpty
    facts.moreRestUsed = trace.contains { $0.contains("REST +15") }
    facts.liveActivitiesAllowed = ActivityAuthorizationInfo().areActivitiesEnabled
    // The plate stack shows under the card while the exercise has a set to come.
    facts.platesOnScreen = plates != nil && !entry.timed && nextRow != nil
    facts.talkChanged = UserDefaults.standard.object(forKey: CoachTalk.key) != nil
    facts.watchPaired = WatchPresence.current.state != .none
    facts.shieldRaised = store.shieldStatus.isUp || store.shieldStatus.daysLeftThisMonth < ShieldRules.monthlyLimit
    facts.screenAwakeOn = UserDefaults.standard.bool(forKey: ScreenAwake.key)
    facts.canReorder = s.entries.filter { !ExerciseOrder.finished($0) }.count >= 2
    let ledger = RestTipLedger.standard
    var memory = ledger.load()
    let before = memory
    memory.observe(facts)
    if memory != before { ledger.save(memory) }
    // The widget's answer comes from the system; asked only when the widget tip is the one in line.
    if RestTips.next(memory, facts, now: AppClock.now()) == .widget {
      facts.widgetInstalled = await CourtesyFactsReader.widgetAdded()
    }
    while !Task.isCancelled {
      guard let s = session, let end = s.restDeadline, let start = s.lastLoggedAt else { return }
      let now = AppClock.now()
      memory = ledger.load()
      if memory.lastWorkout == workoutID.uuidString || end.timeIntervalSince(now) < RestTips.minimumLeft { return }
      if tip == nil {
        var moment = RestTipMoment()
        moment.resting = s.pausedAt == nil && now < end
        moment.onScreen = scenePhase == .active && sheet == nil && entrance == nil && finishing == nil
        moment.elapsed = now.timeIntervalSince(start)
        moment.remaining = end.timeIntervalSince(now)
        moment.coachBusy = coach.current != nil
        moment.speaking = coach.speaking
        moment.rest = s.entries.flatMap(\.rows).filter { $0.completedAt != nil || $0.isFailed }.count
        moment.firstWorkout = !finished
        moment.shieldDay = store.shieldStatus.isUp
        moment.gentleDay = store.lowSleep.choice(on: s.startedAt) == .trainLighter
        if let due = RestTips.due(moment, facts, memory, workout: workoutID.uuidString, now: now) {
          withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .snappy) {
            tip = RestTipShowing(tip: due, since: now)
          }
        }
      }
      try? await Task.sleep(for: .seconds(1))
    }
  }

  /// Counts the tip on screen as shown (once in a lifetime, this workout's one): after `RestTips.countAfter` on
  /// screen, or at once when the user taps it or its key.
  private func countTip(userActed: Bool) {
    guard let showing = tip, !showing.counted,
          RestTips.counts(upFor: AppClock.now().timeIntervalSince(showing.since), userActed: userActed) else { return }
    RestTipLedger.standard.update { $0.record(showing.tip, workout: workoutID.uuidString, at: showing.since) }
    tip?.counted = true
  }

  @ViewBuilder private func tipBalloon(_ showing: RestTipShowing, entry: TrainingEntryView) -> some View {
    let t = showing.tip
    RestTipBalloon(
      coach: profile?.coachID ?? "mack",
      text: WorkoutCopy.text(showing.done ? t.doneKey : t.textKey, locale),
      key: t.hasKey ? WorkoutCopy.text(t.keyKey, locale) : nil,
      done: showing.done,
      tapKey: { tipKey(t, entry: entry) },
      dismiss: {
        countTip(userActed: true)
        withAnimation(.easeOut(duration: 0.2)) { tip = nil }
      })
    .transition(RestTipBalloon.transition(reduceMotion: reduceMotion))
    .id(showing.id)
    .task(id: showing.id.uuidString + (showing.done ? "-done" : "")) {
      // Counted after 3 s on screen (a coach line that takes the balloon sooner cancels this: not counted). A keyless
      // tip goes after about 8 s, a keyed one stays for its rest; the confirming line after 2.5 s.
      let left = session?.restDeadline.map { $0.timeIntervalSince(AppClock.now()) } ?? 0
      let stay = showing.done ? RestTips.doneTime : t.hasKey ? left : min(RestTips.readTime, left)
      if !showing.counted {
        try? await Task.sleep(for: .seconds(max(0, min(stay, RestTips.countAfter))))
        if Task.isCancelled || tip?.id != showing.id { return }
        countTip(userActed: false)
      }
      let rest = stay - (showing.counted ? 0 : RestTips.countAfter)
      try? await Task.sleep(for: .seconds(max(0, rest)))
      if !Task.isCancelled, tip?.id == showing.id { withAnimation(.easeOut(duration: 0.25)) { tip = nil } }
    }
  }

  /// A tip's key acts in place and never leaves the workout.
  private func tipKey(_ t: RestTip, entry: TrainingEntryView) {
    countTip(userActed: true)
    switch t {
    case .awake:
      UserDefaults.standard.set(true, forKey: ScreenAwake.key)
      RestTipLedger.standard.update { $0.awakeRetired = true }
      withAnimation(.snappy) { tip?.done = true }
    case .swap:
      tip = nil
      showSwap(entry, missing: false)
    case .order:
      tip = nil
      sheet = .exercises
    case .talk:
      tip = nil
      sheet = .sound
    case .widget:
      tip = nil
      sheet = .tipWidget
    default:
      tip = nil
    }
  }

  private func model(_ session: TrainingSessionView, _ entry: TrainingEntryView) -> LoggerModel {
    let frozen = session.score?.contributions ?? []
    let ids = frozen.isEmpty ? cards.deck.cards.map { $0.card.id } : frozen.map { $0.equipped.card.id }
    let live = Set(
      frozen.filter { $0.results.contains { $0.status == .fired && $0.stacks > 0 } }.map { $0.equipped.card.id })
    var model = LoggerModel.make(
      session: session, entry: entry, catalogue: { store.catalogue[$0] }, unit: store.unit, plates: plates,
      deckIDs: ids, liveCards: live, sound: stamp.isEmpty ? nil : stamp, shakes: punch, locale: locale,
      pairGap: entry.superset == nil ? 0 : store.pairGap(entryID: entry.id))
    model.chillOvertime = profile?.tier == "chill"
    return model
  }

  // MARK: b34 supersets and drop sets

  /// "Add a drop?": one drop hangs under the exercise's last set; the rest ends, the drop is next with no rest.
  private func addDrop(_ rowID: UUID) {
    perform {
      try store.addDrop(rowID: rowID)
      rest.stop()
      tip = nil
      stamp = ""
    }
  }

  /// The open drop's chip: the number sheet with its suggested numbers ("LOG THE DROP", "↘ AFTER 100 × 8").
  private func editDrop(_ rowID: UUID) {
    guard let row = entry?.rows.first(where: { $0.id == rowID }), let drop = row.drops.first(where: { !$0.done }) else { return }
    var draft = LoggerDraft()
    draft.rowID = row.id
    draft.load = TrainingNumber.format(Mass.kilograms(drop.kg).value(in: store.unit), grouping: false)
    draft.reps = String(drop.reps)
    values = draft
    editField = .weight
    coach.send(.inputChanged(editing: true))
    sheet = .drop
  }

  /// The strip's tick: the open drop as suggested.
  private func logDrop(_ rowID: UUID) {
    guard let row = entry?.rows.first(where: { $0.id == rowID }), let drop = row.drops.first(where: { !$0.done }) else { return }
    logDrop(rowID, kg: drop.kg, reps: drop.reps)
  }

  private func logDrop(_ rowID: UUID, kg: Double, reps: Int) {
    perform {
      try store.logDrop(rowID: rowID, kg: kg, reps: reps)
      sheet = nil
      coach.send(.inputChanged(editing: false))
      effects.cue(.setLogged)
      punch += 1
      // The chain is over (the rest runs): BURN!; another drop follows with no rest: the everyday CLANG!.
      if let deadline = session?.restDeadline {
        stamp = "logger.sfx.burn"
        rest.start(workoutID: workoutID, deadline: AppClock.real(deadline), heavy: false)
      } else {
        stamp = "CLANG!"
      }
    }
  }

  /// The drop's number sheet title line: "AFTER 100 × 8".
  private func dropNote() -> String? {
    guard let row = entry?.rows.first(where: { $0.id == values.rowID }) else { return nil }
    let base = row.drops.last(where: \.done).map { ($0.kg, $0.reps) } ?? (row.kg, row.reps)
    return WorkoutCopy.text("logger.drop.after", locale, weight(base.0) + " × " + String(base.1))
  }

  private func sayStrip(_ text: String) {
    withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .snappy) { stripLine = LoggerStripLine(text: text) }
  }

  /// P3: a quick workout the builder paired (only for someone who linked a superset before): said once at its start.
  private func sayQuickPairs(_ s: TrainingSessionView) {
    guard s.entries.flatMap(\.rows).allSatisfy({ $0.completedAt == nil && !$0.isFailed }),
          let first = s.entries.first(where: { $0.superset?.member == 1 }),
          let second = s.entries.first(where: { $0.superset?.group == first.superset?.group && $0.superset?.member == 2 }),
          LoggerStripLine.once("quick-\(s.id)"), let minutes = store.quickMinutes() else { return }
    let a = WorkoutCopy.exercise(store.catalogue[first.exerciseID], locale)
    let b = WorkoutCopy.exercise(store.catalogue[second.exerciseID], locale)
    sayStrip(WorkoutCopy.text("coach.superset.quick", locale, String(minutes), a.prefix(1).uppercased() + a.dropFirst(), b))
  }

  /// S1r: a risky pair the user kept, at its first set (once a workout).
  private func sayHeavyPair() {
    guard let s = session, let badge = entry?.superset, badge.risky,
          !s.entries.filter({ $0.superset?.group == badge.group }).flatMap(\.rows)
            .contains(where: { !$0.isWarmup && ($0.completedAt != nil || $0.isFailed) }),
          LoggerStripLine.once("heavy-\(s.id)-\(badge.group)") else { return }
    sayStrip(WorkoutCopy.text("coach.superset.heavy", locale))
  }

  /// PL3c: planned drops start (the first one is next, no rest).
  private func sayPlannedDrops() {
    guard let next = session?.nextSet, next.plannedDrops > 0, next.drop == 0 else { return }
    sayStrip(WorkoutCopy.text("coach.drop.planned", locale))
  }

  /// M2o: the chip is up and the user has done a drop set before: now and then (at most once a week) the coach
  /// invites one. Never for someone who never did one.
  private func inviteDrop() {
    guard store.dropInviteDue() else { return }
    let tier = profile.map(\.tier).flatMap { ["chill", "drill", "savage"].contains($0) ? $0 : nil } ?? "drill"
    sayStrip(WorkoutCopy.text("coach.drop.invite." + tier, locale))
    try? store.noteDropInvite()
  }

  private func actions(_ entry: TrainingEntryView) -> LoggerActions {
    LoggerActions(
      exercises: { sheet = .exercises },
      finish: presentExit,
      detail: { navigation.showDetail(entry.exerciseID) },
      swap: { showSwap(entry, missing: false) },
      edit: { id, field in
        if let row = entry.rows.first(where: { $0.id == id }) { edit(row, field: field) }
      },
      tick: { id in
        guard let row = entry.rows.first(where: { $0.id == id }) else { return }
        values = LoggerDraft(row, unit: store.unit, locale: locale)
        log(row: row, failed: false, confirmed: false)
      },
      undo: undo,
      addSet: { perform { try store.addSet(entryID: entry.id) } },
      missed: {
        if let row = nextRow {
          values = LoggerDraft(row, unit: store.unit, locale: locale)
          values.reps = "0"
          editField = .reps
          sheet = .failed
        }
      },
      note: {
        note = entry.note
        sheet = .note
      },
      next: { next in
        switch next {
        case .exercise(let id, _):
          if let following = session?.entries.first(where: { $0.id == id }) { select(following) }
        case .cardio:
          perform {
            try store.endRest()
            rest.stop()
            coach.endPresentation()
            navigation.showCardio(workoutID)
          }
        }
      },
      lessRest: { adjust(-15) },
      moreRest: { adjust(15) },
      startNext: beginNext,
      unwell: {
        preview = try? store.finishPreview()
        sheet = .exit
      },
      pause: {
        perform {
          try LiveWorkout.pause(store: store, rest: rest)
        }
      },
      resume: {
        perform {
          try LiveWorkout.resume(store: store, rest: rest)
        }
      },
      logRemaining: { logRemaining(entry) },
      goTo: { id in if let target = session?.entries.first(where: { $0.id == id }) { select(target) } },
      moveOn: moveOn,
      split: { splitting = true },
      addDrop: addDrop,
      editDrop: editDrop,
      logDrop: logDrop)
  }

  /// Mock-up b21, the pinned slot at an exercise's end: what a tap on the clock does for a next set, for the next
  /// exercise (the rest ends, the exercise is selected, its first set starts now); the cardio finisher opens as its
  /// key always did.
  private func moveOn(_ next: LoggerModel.Next) {
    switch next {
    case .exercise(let id, _):
      stamp = ""
      perform {
        try store.beginExercise(id)
        rest.stop()
        coach.endPresentation()
        coach.send(.nextSetStarted)
      }
    case .cardio:
      perform {
        try store.endRest()
        rest.stop()
        coach.endPresentation()
        navigation.showCardio(workoutID)
      }
    }
  }

  /// TASK-027 "ALL SETS DONE": every planned set still open is logged as planned; no rest clock (the user is moving
  /// on); the undo of the last set takes the whole batch back. The clink and CLANG! answer it like a logged set.
  private func logRemaining(_ entry: TrainingEntryView) {
    perform {
      guard try store.logRemainingSets(entryID: entry.id) > 0 else { return }
      if rest.end != nil { rest.stop() }
      coach.endPresentation()
      effects.cue(.setLogged)
      punch += 1
      stamp = "CLANG!"
    }
  }

  private func weight(_ kg: Double) -> String {
    WorkoutCopy.number(Mass.kilograms(kg).value(in: store.unit), locale)
  }
  private func edit(_ row: TrainingSetView, field: LoggerEditField) {
    values = LoggerDraft(row, unit: store.unit, locale: locale)
    editField = field
    coach.send(.inputChanged(editing: true))
    sheet = .edit
  }
  private func select(_ entry: TrainingEntryView) {
    perform {
      try store.selectExercise(entry.id)
      sheet = nil
      stamp = ""
    }
  }
  private func showSwap(_ entry: TrainingEntryView, missing: Bool) {
    perform {
      choices = try store.swapChoices(entryID: entry.id, removingMachine: missing)
      removing = missing
      sheet = .swap
    }
  }
  private func swap(_ id: String, confirmed: Bool) {
    guard let entry else { return }
    perform {
      if try store.swap(entryID: entry.id, to: id, removingMachine: removing, confirmed: confirmed)
      {
        RestTipLedger.standard.noteUsed(.swap)
        sheet = nil
        stamp = ""
        if let move = store.catalogue[id] {
          coach.send(.exerciseSwapped(CoachSession.exercise(move)))
        }
      } else {
        replacement = id
        sheet = .confirmSwap
      }
    }
  }
  private func adjust(_ amount: Int) {
    if amount > 0 { RestTipLedger.standard.noteUsed(.more) }
    perform {
      try store.adjustRest(seconds: amount)
      if let deadline = session?.restDeadline { rest.adopt(deadline: AppClock.real(deadline)) }
    }
  }
  private func heavyExtension() {
    guard rest.heavy && !rest.usedExtension else { return }
    guard let oldDeadline = session?.restDeadline else { return }
    let overdue = max(0, Int(ceil(AppClock.now().timeIntervalSince(oldDeadline))))
    perform {
      try store.adjustRest(seconds: overdue + 60)
      rest.extendHeavy()
      if let deadline = session?.restDeadline { rest.adopt(deadline: AppClock.real(deadline)) }
      coach.endPresentation()
    }
  }
  private func beginNext() {
    // Mock-up b21: "start the next set" from the overtime interrupt or banner at an exercise's end moves on to the
    // next exercise, as the pinned clock's tap does there.
    if let s = session, let entry, ExerciseOrder.finished(entry),
       let following = ExerciseOrder.following(s.entries, after: entry.id) {
      return moveOn(.exercise(following.id, ""))
    }
    stamp = ""
    perform {
      try store.endRest()
      rest.stop()
      coach.endPresentation()
      coach.send(.nextSetStarted)
    }
  }
  /// Takes back the most recently logged set: the row is open again with its numbers, the rest ends (docs/06 §5.4).
  private func undo(_ id: UUID) {
    guard session?.undoableSetID == id else { return }
    perform {
      guard try store.undoLastSet() != nil else { return }
      rest.stop()
      coach.send(.setUndone)
      stamp = ""
    }
  }
  private func presentExit() {
    preview = try? store.finishPreview()
    if let s = session, completedFraction < 1 {
      // The director speaks the abandon line only below 60 % with something to lose. Under the one-pack rule that
      // is the pack progress the 60 % lock is measured on, and the packs ending now would void: none once the pack
      // is locked in, otherwise every pack the session has banked (the workout pack, a record or deck pack).
      coach.send(.abandonAttempt(completion: s.progress, unlockedPacks: s.lockedPacks ? 0 : s.milestones.count))
    }
    sheet = .exit
  }
  /// FINISH confirmed (TASK-025): the finish sound and haptic, the sheet goes, the panel closes over the logger and
  /// the result opens under it (`ComicWipeReveal`, about 0.13 s; Reduce Motion: a short black fade).
  private func finish(_ kind: TrainingExit) {
    guard finishing == nil else { return }
    effects.cue(.workoutFinished)
    sheet = nil
    finishing = kind
  }

  private func completeFinish() {
    guard let kind = finishing else { return }
    do {
      let id = try store.finish(kind)
      rest.stop()
      coach.endPresentation()
      ResultEntrance.prepare(id)
      navigation.finish(workoutID: id)
    } catch {
      finishing = nil
      problem = true
    }
  }
  private func perform(_ action: () throws -> Void) {
    do { try action() } catch { problem = true }
  }
  private func log(row: TrainingSetView, failed: Bool, confirmed: Bool) {
    guard let before = entry, let liveRow = before.rows.first(where: { $0.id == row.id }),
      liveRow.completedAt == nil, !liveRow.isFailed,
      let numbers = values.numbers(unit: store.unit, locale: locale, bodyweight: before.bodyweight)
    else {
      return
    }
    perform {
      let response = try store.logSet(
        row.id, kg: numbers.kg, reps: numbers.reps, failed: failed, rpe: numbers.rpe,
        confirmTypo: confirmed, assist: before.bodyweight ? values.assist : nil)
      switch response {
      case .typo(let warnings):
        self.warnings = warnings
        warningWasFailure = failed
        coach.send(
          .weightEntryFlagged(
            high: warnings.contains { warning in
              switch warning {
              case .weight(_, _, let low), .repetitions(_, _, let low): !low
              }
            }))
        sheet = .typo
      case .saved:
        // A typo response leaves the real rest deadline untouched. Only a committed set supersedes it.
        if rest.end != nil { rest.stop() }
        sheet = nil
        coach.send(.inputChanged(editing: false))
        let logged = store.active?.entries.first { $0.id == before.id }?.rows.first {
          $0.id == row.id
        }
        let pr = logged?.isPR ?? false
        // TASK-021: the clink (or the PR's punch) first; a coach clip for this set waits for it.
        // DECISION: a PR plays pr_hit instead of set_log, never both; a missed (failed) set is logged too: the clink.
        // VOICE-003: set talk still sounding is never cut; the clink plays over it (instant tap feedback,
        // `SoundEffect.overCoach`); the PR's punch still waits its turn like the other big sounds.
        effects.cue(pr && !failed ? .personalRecord : .setLogged)
        if let move = store.catalogue[before.exerciseID] {
          var event = LoggedSet(
            exercise: CoachSession.exercise(move), kg: before.timed ? 0 : numbers.kg,
            reps: before.timed ? 0 : numbers.reps)
          event.rpe = numbers.rpe
          event.personalRecord = pr
          event.previousKg = before.previousKg
          event.targetReps = before.timed ? nil : before.targetReps
          let work = store.active?.entries.flatMap(\.rows).filter { !$0.isWarmup } ?? []
          event.plannedSets = work.count
          event.completedSets = work.filter { $0.completedAt != nil }.count
          if failed {
            coach.send(.setFailed)
          } else if row.isWarmup {
            let remaining =
              store.active?.entries.first { $0.id == before.id }?.rows
              .contains { $0.isWarmup && $0.completedAt == nil && !$0.isFailed } ?? false
            if !remaining { coach.send(.warmupCompleted) }
          } else {
            coach.send(.setLogged(event))
          }
        }
        if let deadline = session?.restDeadline {
          rest.start(
            workoutID: workoutID, deadline: AppClock.real(deadline),
            heavy: !row.isWarmup && ((numbers.rpe ?? 0) >= 8 || before.targetReps <= 5))
        }
        punch += 1
        stamp = failed ? "Missed" : pr ? "NEW PR!" : "CLANG!"
        // b34: the set moved the logger to the superset partner (or back after the round): the page flips; straight on
        // to the partner says SWITCH!.
        if let group = before.superset?.group, let now = store.active?.current, now.id != before.id,
           now.superset?.group == group {
          flips += 1
          if store.active?.restKind != "round" { stamp = "logger.sfx.switch" }
        }
        let token = punch
        if pr, stamp == "NEW PR!" {
          // The PR word lands big, then the panel settles back to the everyday CLANG! for the rest.
          Task {
            try? await Task.sleep(for: .milliseconds(1400))
            if token == punch { stamp = "CLANG!" }
          }
        }
      }
    }
  }

  @ViewBuilder private func sheetContent(_ selected: Sheet) -> some View {
    switch selected {
    case .drop:
      LoggerNumberSheet(
        draft: $values, selected: .weight, failed: false, unit: store.unit, timed: false,
        bodyweight: entry?.bodyweight == true, title: "logger.drop.title", note: dropNote(), cancel: { sheet = nil }
      ) {
        guard let id = values.rowID,
              let numbers = values.numbers(unit: store.unit, locale: locale, bodyweight: entry?.bodyweight == true) else { return }
        logDrop(id, kg: numbers.kg, reps: numbers.reps)
      }
    case .edit, .failed:
      LoggerNumberSheet(
        draft: $values, selected: editField, failed: selected == .failed,
        unit: store.unit, timed: entry?.timed == true, bodyweight: entry?.bodyweight == true, cancel: { sheet = nil }
      ) {
        guard let row = entry?.rows.first(where: { $0.id == values.rowID }) else { return }
        log(row: row, failed: selected == .failed, confirmed: false)
      }
    case .typo:
      pane("Check that number") {
        ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
          switch warning {
          case .weight(let typed, let reference, _):
            Text(
              verbatim: WorkoutCopy.text(
                "You entered %@ %@. Your previous best was %@ %@.", locale,
                weight(typed.kilograms), store.unit.rawValue, weight(reference.kilograms),
                store.unit.rawValue))
          case .repetitions(let typed, let reference, _):
            Text(
              verbatim: WorkoutCopy.text(
                "You entered %@ reps. Your previous best was %@.", locale,
                WorkoutCopy.number(typed, locale), WorkoutCopy.number(reference, locale)))
          }
        }
        BBPrimaryButton("Edit the number") { sheet = warningWasFailure ? .failed : .edit }
          .accessibilityIdentifier("logger.typo.edit")
        // TASK-031: logs the set: the clink is its sound.
        BBOutlinedButton("Yes, log it") {
          if let row = entry?.rows.first(where: { $0.id == values.rowID }) {
            log(row: row, failed: warningWasFailure, confirmed: true)
          }
        }.bbKeySound(.none).accessibilityIdentifier("logger.typo.keep")
      }.accessibilityElement(children: .contain).accessibilityIdentifier("logger.typo")
    case .swap:
      // Sheet view owned by the swap screen (LoggerSwapSheet.swift); behaviour unchanged.
      LoggerSwapSheet(
        lift: entry.map { WorkoutCopy.exercise(store.catalogue[$0.exerciseID], locale) } ?? "",
        choices: choices.map { .init(id: $0.id, name: LoggerSwapSheet.display(WorkoutCopy.exercise($0, locale))) },
        canRemoveMachine: entry.map { store.removableMachine(entryID: $0.id) != nil } ?? false,
        removing: removing,
        pick: { swap($0, confirmed: false) },
        missing: { if let entry { showSwap(entry, missing: true) } })
    case .confirmSwap:
      pane("Keep the logged sets?") {
        Text("Your logged sets stay here. The replacement will be added next.").font(BBFont.body)
        BBPrimaryButton("Add the replacement") {
          if let replacement { swap(replacement, confirmed: true) }
        }
        .accessibilityIdentifier("logger.swap.confirm")
      }
    case .note:
      pane("Pinned note") {
        TextField("Your note", text: $note, axis: .vertical).lineLimit(2...6)
          .font(BBFont.body).padding(12).background(BBColor.card).accessibilityIdentifier(
            "logger.note.value")
        BBPrimaryButton("Save note") {
          if let entry {
            perform {
              try store.setNote(note, entryID: entry.id)
              sheet = nil
            }
          }
        }.accessibilityIdentifier("logger.note.save")
      }.onAppear { coach.send(.inputChanged(editing: true)) }
    case .exercises:
      // Sheet view owned by the swap screen (LoggerSwapSheet.swift); behaviour unchanged.
      LoggerExerciseList(
        rows: (session?.entries ?? []).map { LoggerExerciseList.row($0, current: entry?.id, catalogue: store.catalogue, locale: locale) },
        select: { row in if let e = session?.entries.first(where: { $0.id.uuidString == row.id }) { select(e) } },
        reorder: { ids in perform { try store.reorderExercises(ids.compactMap(UUID.init(uuidString:))) } },
        close: { sheet = nil })
    case .sound:
      LoggerSoundSheet()
    case .tipWidget:
      RestTipWidgetHowTo(close: { sheet = nil })
    case .watchAsleep:
      WatchAsleepSheet(close: { sheet = nil }, notToday: { WatchNudge.muteToday(now: AppClock.now()); sheet = nil })
    case .exit:
      TrainingExitSheet(
        progress: completedFraction, locked: session?.lockedPacks ?? false,
        cards: session?.cardsGained ?? 0,
        packsAtStake: session.map { $0.lockedPacks ? 0 : $0.milestones.count } ?? 0, preview: preview,
        finish: {
          finish(completedFraction >= 1 ? .completed : .abandoned)
        }, unwell: { finish(.unwell) }, cancel: { sheet = nil })
    }
  }
  private func pane<Content: View>(_ title: String, @ViewBuilder content: () -> Content)
    -> some View
  {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        LoggerSheetHeader(title: title, cancel: { sheet = nil })
        content()
      }.padding(18)
    }
    .foregroundStyle(BBColor.text).background(BBColor.background)
    .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
  }
}

/// The logger's slam when the entrance opens onto it.
private struct SlamPose {
  var scale: Double = 1
  var angle: Double = 0
}
