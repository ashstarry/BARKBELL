// SPDX-License-Identifier: AGPL-3.0-only
import Combine
import WatchLink

struct MainScreenState {
  let page: MainPage?, idle: TodayScreen?, context: ScreenContext?, draft: SetScreen?
  let interval: IntervalScreen?, splash: MomentScreen?, finish: FinishScreen?
  let teaching: Bool, refusal: Rejection?, storageFailed: Bool, healthAccess: HealthAccess
}

/// Observable presentation contract shared by the diagnostic host and the future watch screens.
/// All mutations are confined to the main actor. The engine owns transport and HealthKit.
@MainActor class WatchScreens: ObservableObject {
  @Published var page: MainPage?
  @Published var draft: SetScreen?
  /// The set page's white / yellow / red clock (`SetClock`), nil when the phone gave no window.
  @Published var setClock: SetClock?
  @Published var controls: ControlsScreen?
  @Published var today: TodayScreen?
  @Published var interval: IntervalScreen?
  @Published var context: ScreenContext?
  @Published var splash: Moment?
  @Published var finishScreen: FinishScreen?
  @Published var refusal: Rejection?
  @Published var storageFailed = false
  @Published var healthAccess = HealthAccess.unknown
  @Published var tutorialTick = false

  var mainScreen: MainScreenState {
    MainScreenState(
      page: page, idle: today, context: context, draft: draft,
      interval: interval, splash: splash.flatMap(MomentScreen.init),
      finish: finishScreen,
      teaching: tutorialTick, refusal: refusal, storageFailed: storageFailed,
      healthAccess: healthAccess)
  }
}
