// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// Fixed labels the screens need beyond `WristWord` (same rule: short words, no coach sentences).
/// Spanish as reviewed in COPY-002 (`assets/production/copy/watch_words.json`); `ios/tools/watch/check_words.py` compares.
enum Lex {
  case set, warmup, reps, tapAnywhere, tapGo, outOfReach, overRest, streak, nextUp, of
  case nope, usePhone, openPhone, heartRate
  /// b34 (COPY-008): supersets and drop sets.
  case noRest, roundRest, reset, drop, after
  func text(_ language: Language) -> String {
    let pair: (String, String) =
      switch self {
      case .set: ("SET", "SERIE")
      case .warmup: ("WARM-UP", "CALENT.")
      case .reps: ("REPS", "REPS")
      case .tapAnywhere: ("TAP ANYWHERE", "TOCA LA PANTALLA")
      case .tapGo: ("TAP = GO", "TOCA = ¡YA!")
      case .outOfReach: ("IPHONE OUT OF REACH", "IPHONE FUERA DE ALCANCE")
      case .overRest: ("OVER REST", "TIEMPO EXTRA")
      case .streak: ("STREAK", "RACHA")
      case .nextUp: ("NEXT", "SIGUE")
      case .of: ("OF", "DE")
      case .nope: ("NOPE!", "¡NO!")
      case .usePhone: ("USE IPHONE", "USA EL IPHONE")
      case .openPhone: ("OPEN ON IPHONE", "ABRIR EN IPHONE")
      case .heartRate: ("HEART RATE", "PULSO")
      case .noRest: ("NO REST", "SIN DESCANSO")
      case .roundRest: ("ROUND REST", "DESCANSO DE RONDA")
      case .reset: ("RESET", "PAUSA")
      case .drop: ("DROP", "BAJADA")
      case .after: ("AFTER", "TRAS")
      }
    return language == .english ? pair.0 : pair.1
  }
}

/// Number formats shared by every screen.
enum Fmt {
  /// A load without trailing zeros: "60", "62.5" ("62,5" in Spanish).
  static func load(_ value: Double, _ language: Language) -> String {
    let rounded = (value * 100).rounded() / 100
    var text = rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    if language == .spanish { text = text.replacingOccurrences(of: ".", with: ",") }
    return text
  }
  /// "0:42", "12:05".
  static func clock(_ seconds: Int) -> String {
    let s = max(0, seconds)
    return "\(s / 60):" + String(format: "%02d", s % 60)
  }
  /// The unit label of a load tile.
  static func unit(_ unit: LoadUnit, _ language: Language) -> String {
    switch unit {
    case .kg: "KG"
    case .lb: "LB"
    case .bodyweight: WristWord.load.text(language)
    }
  }
  /// b29: "BW", "BW+10", "BW−20" ("PC…" in Spanish): a body-weight row's signed added load.
  static func bodyLoad(_ weight: Double, _ language: Language) -> String {
    let word = WristWord.bodyweight.text(language)
    guard weight != 0, weight.isFinite else { return word }
    return word + (weight < 0 ? "\u{2212}" : "+") + Fmt.load(abs(weight), language)
  }
  /// "60 KG × 8", "BW × 12", "BW+10 × 8", "BW × 45 S".
  static func prescription(_ set: SetScreen, _ language: Language) -> String {
    let load =
      set.unit == .bodyweight
      ? Fmt.bodyLoad(set.amountUnit == .seconds ? 0 : set.weight, language)
      : "\(Fmt.load(set.weight, language)) \(Fmt.unit(set.unit, language))"
    let amount = set.amountUnit == .seconds ? "\(set.amount) S" : "\(set.amount)"
    return "\(load) × \(amount)"
  }
  /// b34: "60 × 8", "BW+10 × 8", "45 S" — a load and amount without the unit (the superset next line, "AFTER").
  static func bare(weight: Double, amount: Int, unit: LoadUnit, amountUnit: AmountUnit, _ language: Language) -> String {
    let tail = amountUnit == .seconds ? "\(amount) S" : "\(amount)"
    if unit == .bodyweight { return "\(Fmt.bodyLoad(amountUnit == .seconds ? 0 : weight, language)) × \(tail)" }
    return "\(Fmt.load(weight, language)) × \(tail)"
  }
  /// "57.5 × 8", "40 S" — what was done last time, for the chip on the set page.
  static func previous(_ set: SetScreen, _ language: Language) -> String? {
    guard let amount = set.previousAmount else { return nil }
    let tail = set.amountUnit == .seconds ? "\(amount) S" : "\(amount)"
    guard let weight = set.previousWeight else { return tail }
    if set.unit == .bodyweight { return "\(Fmt.bodyLoad(weight, language)) × \(tail)" }
    return "\(Fmt.load(weight, language)) × \(tail)"
  }
}

/// What a screen can ask the engine to do. The live root fills these in; fixtures leave them empty.
struct WristActions {
  var primary: () -> Void = {}
  var focus: (Tile) -> Void = { _ in }
  var submit: (Action, Int?) -> Void = { _, _ in }
  var requestFinish: (WorkoutExit) -> Void = { _ in }
  var confirmFinish: () -> Void = {}
  var cancelFinish: () -> Void = {}
  /// Swipe programmatically: true shows the controls page, false the main page.
  var showControls: (Bool) -> Void = { _ in }
  /// Ask the system for Health access (the wearer tapped the heart-rate key).
  var askHealth: () -> Void = {}
}
private struct WristActionsKey: EnvironmentKey {
  nonisolated(unsafe) static let defaultValue = WristActions()
}
extension EnvironmentValues {
  var wrist: WristActions {
    get { self[WristActionsKey.self] }
    set { self[WristActionsKey.self] = newValue }
  }
}
