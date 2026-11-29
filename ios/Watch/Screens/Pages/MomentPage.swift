// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// W02 / W09 / W10 / W11 — the full-screen splashes. They come and go by themselves (the host removes them);
/// only the nag (W11) is a key: tapping it starts the set.
struct MomentPage: View {
  @Environment(\.wrist) private var wrist
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let model: MomentScreen
  /// The workout's name, for the sticker of W02.
  let workout: String
  /// The unit label of the record's load ("KG", "LB").
  let loadUnit: String
  let language: Language
  @State private var entered = false

  private var shown: Bool { entered || reduceMotion }

  var body: some View {
    content
      .onAppear {
        guard !reduceMotion else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.52)) { entered = true }
      }
  }

  @ViewBuilder private var content: some View {
    switch model.word {
    case .card: card
    case .record: record
    case .hey, .moveIt: nag
    default: join
    }
  }

  /// W02 — the phone started the workout: lime flash, the coach shouts.
  private var join: some View {
    Face(backdrop: {
      ZStack {
        Ink.lime
        Rays(cx: 60, cy: 62, from: 0, colour: Color.black.opacity(0.13), band: 7, period: 16)
        Halftone(angle: 160, fade: 55)
      }
    }) {
      CoachCut(coach: model.coach, pose: model.pose, width: 236).slide(shown, x: -10)
        .overhang(.topLeading).at(-10, 62)
      // Under the sound word: the splash word wins the 1.2 seconds it is on screen.
      TimeTab()
      SoundWord(model.word.text(language), size: 62, colour: .white, outline: 7).pop(shown).at(10, 40)
      if !workout.isEmpty {
        Sticker(workout.uppercased(), tone: .dark, size: 13, tilt: 3)
          .at(right: 12, bottom: 14)
      }
    }
  }

  /// W09 — a card went into today's pack: the burst, the pack, one card back.
  private var card: some View {
    Face(backdrop: {
      ZStack {
        Ink.night
        Rays(cx: 50, cy: 46, from: 4, colour: Ink.lime.opacity(0.2), band: 6, period: 15)
      }
    }) {
      Burst().fill(Ink.ink).box(186, 176).at(12, 27)
      Burst().fill(Ink.lime).box(186, 176).at(8, 22)
      Group {
        PackArt(width: 128, tilt: -12).at(30, 48)
        CardBack(width: 62, tilt: 13).at(108, 64)
      }
      .slide(shown, y: 10)
      SoundWord(model.word.text(language), size: 50).pop(shown).at(8, 26)
      if let count = cardCount {
        T(count, .anton, 24).colour(Ink.text).outline(Ink.black, 6).atCentre(bottom: 36)
      }
      T(MomentWord.inTodaysPack.text(language), .barlow(800), 12.5, tracking: 0.08)
        .colour(Ink.lime).limited(to: 180).atCentre(bottom: 15)
    }
  }

  /// W10 — a new record: the one yellow screen, the coach proud, the load on a black tag.
  private var record: some View {
    Face(backdrop: {
      ZStack {
        Ink.yellow
        Rays(cx: 50, cy: 60, from: 0, colour: Color.black.opacity(0.12), band: 7, period: 16)
        Halftone(angle: 180, fade: 50)
      }
    }) {
      CoachCut(coach: model.coach, pose: model.pose, width: 214).slide(shown, x: -10)
        .overhang(.topLeading).at(-8, 74)
      TimeTab()
      SoundWord(model.word.text(language), size: 58, colour: .white, outline: 7).pop(shown).at(8, 40)
      if let value = model.value {
        LoadTag(text: "\(Fmt.load(value, language)) \(loadUnit)").at(right: 10, bottom: 12)
      }
    }
  }

  /// W11 — the coach on the phone is nagging: red screen, how far over the rest is; a tap starts the set.
  private var nag: some View {
    Pressable(action: wrist.primary, primary: true) { pressed in
      Face(backdrop: {
        ZStack {
          Ink.red
          Rays(cx: 62, cy: 60, from: 0, colour: Color.black.opacity(0.16), band: 7, period: 16)
        }
      }) {
        CoachCut(coach: model.coach, pose: model.pose, width: 220).slide(shown, x: 12).overhang(.topTrailing)
          .at(right: -84, top: 70)
        SoundWord(model.word.text(language), size: 54).pop(shown).at(8, 38)
        if let value = model.value {
          T("+" + Fmt.clock(Int(value)), .anton, 50).colour(.white).outline(Ink.ink, 7).at(12, 96)
        }
        T(Lex.overRest.text(language), .barlow(800), 12.5, tracking: 0.08)
          .colour(.white).outline(Ink.ink, 4).at(14, 150)
        TapTag(text: Lex.tapGo.text(language)).at(left: 13, bottom: 10)
      }
      .brightness(pressed ? -0.08 : 0)
    }
  }

  private var cardCount: String? {
    guard let total = model.ofCards, let value = model.value else { return nil }
    return "\(Int(value)) \(Lex.of.text(language)) \(total)"
  }
}

extension View {
  /// Art wider than the canvas must not widen it: that would push everything placed from the right off the glass.
  fileprivate func overhang(_ alignment: Alignment) -> some View {
    box(Design.width, nil, alignment: alignment)
  }
  /// The sound word's entrance: it lands from a little larger than life.
  fileprivate func pop(_ shown: Bool) -> some View {
    scaleEffect(shown ? 1 : 1.35).opacity(shown ? 1 : 0)
  }
  /// Art slides the last few points into place.
  fileprivate func slide(_ shown: Bool, x: CGFloat = 0, y: CGFloat = 0) -> some View {
    Scaled { unit in
      self.offset(x: shown ? 0 : x * unit, y: shown ? 0 : y * unit)
    }
  }
}

/// The record's load: black tag, yellow figures, a white hard shadow.
private struct LoadTag: View {
  @Environment(\.unit) private var unit
  let text: String
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12 * unit, style: .continuous)
    T(text, .anton, 26).colour(Ink.yellow).limited(to: 150)
      .padding(.horizontal, 10 * unit).padding(.top, 5 * unit).padding(.bottom, 6 * unit)
      .background(shape.fill(Ink.ink))
      .background(shape.fill(Color.white).offset(x: 3 * unit, y: 3 * unit))
      .rotationEffect(.degrees(-3))
  }
}

/// The nag's "TAP = GO" tag: a black sticker with white letters and edge, upright.
private struct TapTag: View {
  @Environment(\.unit) private var unit
  let text: String
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8 * unit, style: .continuous)
    T(text, .barlow(800), 11, tracking: 0.09).colour(.white)
      .padding(.horizontal, 9 * unit).padding(.vertical, 5 * unit)
      .background(shape.fill(Ink.ink))
      .overlay(shape.strokeBorder(Color.white, lineWidth: 2 * unit))
  }
}

/// Words of the splashes that neither `WristWord` nor `Lex` has.
private enum MomentWord {
  case inTodaysPack
  func text(_ language: Language) -> String {
    switch self {
    case .inTodaysPack: language == .english ? "IN TODAY’S PACK" : "EN EL SOBRE DE HOY"
    }
  }
}
