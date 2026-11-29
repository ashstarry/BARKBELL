// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
  import SwiftUI
  import WatchLink

  /// W13–W18, W21, W26, W27 (and variants: W14gold, W14void, W16, W17void, W17offline, W17unwell, W17wait,
  /// W18near, W18far, W21b, W13off).
  enum GroupBFixtures {
    @MainActor static func view(_ id: String, _ s: Sample) -> AnyView? {
      let lang = s.language
      /// Mid-workout for the controls page: 7 of 12 working sets in, resting after hip thrust set 3.
      func midway() -> WorkoutState {
        var state = s.workout(logged: 4)
        state.moves.removeLast()
        for i in 0..<3 { state.moves[1].rows[i].status = .logged }
        state.currentMove = 1
        state.lastLoggedRow = 12
        state.restEnd = s.now.addingTimeInterval(40)
        state.canUndo = true
        state.heartRate = 128
        state.started = s.now.addingTimeInterval(-1880)
        state.packProgress = PackProgress(fraction: 0.58, revealed: 1, goldPending: false)
        return state
      }
      func summary(_ change: (inout Summary) -> Void = { _ in }) -> Summary {
        var summary = Summary()
        summary.elapsed = 2710
        summary.logged = 5
        summary.byPlan = 7
        summary.volume = 4320
        summary.averageHeartRate = 128
        summary.streak = 13
        summary.cards = 3
        summary.packs = 1
        change(&summary)
        return summary
      }
      func finished(_ summary: Summary, scroll: CGFloat = 0) -> AnyView {
        AnyView(
          FinishedPage(
            summary: summary, name: s.workout().name, unitLabel: Fmt.unit(.kg, lang), coach: s.coach,
            language: lang, initialScroll: scroll))
      }
      func finish(_ preview: FinishPreview?, exit: WorkoutExit = .finish, reachable: Bool = true) -> AnyView {
        AnyView(
          FinishPage(model: FinishScreen(exit: exit, preview: preview, reachable: reachable), language: lang))
      }
      func link(waiting: Int, reachable: Bool) -> AnyView {
        var state = s.workout()
        state.moves[0].previousWeight = nil
        state.moves[0].previousAmount = nil
        let set = s.set(state)
        return AnyView(
          SetPage(model: set, language: lang)
            .linkChip(waiting: waiting, reachable: reachable, language: lang))
      }
      switch id {
      case "W13", "W26":
        let state = midway()
        return AnyView(
          ControlsPage(
            model: ControlsScreen(state, now: s.now), name: state.name, language: lang,
            initialScroll: id == "W26" ? 120 : 0))
      case "W26heart":
        // Health was never asked: the heart-rate line is a key.
        var state = midway()
        state.heartRate = nil
        return AnyView(
          ControlsPage(
            model: ControlsScreen(state, now: s.now), name: state.name, language: lang,
            canAskHealth: true, initialScroll: 120))
      case "W13off":
        // Nothing to undo, nothing left to add or skip (every set in): those keys are drawn off.
        var state = midway()
        state.restEnd = nil
        state.canUndo = false
        state.canAdd = false
        for m in state.moves.indices {
          for r in state.moves[m].rows.indices { state.moves[m].rows[r].status = .logged }
        }
        state.heartRate = nil
        return AnyView(
          ControlsPage(
            model: ControlsScreen(state, now: s.now), name: state.name, language: lang, initialScroll: 120))
      case "W14": return finished(summary())
      case "W14gold":
        return finished(
          summary {
            $0.goldPack = true
            $0.packs = 2
          })
      case "W14void":
        return finished(
          summary {
            $0.cards = 0
            $0.packs = 0
          })
      case "W15": return finished(summary(), scroll: Design.height)
      case "W16":
        return finished(
          summary {
            $0.exit = .unwell
            $0.cards = 2
          })
      case "W16stats":
        return finished(
          summary {
            $0.exit = .unwell
            $0.averageHeartRate = nil
          }, scroll: Design.height)
      case "W17": return finish(FinishPreview(counted: 7, planned: 12, cards: 2, voidPack: false))
      case "W17void": return finish(FinishPreview(counted: 4, planned: 12, cards: 1, voidPack: true))
      case "W17offline":
        return finish(FinishPreview(counted: 7, planned: 12, cards: 2, voidPack: false), reachable: false)
      case "W17unwell":
        return finish(FinishPreview(counted: 7, planned: 12, cards: 2, voidPack: false), exit: .unwell)
      case "W17wait": return finish(nil)
      case "W18": return link(waiting: 2, reachable: false)
      case "W18near": return link(waiting: 2, reachable: true)
      case "W18far": return link(waiting: 0, reachable: false)
      case "W18nope":
        return AnyView(
          SetPage(model: s.set(s.workout()), language: lang).overlay { RefusalStamp(language: lang) })
      case "W18store":
        return AnyView(
          SetPage(model: s.set(s.workout()), language: lang).overlay { StorageNotice(language: lang) })
      case "W14wait":
        return AnyView(
          FinishingPage(exit: .finish, coach: s.coach, reachable: false, waiting: 1, language: lang))
      case "W16wait":
        return AnyView(
          FinishingPage(exit: .unwell, coach: s.coach, reachable: false, waiting: 1, language: lang))
      case "W04first": return AnyView(FirstRunPage(reachable: false, language: lang))
      case "W21":
        let state = s.workout(logged: 2)
        return AnyView(MovesPage(moves: state.moves, current: state.currentMove, language: lang))
      case "W21b":
        var state = s.workout(logged: 4)
        state.moves[1].rows[0].status = .logged
        state.currentMove = 1
        return AnyView(MovesPage(moves: state.moves, current: state.currentMove, language: lang))
      case "W27":
        return AnyView(AllDonePage(name: s.workout().name, coach: s.coach, language: lang))
      default: return nil
      }
    }
  }
#endif
