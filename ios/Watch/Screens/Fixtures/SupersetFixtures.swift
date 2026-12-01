// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
  import SwiftUI
  import WatchLink

  /// b34 (mock-up b34_superset_dropset_v4 W1–W4): `B34W1` a superset member straight from its partner, `B34W2` the
  /// round rest with the partner next, `B34W3` the quiet drop offer after a move's last set, `B34W4` a drop.
  /// Each state is cut from a wire snapshot and goes through the same models the engine uses.
  enum SupersetFixtures {
    @MainActor static func view(_ id: String, _ s: Sample) -> AnyView? {
      let lang = s.language
      let spanish = lang == .spanish
      func move(_ id: Int, _ name: String, sets: Int, weight: Double, amount: Int) -> Move {
        var m = Move(
          id: id, name: name, unit: .kg, amountUnit: .reps,
          loads: stride(from: 20.0, through: 120, by: 2.5).map { $0 },
          rows: (0..<sets).map { SetRow(id: id * 10 + $0, weight: weight, amount: amount) })
        m.drop = DropRule(percent: 20, planned: 0, pounds: false, offers: true)
        return m
      }
      func pair() -> WorkoutState {
        var squat = move(0, spanish ? "Sentadilla" : "Squat", sets: 3, weight: 60, amount: 8)
        var thrust = move(1, spanish ? "Empuje de cadera" : "Hip thrust", sets: 4, weight: 85, amount: 10)
        squat.superset = SupersetTag(tag: "A1", group: "A", member: 1, size: 2, risky: false, roundRest: 120, gap: 0)
        thrust.superset = SupersetTag(tag: "A2", group: "A", member: 2, size: 2, risky: false, roundRest: 120, gap: 0)
        var state = WorkoutState(
          session: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
          name: spanish ? "Día de pierna" : "Leg day", coach: s.coach, started: s.now.addingTimeInterval(-900),
          moves: [squat, thrust])
        state.language = lang
        state.canDrop = true
        return state
      }
      func log(_ state: inout WorkoutState, _ row: Int, at: Date) {
        // The wrist's own prediction walks the superset as the phone does.
        var link = WristLink(device: UUID())
        link.receive(.snapshot(state))
        let weight = state.moves.flatMap(\.rows).first { $0.id == row }?.weight ?? 0
        let amount = state.moves.flatMap(\.rows).first { $0.id == row }?.amount ?? 0
        link.enqueue(.log(weight: weight, amount: amount), row: row, at: at)
        state = link.visible ?? state
      }
      func rest(_ state: WorkoutState) -> AnyView {
        guard case .rest(_, _, let total, let next, _, _) = ScreenProjection.main(
          state, now: s.now, dimmed: false, teaching: s.teaching)
        else { return AnyView(Text("no rest")) }
        return AnyView(
          RestPage(
            remaining: 42, total: total, next: next, coach: s.coach, pose: .waiting, language: lang,
            kind: state.restKind, offer: state.dropOffer))
      }
      func set(_ state: WorkoutState) -> AnyView {
        guard case .set(let model, _, _) = ScreenProjection.main(
          state, now: s.now, dimmed: false, teaching: s.teaching)
        else { return AnyView(Text("no set")) }
        return AnyView(SetPage(model: model, language: lang))
      }
      switch id {
      case "B34W1":
        // Round 2: A1 logged a moment ago, straight on to A2 (set 2 of 4), no rest.
        var state = pair()
        log(&state, 0, at: s.now.addingTimeInterval(-300))
        log(&state, 10, at: s.now.addingTimeInterval(-200))
        log(&state, 1, at: s.now.addingTimeInterval(-20))
        return set(state)
      case "B34W2":
        // A2 just closed round 1: one round rest, A1 next.
        var state = pair()
        log(&state, 0, at: s.now.addingTimeInterval(-120))
        log(&state, 10, at: s.now.addingTimeInterval(-78))
        return rest(state)
      case "B34W3":
        // Leg extension's last set (47.5 × 8) logged: its rest runs, the drop is offered (20 % lighter: 37.5).
        var ext = move(0, spanish ? "Extensión de pierna" : "Leg extension", sets: 3, weight: 47.5, amount: 8)
        ext.rows[0].status = .logged
        ext.rows[1].status = .logged
        let curl = move(1, spanish ? "Curl femoral" : "Leg curl", sets: 3, weight: 40, amount: 10)
        var state = WorkoutState(
          session: UUID(), name: spanish ? "Día de pierna" : "Leg day", coach: s.coach,
          started: s.now.addingTimeInterval(-900), moves: [ext, curl])
        state.language = lang
        state.canDrop = true
        log(&state, 2, at: s.now.addingTimeInterval(-48))
        return rest(state)
      case "B34W4":
        // The offer taken: the drop is next, no rest ("DROP 1 · AFTER 47.5 × 8").
        var ext = move(0, spanish ? "Extensión de pierna" : "Leg extension", sets: 3, weight: 47.5, amount: 8)
        for i in 0..<3 { ext.rows[i].status = .logged }
        ext.rows[2].drops = [DropStep(weight: 37.5, amount: 8, logged: false)]
        var state = WorkoutState(
          session: UUID(), name: spanish ? "Día de pierna" : "Leg day", coach: s.coach,
          started: s.now.addingTimeInterval(-900),
          moves: [ext, move(1, spanish ? "Curl femoral" : "Leg curl", sets: 3, weight: 40, amount: 10)])
        state.language = lang
        state.canDrop = true
        state.dropRow = 2
        return set(state)
      default: return nil
      }
    }
  }

  extension Sample {
    /// Crown teaching already done (no hint on the fixtures).
    var teaching: CrownTeaching {
      var teaching = CrownTeaching()
      teaching.turned(in: UUID())
      teaching.turned(in: UUID())
      return teaching
    }
  }
#endif
