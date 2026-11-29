// DIAGNOSTIC UI — to be replaced by the screens team
// SPDX-License-Identifier: AGPL-3.0-only
#if WATCH_LAB
  import HealthKit
  import WatchLink
  import SwiftUI

  struct DiagnosticPage: View {
    @ObservedObject var engine: WristEngine
    let connection: WristConnectivity
    let workout: WristWorkout
    @Environment(\.isLuminanceReduced) private var reduced

    @State private var initialHealth: HealthAccess = .unknown
    @State private var sharing = HKHealthStore().authorizationStatus(for: .workoutType()).rawValue

    private func start() {
      let config = HKWorkoutConfiguration()
      config.activityType = .traditionalStrengthTraining
      Task { await workout.begin(config) }
    }
    var body: some View {
      List {
        Text(verbatim: "Health \(initialHealth.rawValue) → \(engine.healthAccess.rawValue)")
          .accessibilityIdentifier(
            "transition-" + initialHealth.rawValue + "-" + engine.healthAccess.rawValue)
        Text(verbatim: engine.healthAccess.rawValue).accessibilityIdentifier(
          "engine-" + engine.healthAccess.rawValue)
        Text("Workout sharing: \(sharing)").accessibilityIdentifier("sharing-\(sharing)")
        Button("Health access") {
          Task {
            await engine.requestHealthAccess()
            sharing = workout.store.authorizationStatus(for: .workoutType()).rawValue
          }
        }
        if #available(watchOS 11, *) {
          Button("Start probe", action: start).handGestureShortcut(.primaryAction)
        } else {
          Button("Start probe", action: start)
        }
        Button("Echo") { Task { await connection.run() } }
        Button("Save") { Task { await workout.finish() } }
        Text("Reduced luminance: \(String(reduced))")
      }.task {
        let args = CommandLine.arguments
        if args.contains("--inspect-health") {
          initialHealth =
            HealthAccess(rawValue: UserDefaults.standard.string(forKey: "lab-consent-before") ?? "")
            ?? .unknown
          engine.becameActive()
        }
        if args.contains("--authorize") {
          engine.becameActive()
          initialHealth = engine.healthAccess
          UserDefaults.standard.set(initialHealth.rawValue, forKey: "lab-consent-before")
          Instrument.note("health-access before=\(engine.healthAccess.rawValue)")
          await engine.requestHealthAccess()
          Instrument.note("health-access after=\(engine.healthAccess.rawValue)")
          sharing = workout.store.authorizationStatus(for: .workoutType()).rawValue
        }
        if let index = args.firstIndex(of: "--audit"), args.indices.contains(index + 1) {
          await workout.inspect(externalID: args[index + 1])
        }
        if args.contains("--start-live") { start() }
        if args.contains("--recover") { await workout.recover() }
        if args.contains("--wc-order") {
          try? await Task.sleep(for: .seconds(2))
          connection.queueExperiment()
        }
        if args.contains("--echo") {
          try? await Task.sleep(for: .seconds(3))
          await connection.run()
        }
        if args.contains("--save-after-rest") {
          let now = Date()
          try? await Task.sleep(for: .seconds(180))
          Instrument.note(
            "three-minute rest elapsed \(Date().timeIntervalSince(now)) reduced=\(reduced)")
          await workout.finish()
        }
      }
    }
  }

#endif
