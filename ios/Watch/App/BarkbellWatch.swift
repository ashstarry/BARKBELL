// SPDX-License-Identifier: AGPL-3.0-only
import HealthKit
import SwiftUI
import UserNotifications
import WatchLink
import WatchKit

@MainActor
final class WatchDelegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate {
  let engine = WristEngine()
  #if WATCH_LAB
    static var probing: Bool {
      let flags = [
        "--inspect-health", "--audit", "--authorize", "--start-live", "--echo", "--wc-order",
        "--recover",
        "--save-after-rest",
      ]
      return !ScenarioArguments.current.contains("--engine")
        && ScenarioArguments.current.contains(where: flags.contains)
    }
  #endif
  func applicationDidFinishLaunching() {
    UNUserNotificationCenter.current().delegate = self
    #if WATCH_LAB
      if Self.probing {
        engine.channel.start()
        return
      }
    #endif
    engine.activate()
    Instrument.note("watch launched")
  }
  func applicationDidBecomeActive() {
    #if WATCH_LAB
      if Self.probing { return }
    #endif
    engine.becameActive()
    // On screen now: the "workout's on" notification has done its job.
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.wakeNote])
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    if notification.request.identifier == Self.wakeNote { return [] }
    let id = notification.request.content.userInfo["session"] as? String
    let gen = notification.request.content.userInfo["restGeneration"] as? UInt64
    let end = notification.request.content.userInfo["deadline"] as? Double
    let owned = await MainActor.run {
      guard let state = engine.snapshot, state.running, let end, let deadline = state.restEnd else {
        return false
      }
      return id == state.session.uuidString && gen == state.restGeneration
        && abs(end - deadline.timeIntervalSince1970) < 0.01
    }
    return owned ? [] : [.banner, .sound]
  }
  func handle(_ config: HKWorkoutConfiguration) {
    Instrument.note("watch handle HK configuration")
    // First fetch the authoritative session ID; snapshot reception starts and tags the builder.
    Task { try? await engine.channel.emit(.requestSnapshot) }
    noteWake()
  }

  /// The identifier of the "workout's on" notification.
  nonisolated static let wakeNote = "barkbell.wake"
  /// When the phone's wake last tapped the wrist.
  private var wakeNoted = Date.distantPast

  /// The phone started a workout and woke this app while it is not on screen (wrist down, display asleep): tap the
  /// wrist once and leave a notification that opens the app (founder, 2026-11-29: otherwise nobody knows the workout
  /// is on the wrist too). Never while the app is on screen, and once per start: the phone repeats its wake until the
  /// watch has joined. A watch locked with its passcode shows no notifications at all (the system keeps them on the
  /// phone); there the phone's repeated wake brings the app up once the passcode is in.
  private func noteWake() {
    guard WKApplication.shared().applicationState != .active, Date().timeIntervalSince(wakeNoted) > 600 else { return }
    wakeNoted = Date()
    let device: Language = Locale.current.language.languageCode?.identifier == "es" ? .spanish : .english
    let spanish = (engine.snapshot?.language ?? device) == .spanish
    let content = UNMutableNotificationContent()
    content.title = spanish ? "Entreno en marcha" : "Workout's on"
    content.body = spanish ? "Regístralo desde la muñeca." : "Log it from your wrist."
    content.sound = .default
    Task {
      let center = UNUserNotificationCenter.current()
      _ = try? await center.requestAuthorization(options: [.alert, .sound])
      do {
        try await center.add(UNNotificationRequest(identifier: Self.wakeNote, content: content, trigger: nil))
        Instrument.note("watch wake note posted")
      } catch { Instrument.note("watch wake note refused \(error)") }
    }
  }
  func handleActiveWorkoutRecovery() { Task { await engine.restoreHealth() } }
}
@main struct BarkbellWatch: App {
  @WKApplicationDelegateAdaptor var delegate: WatchDelegate
  var body: some Scene {
    WindowGroup {
      #if WATCH_LAB
        if !WatchDelegate.probing {
          WatchRoot(engine: delegate.engine)
        } else {
          DiagnosticPage(
            engine: delegate.engine, connection: delegate.engine.channel.connectivity,
            workout: delegate.engine.channel.health)
        }
      #else
        WatchRoot(engine: delegate.engine)
      #endif
    }
  }
}
