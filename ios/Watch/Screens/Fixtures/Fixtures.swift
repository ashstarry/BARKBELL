// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
  import SwiftUI
  import WatchLink

  /// Launch arguments of the screen gallery (debug builds only):
  /// `--screen W05 [--coach roxie] [--lang es]` shows one mock-up screen with fixed data instead of the engine.
  enum FixtureArguments {
    static let all = ProcessInfo.processInfo.arguments
    static func value(_ key: String) -> String? {
      guard let index = all.firstIndex(of: key), all.indices.contains(index + 1) else { return nil }
      return all[index + 1]
    }
    static var screen: String? { value("--screen") }
    static var coach: Coach { value("--coach").flatMap(Coach.init(rawValue:)) ?? .mack }
    static var language: Language { value("--lang") == "es" ? .spanish : .english }
  }

  /// The fixed world every fixture is cut from: "Leg day", 9:41, set 2 of 4 of the back squat.
  struct Sample {
    let coach: Coach
    let language: Language
    /// A frozen "now" on the phone's clock.
    let now = Date(timeIntervalSince1970: 1_795_000_000)

    /// The workout, `logged` working sets of the first move done.
    func workout(logged: Int = 1) -> WorkoutState {
      let spanish = language == .spanish
      let names =
        spanish
        ? ["Sentadilla", "Empuje de cadera", "Curl femoral", "Elevación de talones"]
        : ["Back squat", "Hip thrust", "Leg curl", "Calf raise"]
      var moves = names.enumerated().map { index, name in
        Move(
          id: index, name: name, unit: .kg, amountUnit: .reps,
          loads: [50, 52.5, 55, 57.5, 60, 62.5, 65, 67.5, 70],
          rows: (0..<4).map { SetRow(id: index * 10 + $0, weight: 60, amount: 8) })
      }
      moves[0].previousWeight = 57.5
      moves[0].previousAmount = 8
      for i in 0..<min(logged, 4) { moves[0].rows[i].status = .logged }
      var state = WorkoutState(
        session: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
        name: spanish ? "Día de pierna" : "Leg day", coach: coach,
        started: now.addingTimeInterval(-1260), moves: moves)
      state.language = language
      state.revision = 7
      state.lastLoggedRow = logged > 0 ? logged - 1 : nil
      return state
    }
    func set(_ state: WorkoutState, hint: Bool = false) -> SetScreen {
      var teaching = CrownTeaching()
      if !hint {
        teaching.turned(in: UUID())
        teaching.turned(in: UUID())
      }
      return SetScreen(state: state, teaching: teaching)!
    }
  }

  /// Every fixture screen by its mock-up number. Each group lives in its own file.
  enum Fixtures {
    @MainActor static func view(_ id: String, _ sample: Sample) -> AnyView {
      if let view = SetFixtures.view(id, sample) { return view }
      if let view = GroupAFixtures.view(id, sample) { return view }
      if let view = GroupBFixtures.view(id, sample) { return view }
      if let view = GroupCFixtures.view(id, sample) { return view }
      if let view = SupersetFixtures.view(id, sample) { return view }
      return AnyView(
        Text("No fixture \(id)").font(.footnote).multilineTextAlignment(.center))
    }
  }

  struct FixtureHost: View {
    let id: String
    var body: some View {
      Fixtures.view(id, Sample(coach: FixtureArguments.coach, language: FixtureArguments.language))
    }
  }
#endif
