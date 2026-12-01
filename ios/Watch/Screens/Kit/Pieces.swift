// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

// The shared pieces of watch.css, one type per CSS class. Sizes in design points.

/// `.sticker` — a slanted label. 22 pt high at the default size.
struct Sticker: View {
  enum Tone { case lime, red, yellow, paper, dark, mute, grey }
  @Environment(\.unit) private var unit
  let text: String
  var tone: Tone = .lime
  var size: CGFloat = 12
  var tilt: Double = -3
  var corner: CGFloat = 0
  init(_ text: String, tone: Tone = .lime, size: CGFloat = 12, tilt: Double = -3, corner: CGFloat = 0) {
    self.text = text
    self.tone = tone
    self.size = size
    self.tilt = tilt
    self.corner = corner
  }
  private var fill: Color {
    switch tone {
    case .lime: Ink.lime
    case .red: Ink.red
    case .yellow: Ink.yellow
    case .paper: Ink.paper
    case .dark, .mute: Color(hex: 0x1C1C22)
    // b34: a drop's tag — neutral grey, never red (red is for warnings only).
    case .grey: Color(hex: 0xCFD0D8)
    }
  }
  private var letters: Color {
    switch tone {
    case .red: .white
    case .dark: Ink.lime
    case .mute: Color(hex: 0xB9BAC6)
    default: Ink.ink
    }
  }
  private var edge: Color {
    switch tone {
    case .dark: Ink.lime
    case .mute: Color(hex: 0x62636F)
    default: Ink.ink
    }
  }
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: corner * unit, style: .continuous)
    T(text, .barlow(800), size, tracking: 0.09).colour(letters)
      .padding(.horizontal, 9 * unit).padding(.vertical, 5 * unit)
      .background(shape.fill(fill))
      .overlay(shape.strokeBorder(edge, lineWidth: 2 * unit))
      .background(
        shape.fill(Color.white.opacity(tone == .dark || tone == .mute ? 0 : 0.16))
          .offset(x: 2 * unit, y: 2 * unit)
      )
      .rotationEffect(.degrees(tilt))
  }
}

/// `.chip` — a small caps label. `outline` draws the black comic outline used over artwork.
struct Chip: View {
  @Environment(\.unit) private var unit
  let text: String
  var colour: Color = Ink.dim
  var size: CGFloat = 11.5
  var outline: Color?
  var outlineWidth: CGFloat = 4
  init(_ text: String, colour: Color = Ink.dim, size: CGFloat = 11.5, outline: Color? = nil, outlineWidth: CGFloat = 4) {
    self.text = text
    self.colour = colour
    self.size = size
    self.outline = outline
    self.outlineWidth = outlineWidth
  }
  var body: some View {
    let label = T(text, .barlow(800), size, tracking: 0.08).colour(colour)
    if let outline { label.outline(outline, outlineWidth) } else { label }
  }
}
/// `.chip.red` — the overtime clock on the set page.
struct AlarmChip: View {
  @Environment(\.unit) private var unit
  let text: String
  var fill: Color = Ink.red
  var letters: Color = .white
  var body: some View {
    T(text, .barlow(800), 11.5, tracking: 0.08).colour(letters)
      .padding(.horizontal, 6 * unit).padding(.vertical, 3 * unit)
      .background(RoundedRectangle(cornerRadius: 6 * unit, style: .continuous).fill(fill))
  }
}

/// Small line icons used inside buttons (24 × 24 view box, as in the mockup's inline SVG).
enum Glyph {
  case check, flag, plus, undo, bolt, crownArrows
  func path(in rect: CGRect) -> Path {
    let s = rect.width / 24
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
    var path = Path()
    switch self {
    case .check:
      path.move(to: p(4, 12.5)); path.addLine(to: p(9.5, 18)); path.addLine(to: p(20, 6.5))
    case .flag:
      path.move(to: p(5, 21)); path.addLine(to: p(5, 4)); path.addLine(to: p(17, 4))
      path.addLine(to: p(14.5, 8.5)); path.addLine(to: p(17, 13)); path.addLine(to: p(5, 13))
    case .plus:
      path.move(to: p(12, 4)); path.addLine(to: p(12, 20)); path.move(to: p(4, 12)); path.addLine(to: p(20, 12))
    case .undo:
      path.move(to: p(9, 7)); path.addLine(to: p(4, 12)); path.addLine(to: p(9, 17))
      path.move(to: p(4, 12)); path.addLine(to: p(15, 12))
      path.addArc(center: p(15, 17), radius: 5 * s, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
      path.addLine(to: p(12, 22))
    case .bolt:
      path.move(to: p(14, 1)); path.addLine(to: p(4, 14)); path.addLine(to: p(10, 14)); path.addLine(to: p(9, 23))
      path.addLine(to: p(19, 10)); path.addLine(to: p(13, 10)); path.closeSubpath()
    case .crownArrows:
      path.move(to: p(12, 1)); path.addLine(to: p(20, 10)); path.addLine(to: p(4, 10)); path.closeSubpath()
      path.move(to: p(12, 23)); path.addLine(to: p(4, 14)); path.addLine(to: p(20, 14)); path.closeSubpath()
    }
    return path
  }
  var filled: Bool { self == .bolt || self == .crownArrows }
}
struct GlyphView: View {
  @Environment(\.unit) private var unit
  let glyph: Glyph
  var size: CGFloat = 20
  var colour: Color = Ink.ink
  var weight: CGFloat = 3.4
  var height: CGFloat?
  var body: some View {
    GeometryReader { proxy in
      let rect = CGRect(origin: .zero, size: proxy.size)
      if glyph.filled {
        glyph.path(in: rect).fill(colour)
      } else {
        glyph.path(in: rect).stroke(
          colour, style: StrokeStyle(lineWidth: weight * unit * size / 20, lineCap: .round, lineJoin: .round))
      }
    }
    .frame(width: size * unit, height: (height ?? size) * unit)
  }
}

/// `.slab` — the one big key of a screen. 54 pt high; give it its width with `.box(182, 54)`.
struct Slab: View {
  enum Tone { case lime, ghost, paper, red, off }
  @Environment(\.unit) private var unit
  let title: String
  var glyph: Glyph?
  var tone: Tone = .lime
  var pressed = false
  var size: CGFloat = 26
  init(_ title: String, glyph: Glyph? = nil, tone: Tone = .lime, pressed: Bool = false, size: CGFloat = 26) {
    self.title = title
    self.glyph = glyph
    self.tone = tone
    self.pressed = pressed
    self.size = size
  }
  private var fill: Color {
    switch tone {
    case .lime: Ink.lime
    case .ghost: Color(hex: 0x10140A)
    case .paper: Ink.paper
    case .red: Ink.red
    case .off: Color(hex: 0x1B1B21)
    }
  }
  private var letters: Color {
    switch tone {
    case .ghost: Ink.lime
    case .red: .white
    case .off: Color(hex: 0x62636F)
    default: Ink.ink
    }
  }
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 22 * unit, style: .continuous)
    let solid = tone == .lime || tone == .paper || tone == .red
    ZStack {
      shape.fill(fill)
      if solid {
        // inset 0 -6px 0 rgba(0,0,0,.2): the darker lip along the bottom edge
        shape.fill(Color.black.opacity(tone == .paper ? 0.16 : tone == .red ? 0.22 : 0.2))
          .mask(
            shape.fill(Color.white).overlay(
              shape.fill(Color.black).offset(y: -6 * unit).blendMode(.destinationOut)
            ).compositingGroup())
      }
      shape.strokeBorder(
        tone == .ghost ? Ink.lime : tone == .off ? Ink.line : Ink.ink,
        lineWidth: (tone == .off ? 2 : 2.5) * unit)
      HStack(spacing: 7 * unit) {
        if let glyph { GlyphView(glyph: glyph, colour: letters) }
        T(title, .anton, size, tracking: 0.04).colour(letters).limited(to: glyph == nil ? 166 : 138)
      }
      .offset(y: (solid ? -1.5 : 0) * unit)
    }
    .overlay(
      shape.inset(by: -0.75 * unit).stroke(Ink.lime.opacity(tone == .lime ? 0.4 : 0), lineWidth: 1.5 * unit)
    )
    .brightness(pressed ? -0.12 : 0)
    .scaleEffect(pressed ? 0.97 : 1)
  }
}

/// `.key` — a secondary key on the controls page. 54 pt high.
struct Key: View {
  enum Tone { case plain, care, warn, off }
  @Environment(\.unit) private var unit
  let title: String
  var glyph: Glyph?
  var tone: Tone = .plain
  var pressed = false
  init(_ title: String, glyph: Glyph? = nil, tone: Tone = .plain, pressed: Bool = false) {
    self.title = title
    self.glyph = glyph
    self.tone = tone
    self.pressed = pressed
  }
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 18 * unit, style: .continuous)
    let letters: Color =
      switch tone {
      case .plain: Ink.text
      case .care: Ink.paper
      case .warn: Ink.yellow
      case .off: Color(hex: 0x62636F)
      }
    let edge: Color =
      switch tone {
      case .plain: Color(hex: 0x34343F)
      case .care: Color(hex: 0x5A5138)
      case .warn: Color(hex: 0x6B5A00)
      case .off: Ink.line
      }
    ZStack {
      shape.fill(tone == .care ? Color(hex: 0x221E14) : Color(hex: 0x17171D))
      shape.strokeBorder(edge, lineWidth: 2 * unit)
      HStack(spacing: 6 * unit) {
        if let glyph { GlyphView(glyph: glyph, size: 18, colour: letters) }
        T(title, .anton, tone == .care ? 17 : 19, tracking: 0.04).colour(letters)
      }
    }
    .brightness(pressed ? 0.08 : 0)
    .scaleEffect(pressed ? 0.97 : 1)
  }
}

/// A button whose label is drawn by the caller from the pressed state; the whole frame is the touch target.
struct Pressable<Label: View>: View {
  let action: () -> Void
  var primary = false
  @ViewBuilder let label: (Bool) -> Label
  private struct Style: ButtonStyle {
    let label: (Bool) -> Label
    func makeBody(configuration: Configuration) -> some View {
      label(configuration.isPressed).contentShape(Rectangle())
    }
  }
  var body: some View {
    let button = Button(action: action) { EmptyView() }.buttonStyle(Style(label: label))
    if primary, #available(watchOS 11, *) {
      button.handGestureShortcut(.primaryAction)
    } else {
      button
    }
  }
}

/// `.title` — the exercise or workout name beside the system clock.
struct TitleLine: View {
  @Environment(\.unit) private var unit
  let text: String
  var colour: Color = Ink.text
  var body: some View {
    T(text.uppercased(), .anton, 17, lineHeight: 1.15, tracking: 0.03).colour(colour)
      .limited(to: Self.room(unit))
      .at(19, 11)
  }
  /// Design points the title may take. The system time keeps about the same size in screen points on every watch,
  /// so on a small one it takes a bigger share of the canvas: leave it `clock` screen points at the right (its
  /// widest "12:59" and a small gap), and never more than the 45 mm mock-up's 124 design points.
  static func room(_ unit: CGFloat) -> CGFloat {
    let clock: CGFloat = 56
    return min(124, Design.width - 19 - clock / max(unit, 0.5))
  }
}

/// A small chevron at the foot of a scrolling page's first screen: there is more below. It sits in the content, so
/// it scrolls away with the first screen as soon as the crown is turned.
struct MoreBelow: View {
  @Environment(\.unit) private var unit
  var colour: Color = Ink.lime
  var body: some View {
    let chevron = Path { path in
      path.move(to: CGPoint(x: 1, y: 1))
      path.addLine(to: CGPoint(x: 8, y: 7))
      path.addLine(to: CGPoint(x: 15, y: 1))
    }
    .applying(CGAffineTransform(scaleX: unit, y: unit))
    ZStack {
      chevron.stroke(Ink.black, style: StrokeStyle(lineWidth: 6 * unit, lineCap: .round, lineJoin: .round))
      chevron.stroke(colour, style: StrokeStyle(lineWidth: 2.5 * unit, lineCap: .round, lineJoin: .round))
    }
    .frame(width: 16 * unit, height: 8 * unit)
    .accessibilityHidden(true)
  }
}

/// `.notch` — the mark on the edge that says "there is a page over here".
struct Notch: View {
  @Environment(\.unit) private var unit
  var trailing = false
  var body: some View {
    let bar = Capsule().fill(Color(hex: 0x4A4B58)).box(3, 34)
    if trailing { bar.at(right: 2, top: 98) } else { bar.at(2, 98) }
  }
}

/// A coach cut-out with the mockup's ink edge (`.cut`). `width` is the CSS width; the art is square.
struct CoachCut: View {
  @Environment(\.unit) private var unit
  let coach: Coach
  let pose: Pose
  let width: CGFloat
  var faded = false
  var body: some View {
    Image("coach_\(coach.rawValue)_\(pose.rawValue)")
      .resizable().interpolation(.high)
      .frame(width: width * unit, height: width * unit)
      .grayscale(faded ? 1 : 0).brightness(faded ? -0.38 : 0)
      .shadow(color: Ink.ink, radius: 0, x: -3 * unit, y: 3 * unit)
      .shadow(color: Ink.ink, radius: 0, x: 1.5 * unit, y: -1.5 * unit)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

/// `.cardback` — one face-down card.
struct CardBack: View {
  @Environment(\.unit) private var unit
  let width: CGFloat
  var tilt: Double = 0
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 6 * unit, style: .continuous)
    Image("card_back").resizable().interpolation(.high)
      .frame(width: width * unit, height: width * 1.5 * unit)
      .clipShape(shape)
      .overlay(shape.strokeBorder(Color.white, lineWidth: 2.5 * unit))
      .background(shape.fill(Ink.ink).offset(x: -3 * unit, y: 4 * unit))
      .rotationEffect(.degrees(tilt))
      .accessibilityHidden(true)
  }
}
/// `.pack` — today's pack (with its printed window) or the gold one.
struct PackArt: View {
  @Environment(\.unit) private var unit
  let width: CGFloat
  var gold = false
  var tilt: Double = 0
  var body: some View {
    Image(gold ? "pack_gold" : "pack_standard").resizable().interpolation(.high)
      .frame(width: width * unit, height: width * unit)
      .shadow(color: Ink.ink, radius: 0, x: -3 * unit, y: 4 * unit)
      .rotationEffect(.degrees(tilt))
      .accessibilityHidden(true)
  }
}

/// `.stat` — one row of the summary.
struct StatRow: View {
  @Environment(\.unit) private var unit
  let label: String
  let value: String
  var lime = false
  var body: some View {
    VStack(spacing: 0) {
      HStack(alignment: .lastTextBaseline) {
        T(label, .barlow(800), 12, tracking: 0.14).colour(Ink.dim)
        Spacer(minLength: 4 * unit)
        T(value, .anton, 22, tracking: 0.02).colour(lime ? Ink.lime : Ink.text)
      }
      .padding(.top, 4 * unit).padding(.bottom, 5 * unit)
      Rectangle().fill(Color(hex: 0x26262F)).frame(height: 1.5 * unit)
    }
  }
}

/// The lime ridged bar with an arrow at each end that stands for the Digital Crown (`.tiles::after`), 11 × 84.
struct CrownRail: View {
  @Environment(\.unit) private var unit
  var colour: Color = Ink.lime
  var ridge: Color = Color(hex: 0x4D6B00)
  var body: some View {
    Canvas { context, size in
      let s = size.width / 11
      var up = Path()
      up.move(to: CGPoint(x: 5.5 * s, y: 0)); up.addLine(to: CGPoint(x: 11 * s, y: 9 * s)); up.addLine(to: CGPoint(x: 0, y: 9 * s)); up.closeSubpath()
      var down = Path()
      down.move(to: CGPoint(x: 5.5 * s, y: 84 * s)); down.addLine(to: CGPoint(x: 0, y: 75 * s)); down.addLine(to: CGPoint(x: 11 * s, y: 75 * s)); down.closeSubpath()
      context.fill(up, with: .color(colour))
      context.fill(down, with: .color(colour))
      context.fill(
        Path(roundedRect: CGRect(x: 1.5 * s, y: 14 * s, width: 8 * s, height: 56 * s), cornerRadius: 3 * s),
        with: .color(colour))
      var ridges = Path()
      for y in stride(from: 19.0, through: 69.0, by: 5.0) {
        ridges.move(to: CGPoint(x: 1.5 * s, y: y * s)); ridges.addLine(to: CGPoint(x: 9.5 * s, y: y * s))
      }
      context.stroke(ridges, with: .color(ridge), lineWidth: 2 * s)
    }
    .frame(width: 11 * unit, height: 84 * unit)
    .accessibilityHidden(true)
  }
}

/// `.key` with lettering that shrinks to fit (Spanish labels in the half-width keys); otherwise the Kit's `Key`.
struct FitKey: View {
  @Environment(\.unit) private var unit
  let title: String
  var glyph: Glyph?
  var tone: Key.Tone = .plain
  var pressed = false
  init(_ title: String, glyph: Glyph? = nil, tone: Key.Tone = .plain, pressed: Bool = false) {
    self.title = title
    self.glyph = glyph
    self.tone = tone
    self.pressed = pressed
  }
  var body: some View {
    GeometryReader { proxy in
      let shape = RoundedRectangle(cornerRadius: 18 * unit, style: .continuous)
      let letters: Color =
        switch tone {
        case .plain: Ink.text
        case .care: Ink.paper
        case .warn: Ink.yellow
        case .off: Color(hex: 0x62636F)
        }
      let edge: Color =
        switch tone {
        case .plain: Color(hex: 0x34343F)
        case .care: Color(hex: 0x5A5138)
        case .warn: Color(hex: 0x6B5A00)
        case .off: Ink.line
        }
      let size: CGFloat = tone == .care ? 17 : 19
      let width = proxy.size.width / unit - 20
      // A long (Spanish) label keeps its glyph only if the lettering then shrinks no further than 80 %.
      let natural = Lettering.layout(
        title, .anton, size: size, lineHeight: 1, tracking: 0.04, alignment: .leading
      ).size.width
      let shown = glyph.flatMap { natural * 0.8 <= width - 24 ? $0 : nil }
      ZStack {
        shape.fill(tone == .care ? Color(hex: 0x221E14) : Color(hex: 0x17171D))
        shape.strokeBorder(edge, lineWidth: 2 * unit)
        HStack(spacing: 6 * unit) {
          if let shown { GlyphView(glyph: shown, size: 18, colour: letters) }
          T(title, .anton, size, tracking: 0.04).colour(letters)
            .limited(to: width - (shown == nil ? 0 : 24))
        }
      }
      .brightness(pressed ? 0.08 : 0)
      .scaleEffect(pressed ? 0.97 : 1)
    }
  }
}
