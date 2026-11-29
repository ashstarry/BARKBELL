// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// W07 / W36 — resting: the countdown, the next set, the coach checking the watch, the wrist's heart rate small
/// beside the sticker. W19 when the wrist is down (no heart rate there: nothing personal on a dimmed face).
struct RestPage: View {
  @Environment(\.wrist) private var wrist
  let remaining: Int, total: Int
  let next: SetScreen
  let coach: Coach
  let pose: Pose
  let language: Language
  var dimmed = false
  /// The wrist's own fresh reading; nil shows nothing.
  var bpm: Double? = nil

  var body: some View {
    // `unit` is read inside the Face, where it is set.
    Face { Scaled { unit in if dimmed { asleep(unit) } else { awake(unit) } } }
  }

  @ViewBuilder private func awake(_ unit: CGFloat) -> some View {
      HStack(spacing: 9 * unit) {
        Sticker(WristWord.rest.text(language))
        if let bpm { Pulse(bpm: bpm) }
      }
      .at(14, 9)
      CoachCut(coach: coach, pose: pose, width: 184).at(right: -74, top: 80)
      CrownTab().at(right: 0, top: 34)
      T(Fmt.clock(remaining), .anton, 78).colour(Ink.lime).outline(Ink.black, 8).at(11, 32)
      ZStack(alignment: .leading) {
        Capsule().fill(Color(hex: 0x23232C))
        Capsule().fill(Ink.lime)
          .frame(width: 98 * unit * CGFloat(min(1, max(0, Double(remaining) / Double(max(total, 1))))))
      }
      .clipShape(Capsule())
      .overlay(Capsule().inset(by: -1 * unit).stroke(Ink.black, lineWidth: 2 * unit))
      .box(98, 7).at(13, 118)
      .animation(.linear(duration: 1), value: remaining)
      nextBlock(unit, top: 133, small: Ink.dim, big: Ink.text, outlined: true)
      Pressable(action: wrist.primary, primary: true) { pressed in
        Slab(WristWord.goNow.text(language), tone: .ghost, pressed: pressed)
      }
      .box(182, 54).at(left: 8, bottom: 8)
  }

  /// Wrist down: outlined numerals and the next set only — no coach, no key, no bright area.
  @ViewBuilder private func asleep(_ unit: CGFloat) -> some View {
      Sticker(WristWord.rest.text(language), tone: .mute).at(14, 9).opacity(0.75)
      T(Fmt.clock(remaining), .anton, 78).colour(.clear).outline(Color(hex: 0x8E9F4F), 1.6).at(11, 32)
      nextBlock(unit, top: 128, small: Color(hex: 0x62636F), big: Color(hex: 0x8A8B96), outlined: false)
  }

  private func nextBlock(_ unit: CGFloat, top: CGFloat, small: Color, big: Color, outlined: Bool) -> some View {
    VStack(alignment: .leading, spacing: 2 * unit) {
      T(WristWord.next.text(language), .barlow(800), 11, tracking: 0.16).colour(small)
      let line = T(Fmt.prescription(next, language), .anton, 22, tracking: 0.02).colour(big)
        .limited(to: 120)
      if outlined { line.outline(Ink.black, 5) } else { line }
    }
    .at(13, top)
  }
}

/// `.crowntab` — the lime tab under the Digital Crown: turning it moves the rest by 15 seconds.
private struct CrownTab: View {
  @Environment(\.unit) private var unit
  var body: some View {
    HStack(spacing: 3 * unit) {
      GlyphView(glyph: .crownArrows, size: 9, colour: Ink.ink, height: 12)
      T("±15s", .barlow(800), 12, tracking: 0.04).colour(Ink.ink)
      Canvas { context, size in
        var y: CGFloat = 0
        let step = 2.5 * unit
        var dark = true
        while y < size.height {
          context.fill(
            Path(CGRect(x: 0, y: y, width: size.width, height: step)),
            with: .color(dark ? Ink.ink : Color(hex: 0x6F9A00)))
          y += step
          dark.toggle()
        }
      }
      .frame(width: 5 * unit, height: 18 * unit)
      .clipShape(Capsule())
      .padding(.leading, 3 * unit)
    }
    .padding(.leading, 8 * unit).padding(.trailing, 7 * unit).padding(.vertical, 4 * unit)
    .background(
      UnevenRoundedRectangle(
        topLeadingRadius: 10 * unit, bottomLeadingRadius: 10 * unit, bottomTrailingRadius: 0,
        topTrailingRadius: 0, style: .continuous
      ).fill(Ink.lime)
    )
    .accessibilityHidden(true)
  }
}
