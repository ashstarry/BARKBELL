// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
  import SwiftUI
  import WatchLink
  import WidgetKit

  /// W20, W29–W34: cardio, intervals and the watch-face widgets.
  ///
  /// Widgets are drawn by their real looks (WatchWidgets/Looks.swift) at the true point sizes of the 45 mm watch on
  /// a dark stand-in face. Sheets: `W31<mode>` (circular: the seven modes of "Today", then Streak and Launch),
  /// `W31corner<mode>`, `W31inline`, `W32<mode>`, `W32<mode>B`, `W32<mode>C` (rectangular, three modes a sheet), where
  /// <mode> is `full`, `accented` or `vibrant`; `W32aod` is wrist-down full colour.
  enum GroupCFixtures {
    /// True point sizes on the 45 mm watch (WidgetKit / HIG).
    static let circular = CGSize(width: 50, height: 50)
    static let corner = CGSize(width: 32, height: 32)
    static let faceCard = CGSize(width: 178.5, height: 56)
    static let stackCard = CGSize(width: 182, height: 68)
    static let accentTint = Color(hex: 0xFF9F0A)
    static let modes: [WidgetMode] = [.today, .restDay, .live, .rest, .done, .late, .idle]

    @MainActor static func view(_ id: String, _ s: Sample) -> AnyView? {
      let lang = s.language
      switch id {
      case "W20":
        return AnyView(
          CardioPage(
            cardio: Cardio(
              name: lang == .spanish ? "Caminata inclinada" : "Incline walk", elapsed: 492, goal: 600),
            bpm: 128, coach: s.coach, language: lang))
      case "W29": return interval(s, offset: 76)
      case "W29prep": return interval(s, offset: 8)
      case "W29pause": return interval(s, offset: 76, paused: true)
      case "W30": return interval(s, offset: 97, bpm: 161)
      case "W30done": return interval(s, offset: 245, bpm: 171)
      case "W31": return AnyView(DialFace(sample: s))
      case "W31inline": return AnyView(InlineSheet(states: modes.map { state(s, $0) }))
      case "W32": return AnyView(StackFace(state: state(s, .today)))
      case "W33": return AnyView(StackFace(state: state(s, .rest)))
      case "W34": return AnyView(StackFace(state: state(s, .done)))
      case "W32aod":
        return AnyView(
          CardSheet(
            states: [state(s, .rest), state(s, .today), state(s, .done)], size: stackCard,
            rendering: .fullColor, reduced: true))
      default: break
      }
      let renderings: [(String, WidgetRenderingMode)] = [
        ("full", .fullColor), ("accented", .accented), ("vibrant", .vibrant),
      ]
      for (suffix, rendering) in renderings {
        let size = rendering == .fullColor ? stackCard : faceCard
        let perSheet = 3
        switch id {
        case "W31\(suffix)":
          return AnyView(DialSheet(states: modes.map { state(s, $0) }, rendering: rendering))
        case "W31corner\(suffix)":
          return AnyView(CornerSheet(states: modes.map { state(s, $0) }, rendering: rendering))
        case "W32\(suffix)":
          return AnyView(
            CardSheet(states: modes.prefix(perSheet).map { state(s, $0) }, size: size, rendering: rendering))
        case "W32\(suffix)B":
          return AnyView(
            CardSheet(
              states: modes.dropFirst(perSheet).prefix(perSheet).map { state(s, $0) }, size: size,
              rendering: rendering))
        case "W32\(suffix)C":
          return AnyView(
            CardSheet(
              states: modes.dropFirst(perSheet * 2).map { state(s, $0) }, size: size, rendering: rendering))
        default: continue
        }
      }
      return nil
    }

    /// Tabata, 8 rounds of 20 s work / 10 s rest after a 10 s count-in, at `offset` seconds into the block.
    @MainActor static func interval(_ s: Sample, offset: Int, paused: Bool = false, bpm: Double = 156) -> AnyView {
      var boundaries = [PhaseBoundary(0, .prep, 1, 8)]
      for round in 1...8 {
        boundaries.append(PhaseBoundary(10 + (round - 1) * 30, .work, round, 8))
        if round < 8 { boundaries.append(PhaseBoundary(30 + (round - 1) * 30, .rest, round, 8)) }
      }
      boundaries.append(PhaseBoundary(240, .done, 8, 8))
      var schedule = IntervalSchedule(
        id: UUID(uuidString: "22222222-3333-4444-5555-666666666666")!,
        start: s.now.addingTimeInterval(-Double(offset)), boundaries: boundaries)
      if paused { schedule.pausedOffset = offset }
      guard let model = IntervalScreen(schedule: schedule, now: s.now, bpm: bpm) else {
        return AnyView(Text(verbatim: "no interval"))
      }
      return AnyView(IntervalPage(model: model, title: "TABATA", coach: s.coach, language: s.language))
    }

    /// The shared widget state of each mode ("Leg day", 4 moves, 45 min, streak 12).
    static func state(_ s: Sample, _ mode: WidgetMode) -> WidgetState {
      var state = WidgetState(updated: Date())
      state.mode = mode
      state.coach = s.coach
      state.language = s.language
      state.name = s.language == .spanish ? "Día de pierna" : "Leg day"
      state.moves = 4
      state.minutes = 45
      state.planned = 12
      state.streak = 12
      state.nextWorkout = s.language == .spanish ? "Empuje" : "Push day"
      switch mode {
      case .today: state.pose = .avatar
      case .restDay: state.pose = .care
      case .live:
        state.pose = .idle
        state.setsDone = 7
      case .rest:
        state.pose = .waiting
        state.setsDone = 7
        state.restDeadline = Date().addingTimeInterval(42)
        state.nextMove = s.language == .spanish ? "Sentadilla" : "Back squat"
        state.nextWeight = 62.5
        state.nextAmount = 8
        state.restLength = 90
        state.nextSet = state.nextMove + " · 62.5 × 8"
      case .done:
        state.pose = .proud
        state.setsDone = 12
        state.streak = 13
        state.packsWaiting = 1
      case .late: state.pose = .shout
      case .idle:
        state.pose = .avatar
        state.name = ""
        state.nextWorkout = nil
      }
      return state
    }
  }

  // MARK: - Stand-in faces

  /// W31 — the mock-up's face: the inline line on top, the time, then Today, Streak and Launch.
  private struct DialFace: View {
    let sample: Sample
    var body: some View {
      let live = GroupCFixtures.state(sample, .live)
      Face(.black) {
        T(WidgetLooks.inline(GroupCFixtures.state(sample, .today)), .barlow(700), 13, tracking: 0.06)
          .colour(Ink.lime).limited(to: 170).at(18, 12)
        T("10:09", .system(300), 74, tracking: -0.03).colour(.white).at(right: 14, top: 40)
        ForEach(Array([LookKind.today, .streak, .launch].enumerated()), id: \.offset) { index, kind in
          DialLook(state: live, kind: kind, now: Date())
            .frame(width: 50, height: 50).box(54, 54).at(14 + CGFloat(index) * 60, 132)
        }
        Chip("CIRCLE · STREAK · LAUNCH", size: 11).atCentre(bottom: 16)
      }
    }
  }

  /// W32–W34 — the Smart Stack: our card on top, two of the system's below.
  private struct StackFace: View {
    let state: WidgetState
    var body: some View {
      Face(.black) {
        T("10:09", .system(500), 30).colour(.white).atCentre(top: 12)
        T("THU 26", .system(600), 11).colour(Color(hex: 0x8A8B96)).atCentre(top: 44)
        Card(state: state, size: GroupCFixtures.stackCard, context: LookContext()).at(8, 66)
        RoundedRectangle(cornerRadius: 18).fill(Color(hex: 0x141418)).box(182, 66).at(8, 140)
        RoundedRectangle(cornerRadius: 18).fill(Color(hex: 0x101013)).box(182, 66).at(8, 212)
      }
    }
  }

  /// One rectangular card at its true size: the container background (on a card shape) and the look.
  private struct Card: View {
    let state: WidgetState
    let size: CGSize
    let context: LookContext
    var body: some View {
      let shape = RoundedRectangle(cornerRadius: size.height > 60 ? 18 : 12, style: .continuous)
      CardLook(state: state, now: Date(), context: context)
        .frame(width: size.width, height: size.height)
        .background(CardBackdrop(state: state, context: context, shape: shape))
        .clipShape(shape)
    }
  }

  private struct Tag: View {
    let text: String
    var body: some View { T(text.uppercased(), .mono(700), 7.5).colour(Color(hex: 0x62636F)) }
  }

  /// Rectangular sheet: three Smart Stack cards or four face-slot cards.
  private struct CardSheet: View {
    let states: [WidgetState]
    let size: CGSize
    let rendering: WidgetRenderingMode
    var reduced = false
    var body: some View {
      let step: CGFloat = size.height + 12
      let top = (242 - step * CGFloat(states.count) + 12) / 2
      Face(.black) {
        ForEach(Array(states.enumerated()), id: \.offset) { index, state in
          VStack(alignment: .leading, spacing: 1) {
            Tag(text: state.mode.rawValue)
            Card(
              state: state, size: size,
              context: LookContext(rendering: rendering, reduced: reduced, backdrop: rendering == .fullColor))
          }
          .at((198 - size.width) / 2, top + CGFloat(index) * step - 9)
        }
      }
      .environment(\.previewTint, rendering == .accented ? GroupCFixtures.accentTint : nil)
    }
  }

  /// Circular sheet: the seven modes of Today, then Streak and Launch, three a row.
  private struct DialSheet: View {
    let states: [WidgetState]
    let rendering: WidgetRenderingMode
    var body: some View {
      let items: [(String, WidgetState, LookKind)] =
        states.map { ($0.mode.rawValue, $0, LookKind.today) }
        + [("streak", states[0], .streak), ("launch", states[0], .launch)]
      Face(.black) {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
          VStack(spacing: 3) {
            DialLook(state: item.1, kind: item.2, now: Date(), context: LookContext(rendering: rendering))
              .frame(width: 50, height: 50)
            Tag(text: item.0)
          }
          .at(17 + CGFloat(index % 3) * 62, 22 + CGFloat(index / 3) * 70)
        }
      }
      .environment(\.previewTint, rendering == .accented ? GroupCFixtures.accentTint : nil)
    }
  }

  /// Corner sheet: the streak with a stand-in for the system's curved progress label.
  private struct CornerSheet: View {
    let states: [WidgetState]
    let rendering: WidgetRenderingMode
    var body: some View {
      let tint =
        rendering == .accented ? GroupCFixtures.accentTint : rendering == .fullColor ? Ink.lime : .white
      Face(.black) {
        ForEach(Array(states.enumerated()), id: \.offset) { index, state in
          VStack(spacing: 3) {
            ZStack {
              Circle().trim(from: 0.6, to: 0.9).stroke(Color.white.opacity(0.18), lineWidth: 4)
              if WidgetLooks.showsProgress(state) {
                Circle().trim(from: 0.6, to: 0.6 + 0.3 * WidgetLooks.progress(state))
                  .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
              }
              CornerLook(state: state, context: LookContext(rendering: rendering))
                .frame(width: 32, height: 32)
            }
            .frame(width: 52, height: 52)
            Tag(text: state.mode.rawValue)
          }
          .at(14 + CGFloat(index % 3) * 62, 22 + CGFloat(index / 3) * 72)
        }
      }
      .environment(\.previewTint, rendering == .accented ? GroupCFixtures.accentTint : nil)
    }
  }

  /// Inline sheet: the line the system draws in its own font, one per mode.
  private struct InlineSheet: View {
    let states: [WidgetState]
    var body: some View {
      Face(.black) {
        VStack(alignment: .leading, spacing: 4) {
          ForEach(Array(states.enumerated()), id: \.offset) { _, state in
            Tag(text: state.mode.rawValue)
            InlineLook(state: state, now: Date())
              .font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.lime)
              .lineLimit(1).frame(width: 176, alignment: .leading)
          }
        }
        .at(12, 16)
      }
    }
  }
#endif
