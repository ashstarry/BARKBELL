// SPDX-License-Identifier: AGPL-3.0-only
// TASK-019: screen fixtures exist only in Debug and in the admin build (never in the normal Release app).
#if DEBUG || BARKBELL_ADMIN
import DesignSystem
import SwiftUI

/// Screen fixtures for the cardio workbench (DEBUG only: ShellRoot honours `-ui-fixture cardio.<state>`). The real
/// `CardioSurface` with the mockup's content (`b3_cardio_overtime.html` left phone) and the states it implies, on a
/// frozen clock so the simulator can be compared with the reference render.
///
/// SEAM: the session clock, dials, charging card and coach line are fixture data, not the training store or the
/// coach director. Names come from the app's copy and all artwork from the app's catalog.
struct CardioFixture: View {
  enum State: String, CaseIterable {
    /// The mockup: incline walk running, 12:45 in, Incline Phantom charging, Mack's whisper.
    case climb
    /// Designed: before the start (target time with −/+, "Start timer").
    case start
    /// Designed: the clock paused (the TIME tile is the pause key).
    case paused
    /// Designed: a bike in resistance mode (LEVEL tile, no presets).
    case bike
    /// Designed: Tabata running, work phase of round 3.
    case tabata
    /// Designed: EMOM work minute with the "done" key.
    case emom
    /// Designed: the machine list sheet.
    case machines
    /// The finish confirmation over the bench with strength sets still open (9 of 12 count, 2 by time, 2 cards).
    case finish
  }
  let state: State
  @Environment(\.locale) private var locale
  @SwiftUI.State private var machines = false
  @SwiftUI.State private var finishing = false

  /// 10:28 on the mockup's status bar.
  static let now = Date(timeIntervalSinceReferenceDate: 786_001_680)

  private var spanish: Bool { locale.language.languageCode?.identifier == "es" }
  private func copy(_ key: String, _ args: CVarArg...) -> String {
    args.isEmpty ? WorkoutCopy.text(key, locale) : String(format: WorkoutCopy.text(key, locale), locale: locale, arguments: args)
  }
  private func steps(_ id: String, _ label: String, disabled: Bool = false) -> CardioModel.Footer {
    .steps(.init(id: id, label: label, disabled: disabled, less: {}, more: {}))
  }

  var model: CardioModel {
    let began = state != .start && state != .machines
    let kind: String = switch state {
    case .bike: "bike"
    case .tabata: "tabata"
    case .emom: "emom"
    default: "inclineWalk"
    }
    let mode: CardioModel.Mode = switch state {
    case .bike: .resistance
    case .tabata: .tabata
    case .emom: .emom
    default: .incline
    }
    let time: CardioModel.Tile = switch state {
    case .start, .machines:
      .init(id: "time", label: copy("Time"), value: "15:00", tone: .lime, footer: steps("minutes", copy("Time")))
    case .tabata:
      .init(id: "time", label: copy("Time"), value: "1:15", tone: .lime,
            footer: .bar(progress: 75.0 / 240, caption: copy("%@ left", "0:05")),
            tap: (id: "cardio.startPause", label: copy("Pause timer"), action: {}))
    case .emom:
      .init(id: "time", label: copy("Time"), value: "3:24", tone: .lime,
            footer: .bar(progress: 204.0 / 610, caption: copy("%@ left", "0:36")),
            tap: (id: "cardio.startPause", label: copy("Pause timer"), action: {}))
    default:
      .init(id: "time", label: copy(state == .paused ? "Paused" : "Time"), value: "12:45", tone: .lime,
            footer: .bar(progress: 0.85, caption: copy("%@ left", "2:15")),
            tap: (id: "cardio.startPause", label: copy(state == .paused ? "Resume timer" : "Pause timer"), action: {}))
    }
    let speed = CardioModel.Tile(
      id: "speed", label: copy("MPH"), value: state == .bike ? "14.5" : "3.2", tone: .plain, footer: steps("speed", copy("MPH")))
    var tiles = [time]
    switch state {
    case .bike:
      tiles += [speed, .init(id: "resistance", label: copy("Level"), value: "9", tone: .yellow, footer: steps("resistance", copy("Level")))]
    case .tabata:
      tiles += [
        .init(id: "rounds", label: copy("Rounds"), value: "8", tone: .plain, footer: steps("rounds", copy("Rounds"), disabled: true)),
        .init(id: "phase", label: copy("Work"), labelID: "cardio.phase", value: "3/8", tone: .yellow, footer: .none),
      ]
    case .emom:
      tiles += [
        .init(id: "rounds", label: copy("Rounds"), value: "10", tone: .plain, footer: steps("rounds", copy("Rounds"), disabled: true)),
        .init(id: "phase", label: copy("Work"), labelID: "cardio.phase", value: "4/10", tone: .yellow,
              footer: .key(id: "cardio.emom.split", label: copy("Done").uppercased(with: locale), accessibility: copy("Finished this minute"), action: {})),
      ]
    default:
      tiles += [speed, .init(id: "incline", label: copy("Incline"), value: "12", unit: "%", tone: .yellow, footer: steps("incline", copy("Incline")))]
    }
    let presets: [CardioModel.Preset] = switch state {
    case .bike: []
    case .tabata: [.init(id: "tabata", label: copy("8 rounds · 20s on / 10s off"), on: true, action: nil)]
    case .emom: [.init(id: "emom", label: copy("Every minute on the minute"), on: true, action: nil)]
    default: [
      .init(id: "1233", label: "12-3-30", on: true, action: {}),
      .init(id: "climb", label: copy("15% climb"), on: false, action: {}),
      .init(id: "custom", label: copy("Custom"), on: false, action: nil),
    ]
    }
    let phantom = spanish ? "Fantasma de la Pendiente" : "Incline Phantom"
    let firing: CardioModel.Firing? = [.climb, .paused].contains(state)
      ? .init(title: copy("%@ is charging", phantom), detail: copy("%@ min at %@%% or steeper", "15", "10"),
              payoff: "×1.8", countdown: copy("In %@", "2:15"), art: "card_003_incline_phantom")
      : nil
    let summary = copy("%@ sets done · %@ %@ moved", "8", "19,070", "lb")
    return CardioModel(
      startedAt: Self.now.addingTimeInterval(-(51 * 60 + 36)), summary: summary, mode: mode, began: began,
      title: copy(CardioWorkbenchView.name(kind)), artID: CardioWorkbenchView.artID(kind),
      presets: presets, tiles: tiles, firing: firing,
      cta: began ? copy(kind == "inclineWalk" ? "Done climbing" : "Done with cardio") : copy("Start timer"),
      ctaStarts: !began)
  }

  /// Fixture copy for the whisper (not shipped copy; the director picks the real lines).
  private var whisperLine: String {
    spanish ? "Suelta los pasamanos. La cuesta solo cuenta si te subes tú solo."
      : "Hands off the rails. The hill only counts if you carry yourself up it."
  }

  var body: some View {
    let surface = CardioSurface(model: model, actions: CardioActions(machine: { machines = true })) {
      if state == .climb { CardioWhisperFace(coach: "mack", line: whisperLine, dismiss: {}) }
    }
    return Group {
      if let device = LoggerFixture.deviceOverride {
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
    .environment(\.loggerClock, .frozen(Self.now))
    .accessibilityIdentifier("fixture.cardio." + state.rawValue)
    .loggerPaperSheet(isPresented: machines, onDismiss: { machines = false }) {
      CardioMachineSheet(
        options: ["inclineWalk", "bike", "rower", "stairs", "outdoorWalk", "jumpRope", "tabata", "emom"],
        current: "inclineWalk", name: { copy(CardioWorkbenchView.name($0)) }, pick: { _ in machines = false })
    }
    .sheet(isPresented: $finishing) {
      TrainingExitSheet(
        progress: 0.75, locked: true, cards: 2, packsAtStake: 0,
        preview: FinishPreview(planned: 12, logged: 7, filled: 2, counted: 9, completionFraction: 0.75, cards: 2,
                               voidPack: false, valid: true),
        finish: {}, unwell: {}, cancel: { finishing = false })
    }
    .onAppear {
      if state == .machines { machines = true }
      if state == .finish { finishing = true }
    }
  }
}

/// `-ui-fixture cardio.<state>`, `detail.<state>`, `swap.<state>` (the screens of wave 2, group A).
enum GroupAFixture {
  static func view(arguments: [String]) -> AnyView? {
    guard let i = arguments.firstIndex(of: "-ui-fixture"), arguments.indices.contains(i + 1) else { return nil }
    let name = arguments[i + 1]
    func state<S: RawRepresentable>(_ prefix: String, _: S.Type) -> S? where S.RawValue == String {
      name.hasPrefix(prefix) ? S(rawValue: String(name.dropFirst(prefix.count))) : nil
    }
    if let s = state("cardio.", CardioFixture.State.self) { return AnyView(CardioFixture(state: s)) }
    if let s = state("detail.", DetailFixture.State.self) { return AnyView(DetailFixture(state: s)) }
    if let s = state("swap.", SwapFixture.State.self) { return AnyView(SwapFixture(state: s)) }
    return nil
  }
}
#endif
