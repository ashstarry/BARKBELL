// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink
import WidgetKit

// The looks of the watch-face widgets (W31–W34). Compiled by the widget extension, which wraps them for WidgetKit
// (Widget.swift), and by the watch app, whose debug gallery draws them at their true sizes (GroupCFixtures).
// Inputs are plain values: the shared `WidgetState`, the time of the entry and how the system renders it.
//
// Full colour: the coach's art and the app's colours. Accented (tinted faces) and vibrant: lettering and simple
// shapes only, white with the accent group marked `widgetAccentable()`, no artwork.

/// The three widget kinds: "Today" (circular, inline, rectangular), "Streak" (circular, corner), "Launch".
enum LookKind: Sendable { case today, streak, launch }

/// How the system draws a look.
struct LookContext {
  var rendering: WidgetRenderingMode = .fullColor
  /// Always-on display (wrist down).
  var reduced = false
  /// False on a watch face, where the system removes the container background (the Smart Stack keeps it).
  var backdrop = true
  var tinted: Bool { rendering != .fullColor }
}

/// The gallery's stand-in for the face's tint colour in accented mode (WidgetKit applies the real one).
private struct PreviewTintKey: EnvironmentKey { static let defaultValue: Color? = nil }
extension EnvironmentValues {
  var previewTint: Color? {
    get { self[PreviewTintKey.self] }
    set { self[PreviewTintKey.self] = newValue }
  }
}

// MARK: - Rectangular (W32 today, W33 rest, W34 done; rest day, live, late, idle)

/// The rectangular card: the Smart Stack card (182 × 68 in the mock-up) and the rectangular face slot.
/// Laid out in design points of a 68-point-high card and scaled to the real size.
struct CardLook: View {
  @Environment(\.previewTint) private var previewTint
  let state: WidgetState
  let now: Date
  var context = LookContext()

  var body: some View {
    GeometryReader { proxy in
      let unit = min(proxy.size.width / 182, proxy.size.height / 68)
      let width = proxy.size.width / unit
      ZStack(alignment: .topLeading) {
        if context.tinted { tinted(width: width) } else { full(width: width, unit: unit) }
      }
      .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
      .clipped()
      .environment(\.unit, unit)
    }
    .accessibilityElement(children: .combine)
  }

  private var lime: Bool { WidgetLooks.limeCard(state, context) }

  @ViewBuilder private func full(width: CGFloat, unit: CGFloat) -> some View {
    let avatar = state.pose == .avatar
    let left: CGFloat = avatar ? 72 : 78
    let room = width - left - 5
    Image("coach_\(state.coach.rawValue)_\(state.pose.rawValue)")
      .resizable().interpolation(.high)
      .frame(width: (avatar ? 72 : 88) * unit, height: (avatar ? 72 : 88) * unit)
      .opacity(context.reduced ? 0.45 : 1)
      .at(avatar ? -4 : -10, avatar ? 4 : -4)
      .accessibilityHidden(true)
    switch state.mode {
    case .rest:
      CountdownText(
        end: state.restDeadline, now: now, size: 36, colour: lime ? Ink.ink : Ink.lime, width: room
      )
      .at(left, 8)
      Fitted.chip(WidgetLooks.nextLine(state), room)
        .colour(lime ? Ink.ink : Ink.text).limited(to: room).at(left + 1, 46)
    default:
      let line = WidgetLooks.line(state)
      Fitted.title(line.title, room).colour(full(line.titleTone)).limited(to: room).at(left, 11)
      if !line.detail.isEmpty {
        Fitted.chip(line.detail, room).colour(full(line.detailTone)).limited(to: room)
          .at(left + 1, 40)
      }
    }
  }
  private func full(_ tone: WidgetLooks.Tone) -> Color {
    switch tone {
    case .plain: Ink.text
    case .lime: Ink.lime
    case .paper: Ink.paper
    case .dim: Ink.dim
    }
  }

  @ViewBuilder private func tinted(width: CGFloat) -> some View {
    let accent = previewTint ?? .white
    let left: CGFloat = 60
    let room = width - left - 5
    DialMark(state: state, now: now, accent: accent).box(44, 44).at(8, 12)
    switch state.mode {
    case .rest:
      CountdownText(end: state.restDeadline, now: now, size: 34, colour: accent, width: room)
        .widgetAccentable().at(left, 9)
      Fitted.chip(WidgetLooks.nextLine(state), room).colour(.white).limited(to: room)
        .at(left + 1, 46)
    default:
      let line = WidgetLooks.line(state)
      let loud = line.titleTone == .lime
      Fitted.title(line.title, room).colour(loud ? accent : .white).limited(to: room).at(left, 11)
        .widgetAccentable(loud)
      if !line.detail.isEmpty {
        Fitted.chip(line.detail, room).colour(loud ? .white.opacity(0.8) : accent)
          .limited(to: room).at(left + 1, 40)
          .widgetAccentable(!loud)
      }
    }
  }
}

/// The left mark of the tinted card: a ring with the barbell, the rest ring, or a check when done.
private struct DialMark: View {
  @Environment(\.unit) private var unit
  let state: WidgetState
  let now: Date
  let accent: Color
  var body: some View {
    ZStack {
      Circle().fill(Color.white.opacity(0.14))
      if state.mode == .rest, let end = state.restDeadline {
        RestRing(end: end, now: now, colour: accent, width: 4)
      } else {
        Ring(fraction: WidgetLooks.progress(state), track: .white.opacity(0.25), fill: accent, width: 4)
          .widgetAccentable()
      }
      if state.mode == .done {
        GlyphView(glyph: .check, size: 20, colour: accent, weight: 3.4).widgetAccentable()
      } else {
        BarbellMark().fill(Color.white).frame(width: 24 * unit, height: 24 * unit)
      }
    }
  }
}

// MARK: - Circular (W31) and corner

/// The circular complication, drawn in a 54-point design circle (the mock-up's) and scaled to the real one.
struct DialLook: View {
  @Environment(\.previewTint) private var previewTint
  let state: WidgetState
  let kind: LookKind
  let now: Date
  var context = LookContext()

  var body: some View {
    GeometryReader { proxy in
      let side = min(proxy.size.width, proxy.size.height)
      content
        .frame(width: side, height: side)
        .frame(width: proxy.size.width, height: proxy.size.height)
        .environment(\.unit, side / 54)
    }
    .accessibilityElement(children: .combine)
  }

  private var accent: Color { context.tinted ? (previewTint ?? .white) : Ink.lime }
  private var disc: Color { context.tinted ? Color.white.opacity(0.14) : Color(hex: 0x16161B) }

  @ViewBuilder private var content: some View {
    switch kind {
    case .streak:
      ZStack {
        Circle().fill(disc)
        VStack(spacing: 1) {
          T(String(state.streak), .anton, 22, lineHeight: 0.9).colour(accent).aligned(.center).limited(to: 42)
            .widgetAccentable()
          T(Lex.streak.text(state.language), .barlow(800), 8.5, tracking: 0.1)
            .colour(context.tinted ? .white.opacity(0.7) : Color(hex: 0xB9BAC6)).limited(to: 42)
        }
      }
    case .launch:
      ZStack {
        Circle().fill(disc)
        BarbellMark().fill(accent).modifier(Units(size: 34)).widgetAccentable()
      }
    case .today:
      today
    }
  }

  @ViewBuilder private var today: some View {
    let tinted = context.tinted
    ZStack {
      Circle().fill(tinted ? Color.white.opacity(0.14) : Color.black)
      if state.mode == .rest, let end = state.restDeadline {
        RestRing(end: end, now: now, colour: accent, width: 5)
        CountdownText(end: end, now: now, size: 15, colour: tinted ? .white : Ink.lime, width: 44, centred: true)
      } else {
        Ring(
          fraction: WidgetLooks.progress(state),
          track: tinted ? .white.opacity(0.25) : state.mode == .late ? Ink.red : Color(hex: 0x2A2A33),
          fill: accent, width: 5
        )
        .widgetAccentable()
        if tinted {
          if state.mode == .done {
            GlyphView(glyph: .check, size: 24, colour: accent).widgetAccentable()
          } else {
            BarbellMark().fill(Color.white).modifier(Units(size: 28))
          }
        } else {
          Image("coach_\(state.coach.rawValue)_face").resizable().interpolation(.high)
            .modifier(Units(size: 44))
            .clipShape(Circle())
            .opacity(context.reduced ? 0.5 : 1)
            .accessibilityHidden(true)
          if state.mode == .done { DoneBadge() }
        }
      }
    }
  }
}

/// The corner complication: the streak number; the curved label is today's progress (or the word STREAK).
struct CornerLook: View {
  @Environment(\.previewTint) private var previewTint
  let state: WidgetState
  var context = LookContext()

  var body: some View {
    let accent = context.tinted ? (previewTint ?? .white) : Ink.lime
    GeometryReader { proxy in
      let side = min(proxy.size.width, proxy.size.height)
      T(String(state.streak), .anton, 24).colour(accent).aligned(.center).limited(to: 30)
        .widgetAccentable()
        .frame(width: side, height: side)
        .frame(width: proxy.size.width, height: proxy.size.height)
        .environment(\.unit, side / 32)
    }
    .widgetLabel {
      if WidgetLooks.showsProgress(state) {
        Gauge(value: WidgetLooks.progress(state)) {
          Text(verbatim: Lex.streak.text(state.language))
        }
        .tint(accent)
      } else {
        Text(verbatim: Lex.streak.text(state.language))
      }
    }
  }
}

/// The inline complication: one line of text, drawn by the system in its own font.
struct InlineLook: View {
  let state: WidgetState
  let now: Date
  var body: some View {
    if state.mode == .rest, let end = state.restDeadline {
      Text(verbatim: WristWord.rest.text(state.language) + " ")
        + Text(timerInterval: now...max(now, end), countsDown: true)
    } else {
      Text(verbatim: WidgetLooks.inline(state))
    }
  }
}

// MARK: - Backgrounds

/// What sits behind the rectangular card in the Smart Stack: dark, with a lime edge on training days, lime while
/// resting. `shape` is the card's outline (the container's own shape inside WidgetKit).
struct CardBackdrop<S: InsettableShape>: View {
  let state: WidgetState
  var context = LookContext()
  let shape: S
  var body: some View {
    if context.tinted {
      shape.fill(Color.white.opacity(0.08))
    } else if WidgetLooks.limeCard(state, context) {
      shape.fill(Ink.lime)
    } else {
      ZStack {
        shape.fill(context.reduced ? Color.black : Color(hex: 0x16161B))
        if [.today, .late, .live].contains(state.mode) {
          shape.strokeBorder(Ink.lime.opacity(context.reduced ? 0.5 : 1), lineWidth: 2)
        }
      }
    }
  }
}

// MARK: - Pieces

/// The app's mark for monochrome faces and the launch complication: a loaded barbell (24 × 24 view box).
struct BarbellMark: Shape {
  func path(in rect: CGRect) -> Path {
    let s = min(rect.width, rect.height) / 24
    let x0 = rect.midX - 12 * s, y0 = rect.midY - 12 * s
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: CGFloat) -> Path {
      Path(roundedRect: CGRect(x: x0 + x * s, y: y0 + y * s, width: w * s, height: h * s), cornerRadius: c * s)
    }
    var path = Path()
    path.addPath(r(0.5, 10.6, 23, 2.8, 1.4))  // bar
    path.addPath(r(4, 3.5, 3.4, 17, 1.4))  // inner plates
    path.addPath(r(16.6, 3.5, 3.4, 17, 1.4))
    path.addPath(r(1.4, 6.5, 2.2, 11, 1))  // outer plates
    path.addPath(r(20.4, 6.5, 2.2, 11, 1))
    return path
  }
}

/// A progress ring starting at twelve o'clock.
private struct Ring: View {
  @Environment(\.unit) private var unit
  let fraction: Double
  let track: Color
  let fill: Color
  let width: CGFloat
  var body: some View {
    ZStack {
      Circle().inset(by: width * unit / 2).stroke(track, lineWidth: width * unit)
      Circle().inset(by: width * unit / 2).trim(from: 0, to: CGFloat(min(1, max(0, fraction))))
        .stroke(fill, style: StrokeStyle(lineWidth: width * unit, lineCap: .butt))
        .rotationEffect(.degrees(-90))
    }
  }
}

/// The rest ring: drains by itself until the deadline (no timeline entries needed).
private struct RestRing: View {
  let end: Date
  let now: Date
  let colour: Color
  let width: CGFloat
  var body: some View {
    ProgressView(timerInterval: now...max(now, end), countsDown: true) {
      EmptyView()
    } currentValueLabel: {
      EmptyView()
    }
    .progressViewStyle(.circular)
    .tint(colour)
    .widgetAccentable()
  }
}

/// The rest countdown in Anton: system timer text (it ticks without timeline entries), boxed like a CSS line box
/// of `size` so that it sits where the mock-up's lettering does.
private struct CountdownText: View {
  @Environment(\.unit) private var unit
  let end: Date?
  let now: Date
  let size: CGFloat
  let colour: Color
  let width: CGFloat
  var centred = false
  var body: some View {
    Group {
      if let end {
        Text(timerInterval: now...max(now, end), countsDown: true)
      } else {
        Text(verbatim: "0:00")
      }
    }
    .font(.custom("Anton-Regular", fixedSize: size * unit))
    .monospacedDigit()
    .foregroundStyle(colour)
    .multilineTextAlignment(centred ? .center : .leading)
    .lineLimit(1)
    .minimumScaleFactor(0.6)
    .fixedSize(horizontal: false, vertical: true)
    .frame(width: width * unit, alignment: centred ? .center : .leading)
    .frame(height: size * unit)
  }
}

/// The small lime check on the coach's face once today is done.
private struct DoneBadge: View {
  @Environment(\.unit) private var unit
  var body: some View {
    ZStack {
      Circle().fill(Ink.lime)
      Circle().strokeBorder(Ink.black, lineWidth: 2 * unit)
      GlyphView(glyph: .check, size: 11, colour: Ink.ink, weight: 4)
    }
    .frame(width: 18 * unit, height: 18 * unit)
    .offset(x: 18 * unit, y: 18 * unit)
  }
}

/// Size in design points (`.box` without the alignment frame games).
private struct Units: ViewModifier {
  @Environment(\.unit) private var unit
  let size: CGFloat
  func body(content: Content) -> some View { content.frame(width: size * unit, height: size * unit) }
}
/// Lettering shrunk to fit its room before `T.limited` would cut it (that cut can fire on a rounding hair once the
/// lettering has shrunk exactly to the room).
@MainActor private enum Fitted {
  static func chip(_ text: String, _ room: CGFloat) -> T {
    make(text, .barlow(800), 12, tracking: 0.08, room: room)
  }
  static func title(_ text: String, _ room: CGFloat) -> T { make(text, .anton, 22, tracking: 0, room: room) }
  private static func make(_ text: String, _ face: Typeface, _ size: CGFloat, tracking: CGFloat, room: CGFloat)
    -> T
  {
    let width = Lettering.layout(
      text, face, size: size, lineHeight: 1, tracking: tracking, alignment: .leading
    ).size.width
    let fitted = width > room ? max(size * 0.62, size * room / width * 0.97) : size
    return T(text, face, fitted, lineHeight: size / fitted, tracking: tracking).limited(to: room)
  }
}

// MARK: - Words and lines

enum WidgetLooks {
  enum Tone { case plain, lime, paper, dim }
  struct Line {
    var title: String
    var titleTone: Tone
    var detail: String
    var detailTone: Tone
  }

  /// The lime Smart Stack card while resting (dark with lime figures when the face shows no background, when
  /// tinted, or wrist down).
  static func limeCard(_ state: WidgetState, _ context: LookContext) -> Bool {
    state.mode == .rest && context.backdrop && !context.reduced && !context.tinted
  }

  static func showsProgress(_ state: WidgetState) -> Bool {
    [.live, .rest, .done].contains(state.mode) && state.planned > 0
  }
  static func progress(_ state: WidgetState) -> Double {
    if state.mode == .done { return 1 }
    guard showsProgress(state) else { return 0 }
    return Double(state.setsDone) / Double(state.planned)
  }

  /// Title and detail of the card for every mode but rest.
  static func line(_ state: WidgetState) -> Line {
    let language = state.language
    switch state.mode {
    case .today, .late:
      return Line(title: name(state), titleTone: .plain, detail: plan(state), detailTone: .lime)
    case .live:
      return Line(title: name(state), titleTone: .plain, detail: logged(state), detailTone: .lime)
    case .done:
      return Line(title: done(language), titleTone: .lime, detail: tally(state), detailTone: .plain)
    case .restDay:
      return Line(
        title: WristWord.restDay.text(language), titleTone: .paper, detail: comingUp(state), detailTone: .dim)
    case .idle, .rest:
      return Line(title: "BARKBELL", titleTone: .plain, detail: comingUp(state), detailTone: .dim)
    }
  }

  /// The inline complication's text.
  static func inline(_ state: WidgetState) -> String {
    let streak = state.streak > 0 ? "\(Lex.streak.text(state.language)) \(state.streak)" : ""
    switch state.mode {
    case .today where state.minutes > 0, .late where state.minutes > 0:
      return "\(name(state)) · \(state.minutes) \(CardWord.minutes.text(state.language))"
    case .done, .restDay:
      let title = line(state).title
      return streak.isEmpty ? title : "\(title) · \(streak)"
    default: break
    }
    let line = line(state)
    return line.detail.isEmpty ? line.title : "\(line.title) · \(line.detail)"
  }

  /// "NEXT 60 × 8" — the next set of the rest card.
  static func nextLine(_ state: WidgetState) -> String {
    let set = nextSet(state)
    // b34: the order the wrist walks: "NEXT · A1 60 × 8" for a superset member, "NEXT · DROP 37.5 × 8" for a drop.
    let tag = state.nextDrop > 0 ? Lex.drop.text(state.language) : state.nextTag
    let word = Lex.nextUp.text(state.language) + (tag.map { " · \($0)" } ?? "")
    return set.isEmpty ? word : "\(word) \(set)"
  }

  /// "60 × 8", "62,5 × 8" in Spanish, "BW × 12", "BW × 45 S".
  static func nextSet(_ state: WidgetState) -> String {
    if state.nextAmount > 0 {
      let amount = state.nextAmountUnit == .seconds ? "\(state.nextAmount) S" : "\(state.nextAmount)"
      if state.nextUnit == .bodyweight {
        // b29: "BW+10 × 8", "BW−20 × 8" (signed added load), plain "BW × 12".
        let word = WristWord.bodyweight.text(state.language)
        guard let weight = state.nextWeight, weight != 0, state.nextAmountUnit != .seconds else { return "\(word) × \(amount)" }
        return "\(word)\(weight < 0 ? "\u{2212}" : "+")\(Fmt.load(abs(weight), state.language)) × \(amount)"
      }
      guard let weight = state.nextWeight else {
        return "\(WristWord.bodyweight.text(state.language)) × \(amount)"
      }
      return "\(Fmt.load(weight, state.language)) × \(amount)"
    }
    // A phone that still sends only the old text line.
    let tail = state.nextSet.components(separatedBy: " · ").last ?? ""
    return tail.split(separator: " ").map { token in
      Double(token).map { Fmt.load($0, state.language) } ?? String(token)
    }
    .joined(separator: " ").uppercased()
  }

  private static func name(_ state: WidgetState) -> String {
    state.name.isEmpty ? WristWord.today.text(state.language) : state.name.uppercased()
  }
  /// "4 MOVES · 45 MIN".
  private static func plan(_ state: WidgetState) -> String {
    var parts: [String] = []
    if state.moves > 0 { parts.append("\(state.moves) \(WristWord.moves.text(state.language))") }
    if state.minutes > 0 { parts.append("\(state.minutes) \(CardWord.minutes.text(state.language))") }
    return parts.joined(separator: " · ")
  }
  /// "7 / 12 LOGGED".
  private static func logged(_ state: WidgetState) -> String {
    state.planned > 0 ? "\(state.setsDone) / \(state.planned) \(WristWord.logged.text(state.language))" : ""
  }
  /// "STREAK 13 · 1 PACK".
  private static func tally(_ state: WidgetState) -> String {
    var parts: [String] = []
    if state.streak > 0 { parts.append("\(Lex.streak.text(state.language)) \(state.streak)") }
    if state.packsWaiting > 0 {
      let word = state.packsWaiting == 1 ? CardWord.pack : CardWord.packs
      parts.append("\(state.packsWaiting) \(word.text(state.language))")
    }
    return parts.joined(separator: " · ")
  }
  /// "NEXT LEG DAY", else "STREAK 12".
  private static func comingUp(_ state: WidgetState) -> String {
    if let next = state.nextWorkout, !next.isEmpty {
      return "\(Lex.nextUp.text(state.language)) \(next.uppercased())"
    }
    return state.streak > 0 ? "\(Lex.streak.text(state.language)) \(state.streak)" : ""
  }
  /// `WristWord.done` without its exclamation marks ("DONE", "LISTO").
  static func done(_ language: Language) -> String {
    WristWord.done.text(language).trimmingCharacters(in: CharacterSet(charactersIn: "!¡ "))
  }
}

/// Fixed words of the widgets beyond `WristWord` / `Lex`.
private enum CardWord {
  case minutes, pack, packs
  func text(_ language: Language) -> String {
    let pair: (String, String) =
      switch self {
      case .minutes: ("MIN", "MIN")
      case .pack: ("PACK", "SOBRE")
      case .packs: ("PACKS", "SOBRES")
      }
    return language == .english ? pair.0 : pair.1
  }
}
