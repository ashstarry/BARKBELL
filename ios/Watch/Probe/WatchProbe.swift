// DIAGNOSTIC UI — to be replaced by the screens team
// SPDX-License-Identifier: AGPL-3.0-only
#if WATCH_LAB
  import ActivityKit
  import AppIntents
  import HealthKit
  import SwiftUI
  import UserNotifications

  @MainActor final class ProbeDelegate: NSObject, UIApplicationDelegate {
    let host = ProbeHost()
    var workout: WristWorkout { host.channel.health }
    var connection: WristConnectivity { host.channel.connectivity }
    func application(
      _ application: UIApplication,
      didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
      host.activate()
      Instrument.note("phone launched")
      return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) { host.publishPlan() }
    func applicationSignificantTimeChange(_ application: UIApplication) { host.publishPlan() }

    func wake() async {
      let config = HKWorkoutConfiguration()
      config.activityType = .traditionalStrengthTraining
      let now = Date()
      do {
        try await workout.store.startWatchApp(toHandle: config)
        Instrument.note("wake success seconds=\(Date().timeIntervalSince(now))")
      } catch { Instrument.note("wake error \(error) seconds=\(Date().timeIntervalSince(now))") }
    }
  }
  @main
  struct WatchProbe: App {
    @UIApplicationDelegateAdaptor var delegate: ProbeDelegate
    @State private var phoneResult = ""
    var body: some Scene {
      WindowGroup {
        List {
          Button("Start today's workout") {
            delegate.host.startToday()
            phoneResult = delegate.host.port.snapshot.running ? "running" : "idle"
          }
          Button("Finish workout") {
            delegate.host.finish()
            phoneResult = delegate.host.port.snapshot.summary?.exit.rawValue ?? "pending"
          }
          Text(verbatim: phoneResult).accessibilityIdentifier("probe-result")
          Button("Reset completed fixture") { delegate.host.resetFixture() }
          Button("Start on watch") { Task { await delegate.wake() } }
          Button("Echo") { Task { await delegate.connection.run() } }
          Button("Health access") { Task { await delegate.workout.authorize() } }
        }.task {
          let args = ScenarioArguments.current
          if args.contains("--g4-reset") {
            delegate.host.resetPhoneTest()
            await Task.yield()
          }
          if args.contains("--fixture-start") { delegate.host.startToday() }
          if args.contains("--notif-settings"),
            let url = URL(string: UIApplication.openNotificationSettingsURLString)
          {
            await UIApplication.shared.open(url)
          }
          if args.contains("--rest-surfaces") { await runRestExperiment() }
          if args.contains("--authorize") { await delegate.workout.authorize() }
          if let index = args.firstIndex(of: "--audit"), args.indices.contains(index + 1) {
            await delegate.workout.inspect(externalID: args[index + 1])
          }
          if args.contains("--wake-watch") { await delegate.wake() }
          if args.contains("--wc-order") {
            try? await Task.sleep(for: .seconds(2))
            delegate.connection.queueExperiment()
          }
          if args.contains("--echo") {
            try? await Task.sleep(for: .seconds(3))
            await delegate.connection.run()
          }
        }
      }
    }
    private func runRestExperiment() async {
      do {
        let state = ProbeActivity.ContentState(deadline: Date().addingTimeInterval(180))
        let activity = try Activity.request(
          attributes: ProbeActivity(),
          content: ActivityContent(state: state, staleDate: state.deadline), pushType: nil)
        Instrument.note("E11 rest activity=\(activity.id) state=\(activity.activityState)")
      } catch { Instrument.note("E11 Activity error \(error)") }
      let notices = UNUserNotificationCenter.current()
      do {
        let allowed = try await notices.requestAuthorization(options: [.sound, .alert])
        Instrument.note("E10 phone notification allowed=\(allowed)")
        guard allowed else {
          phoneResult = "permission unavailable"
          return
        }
        let content = UNMutableNotificationContent()
        content.title = "Rest probe"
        content.sound = .default
        let id = "watchlab.rest"
        let request = UNNotificationRequest(
          identifier: id, content: content,
          trigger: UNTimeIntervalNotificationTrigger(timeInterval: 15, repeats: false))
        try await notices.add(request)
        let scheduled = await notices.pendingNotificationRequests().contains { $0.identifier == id }
        Instrument.note(
          "E10 scheduled=\(await notices.pendingNotificationRequests().contains { $0.identifier == id })"
        )
        if ScenarioArguments.current.contains("--watch-owns-rest") {
          notices.removePendingNotificationRequests(withIdentifiers: [id])
          let remains = await notices.pendingNotificationRequests().contains { $0.identifier == id }
          phoneResult = scheduled && !remains ? "notice cancelled" : "notice test failed"
          Instrument.note(
            "E10 watch owns deadline; pending=\(await notices.pendingNotificationRequests().contains { $0.identifier == id })"
          )
        }
      } catch { Instrument.note("E10 error \(error)") }
    }
  }

#else
  import SwiftUI
  @main struct ProbeUnavailable: App {
    var body: some Scene { WindowGroup { Text("Diagnostics require a lab build.") } }
  }
#endif
