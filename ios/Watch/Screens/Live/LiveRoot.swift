// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchKit
import WatchLink

/// The real app: the engine's models on the screens of `Pages/`.
/// Layout of a running workout: the main page, with the controls page one swipe to the left of it.
/// Splashes and the finish question lie on top and leave by themselves or by a key.
struct LiveRoot: View {
  @ObservedObject var engine: WristEngine
  @Environment(\.isLuminanceReduced) private var dimmed
  @Environment(\.scenePhase) private var phase
  @State private var tab = Tab.main
  @State private var crown = 0.0
  @State private var detent = 0
  /// A finished workout's summary stays up until the app has been away for a while.
  @State private var summaryShown: (session: UUID, since: Date)?
  @State private var summaryClosed: UUID?

  private enum Tab: Hashable { case controls, main }

  private var actions: WristActions {
    WristActions(
      primary: { engine.primary() },
      focus: { engine.focus($0) },
      submit: { engine.submit($0, row: $1) },
      requestFinish: { engine.requestFinish($0) },
      confirmFinish: { engine.confirmFinish() },
      cancelFinish: { engine.cancelFinish() },
      showControls: { show in withAnimation { tab = show ? .controls : .main } },
      askHealth: { Task { await engine.requestHealthAccess() } })
  }
  private var language: Language {
    engine.snapshot?.language ?? engine.today?.plan.language ?? .english
  }

  var body: some View {
    ZStack {
      if let exit = engine.finishing, let state = engine.snapshot, state.running {
        // Finished on the wrist with the phone away: the wrist is done; the result comes with the phone.
        FinishingPage(
          exit: exit, coach: state.coach, reachable: engine.reachable, waiting: engine.pending,
          language: language)
      } else if let page = engine.page, let state = engine.snapshot, shows(state) {
        session(page, state)
      } else {
        Group {
          if let today = engine.today {
            TodayPage(model: today)
          } else {
            FirstRunPage(reachable: engine.reachable, language: language)
          }
        }
        // Health access is asked once, here, when the wearer has opened the app on their own — never on top
        // of a running set (there the controls page offers a heart-rate key instead).
        .task { await askForHealthOnce() }
        #if BARKBELL_ADMIN
          // TASK-019: the admin watch app's list, by a long press (App/Admin/Watch/AdminWatchList.swift).
          .adminWatchEntry()
        #endif
      }
      if let finish = engine.finishScreen {
        FinishPage(model: finish, language: language)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .zIndex(1)
      }
      if let moment = engine.splash, let model = MomentScreen(moment: moment) {
        MomentPage(
          model: model, workout: engine.snapshot?.name ?? "",
          loadUnit: Fmt.unit(engine.snapshot?.move?.unit ?? .kg, language), language: language
        )
        .id(moment.id)
        .transition(.opacity)
        .zIndex(2)
      }
      if engine.storageFailed {
        StorageNotice(language: language).zIndex(3)
      } else if engine.refusal != nil {
        RefusalStamp(language: language)
          .transition(.scale(scale: 1.6).combined(with: .opacity))
          .zIndex(3)
      }
    }
    .animation(.snappy(duration: 0.16), value: engine.refusal)
    .onChange(of: engine.refusal) { _, value in
      if value != nil { WKInterfaceDevice.current().play(.retry) }
    }
    .animation(.easeOut(duration: 0.18), value: engine.splash?.id)
    .animation(.easeOut(duration: 0.2), value: engine.finishScreen != nil)
    .environment(\.wrist, actions)
    .onChange(of: dimmed, initial: true) { _, value in engine.luminance(value) }
    .onChange(of: phase) { _, value in
      guard value == .active, let shown = summaryShown else { return }
      if Date().timeIntervalSince(shown.since) > 120 { summaryClosed = shown.session }
    }
    .onOpenURL { url in
      if url.scheme == BuildIdentity.watchURLScheme, url.host == "workout" { tab = .main }
    }
  }

  /// A running workout always shows. A finished one shows its result until the wearer has been away from it
  /// (see `summaryClosed`), and not at all when it is first met long after the fact — the next morning the
  /// app opens on today's plan, not on yesterday's DONE!.
  private func shows(_ state: WorkoutState) -> Bool {
    guard state.session != summaryClosed else { return false }
    guard let summary = state.summary, summaryShown?.session != state.session else { return true }
    let finished = state.started.addingTimeInterval(Double(summary.elapsed))
    return Date().timeIntervalSince(finished) < 600
  }

  private func askForHealthOnce() async {
    #if DEBUG
      if FixtureArguments.all.contains("--live-scenario") { return }
    #endif
    guard engine.healthAccess == .notAsked else { return }
    await engine.requestHealthAccess()
  }

  @ViewBuilder private func session(_ page: MainPage, _ state: WorkoutState) -> some View {
    switch page {
    case .finished(let summary):
      FinishedPage(
        summary: summary, name: state.name,
        unitLabel: Fmt.unit(state.moves.first { $0.unit != .bodyweight }?.unit ?? .kg, language),
        coach: state.coach, language: language
      )
      .onAppear {
        if summaryShown?.session != state.session { summaryShown = (state.session, Date()) }
      }
    case .cardio(let cardio, let bpm) where cardio.interval != nil:
      // Nothing ends an interval block from the wrist: no controls page beside it.
      if let interval = engine.interval {
        IntervalPage(model: interval, title: cardio.name, coach: state.coach, language: language)
      } else {
        CardioPage(cardio: cardio, bpm: bpm, coach: state.coach, language: language)
      }
    default:
      TabView(selection: $tab) {
        Group {
          if let controls = engine.controls {
            ControlsPage(
              model: controls, name: state.name, language: language,
              canAskHealth: engine.healthAccess == .notAsked)
          }
        }
        .tag(Tab.controls)
        main(page, state).tag(Tab.main)
      }
      .tabViewStyle(.page(indexDisplayMode: .never))
      .onChange(of: state.session) { _, _ in tab = .main }
    }
  }

  @ViewBuilder private func main(_ page: MainPage, _ state: WorkoutState) -> some View {
    switch page {
    case .set(let projected, let overtime, let onTime):
      SetPage(
        model: engine.draft ?? projected, overtime: overtime, clock: engine.setClock,
        onTime: onTime, language: language, teaching: engine.tutorialTick,
        link: engine.reachable ? nil : engine.pending
      )
      .modifier(CrownInput(crown: $crown, detent: $detent) { engine.turn($0) })
    case .rest(_, let remaining, let total, let next, let pose, let asleep):
      RestPage(
        remaining: remaining, total: total, next: next, coach: state.coach, pose: pose,
        language: language, dimmed: asleep, bpm: state.heartRate, kind: state.restKind,
        offer: state.canDrop == true ? state.dropOffer : nil,
        offerUnit: state.moves.first { $0.rows.contains { $0.id == state.dropOffer?.row } }?.unit ?? .kg
      )
      .modifier(CrownInput(crown: $crown, detent: $detent) { engine.turn($0) })
    case .go(_, let remaining, let next):
      GoPage(remaining: remaining, next: next, coach: state.coach, language: language, bpm: state.heartRate)
    case .allDone(let coach):
      AllDonePage(name: state.name, coach: coach, language: language)
    case .cardio(let cardio, let bpm):
      CardioPage(cardio: cardio, bpm: bpm, coach: state.coach, language: language)
    case .finished:
      EmptyView()
    }
  }
}

/// The Digital Crown as a stepper: every detent is handed over once, with the system's detent click.
private struct CrownInput: ViewModifier {
  @Binding var crown: Double
  @Binding var detent: Int
  let turn: (Int) -> Void
  func body(content: Content) -> some View {
    content
      .focusable()
      .digitalCrownRotation(
        $crown, from: -100_000, through: 100_000, by: 1, sensitivity: .low, isContinuous: false,
        isHapticFeedbackEnabled: true
      )
      .onChange(of: crown) { _, value in
        let now = Int(value.rounded())
        if now != detent {
          turn(now - detent)
          detent = now
        }
      }
  }
}
