// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// W05 / W06 / W12 / W22 / W23 / W24 / W25 / W28 — the set being done: two number tiles, one key.
struct SetPage: View {
  @Environment(\.wrist) private var wrist
  let model: SetScreen
  var overtime: Int?
  /// The phone's set clock (white window, yellow running late, red late); takes the place of `overtime`.
  var clock: SetClock?
  var onTime = false
  let language: Language
  /// True while the engine asks for the crown-teaching bounce.
  var teaching = false
  /// Commands waiting while the phone is out of reach (W18); nil when the link is fine.
  var link: Int?
  /// Fixtures only: keep the teaching ghosts on screen instead of letting them leave after the bounce.
  var holdTeaching = false
  @State private var bouncing = false

  var body: some View {
    // `unit` is read inside the Face, where it is set.
    Face { Scaled { unit in content(unit) } }
      .onChange(of: teaching, initial: true) { _, asked in
        guard asked, !bouncing else { return }
        bouncing = true
        guard !holdTeaching else { return }
        Task {
          try? await Task.sleep(for: .seconds(1.8))
          bouncing = false
        }
      }
  }

  @ViewBuilder private func content(_ unit: CGFloat) -> some View {
      TitleLine(text: model.name)
      Notch()
      HStack(alignment: .center, spacing: 4 * unit) {
        sticker
        Spacer(minLength: 0)
        badge(unit)
      }
      .box(175, 20).at(11, 33)

      HStack(spacing: 6 * unit) {
        NumberTile(
          label: Fmt.unit(model.unit, language),
          value: model.unit == .bodyweight
            ? Fmt.bodyLoad(model.amountUnit == .seconds ? 0 : model.weight, language) : Fmt.load(model.weight, language),
          on: model.focus == .weight, muted: model.unit == .bodyweight, wide: true,
          ghosts: nil
        )
        .box(98, 113)
        .onTapGesture { wrist.focus(.weight) }
        NumberTile(
          label: model.amountUnit == .seconds
            ? WristWord.seconds.text(language) : Lex.reps.text(language),
          value: String(model.amount), on: model.focus == .amount, muted: false, wide: false,
          ghosts: bouncing && model.focus == .amount
            ? (String(model.amount + step), String(max(1, model.amount - step))) : nil,
          nudge: bouncing && !holdTeaching
        )
        .box(69, 113)
        .onTapGesture { wrist.focus(.amount) }
      }
      .at(8, 59)
      CrownRail().at(184, 73.5)

      // A set added on the wrist has no row on the phone yet: it shows at once, the key waits for it.
      if model.provisional {
        Slab(
          WristWord.log.text(language), glyph: .check, tone: .off,
          size: language == .spanish ? 23 : 26
        )
        .box(182, 54).at(left: 8, bottom: 8)
      } else {
        Pressable(action: wrist.primary, primary: true) { pressed in
          Slab(
            WristWord.log.text(language), glyph: .check, pressed: pressed,
            size: language == .spanish ? 23 : 26)
        }
        .box(182, 54).at(left: 8, bottom: 8)
      }
  }

  private var step: Int { model.amountUnit == .seconds ? 5 : 1 }

  /// "SET 2 / 4", "WARM-UP 1 / 2"; b34: "A2 · 2 / 4" for a superset member (lime), "DROP 1" for a drop (grey).
  @ViewBuilder private var sticker: some View {
    if let drop = model.drop {
      Sticker("\(Lex.drop.text(language)) \(drop + 1)", tone: .grey)
    } else if let tag = model.superset {
      Sticker("\(tag) · \(model.kindOrdinal) / \(model.kindTotal)", tone: .lime)
    } else {
      Sticker(
        "\((model.warmup ? Lex.warmup : Lex.set).text(language)) \(model.kindOrdinal) / \(model.kindTotal)",
        tone: model.warmup ? .paper : .lime)
    }
  }

  @ViewBuilder private func badge(_ unit: CGFloat) -> some View {
    if let link {
      LinkChip(waiting: link, reachable: false, language: language)
    } else if model.provisional {
      Chip(WristWord.waiting.text(language), colour: Ink.yellow, outline: Ink.black)
    } else if model.drop != nil, let weight = model.afterWeight, let amount = model.afterAmount {
      // b34: what the drop comes after, no rest between: "AFTER 47.5 × 8".
      Chip(
        "\(Lex.after.text(language)) "
          + Fmt.bare(weight: weight, amount: amount, unit: model.unit, amountUnit: model.amountUnit, language),
        colour: Ink.dim, size: 11)
    } else if model.noRest, clock.map({ $0.look == .window }) != false, overtime == nil {
      // b34: straight on from the superset partner; the set clock shows again once the set runs late.
      Chip(Lex.noRest.text(language), colour: Ink.lime, size: 11)
    } else if let clock {
      HStack(spacing: 3 * unit) {
        if onTime { GlyphView(glyph: .bolt, size: 11, colour: Ink.lime) }
        SetClockChip(clock: clock, language: language)
      }
    } else if let overtime {
      AlarmChip(text: "+\(Fmt.clock(overtime)) \(WristWord.over.text(language))")
    } else if onTime {
      HStack(spacing: 3 * unit) {
        GlyphView(glyph: .bolt, size: 11, colour: Ink.lime)
        Chip(WristWord.onTime.text(language), colour: Ink.lime)
      }
    } else if model.showCrownHint {
      Sticker(WristWord.crown.text(language) + " ▸", size: 11.5, tilt: 2)
    } else if let previous = Fmt.previous(model, language) {
      Chip("\(WristWord.last.text(language)) \(previous)")
    }
  }
}

/// The phone's three-state set clock, no bigger than the chips beside the set number: paper white counting the set's
/// time down, yellow "+m:ss" once it runs late, red "+m:ss OVER" (the overtime chip's look) two minutes on.
struct SetClockChip: View {
  @Environment(\.unit) private var unit
  let clock: SetClock
  let language: Language
  var body: some View {
    let (fill, letters): (Color, Color) =
      switch clock.look {
      case .window: (Ink.paper, Ink.ink)
      case .runningLate: (Ink.yellow, Ink.ink)
      case .late: (Ink.red, .white)
      }
    HStack(spacing: 4 * unit) {
      T((clock.over ? "+" : "") + Fmt.clock(clock.seconds), .anton, 14, tracking: 0.04).colour(letters)
      if clock.look == .late {
        T(WristWord.over.text(language), .barlow(800), 11.5, tracking: 0.08).colour(letters)
      }
    }
    .padding(.horizontal, 6 * unit).padding(.vertical, 1.5 * unit)
    .background(RoundedRectangle(cornerRadius: 6 * unit, style: .continuous).fill(fill))
    .accessibilityElement(children: .combine)
  }
}

/// `.tile` — one number with its unit; the lit one follows the Digital Crown.
private struct NumberTile: View {
  @Environment(\.unit) private var unit
  let label: String
  let value: String
  let on: Bool
  let muted: Bool
  let wide: Bool
  let ghosts: (String, String)?
  /// Flips to true once to make the figure dip up and down one notch (crown teaching).
  var nudge = false

  /// The mockup's steps: 64 for up to three figures in the wide tile, then 45 (`.m`) and 38 (`.l`);
  /// the narrow tile takes one figure at 64, two at 54, three at 36.
  private var figure: (size: CGFloat, bottom: CGFloat) {
    let count = value.count
    if wide {
      if muted { return (45, 11) }
      return count <= 3 ? (64, 6) : count == 4 ? (45, 11) : (38, 13)
    }
    return count <= 1 ? (64, 6) : count == 2 ? (54, 9) : (36, 14)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 17 * unit, style: .continuous)
    ZStack(alignment: .topLeading) {
      shape.fill(on ? Color(hex: 0x161E03) : Ink.card)
      if on {
        Halftone(colour: Ink.lime.opacity(0.2), dot: 1.3, pitch: 7, angle: 200, fade: 46)
          .clipShape(shape)
      }
      shape.strokeBorder(on ? Ink.lime : Ink.line, lineWidth: (on ? 3 : 2.5) * unit)
      T(label, .barlow(800), 12, tracking: 0.14).colour(on ? Ink.lime : Ink.dim)
        .offset(x: 10 * unit, y: 8 * unit)
      if on {
        GlyphView(glyph: .crownArrows, size: 13, colour: Ink.lime, height: 18)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
          .offset(x: -7 * unit, y: 7 * unit)
      }
      if let ghosts {
        T(ghosts.0, .anton, 30).colour(Ink.lime.opacity(0.38)).offset(x: 40 * unit, y: 26 * unit)
        T(ghosts.1, .anton, 30).colour(Ink.lime.opacity(0.38))
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
          .offset(x: 42 * unit, y: -8 * unit)
      }
      T(value, .anton, figure.size, lineHeight: 0.95)
        .colour(muted ? Color(hex: 0x62636F) : on ? Ink.lime : Ink.text)
        .limited(to: wide ? 82 : 54)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .offset(x: 9 * unit, y: -figure.bottom * unit)
        .phaseAnimator([0.0, -7, 0, 7, 0], trigger: nudge) { view, shift in
          view.offset(y: shift * unit)
        } animation: { _ in .snappy(duration: 0.22) }
        .id(value)
        .transition(.opacity.combined(with: .scale(scale: 0.86, anchor: .bottomLeading)))
    }
    .animation(.snappy(duration: 0.14), value: value)
    .animation(.easeOut(duration: 0.25), value: ghosts != nil)
    .contentShape(shape)
    .accessibilityElement()
    .accessibilityLabel(Text("\(label) \(value)"))
    .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
  }
}
