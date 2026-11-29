// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// W27 — every set is in: no last rest, the coach smirks, the one key is FINISH.
struct AllDonePage: View {
  @Environment(\.wrist) private var wrist
  let name: String
  let coach: Coach
  var pose: Pose = .smirk
  let language: Language

  var body: some View {
    Face(backdrop: {
      ZStack {
        Ink.night
        Rays(cx: 70, cy: 44, from: 6, colour: Ink.lime.opacity(0.16), band: 6, period: 15)
      }
    }) {
      TitleLine(text: name)
      Notch()
      CoachCut(coach: coach, pose: pose, width: 176).at(right: -48, top: 30)
      T(
        WristWord.allIn.text(language).replacingOccurrences(of: " ", with: "\n"), .anton, 38,
        lineHeight: 0.94
      )
      .colour(Ink.lime).outline(Ink.black, 7).limited(to: 124)
      .at(12, 56)
      Pressable(action: wrist.primary, primary: true) { pressed in
        Slab(
          WristWord.finish.text(language), glyph: .flag, pressed: pressed,
          size: language == .spanish ? 23 : 26)
      }
      .box(182, 54).at(left: 8, bottom: 8)
    }
  }
}
