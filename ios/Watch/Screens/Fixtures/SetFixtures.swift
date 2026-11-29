// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
  import SwiftUI
  import WatchLink

  /// W05, W06, W07, W12, W19, W22, W23, W24, W25, W28, W36.
  enum SetFixtures {
    @MainActor static func view(_ id: String, _ s: Sample) -> AnyView? {
      let lang = s.language
      func page(_ state: WorkoutState, hint: Bool = false, _ change: (inout SetScreen) -> Void = { _ in }, overtime: Int? = nil, onTime: Bool = false, teaching: Bool = false) -> AnyView {
        var set = s.set(state, hint: hint)
        change(&set)
        return AnyView(
          SetPage(model: set, overtime: overtime, onTime: onTime, language: lang, teaching: teaching, holdTeaching: teaching))
      }
      switch id {
      case "W05": return page(s.workout())
      case "W05long":  // a long name beside the system time (the 41 mm report)
        var state = s.workout()
        state.moves[0].name = "Barbell Bent Over Row"
        return page(state)
      case "W06", "W22":
        return page(s.workout()) {
          $0.select(.weight)
          $0.weight = 62.5
        }
      case "W12": return page(s.workout(logged: 2), overtime: 47)
      // The phone's set clock: white window, yellow running late, red late (W12 when the phone sends no window).
      case "W12white", "W12yellow", "W12red":
        let clock =
          id == "W12white"
          ? SetClock(look: .window, seconds: 74, over: false)
          : id == "W12yellow"
            ? SetClock(look: .runningLate, seconds: 48, over: true)
            : SetClock(look: .late, seconds: 138, over: true)
        return AnyView(
          SetPage(model: s.set(s.workout(logged: 2)), clock: clock, onTime: id == "W12white", language: lang))
      case "W24": return page(s.workout(logged: 2), onTime: true)
      case "W25": return page(s.workout(logged: 0), hint: true, teaching: true)
      case "W23":
        var state = s.workout(logged: 0)
        state.moves[0].name = "Bench press"
        state.moves[0].unit = .lb
        state.moves[0].loads = [100, 102.5, 105]
        state.moves[0].previousWeight = nil
        state.moves[0].previousAmount = nil
        state.moves[0].rows = (0..<6).map {
          var row = SetRow(id: $0, weight: 102.5, amount: 12)
          row.warmup = $0 < 2
          return row
        }
        return page(state)
      case "W28":
        var state = s.workout(logged: 0)
        state.moves[0].name = "Plank"
        state.moves[0].unit = .bodyweight
        state.moves[0].amountUnit = .seconds
        state.moves[0].loads = []
        state.moves[0].previousWeight = nil
        state.moves[0].previousAmount = 40
        state.moves[0].rows = (0..<3).map { SetRow(id: $0, weight: 0, amount: 45) }
        return page(state)
      case "W07", "W36", "W19":
        let state = s.workout(logged: 2)
        return AnyView(
          RestPage(
            remaining: 42, total: 90, next: s.set(state), coach: s.coach, pose: .waiting,
            language: lang, dimmed: id == "W19", bpm: 128))
      case "W07quiet":  // no reading (Health not allowed, or the sensor lost the wrist): nothing in its place
        let state = s.workout(logged: 2)
        return AnyView(
          RestPage(
            remaining: 42, total: 90, next: s.set(state), coach: s.coach, pose: .waiting,
            language: lang))
      case "W07b":
        let state = s.workout(logged: 2)
        return AnyView(
          RestPage(
            remaining: 8, total: 90, next: s.set(state), coach: s.coach, pose: .shout,
            language: lang, bpm: 131))
      default: return nil
      }
    }
  }
#endif
