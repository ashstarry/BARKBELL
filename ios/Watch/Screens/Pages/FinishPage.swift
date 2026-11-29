// SPDX-License-Identifier: AGPL-3.0-only
import CoreText
import SwiftUI
import WatchLink

/// W17 — the confirmation before ending with sets still open: how many sets count and what the pack holds.
/// Below 60 % the pack would be void and the screen turns red; the `unwell` exit is the same layout in the
/// warm care colours (never the warning red). Out of reach of the phone it says so; confirming still works.
struct FinishPage: View {
  @Environment(\.wrist) private var wrist
  let model: FinishScreen
  let language: Language

  private enum Mood { case plain, void, care }
  private var mood: Mood {
    if model.exit == .unwell { return .care }
    return model.preview?.voidPack == true ? .void : .plain
  }

  var body: some View {
    Face(backdrop: { backdrop }) {
      TitleLine(
        text: (model.exit == .unwell ? EndWord.stopNow : EndWord.finishNow).text(language),
        colour: mood == .care ? Ink.paper : Ink.text)
      if let preview = model.preview {
        figures(preview)
      } else if model.unavailable {
        offline
      } else {
        Waiting(colour: mood == .care ? Ink.paper : Ink.lime).at(16, 52)
      }
      Scaled { unit in
        VStack(spacing: 6 * unit) {
          Pressable(action: wrist.confirmFinish, primary: true) { pressed in
            // Until the phone's count is here (or known to be out of reach) there is nothing to confirm.
            Slab(
              WristWord.finish.text(language), glyph: .flag,
              tone: model.preview == nil && !model.unavailable
                ? .off : mood == .plain ? .lime : .paper,
              pressed: pressed, size: language == .spanish ? 23 : 26)
          }
          .box(182, 54)
          Pressable(action: wrist.cancelFinish) { pressed in
            FitKey(WristWord.keepGoing.text(language), tone: mood == .care ? .care : .plain, pressed: pressed)
          }
          .box(182, 54)
        }
      }
      .at(left: 8, bottom: 8)
    }
  }

  @ViewBuilder private var backdrop: some View {
    switch mood {
    case .plain: Color.black
    case .void:
      ZStack {
        Ink.red
        Rays(cx: 22, cy: 30, from: 4, colour: Color.black.opacity(0.11), band: 7, period: 16)
      }
    case .care:
      ZStack {
        Color(hex: 0x16130C)
        Halftone(colour: Ink.paper.opacity(0.1), dot: 1.5, pitch: 8, angle: 200, fade: 60)
      }
    }
  }

  /// "7 / 12" and the line under it.
  private var palette: (big: Color, small: Color, line: Color) {
    switch mood {
    case .plain: (Ink.lime, Color(hex: 0x62636F), .white)
    case .void: (.white, Ink.ink.opacity(0.55), .white)
    case .care: (Ink.paper, Color(hex: 0x7D7462), Ink.paper)
    }
  }

  @ViewBuilder private func figures(_ preview: FinishPreview) -> some View {
    let (big, small, line) = palette
    let edge: Color? = mood == .void ? Ink.ink : nil
    Scaled { unit in
      HStack(alignment: .top, spacing: 0) {
        let counted = T(String(preview.counted), .anton, 48).colour(big)
        if let edge { counted.outline(edge, 6) } else { counted }
        T(" / \(preview.planned)", .anton, 30).colour(small)
          .padding(.top, AntonBaseline.shift(from: 30, to: 48) * unit)
      }
    }
    .at(14, 38)
    let cards =
      mood == .void
      ? EndWord.packVoid.text(language)
      : "\(preview.cards) \(Lex.of.text(language)) 3 \(EndWord.cards.text(language))"
    let text = "\(EndWord.setsCount.text(language)) · \(cards)"
    let label = T(text, .barlow(800), 12.5, tracking: 0.08).colour(line).limited(to: 170)
    Group {
      if mood == .void { label.outline(Ink.ink, 4) } else { label }
    }
    .at(15, 90)
  }

  /// No preview while the phone is out of reach: a short label; the phone settles the count later.
  private var offline: some View {
    Scaled { unit in
      VStack(alignment: .leading, spacing: 10 * unit) {
        WifiOffGlyph(colour: Ink.yellow, weight: 2.4).box(34, 34)
        Chip(Lex.outOfReach.text(language), colour: Ink.yellow, size: 12.5).limited(to: 170)
      }
    }
    .at(15, 46)
  }
}

extension Chip {
  fileprivate func limited(to width: CGFloat) -> some View {
    T(text, .barlow(800), size, tracking: 0.08).colour(colour).limited(to: width)
  }
}

/// Three dots that light in turn while the phone works out the preview.
private struct Waiting: View {
  @Environment(\.unit) private var unit
  let colour: Color
  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.35)) { context in
      let lit = Int(context.date.timeIntervalSinceReferenceDate / 0.35) % 3
      HStack(spacing: 9 * unit) {
        ForEach(0..<3, id: \.self) { index in
          Circle().fill(colour.opacity(index == lit ? 1 : 0.28)).box(11, 11)
        }
      }
    }
    .accessibilityHidden(true)
  }
}

/// Lines up two Anton lines of different sizes on one baseline, as CSS does for an inline span.
enum AntonBaseline {
  /// The top offset of a `size`-pt Anton line box that puts its baseline on that of a `line`-pt line box.
  static func shift(from size: CGFloat, to line: CGFloat) -> CGFloat {
    let font = CTFontCreateWithName("Anton-Regular" as CFString, 1, nil)
    let ascent = CTFontGetAscent(font)
    let descent = CTFontGetDescent(font)
    func baseline(_ s: CGFloat) -> CGFloat { (s - (ascent + descent) * s) / 2 + ascent * s }
    return baseline(line) - baseline(size)
  }
}

// MARK: - Words and formats of the finishing screens

/// Fixed labels of the controls and finishing screens beyond `WristWord` and `Lex` (same rule: short words, no
/// coach sentences). Spanish awaits the native copy review together with `WristWord`.
enum EndWord {
  case finishNow, stopNow, setsCount, cards, card, packVoid, sets, gold, time, volume, avgHeart, days, day,
    ripIt, ripThem, cardsKept, streakSafe
  func text(_ language: Language) -> String {
    let pair: (String, String) =
      switch self {
      case .finishNow: ("FINISH NOW?", "¿TERMINAR?")
      case .stopNow: ("STOP HERE?", "¿PARAMOS?")
      case .setsCount: ("SETS COUNT", "SERIES SUMAN")
      case .cards: ("CARDS", "CARTAS")
      case .card: ("CARD", "CARTA")
      case .packVoid: ("PACK VOID", "SOBRE ANULADO")
      case .sets: ("SETS", "SERIES")
      case .gold: ("GOLD", "ORO")
      case .time: ("TIME", "TIEMPO")
      case .volume: ("VOLUME", "VOLUMEN")
      case .avgHeart: ("AVG HEART", "PULSO MEDIO")
      case .days: ("DAYS", "DÍAS")
      case .day: ("DAY", "DÍA")
      case .ripIt: ("RIP IT ON IPHONE", "ÁBRELO EN IPHONE")
      case .ripThem: ("RIP ’EM ON IPHONE", "ÁBRELOS EN IPHONE")
      case .cardsKept: ("CARDS KEPT", "CARTAS A SALVO")
      case .streakSafe: ("STREAK SAFE", "RACHA A SALVO")
      }
    return language == .english ? pair.0 : pair.1
  }
}

enum EndFmt {
  /// Workout length: "31:20", "1:05:10".
  static func duration(_ seconds: Int) -> String {
    let s = max(0, seconds)
    guard s >= 3600 else { return Fmt.clock(s) }
    return "\(s / 3600):" + String(format: "%02d:%02d", s / 60 % 60, s % 60)
  }
  /// A whole number with the language's grouping: "4,320" / "4320" (Spanish groups from five figures).
  static func whole(_ value: Double, _ language: Language) -> String {
    Int(value.rounded()).formatted(
      .number.locale(Locale(identifier: language == .english ? "en_US" : "es_ES")))
  }
}
