// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import CoachDirector
import DesignSystem
import OpenGymCore
import SwiftData
import SwiftUI

struct CardioWorkbenchView: View {
  let workoutID: UUID
  @Environment(TrainingStore.self) private var store
  @Environment(CardStore.self) private var cards
  @Environment(CoachSession.self) private var coach
  @Environment(TrainingNavigation.self) private var navigation
  @Environment(RestSession.self) private var rest
  @Environment(\.locale) private var locale
  @SoundFX private var effects
  @Query private var profiles: [UserProfile]
  @State private var kind = "inclineWalk"
  @State private var minutes = 10
  @State private var speedKPH = 4.828032
  @State private var incline = 8.0
  @State private var resistance = 4
  @State private var machines = false
  @State private var exitChoice = false
  /// What ending now would count as (`TrainingStore.finishPreview()`), read when the finish sheet opens.
  @State private var preview: FinishPreview?
  @State private var problem = false
  @State private var ready = false
  @SceneStorage("training.cardio.emom.splits") private var savedSplits = Data()
  private struct Splits: Codable {
    let workout: UUID
    var seconds: [Int]
  }
  private var splitTimes: [Int] {
    guard let value = try? JSONDecoder().decode(Splits.self, from: savedSplits),
      value.workout == workoutID
    else { return [] }
    return value.seconds
  }
  private var session: TrainingSessionView? {
    store.active.flatMap { $0.id == workoutID ? $0 : nil }
  }
  private var timed: Bool { ["tabata", "emom"].contains(kind) }
  private var began: Bool { session?.cardioStartedAt != nil || session?.cardioPaused == true }
  private var imperial: Bool { profiles.first?.weightUnit == "lb" }
  private var isResistance: Bool { ["bike", "rower", "stairs", "elliptical"].contains(kind) }
  private let options = [
    "inclineWalk", "bike", "rower", "stairs", "outdoorWalk", "jumpRope", "tabata", "emom",
  ]

  static func name(_ key: String) -> String {
    switch key {
    case "inclineWalk": "Incline walk"
    case "bike": "Bike"
    case "rower": "Rowing machine"
    case "stairs": "Stair climber"
    case "outdoorWalk": "Outdoor walk"
    case "jumpRope": "Jump rope"
    case "tabata": "Tabata"
    case "emom": "EMOM"
    case "elliptical": "Elliptical"
    default: "Cardio"
    }
  }
  static func artID(_ key: String) -> String? {
    switch key {
    case "inclineWalk": "3666"
    case "bike": "3893"
    case "rower": "1161"
    case "stairs": "2311"
    case "elliptical": "2192"
    case "jumpRope": "2612"
    case "tabata": "0630"
    case "emom": "3556"
    default: nil
    }
  }
  private func copy(_ key: String, _ args: CVarArg...) -> String {
    args.isEmpty ? WorkoutCopy.text(key, locale) : String(format: WorkoutCopy.text(key, locale), locale: locale, arguments: args)
  }

  var body: some View {
    ZStack {
      BBColor.background.ignoresSafeArea()
      if let session {
        LoggerTick { now in
          CardioSurface(model: model(session, now: now), actions: actions) {
            if !machines && !exitChoice { CardioWhisper() }
          }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("cardio.screen")
      }
    }
    .workoutInterrupt(
      enabled: !machines && !exitChoice && session != nil,
      safeArtFraction: WorkoutArtProtection.fraction(Self.artID(kind)),
      nextSet: { coach.endPresentation() },
      extraRest: {}
    )
    .foregroundStyle(BBColor.text)
    // 2026-11-29: the workout music plays while the workbench (or the logger) is up.
    .workoutMusicScreen("cardio")
    .task {
      guard !ready, let s = session else { return }
      kind = s.suggestedCardio
      let defaultMinutes = s.cardioMinutes > 0 ? s.cardioMinutes : 10
      minutes =
        s.cardioGoalSeconds > 60 || s.cardioSpeedKPH != nil || s.cardioResistance != nil
          || s.cardioStartedAt != nil || s.cardioPaused
        ? max(1, (s.cardioGoalSeconds - (kind == "emom" ? 10 : 0)) / 60) : defaultMinutes
      if let speed = s.cardioSpeedKPH { speedKPH = speed }
      if let grade = s.cardioIncline { incline = grade }
      if let level = s.cardioResistance { resistance = level }
      ready = true
      announce()
    }
    .onChange(of: dialsToSave) { _, _ in
      guard ready else { return }
      do { try saveDials() } catch { problem = true }
    }
    .loggerPaperSheet(isPresented: machines, onDismiss: { machines = false }) {
      CardioMachineSheet(options: options, current: kind, name: { copy(Self.name($0)) }) { option in
        choose(option)
        machines = false
      }
    }
    .sheet(isPresented: $exitChoice) {
      TrainingExitSheet(
        progress: session?.score?.workout.completionFraction ?? 0,
        locked: session?.lockedPacks ?? false, cards: session?.cardsGained ?? 0,
        packsAtStake: session.map { $0.lockedPacks ? 0 : $0.milestones.count } ?? 0, preview: preview,
        finish: { finish(.completed) },
        unwell: { finish(.unwell) }, cancel: { exitChoice = false })
    }
    .alert("Couldn't update the workout.", isPresented: $problem) { Button("Close") {} }
  }

  private var actions: CardioActions {
    CardioActions(
      close: navigation.close,
      finish: openExit,
      mode: { mode in
        choose(
          mode == .incline ? "inclineWalk" : mode == .resistance ? (isResistance ? kind : "bike") : mode.rawValue)
      },
      machine: { machines = true },
      cta: {
        guard began || session?.cardioDone == true else { toggle(); return }
        // Strength sets still open: the same confirmation as FINISH says what ending now counts as.
        // TASK-031: which of the two this key does is known only now (the preview reads the store), so the key itself
        // is `.none` once cardio has begun and the click is cued here: the big key's when it only opens the
        // confirmation; finishing for real rings the finish bell instead (`finish`).
        if let p = try? store.finishPreview(), p.logged < p.planned {
          effects.cue(.stepForward)
          preview = p; exitChoice = true
        } else { finish(.completed) }
      },
      unwell: openExit)
  }

  private func openExit() {
    preview = try? store.finishPreview()
    exitChoice = true
  }

  // MARK: - Model

  private func model(_ s: TrainingSessionView, now: Date) -> CardioModel {
    let seconds = elapsed(s, now)
    let circuit = timed ? interval(at: seconds) : nil
    let goal = timed ? (kind == "tabata" ? 240 : minutes * 60 + 10) : minutes * 60
    let left =
      circuit.flatMap { CircuitClock.left($0, now: Double(seconds) * 1000) }.map(Int.init)
      ?? max(0, goal - seconds)
    let logged = s.entries.flatMap(\.rows).filter { $0.completedAt != nil && !$0.isFailed }
    let moved = logged.reduce(0) { $0 + $1.kg * Double($1.reps) + $1.drops.filter(\.done).reduce(0) { $0 + $1.kg * Double($1.reps) } }
    let summary = copy(
      logged.count == 1 ? "%@ set done · %@ %@ moved" : "%@ sets done · %@ %@ moved",
      String(logged.count), WorkoutCopy.number(Mass.kilograms(moved).value(in: store.unit), locale),
      store.unit.rawValue)
    let running = began && !s.cardioPaused
    return CardioModel(
      startedAt: s.startedAt, summary: summary, mode: mode, began: began,
      title: copy(Self.name(kind)), artID: Self.artID(kind),
      presets: presets, tiles: tiles(seconds: seconds, goal: goal, left: left, circuit: circuit, running: running),
      firing: charging(s, seconds: seconds).map(firing),
      cta: began || s.cardioDone
        ? copy(["inclineWalk", "stairs"].contains(kind) ? "Done climbing" : "Done with cardio") : copy("Start timer"),
      ctaStarts: !(began || s.cardioDone))
  }

  private var mode: CardioModel.Mode {
    timed ? (kind == "tabata" ? .tabata : .emom) : isResistance ? .resistance : .incline
  }

  private var presets: [CardioModel.Preset] {
    if kind == "inclineWalk" {
      let classic = incline == 12 && minutes == 30
      let climb = incline == 15 && !classic
      return [
        .init(id: "1233", label: "12-3-30", on: classic) {
          incline = 12
          speedKPH = 4.828032
          minutes = 30
        },
        .init(id: "climb", label: copy("15% climb"), on: climb) { incline = 15 },
        .init(id: "custom", label: copy("Custom"), on: !classic && !climb, action: nil),
      ]
    }
    if timed {
      return [
        .init(
          id: kind,
          label: copy(kind == "tabata" ? "8 rounds · 20s on / 10s off" : "Every minute on the minute"), on: true,
          action: nil)
      ]
    }
    return []
  }

  private func tiles(seconds: Int, goal: Int, left: Int, circuit: JSONValue?, running: Bool) -> [CardioModel.Tile] {
    var tiles: [CardioModel.Tile] = []
    // TIME: the target before the start (with its own −/+), then the running clock, which is also the pause key.
    if began {
      let paused = session?.cardioPaused == true
      tiles.append(
        .init(
          id: "time", label: copy(paused ? "Paused" : "Time"), value: WorkoutCopy.clock(Double(seconds)), tone: .lime,
          footer: .bar(progress: Double(seconds) / Double(max(goal, 1)), caption: copy("%@ left", WorkoutCopy.clock(Double(left)))),
          tap: (id: "cardio.startPause", label: copy(paused ? "Resume timer" : "Pause timer"), action: toggle)))
    } else if timed {
      tiles.append(
        .init(
          id: "time", label: copy("Time"), value: WorkoutCopy.clock(Double(goal)), tone: .lime,
          footer: .bar(progress: 0, caption: copy("%@ left", WorkoutCopy.clock(Double(left))))))
    } else {
      tiles.append(
        .init(
          id: "time", label: copy("Time"), value: WorkoutCopy.clock(Double(goal)), tone: .lime,
          footer: .steps(
            .init(
              id: "minutes", label: copy("Time"), disabled: false,
              less: { minutes = max(1, minutes - 1) }, more: { minutes = min(180, minutes + 1) }))))
    }
    if timed {
      let rounds = kind == "tabata" ? 8 : minutes
      tiles.append(
        .init(
          id: "rounds", label: copy("Rounds"), value: TrainingNumber.count(rounds), tone: .plain,
          footer: .steps(
            .init(
              id: "rounds", label: copy("Rounds"), disabled: began || kind == "tabata",
              less: { minutes = max(1, minutes - 1) }, more: { minutes = min(60, minutes + 1) }))))
      tiles.append(phaseTile(circuit, seconds: seconds, rounds: rounds, running: running))
      return tiles
    }
    if kind != "jumpRope" {
      let speed = imperial ? speedKPH / 1.609344 : speedKPH
      let label = copy(imperial ? "MPH" : "KM/H")
      tiles.append(
        .init(
          id: "speed", label: label, value: WorkoutCopy.number((speed * 10).rounded() / 10, locale), tone: .plain,
          footer: .steps(
            .init(
              id: "speed", label: label, disabled: false,
              less: { speedKPH = max(0, speedKPH - (imperial ? 0.1609344 : 0.1)) },
              more: { speedKPH = min(99, speedKPH + (imperial ? 0.1609344 : 0.1)) }))))
    }
    if isResistance {
      tiles.append(
        .init(
          id: "resistance", label: copy("Level"), value: TrainingNumber.count(resistance), tone: .yellow,
          footer: .steps(
            .init(
              id: "resistance", label: copy("Level"), disabled: false,
              less: { resistance = max(1, resistance - 1) }, more: { resistance = min(100, resistance + 1) }))))
    } else if kind == "inclineWalk" {
      tiles.append(
        .init(
          id: "incline", label: copy("Incline"), value: WorkoutCopy.number(incline, locale), unit: "%", tone: .yellow,
          footer: .steps(
            .init(
              id: "incline", label: copy("Incline"), disabled: false,
              less: { incline = max(0, incline - 1) }, more: { incline = min(30, incline + 1) }))))
    }
    return tiles
  }

  /// The interval's third tile: the phase on top (`cardio.phase`), the round in big type, and during an EMOM work
  /// minute the "finished this minute" key.
  private func phaseTile(_ circuit: JSONValue?, seconds: Int, rounds: Int, running: Bool) -> CardioModel.Tile {
    let phase: String = {
      guard let circuit else { return "Get ready" }
      if case .string = circuit["ended"] { return "Finished" }
      if case .number = circuit["split"] { return "Rest" }
      switch CircuitClock.step(circuit)["k"] {
      case .string("prep"): return "Get ready"
      case .string("rest"): return "Rest"
      default: return "Work"
      }
    }()
    var round = 0
    if let circuit, phase != "Get ready", case .number(let r) = CircuitClock.step(circuit)["r"] { round = Int(r) + 1 }
    if phase == "Finished" { round = rounds }
    let footer: CardioModel.Footer =
      running && kind == "emom" && phase == "Work"
      ? .key(
        id: "cardio.emom.split", label: copy("Done").uppercased(with: locale), accessibility: copy("Finished this minute"),
        action: {
          let state = Splits(workout: workoutID, seconds: splitTimes + [seconds])
          if let data = try? JSONEncoder().encode(state) { savedSplits = data }
        })
      : .none
    return .init(
      id: "phase", label: copy(phase), labelID: "cardio.phase",
      value: TrainingNumber.count(round) + "/" + TrainingNumber.count(rounds), tone: .yellow, footer: footer)
  }

  private func firing(_ info: (CardEngine.Card, EffectResult)) -> CardioModel.Firing {
    let formatter = CardEffectFormatter(locale: locale)
    let effect = info.1.effect
    let minimum = effect.condition.minimum
    let observed = info.1.observed ?? 0
    let steep: Double? = {
      switch effect.condition.metric {
      case .cardioMinutes(let any), .continuousCardioMinutes(let any): return any.compactMap(\.minimumIncline).min()
      default: return nil
      }
    }()
    let detail =
      steep.map { copy("%@ min at %@%% or steeper", formatter.number(minimum), formatter.number($0)) }
      ?? copy("%@ min of cardio", formatter.number(minimum))
    let remaining = max(0, (minimum - observed) * 60)
    return CardioModel.Firing(
      title: copy("%@ is charging", rewardName(info.0.name, locale)), detail: detail,
      payoff: formatter.chip(for: effect),
      countdown: remaining > 0 ? copy("In %@", WorkoutCopy.clock(remaining)) : copy("Live"),
      art: Int(info.0.id).flatMap(CardArtwork.name(for:)))
  }

  // MARK: - Session logic (unchanged)

  private struct Dials: Equatable {
    let speed: Double?, grade: Double?, level: Int?, goal: Int
  }
  private var dialsToSave: Dials {
    Dials(
      speed: timed || kind == "jumpRope" ? nil : speedKPH,
      grade: kind == "inclineWalk" ? incline : nil,
      level: isResistance ? resistance : nil,
      goal: timed ? (kind == "tabata" ? 240 : minutes * 60 + 10) : minutes * 60)
  }
  private func saveDials() throws {
    let d = dialsToSave
    try store.setCardioDials(
      speedKPH: d.speed, incline: d.grade, resistance: d.level, goalSeconds: d.goal)
  }

  private func elapsed(_ s: TrainingSessionView, _ now: Date) -> Int {
    s.cardioElapsedSeconds + Int(max(0, s.cardioStartedAt.map { now.timeIntervalSince($0) } ?? 0))
  }
  // The same deterministic engine timeline is reconstructed from committed active seconds after suspending or pausing.
  private func interval(at seconds: Int) -> JSONValue {
    let config: JSONValue =
      kind == "tabata"
      ? ["mode": "intervals", "rounds": 8, "work": 20, "rest": 10, "gap": 0, "roundRest": 0]
      : ["mode": "emom", "every": 60, "count": .number(Double(minutes))]
    var run = CircuitClock.start(
      cleanConfig: config, stations: [["mode": "time"]], indices: [0], now: 0)
    if kind == "emom" {
      for split in splitTimes where split <= seconds {
        run = CircuitClock.advance(run, action: .done, now: Double(split) * 1000)["run"] ?? run
      }
    }
    return CircuitClock.advance(run, action: .tick, now: Double(seconds) * 1000)["run"] ?? run
  }

  private func charging(_ s: TrainingSessionView, seconds: Int) -> (CardEngine.Card, EffectResult)? {
    guard var w = s.score?.workout else { return nil }
    // Check only seconds not already checkpointed at their actual machine settings.
    let booked = w.cardio.reduce(0) { $0 + $1.minutes * 60 }
    var segment = CardEngine.CardioSegment(minutes: max(0, Double(seconds) - booked) / 60)
    segment.kind =
      [
        "inclineWalk": .treadmill, "bike": .airBike, "rower": .rower, "stairs": .stairs,
        "jumpRope": .rope,
      ][kind] ?? .other
    segment.continuousWithPrevious = s.cardioContinuesPrevious
    segment.intervals = timed
    segment.inclinePercent = kind == "inclineWalk" ? incline : 0
    w.cardio.append(segment)
    let current = ScoreEngine.score(w, deck: cards.deck)
    // An extra hypothetical minute selects the effect that is actually charging at these settings.
    // The displayed numerator is always the unmodified, measured observation.
    w.cardio[w.cardio.count - 1].minutes += 1
    let probe = ScoreEngine.score(w, deck: cards.deck)
    for (actual, possible) in zip(current.contributions, probe.contributions) {
      for (hit, forecast) in zip(actual.results, possible.results) {
        switch hit.effect.condition.metric {
        case .cardioMinutes, .continuousCardioMinutes:
          if (forecast.observed ?? 0) > (hit.observed ?? 0) {
            return (actual.equipped.card, hit)
          }
        default: break
        }
      }
    }
    return nil
  }
  private func announce() {
    if let id = Self.artID(kind), let move = store.catalogue[id] {
      var exercise = CoachSession.exercise(move)
      // VOICE-003: Tabata and EMOM open with the interval group's lines (recorded), never a strength group's; the
      // catalogue move behind their art says nothing about the timing.
      if timed {
        exercise = Exercise(key: kind == "tabata" ? "tabata" : exercise.key, group: .interval, en: exercise.en,
                            es: exercise.es, cue: nil)
      }
      coach.send(.exercisePreview(exercise))
    }
  }
  private func choose(_ key: String) {
    guard !began || key == kind else { return }
    do {
      try store.rememberCardio(key)
      kind = key
      announce()
    } catch { problem = true }
  }
  private func toggle() {
    guard let s = session else { return }
    do {
      if s.cardioPaused {
        try store.resumeCardio()
      } else if s.cardioStartedAt != nil {
        try store.pauseCardio()
      } else {
        try saveDials()
        try store.beginCardio(kind: kind)
      }
    } catch { problem = true }
  }
  private func finish(_ exit: TrainingExit) {
    guard let s = session else { return }
    // TASK-031 (DECISION): finishing a cardio workout for real rings the same finish bell as the strength logger's
    // FINISH (it was silent; its keys are now `.none` like the logger's, so the bell is their sound).
    effects.cue(.workoutFinished)
    do {
      if began && !s.cardioDone {
        let seconds = elapsed(s, AppClock.now())
        if seconds > 0 {
          try store.finishCardio(
            kind: kind, seconds: seconds, speedKPH: dialsToSave.speed,
            incline: dialsToSave.grade, resistance: dialsToSave.level)
        }
      }
      let id = try store.finish(exit)
      savedSplits = Data()
      rest.stop()
      coach.endPresentation()
      exitChoice = false
      navigation.finish(workoutID: id)
    } catch { problem = true }
  }
}

/// The coach's quiet warning on the workbench (`.whisper`): banter and banners float over the page without dimming
/// it and leave by themselves after a short read. Full-screen moments still go through `workoutInterrupt`.
struct CardioWhisper: View {
  @Environment(CoachSession.self) private var coach
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.locale) private var locale

  var body: some View {
    if let m = coach.current, m.form == .banner || m.form == .banterBox || (reduceMotion && m.form == .interrupt) {
      // The spot changes from line to line (notes: "each time in a different place").
      let trailing = abs(m.line.id.hashValue) % 2 == 1
      CardioWhisperFace(coach: m.line.coach.rawValue, line: m.text, trailing: trailing, dismiss: coach.dismiss)
        .overlay(alignment: trailing ? .topLeading : .topTrailing) { CoachVoiceKey() }  // TASK-013: voice off for this workout
        .transition(BBMotion.transition(reduceMotion: reduceMotion))
        .id(m.line.id)
        .task(id: m.line.id) {
          // A time-out is not the user waving the coach off: end the presentation, do not dismiss (no 90 s silence).
          // A spoken line stays until its clip is over (`CoachSession.showTime`).
          try? await Task.sleep(for: .seconds(coach.showTime(m)))
          if !Task.isCancelled, coach.current?.line.id == m.line.id { coach.endPresentation() }
        }
    }
  }
}

/// The pure whisper (the workbench and `CardioFixture` both draw it): 40 pt from the left edge, or mirrored.
struct CardioWhisperFace: View {
  let coach: String
  let line: String
  var trailing = false
  let dismiss: () -> Void
  @Environment(\.locale) private var locale
  var body: some View {
    Button(action: dismiss) {
      BBWhisper(face: TrainingArt.coach(coach, "avatar"), line: line)
    }
    .buttonStyle(BBPressStyle()).bbKeySound(.back)
    .accessibilityLabel(Text(verbatim: line))
    .accessibilityHint(Text(verbatim: WorkoutCopy.text("Close", locale)))
    .accessibilityIdentifier("logger.coach.dismiss")
    .frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading)
    .padding(.leading, trailing ? 0 : 40).padding(.trailing, trailing ? 40 : 0)
  }
}

/// "Choose your cardio": the machine list in the swap sheet's paper language (designed; no mockup).
struct CardioMachineSheet: View {
  let options: [String]
  let current: String
  let name: (String) -> String
  let pick: (String) -> Void
  @Environment(\.locale) private var locale
  @State private var height: CGFloat = 0
  var body: some View {
    LoggerPaperSheet(height: $height) {
      BBLiftLabel(Text(verbatim: name(current)))
      BBSwapTitle(WorkoutCopy.text("Choose your cardio", locale)).padding(.top, 6).padding(.bottom, 13)
      VStack(spacing: 7) {
        ForEach(options, id: \.self) { option in
          Button {
            pick(option)
          } label: {
            BBSwapRow(Text(verbatim: name(option)), lit: option == current) {
              BBSwapThumb(CardioWorkbenchView.artID(option).map(TrainingArt.exercise) ?? Image(systemName: "figure.walk"))
            } trailing: {
              BBIcon(.arrow)
            }
          }
          .buttonStyle(BBPressStyle()).bbKeySound(.choice)
          .accessibilityElement(children: .combine)
          .accessibilityAddTraits(option == current ? .isSelected : [])
          .accessibilityIdentifier("cardio.machine.\(option)")
        }
      }
    }
  }
}
