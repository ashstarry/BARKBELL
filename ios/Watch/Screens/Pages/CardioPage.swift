// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// W20 — steady cardio after the lifts: the phone's clock, the goal, the heart rate, one key that completes it.
/// Speed and incline are changed on the phone; the wrist has no editor.
struct CardioPage: View {
  @Environment(\.unit) private var unit
  @Environment(\.wrist) private var wrist
  let cardio: Cardio
  let bpm: Double?
  /// The phone's coach. W20 draws no cut-out (the numbers own the screen); kept so the page reads like the others.
  let coach: Coach
  let language: Language

  var body: some View {
    Face {
      TitleLine(text: cardio.name)
      T(Fmt.clock(cardio.elapsed), .anton, 76).colour(Ink.lime).outline(Ink.black, 8)
        .limited(to: 180).at(11, 30)
      if cardio.goal > 0 {
        ProgressBar(fraction: Double(cardio.elapsed) / Double(cardio.goal)).box(98, 7).at(13, 116)
      }
      VStack(alignment: .leading, spacing: 2 * unit) {
        if cardio.goal > 0 {
          T("\(Lex.of.text(language)) \(Fmt.clock(cardio.goal))", .barlow(800), 11, tracking: 0.16)
            .colour(Ink.dim)
        }
        if let bpm {
          HStack(spacing: 5 * unit) {
            HeartGlyph(size: 19, colour: Ink.lime)
            T(Fmt.bpm(bpm), .anton, 22, tracking: 0.02).colour(Ink.lime).outline(Ink.black, 5)
          }
        }
      }
      .at(13, 130)
      Pressable(action: wrist.primary, primary: true) { pressed in
        Slab(CardioWord.done(language), tone: .ghost, pressed: pressed)
      }
      .box(182, 54).at(left: 8, bottom: 8)
    }
  }
}

extension Fmt {
  /// "128" — a heart rate, whole beats.
  static func bpm(_ value: Double) -> String { String(Int(value.rounded())) }
}

/// The key word of W20: `WristWord.done` without its exclamation marks ("DONE", "LISTO").
enum CardioWord {
  static func done(_ language: Language) -> String {
    WristWord.done.text(language).trimmingCharacters(in: CharacterSet(charactersIn: "!¡ "))
  }
}
