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
  /// b34: a superset's round rest ("ROUND REST") or a risky pair's reset ("RESET"); nil for the ordinary rest.
  var kind: RestKind? = nil
  /// b34: the quiet "↘ DROP 37.5?" key after a move's last set (in place of the next set); nil shows the next set.
  var offer: DropOffer? = nil
  /// The load unit of the offered drop's move (body-weight moves say BW).
  var offerUnit: LoadUnit = .kg

  private var title: String {
    switch kind {
    case .round?: Lex.roundRest.text(language)
    case .gap?: Lex.reset.text(language)
    default: WristWord.rest.text(language)
    }
  }

  var body: some View {
    // `unit` is read inside the Face, where it is set.
    Face { Scaled { unit in if dimmed { asleep(unit) } else { awake(unit) } } }
  }

  @ViewBuilder private func awake(_ unit: CGFloat) -> some View {
      HStack(spacing: 9 * unit) {
        Sticker(title)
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
      if let offer {
        DropKey(offer: offer, loadUnit: offerUnit, language: language)
          .at(12, 133)
      } else {
        nextBlock(unit, top: 133, small: Ink.dim, big: Ink.text, outlined: true)
      }
      Pressable(action: wrist.primary, primary: true) { pressed in
        Slab(WristWord.goNow.text(language), tone: .ghost, pressed: pressed)
      }
      .box(182, 54).at(left: 8, bottom: 8)
  }

  /// Wrist down: outlined numerals and the next set only — no coach, no key, no bright area.
  @ViewBuilder private func asleep(_ unit: CGFloat) -> some View {
      Sticker(title, tone: .mute).at(14, 9).opacity(0.75)
      T(Fmt.clock(remaining), .anton, 78).colour(.clear).outline(Color(hex: 0x8E9F4F), 1.6).at(11, 32)
      nextBlock(unit, top: 128, small: Color(hex: 0x62636F), big: Color(hex: 0x8A8B96), outlined: false)
  }

  private func nextBlock(_ unit: CGFloat, top: CGFloat, small: Color, big: Color, outlined: Bool) -> some View {
    VStack(alignment: .leading, spacing: (next.superset == nil ? 2 : 0) * unit) {
      if let tag = next.superset {
        // b34: the partner comes next: "NEXT · A1", then its name and numbers ("SQUAT 60 × 8").
        T("\(WristWord.next.text(language)) · \(tag)", .barlow(700), 10, tracking: 0.16).colour(small)
        let line = T(
          "\(next.name.uppercased()) "
            + Fmt.bare(weight: next.weight, amount: next.amount, unit: next.unit, amountUnit: next.amountUnit, language),
          .anton, 18, tracking: 0.02
        ).colour(big)
        .limited(to: 150)
        line
      } else {
        T(WristWord.next.text(language), .barlow(800), 11, tracking: 0.16).colour(small)
        let line = T(Fmt.prescription(next, language), .anton, 22, tracking: 0.02).colour(big)
          .limited(to: 120)
        if outlined { line.outline(Ink.black, 5) } else { line }
      }
    }
    // b34 W2: the longer partner line sits on a black card over the coach (the mock-up's cover), not outlined.
    .padding(.horizontal, next.superset == nil || !outlined ? 0 : 3 * unit)
    .padding(.vertical, next.superset == nil || !outlined ? 0 : 1 * unit)
    .background(next.superset == nil || !outlined ? Color.clear : Ink.black)
    .at(next.superset == nil || !outlined ? 13 : 10, next.superset == nil || !outlined ? top : top - 1)
  }
}

/// b34 W3 — the quiet "↘ DROP 37.5?" key after a move's last set while its rest runs: grey, dashed, never red. A tap
/// hangs one drop under that set; the rest ends and the drop is next, no rest.
private struct DropKey: View {
  @Environment(\.unit) private var unit
  @Environment(\.wrist) private var wrist
  let offer: DropOffer
  let loadUnit: LoadUnit
  let language: Language
  var body: some View {
    let load = loadUnit == .bodyweight ? Fmt.bodyLoad(offer.weight, language) : Fmt.load(offer.weight, language)
    let shape = RoundedRectangle(cornerRadius: 16 * unit, style: .continuous)
    Button {
      wrist.submit(.addDrop, offer.row)
    } label: {
      HStack(spacing: 3 * unit) {
        DropGlyph(colour: Color(hex: 0xCFD0D8)).frame(width: 13 * unit, height: 13 * unit)
        // "DROP 37.5?" / "¿BAJADA 37,5?" (COPY-008).
        T(
          (language == .spanish ? "¿" : "") + "\(Lex.drop.text(language)) \(load)?", .anton, 15, tracking: 0.04
        ).colour(Color(hex: 0xCFD0D8))
        .limited(to: 104)
      }
      .padding(.horizontal, 8 * unit)
      .frame(minWidth: 100 * unit, minHeight: 32 * unit, maxHeight: 32 * unit)
      .background(shape.fill(Color(hex: 0x1C1C24)))
      .overlay(
        shape.inset(by: 1 * unit)
          .stroke(Color(hex: 0x55566A), style: StrokeStyle(lineWidth: 2 * unit, dash: [4 * unit, 3 * unit])))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text("\(Lex.drop.text(language)) \(load)"))
  }
}

/// b34: the drop arrow (down and to the right: lighter, no rest) — the mock-up's 24-unit path.
struct DropGlyph: View {
  var colour: Color
  var body: some View {
    GeometryReader { proxy in
      let s = proxy.size.width / 24
      Path { path in
        path.move(to: CGPoint(x: 6 * s, y: 7 * s))
        path.addLine(to: CGPoint(x: 17 * s, y: 18 * s))
        path.move(to: CGPoint(x: 17 * s, y: 9.5 * s))
        path.addLine(to: CGPoint(x: 17 * s, y: 18 * s))
        path.addLine(to: CGPoint(x: 8.5 * s, y: 18 * s))
      }
      .stroke(colour, style: StrokeStyle(lineWidth: 3.2 * s, lineCap: .round, lineJoin: .round))
    }
    .accessibilityHidden(true)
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
