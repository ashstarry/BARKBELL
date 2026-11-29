// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// W29 / W30 — Tabata and EMOM. Read from arm's length: the phase and the seconds left are huge, the round sits
/// bottom left and the heart rate bottom right. The phone owns the schedule; no key ends an interval on the wrist.
///
/// Phases: prep (get set, then the 3-2-1 count-in), work (the lime screen), rest (black and paper, three dots
/// light up during the last three seconds), paused (everything grey) and done.
struct IntervalPage: View {
  @Environment(\.unit) private var unit
  let model: IntervalScreen
  /// The block's name for the title line ("TABATA", "EMOM"); empty draws none.
  var title: String = ""
  let coach: Coach
  let language: Language

  var body: some View {
    if model.phase == .done {
      done
    } else if model.paused {
      timer(backdrop: Color.black, sticker: Sticker(IntervalWord.paused.text(language), tone: .mute, size: 15),
        figure: Color(hex: 0x62636F), rounds: Color(hex: 0x62636F), heart: Color(hex: 0x62636F), ink: Ink.text)
    } else {
      switch model.phase {
      case .work: work
      case .rest:
        timer(backdrop: Color.black, sticker: Sticker(WristWord.rest.text(language), tone: .paper, size: 15),
          figure: Ink.paper, rounds: Ink.dim, heart: Ink.lime, ink: Ink.text)
      default:
        timer(backdrop: Color.black, sticker: Sticker(IntervalWord.ready.text(language), tone: .lime, size: 15),
          figure: Ink.lime, rounds: Ink.dim, heart: Ink.lime, ink: Ink.text)
      }
    }
  }

  /// "14", "03"; minutes and seconds once a phase runs past 99 seconds.
  private var seconds: String {
    let left = max(0, model.secondsLeft)
    return left < 100 ? String(format: "%02d", left) : Fmt.clock(left)
  }
  private var rounds: String { "\(model.round) / \(model.total)" }

  private var work: some View {
    Face(backdrop: {
      ZStack {
        Ink.lime
        Rays(cx: 50, cy: 52, colour: Color.black.opacity(0.12))
      }
    }) {
      TimeTab()
      if !title.isEmpty { TitleLine(text: title, colour: Color.black) }
      SoundWord(WristWord.work.text(language), size: 46, colour: .white, outline: 6, limit: 170).at(12, 30)
      figure(Ink.ink)
      bottomRow(rounds: Ink.ink, heart: Ink.ink)
    }
  }

  private func timer(
    backdrop: Color, sticker: Sticker, figure colour: Color, rounds: Color, heart: Color, ink: Color
  ) -> some View {
    Face(backdrop) {
      if !title.isEmpty { TitleLine(text: title, colour: ink) }
      sticker.at(14, 36)
      figure(colour)
      bottomRow(rounds: rounds, heart: heart)
      if let countIn = model.countIn, !model.paused { CountInDots(lit: 4 - countIn).atCentre(top: 196) }
    }
  }

  private func figure(_ colour: Color) -> some View {
    T(seconds, .anton, seconds.count > 2 ? 84 : 118).colour(colour).aligned(.center).limited(to: 182)
      .box(198, 118).atCentre(top: 74)
      .accessibilityLabel(Text(seconds))
  }

  @ViewBuilder private func bottomRow(rounds colour: Color, heart: Color) -> some View {
    T(rounds, .anton, 26).colour(colour).at(left: 14, bottom: 14)
    if let bpm = model.bpm {
      HStack(spacing: 3 * unit) {
        HeartGlyph(size: 12, colour: heart)
        Chip(Fmt.bpm(bpm), colour: heart, size: 13)
      }
      .at(right: 16, bottom: 18)
    }
  }

  /// All rounds done: the long buzz plays and the phone moves on to the finish; until then, a proud coach.
  private var done: some View {
    Face(backdrop: {
      ZStack {
        Ink.night
        Rays(cx: 34, cy: 44, colour: Ink.lime.opacity(0.1))
      }
    }) {
      if !title.isEmpty { TitleLine(text: title) }
      CoachCut(coach: coach, pose: .proud, width: 190).at(right: -70, top: 66)
      SoundWord(WristWord.done.text(language), size: 58, colour: Ink.lime, outline: 7, shadow: 4, limit: 176)
        .at(10, 40)
      T(rounds, .anton, 26).colour(Ink.lime).outline(Ink.black, 5).at(left: 14, bottom: 14)
    }
  }
}

/// The three count-in dots before the next WORK: one lights per click (3, 2, 1).
private struct CountInDots: View {
  @Environment(\.unit) private var unit
  let lit: Int
  var body: some View {
    HStack(spacing: 6 * unit) {
      ForEach(0..<3, id: \.self) { index in
        Circle()
          .fill(index < lit ? Ink.lime : Color.clear)
          .overlay(Circle().strokeBorder(index < lit ? Ink.lime : Color(hex: 0x3A3B46), lineWidth: 1.5 * unit))
          .frame(width: 9 * unit, height: 9 * unit)
      }
    }
    .accessibilityHidden(true)
  }
}

/// Fixed words of the interval page beyond `WristWord` / `Lex`.
private enum IntervalWord {
  case ready, paused
  func text(_ language: Language) -> String {
    let pair: (String, String) =
      switch self {
      case .ready: ("GET SET", "PREPÁRATE")
      case .paused: ("PAUSED", "EN PAUSA")
      }
    return language == .english ? pair.0 : pair.1
  }
}
