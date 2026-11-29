// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
  import SwiftUI
  import WatchLink

  /// W01–W04, W08–W11, W35.
  enum GroupAFixtures {
    @MainActor static func view(_ id: String, _ s: Sample) -> AnyView? {
      let lang = s.language
      let spanish = lang == .spanish
      func plan(_ mode: WidgetMode) -> WidgetState {
        var plan = WidgetState(updated: s.now)
        plan.mode = mode
        plan.name = spanish ? "Día de pierna" : "Leg day"
        plan.moves = 4
        plan.minutes = 45
        plan.coach = s.coach
        plan.language = lang
        plan.streak = 12
        plan.nextWorkout = spanish ? "Empuje" : "Push"
        plan.nextTrainingDay = s.now.addingTimeInterval(33 * 3600)  // the Thursday after
        return plan
      }
      func today(_ mode: WidgetMode, reachable: Bool = true) -> AnyView {
        AnyView(TodayPage(model: TodayScreen(plan: plan(mode), reachable: reachable)))
      }
      func moment(_ kind: MomentKind, tier: Tier = .drill, value: Double? = nil) -> AnyView {
        let event = Moment(
          id: UUID(), kind: kind, coach: s.coach, tier: tier, timestamp: s.now, value: value)
        return AnyView(
          MomentPage(
            model: MomentScreen(moment: event)!, workout: s.workout().name, loadUnit: Fmt.unit(.kg, lang),
            language: lang))
      }
      func go() -> GoPage {
        let state = s.workout(logged: 2)
        let next = s.set(state)
        return GoPage(remaining: 11, next: next, coach: s.coach, language: lang, bpm: 126)
      }
      switch id {
      case "W01": return today(.today)
      case "W01b": return today(.late)  // evening, not trained yet: the coach shouts
      case "W03": return today(.restDay)
      case "W04": return today(.today, reachable: false)
      case "W03b": return today(.done)  // nothing left to start today: the streak
      case "W02": return moment(.join)
      case "W09": return moment(.card, value: 1)
      case "W10": return moment(.record, value: 62.5)
      case "W11": return moment(.over30, tier: .savage, value: 30)
      case "W11b": return moment(.over120, tier: .drill, value: 120)  // the drill tier says HEY!
      case "W08", "W35": return AnyView(go())
      default: return nil
      }
    }
  }
#endif
