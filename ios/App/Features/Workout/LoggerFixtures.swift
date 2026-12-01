// SPDX-License-Identifier: AGPL-3.0-only
// TASK-019: screen fixtures exist only in Debug and in the admin build (never in the normal Release app).
#if DEBUG || BARKBELL_ADMIN
import CardEngine
import DesignSystem
import OpenGymCore
import SwiftUI

/// Screen fixtures (reachable only from DEBUG builds: ShellRoot honours `-ui-fixture` under `#if DEBUG`) for the logger: the mockup's exact content (b1_training.html, screen 09) and the
/// states it implies, drawn by the real `LoggerSurface` with a frozen clock so the simulator can be compared
/// with the reference render. Launch with `-ui-fixture logger.<state>` (states: `LoggerFixture.State`).
///
/// SEAM: the session, deck, rest clock and plate stack here are fixture data, not the training store. Only the
/// exercise catalogue (names, muscles) and artwork come from the app.
struct LoggerFixture: View {
  enum State: String, CaseIterable {
    case rest, ready, over, done, pr, editor, coach
    /// Today's pack with one, two (locked in at 60 %) and three cards.
    case pack1, pack2, pack3
    /// The finish / abandon confirmation below 60 % (one card at stake) and from 60 % (two cards kept).
    case exit, exitLocked
    /// Set 2 just logged and resting: its check is the one that takes the set back ("Undo this set").
    case undo
    /// Finishing with planned sets open (docs/06 §5.4): nothing filled by time (5 / 8, two cards); two of them
    /// filled by time (4 logged, 2 by time → 6 / 8); ending now voids the pack (4 / 12, red).
    case finishOpen, finishFilled, finishVoid
    /// TASK-027, the workout clock (`b11_clock_states.png`): the last seconds of the rest, the zero flash, the set's
    /// own time (white), running late (yellow), late (red), the CHILL tier late (stays yellow), paused.
    case restLast, zero, lifting, runningLate, late, chillLate, paused
    /// TASK-030: nothing logged yet: the first set's white clock counting down, past zero ("+0:42", still white),
    /// and paused.
    case firstSet, firstSetOver, firstSetPaused
    /// TASK-036 (`b16_rest_tips.png`): a rest tip with no key (lock screen), the keep-screen-on tip with its key, and
    /// the line after that key.
    case tip, tipKey, tipDone
    /// Mock-up b21: a four-exercise workout with the squat first, second (the mock-up's 2 / 4) and last; the corner
    /// control on the picture.
    case stepsFirst, stepsMiddle, stepsLast
    /// Mock-up b21: the squat done and the hip thrust next — resting (the clock with NEXT UP over it), and after the
    /// rest (the NEXT UP key in the pinned slot).
    case nextRest, nextReady
    /// 2026-11-29: the three-state speaker key with the workout music in play, after each press, with the coach's line
    /// in the balloon: music off (the coach still talks), everything off, everything back on.
    case soundMusicOff, soundSilent, soundBack
  }
  /// The speaker key and the coach's line of a sound state.
  static func sound(key state: State) -> (SoundKey, SoundKey.Notice)? {
    switch state {
    case .soundMusicOff: (.musicOff, .musicOff)
    case .soundSilent: (.silent, .allOff)
    case .soundBack: (.everything, .allOn)
    default: nil
    }
  }
  /// The four-exercise workout of mock-up b21.
  static let fourExercises: Set<State> = [.stepsFirst, .stepsMiddle, .stepsLast]
  /// The fixture states with nothing logged yet.
  static let fresh: Set<State> = [.ready, .firstSet, .firstSetOver, .firstSetPaused]
  let state: State
  @Environment(TrainingStore.self) private var store
  @Environment(\.locale) private var locale
  @SwiftUI.State private var editing = false
  @SwiftUI.State private var exiting = false
  @SwiftUI.State private var draft = LoggerDraft()

  /// 9:58:00 on the mockup's clock; every time on the screen is measured from here.
  static let now = Date(timeIntervalSinceReferenceDate: 786_000_000)

  var body: some View {
    let exerciseID = Self.exerciseOverride ?? "3593"
    // b29 (S3, S3b): a body-weight override (0652 pull-up, 1222 assisted chin-up) logs BW, BW+10, BW−20.
    let movement = store.catalogue[exerciseID]?.movement
    let (session, entry) = Self.session(
      state, exerciseID: exerciseID, bodyweight: BodyweightLift.applies(to: movement),
      assisted: BodyweightLift.assistsByDefault(movement))
    var model = LoggerModel.make(
      session: session, entry: entry, catalogue: { store.catalogue[$0] }, unit: .lb,
      plates: Self.plates(for: entry), deckIDs: ["2", "1", "3"], liveCards: Self.fresh.contains(state) ? [] : ["2", "1"],
      sound: Self.sound(state), shakes: 0, locale: locale)
    // `logger.over` is the CHILL overtime phone (`b6_week_chill.html`): banner plus the yellow rest bar.
    model.chillOvertime = state == .over || state == .chillLate
    model.showsFlash = state == .zero
    let surface = LoggerSurface(model: model, actions: LoggerActions(edit: { _, _ in editing = true })) {
        let spanish = locale.language.languageCode?.identifier == "es"
        if state == .coach {
          LoggerCoachBubble(coach: "mack", text: spanish ? Self.coachLineES : Self.coachLine)
        }
        if let (_, said) = Self.sound(key: state) {
          LoggerCoachBubble(coach: "mack", text: WorkoutCopy.text(said.copyKey, locale))
        }
        if let tip = Self.tip(state) {
          RestTipBalloon(
            coach: "mack", text: WorkoutCopy.text(state == .tipDone ? tip.doneKey : tip.textKey, locale),
            key: tip.hasKey ? WorkoutCopy.text(tip.keyKey, locale) : nil, done: state == .tipDone)
        }
      }
      .overlay(alignment: .top) {
        if state == .over {
          // CHILL overtime: the `.chillbar` over the header (DRILL / SAVAGE take the full page).
          let spanish = locale.language.languageCode?.identifier == "es"
          LoggerChillBannerFace(
            coach: "mack",
            line: spanish ? "El descanso terminó hace un minuto. La barra sigue ahí cuando tú quieras."
              : "Rest ended a minute ago. Bar's still there when you are.", nextSet: {})
        }
      }
    return Group {
      if let device = Self.deviceOverride {
        // Another phone's logical size and safe-area top, drawn on this simulator and scaled to fit,
        // for small / large layout checks without booting a second simulator.
        GeometryReader { screen in
          let scale = min(screen.size.width / device.width, screen.size.height / device.height)
          ZStack(alignment: .top) {
            BBColor.background
            surface.padding(.top, device.top)
          }
          .frame(width: device.width, height: device.height).clipped()
          .scaleEffect(scale, anchor: .topLeading)
        }
        .ignoresSafeArea()
      } else {
        ZStack {
          BBColor.background.ignoresSafeArea()
          surface
        }
      }
    }
    // `-logger-watch-asleep` (b26b): the paper that says the watch has not joined, over this state.
    .loggerPaperSheet(isPresented: ProcessInfo.processInfo.arguments.contains("-logger-watch-asleep"), onDismiss: {}) {
      WatchAsleepSheet(presence: .fixture(ProcessInfo.processInfo.arguments.contains("-logger-watch-joined") ? .following : .installed),
                       close: {}, notToday: {})
    }
    .environment(\.loggerClock, .frozen(Self.now))
    .environment(\.loggerSoundKeyFixture, Self.sound(key: state)?.0)
    .accessibilityIdentifier("fixture.logger." + state.rawValue)
    .sheet(isPresented: $editing) {
      LoggerNumberSheet(
        draft: $draft, selected: .weight, failed: false, unit: .lb, timed: false, bodyweight: entry.bodyweight,
        cancel: { editing = false }, save: { editing = false })
    }
    .sheet(isPresented: $exiting) {
      TrainingExitSheet(
        progress: session.progress, locked: session.lockedPacks, cards: session.cardsGained,
        packsAtStake: session.lockedPacks ? 0 : session.milestones.count, preview: Self.preview(state),
        finish: {}, unwell: {}, cancel: { exiting = false })
    }
    .onAppear {
      if state == .editor, let row = entry.rows.first(where: { $0.completedAt == nil }) {
        draft = LoggerDraft(row, unit: .lb, locale: locale)
        editing = true
      }
      if [.exit, .exitLocked, .finishOpen, .finishFilled, .finishVoid].contains(state) { exiting = true }
    }
  }

  /// The tip a tip state draws; `-ui-fixture-tip <id>` draws another one (copy checks at small widths).
  static func tip(_ state: State) -> RestTip? {
    let args = ProcessInfo.processInfo.arguments
    if [.tip, .tipKey].contains(state), let i = args.firstIndex(of: "-ui-fixture-tip"), args.indices.contains(i + 1),
       let chosen = RestTip(rawValue: args[i + 1]) { return chosen }
    switch state {
    case .tip: return .lock
    case .tipKey, .tipDone: return .awake
    default: return nil
    }
  }

  /// Sample banter for the compact-line fixture (fixture data, not shipped copy).
  static let coachLine = "Phone down. Bar's waiting."
  static let coachLineES = "Suelta el celular. La barra espera."

  static func sound(_ state: State) -> String? {
    switch state {
    case .rest, .over, .done, .coach, .editor, .pack1, .pack2, .pack3, .exit, .exitLocked, .undo, .finishOpen,
      .finishFilled, .finishVoid, .tip, .tipKey, .tipDone, .stepsFirst, .stepsMiddle, .stepsLast, .nextRest,
      .nextReady, .soundMusicOff, .soundSilent, .soundBack: return "CLANG!"
    case .pr: return "NEW PR!"
    case .ready, .restLast, .zero, .lifting, .runningLate, .late, .chillLate, .paused, .firstSet, .firstSetOver,
      .firstSetPaused: return nil
    }
  }

  private static func lb(_ pounds: Double) -> Double { Mass(pounds, unit: .lb).kilograms }

  /// What ending now counts as in the finish states (fixture data; the live sheet asks `finishPreview()`).
  static func preview(_ state: State) -> FinishPreview? {
    switch state {
    case .finishOpen:
      FinishPreview(planned: 8, logged: 5, filled: 0, counted: 5, completionFraction: 0.63, cards: 2, voidPack: false, valid: true)
    case .finishFilled:
      FinishPreview(planned: 8, logged: 4, filled: 2, counted: 6, completionFraction: 0.75, cards: 2, voidPack: false, valid: true)
    case .finishVoid:
      FinishPreview(planned: 12, logged: 4, filled: 0, counted: 4, completionFraction: 0.33, cards: 0, voidPack: true, valid: false)
    default: nil
    }
  }

  /// The mockup's squat: WARM 135×8 and set 1 205×8 (a PR) logged, set 2 up next, set 3 to go.
  /// `-ui-fixture-device 390x844x47` lays the screen out at another phone's size (points) and safe-area top.
  static var deviceOverride: (width: CGFloat, height: CGFloat, top: CGFloat)? {
    let args = ProcessInfo.processInfo.arguments
    guard let i = args.firstIndex(of: "-ui-fixture-device"), args.indices.contains(i + 1) else { return nil }
    let parts = args[i + 1].split(separator: "x").compactMap { Double($0) }
    guard parts.count == 3 else { return nil }
    return (parts[0], parts[1], parts[2])
  }

  /// `-ui-fixture-exercise <openGym id>` swaps the squat for another exercise (robustness: long names).
  static var exerciseOverride: String? {
    let args = ProcessInfo.processInfo.arguments
    guard let i = args.firstIndex(of: "-ui-fixture-exercise"), args.indices.contains(i + 1) else { return nil }
    return args[i + 1]
  }

  /// The time the fixture's next set should take (the mock-up's flash shows it: 1:34).
  static let setSeconds = 94

  static func session(_ state: State, exerciseID: String = "3593", bodyweight: Bool = false, assisted: Bool = false)
    -> (TrainingSessionView, TrainingEntryView)
  {
    let id = { (n: Int) in UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
    let logged = now.addingTimeInterval(-60)
    func row(_ n: Int, _ pounds: Double, warm: Bool = false, done: Bool, pr: Bool = false,
             last: (Double, Int)? = nil) -> TrainingSetView {
      var view = TrainingSetView(
        id: id(n), kg: lb(pounds), reps: 8, isWarmup: warm, isFailed: false,
        completedAt: done ? logged : nil, isPR: pr, previousKg: last.map { lb($0.0) }, previousReps: last?.1)
      view.assist = assisted; view.previousAssist = assisted
      return view
    }
    let doneCount: Int
    switch state {
    case .ready, .firstSet, .firstSetOver, .firstSetPaused: doneCount = 0
    case .done, .pack2, .pack3, .exitLocked, .nextRest, .nextReady: doneCount = 4
    case .pr, .undo: doneCount = 3
    default: doneCount = 2
    }
    // b29: the pull-up of mock-up S3 (BW, then BW+10 after BW+5 last time) and the assisted chin-up of S3b.
    let loads: [Double] = !bodyweight ? [135, 205, 205, 205] : assisted ? [0, 20, 20, 15] : [0, 10, 10, 10]
    let lasts: [(Double, Int)?] = !bodyweight ? [(135, 8), nil, (195, 8), (195, 7)]
      : assisted ? [(0, 8), (25, 8), (25, 8), (20, 7)] : [(0, 8), nil, (5, 8), (5, 7)]
    let rows = [
      row(1, loads[0], warm: true, done: doneCount > 0, last: lasts[0]),
      row(2, loads[1], done: doneCount > 1, pr: true, last: lasts[1]),
      row(3, loads[2], done: doneCount > 2, pr: state == .pr || state == .done, last: lasts[2]),
      row(4, loads[3], done: doneCount > 3, last: lasts[3]),
    ]
    var squat = TrainingEntryView(
      id: id(100), exerciseID: exerciseID, note: fresh.contains(state) ? "" : "Rack: hole 14", rows: rows,
      targetKg: lb(loads[1]), targetReps: 8, previousKg: lb(bodyweight ? (assisted ? 25 : 5) : 195), previousReps: 8, timed: false)
    squat.bodyweight = bodyweight
    squat.assistsByDefault = assisted
    let thrust = TrainingEntryView(
      id: id(200), exerciseID: "1060", note: "",
      rows: (0..<4).map { TrainingSetView(id: id(201 + $0), kg: lb(185), reps: 10, isWarmup: false, isFailed: false,
                                           completedAt: nil, isPR: false, previousKg: nil, previousReps: nil) },
      targetKg: lb(185), targetReps: 10, previousKg: nil, previousReps: nil, timed: false)
    // Mock-up b21's other two: the leg press already done, the split squat to come.
    let press = TrainingEntryView(
      id: id(300), exerciseID: "0739", note: "",
      rows: (0..<3).map { TrainingSetView(id: id(301 + $0), kg: lb(270), reps: 10, isWarmup: false, isFailed: false,
                                           completedAt: logged.addingTimeInterval(-600), isPR: false, previousKg: nil,
                                           previousReps: nil) },
      targetKg: lb(270), targetReps: 10, previousKg: nil, previousReps: nil, timed: false)
    let split = TrainingEntryView(
      id: id(400), exerciseID: "2960", note: "",
      rows: (0..<3).map { TrainingSetView(id: id(401 + $0), kg: lb(30), reps: 10, isWarmup: false, isFailed: false,
                                           completedAt: nil, isPR: false, previousKg: nil, previousReps: nil) },
      targetKg: lb(30), targetReps: 10, previousKg: nil, previousReps: nil, timed: false)
    let entries: [TrainingEntryView] =
      switch state {
      case .stepsFirst: [squat, press, thrust, split]
      case .stepsMiddle: [press, squat, thrust, split]
      case .stepsLast: [press, thrust, split, squat]
      default: [squat, thrust]
      }
    let rest: Date? =
      switch state {
      case .ready, .firstSet, .firstSetOver, .firstSetPaused: nil
      case .over: now.addingTimeInterval(-12)
      case .nextReady: now.addingTimeInterval(-30)
      case .done, .pr, .pack2, .pack3, .exitLocked, .undo: now.addingTimeInterval(118)
      case .restLast: now.addingTimeInterval(3)
      case .zero: now
      case .lifting: now.addingTimeInterval(-42)
      case .runningLate: now.addingTimeInterval(-Double(setSeconds) - 48)
      case .late, .chillLate: now.addingTimeInterval(-Double(setSeconds) - 138)
      default: now.addingTimeInterval(47)
      }
    // Pack progress and today's cards (one at 20 %, two and locked at 60 %, three at 80 %).
    let (progress, cards): (Double, Int) =
      switch state {
      case .ready, .firstSet, .firstSetOver, .firstSetPaused: (0, 0)
      case .rest, .over, .coach, .editor, .restLast, .zero, .lifting, .runningLate, .late, .chillLate, .paused, .tip, .tipKey,
        .tipDone, .stepsFirst, .stepsMiddle, .stepsLast, .soundMusicOff, .soundSilent, .soundBack: (0.14, 0)
      case .pr: (0.22, 0)
      case .done, .pack1, .undo, .nextRest, .nextReady: (0.31, 1)
      case .exit, .finishVoid: (0.42, 1)
      case .finishOpen, .finishFilled: (0.63, 2)
      case .pack2, .exitLocked: (0.64, 2)
      case .pack3: (1, 3)
      }
    let started: TimeInterval =
      switch state {
      case .ready: -95
      case .firstSet, .firstSetPaused: -42
      case .firstSetOver: -Double(setSeconds) - 42
      default: -(14 * 60 + 26)
      }
    let session = TrainingSessionView(
      id: id(1000), name: "Leg day", startedAt: now.addingTimeInterval(started),
      entries: entries, current: squat, restDeadline: rest, lastLoggedAt: logged, forgottenDeadline: nil,
      progress: progress, lockedPacks: cards >= 2,
      milestones: cards > 0 ? [.workout] : [], deckLocked: true, cardioMinutes: 10, suggestedCardio: "inclineWalk",
      cardioStartedAt: nil, cardioDone: false, cardioElapsedSeconds: 0, cardioPaused: false, score: nil,
      cardioSpeedKPH: nil, cardioIncline: nil, cardioResistance: nil, cardioGoalSeconds: 600,
      cardsGained: cards, cardioContinuesPrevious: false,
      undoableSetID: doneCount > 0 ? rows[doneCount - 1].id : nil,
      pausedAt: state == .paused || state == .firstSetPaused ? now.addingTimeInterval(-30) : nil,
      nextSet: doneCount < rows.count
        ? TrainingNextSet(entryID: squat.id, rowID: rows[doneCount].id, index: doneCount == 0 ? 1 : doneCount, total: doneCount == 0 ? 1 : 3, warmup: doneCount == 0,
                          seconds: setSeconds) : nil,
      firstSetFrom: [.firstSet, .firstSetOver, .firstSetPaused].contains(state) ? now.addingTimeInterval(started) : nil)
    return (session, squat)
  }

  /// A standard pound rack on a 45 lb bar (fixture seam; the live screen asks the training store).
  static func plates(for entry: TrainingEntryView) -> PlateCalculator.Row? {
    let next = entry.rows.first { $0.completedAt == nil }?.kg ?? entry.targetKg
    var rack: [String: JSONValue] = [:]
    for size in ["45", "35", "25", "10", "5", "2.5"] { rack[size] = .number(6) }
    return PlateCalculator(PlateInventory(.lb, lists: ["lb": rack]))
      .row(kind: .pairs, total: .kilograms(next), base: Mass(45, unit: .lb))
  }
}
#endif
