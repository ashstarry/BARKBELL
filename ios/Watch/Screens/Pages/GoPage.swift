// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// W08 / W35 — the rest is over: the whole lime screen is the key. The lightning bar runs down the 15 seconds in
/// which starting counts as on time.
struct GoPage: View {
  @Environment(\.unit) private var unit
  @Environment(\.wrist) private var wrist
  /// Seconds left of the 15-second window.
  let remaining: Int
  let next: SetScreen
  let coach: Coach
  var pose: Pose = .shout
  let language: Language
  /// The wrist's own fresh reading; nil shows nothing.
  var bpm: Double? = nil

  static let window = 15

  var body: some View {
    Pressable(action: wrist.primary, primary: true) { pressed in
      Face(backdrop: {
        ZStack {
          Ink.lime
          Rays(cx: 34, cy: 44, from: 0, colour: Color.black.opacity(0.14), band: 7, period: 16)
          Halftone(angle: 20, fade: 60)
        }
      }) {
        HStack(spacing: 5 * unit) {
          GlyphView(glyph: .bolt, size: 13, colour: .black, height: 15)
          T(Fmt.clock(remaining), .anton, 15).colour(.black)
          if let bpm { Pulse(bpm: bpm, colour: .black, outline: nil).padding(.leading, 9 * unit) }
        }
        .at(14, 9)
        bar.box(123, 8).at(13, 30)
        CoachCut(coach: coach, pose: pose, width: 210)
          .box(Design.width, nil, alignment: .topTrailing)  // wider than the canvas: must not widen it
          .at(right: -88, top: 82)
        SoundWord(WristWord.go.text(language), size: 104, colour: .white, outline: 9, shadow: 5)
          .at(6, 50)
        T(Fmt.prescription(next, language), .anton, 30).colour(Ink.ink).outline(Ink.lime, 5)
          .limited(to: 176).at(13, 160)
        T(setLine, .barlow(800), 12.5, tracking: 0.08).colour(Ink.ink).outline(Ink.lime, 4)
          .limited(to: 176).at(14, 196)
        Sticker(Lex.tapAnywhere.text(language), tone: .dark, size: 11, tilt: 0, corner: 8)
          .at(left: 13, bottom: 10)
        TimeTab()
      }
      .brightness(pressed ? -0.06 : 0)
    }
  }

  /// "BACK SQUAT · SET 3/4".
  private var setLine: String {
    let kind = (next.warmup ? Lex.warmup : Lex.set).text(language)
    return "\(next.name.uppercased()) · \(kind) \(next.kindOrdinal)/\(next.kindTotal)"
  }

  private var bar: some View {
    let fraction = CGFloat(min(1, max(0, Double(remaining) / Double(Self.window))))
    return GeometryReader { proxy in
      ZStack(alignment: .leading) {
        Color.black.opacity(0.2)
        Ink.ink.frame(width: proxy.size.width * fraction)
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 4 * unit, style: .continuous))
    .animation(.linear(duration: 1), value: remaining)
    .accessibilityHidden(true)
  }
}
