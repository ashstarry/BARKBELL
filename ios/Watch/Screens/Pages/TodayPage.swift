// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// W01 / W03 / W04 — before a workout: today's plan with one LET'S GO key, the rest day, or the plan with the
/// phone out of reach. When there is nothing to start (already trained today) it shows the streak instead.
struct TodayPage: View {
  @Environment(\.wrist) private var wrist
  let model: TodayScreen

  private var plan: WidgetState { model.plan }
  private var language: Language { plan.language }

  var body: some View {
    switch model.route {
    case .today: today
    case .restDay: restDay
    case .unreachable: unreachable
    case .idle: idle
    }
  }

  /// W01 — the coach stands in the face; one key.
  private var today: some View {
    Face(backdrop: {
      ZStack {
        Ink.night
        Rays(cx: 72, cy: 46, from: 8, colour: Ink.lime.opacity(0.16), band: 6, period: 15)
      }
    }) {
      Sticker(WristWord.today.text(language)).at(14, 9)
      CoachCut(coach: plan.coach, pose: plan.mode == .late ? .shout : .idle, width: 178)
        .at(right: -46, top: 26)
      name(Ink.text).at(12, 78)
      Chip(summary, colour: .white, size: 13, outline: Ink.black).limited(172).at(13, 162)
      Pressable(action: wrist.primary, primary: true) { pressed in
        Slab(WristWord.start.text(language), pressed: pressed)
      }
      .box(182, 54).at(left: 8, bottom: 8)
    }
  }

  /// W04 — the phone cannot be reached: the coach and the key go grey, one yellow line says why.
  private var unreachable: some View {
    Face(Ink.night) {
      Sticker(WristWord.today.text(language), tone: .mute).at(14, 9)
      CoachCut(coach: plan.coach, pose: .waiting, width: 178, faded: true).at(right: -50, top: 30)
      name(Color(hex: 0xB9BAC6)).at(12, 78)
      Chip(Lex.outOfReach.text(language), colour: Ink.yellow, size: 13, outline: Ink.black)
        .limited(172).at(13, 162)
      Slab(WristWord.start.text(language), tone: .off)
        .box(182, 54).at(left: 8, bottom: 8)
    }
  }

  /// W03 — no key: the coach hands over water; what is next and the streak.
  private var restDay: some View {
    Face(Ink.night) {
      Sticker(WristWord.today.text(language), tone: .paper).at(14, 9)
      CoachCut(coach: plan.coach, pose: .care, width: 190).at(right: -52, top: 44)
      T(Self.twoLines(WristWord.restDay.text(language)), .anton, 44, lineHeight: 0.92, tracking: 0.01)
        .colour(Ink.paper).outline(Ink.black, 7).limited(to: 172).at(12, 92)
      if let next = nextLine {
        Chip(next, colour: .white, size: 13, outline: Ink.black).limited(172).at(13, 182)
      }
      if plan.streak > 0 {
        Chip(streakLine, colour: Ink.lime, size: 13, outline: Ink.black)
          .at(13, nextLine == nil ? 182 : 204)
      }
    }
  }

  /// Nothing to start today (already trained): W03's composition with the streak as the big lettering.
  private var idle: some View {
    Face(Ink.night) {
      Sticker(WristWord.today.text(language), tone: .paper).at(14, 9)
      CoachCut(coach: plan.coach, pose: .smirk, width: 190).at(right: -52, top: 44)
      T(String(plan.streak), .anton, 78, tracking: 0.01).colour(Ink.lime).outline(Ink.black, 8)
        .limited(to: 150).at(12, 84)
      T(Lex.streak.text(language), .anton, 26, tracking: 0.04).colour(Ink.paper).outline(Ink.black, 6)
        .at(14, 162)
      if let next = nextLine {
        Chip(next, colour: .white, size: 13, outline: Ink.black).limited(172).at(13, 200)
      }
    }
  }

  private func name(_ colour: Color) -> some View {
    T(Self.twoLines(plan.name), .anton, 44, lineHeight: 0.92, tracking: 0.01)
      .colour(colour).outline(Ink.black, 7).limited(to: 172)
  }

  /// "4 MOVES · 45 MIN".
  private var summary: String {
    var parts: [String] = []
    if plan.moves > 0 { parts.append("\(plan.moves) \(WristWord.moves.text(language))") }
    if plan.minutes > 0 { parts.append("\(plan.minutes) \(TodayWord.minutes.text(language))") }
    return parts.joined(separator: " · ")
  }
  /// "NEXT: THU · PUSH" — whichever of the two the phone sent.
  private var nextLine: String? {
    let day = plan.nextTrainingDay.map { Self.weekday($0, language) }
    let parts = [day, plan.nextWorkout?.uppercased()].compactMap { $0 }.filter { !$0.isEmpty }
    guard !parts.isEmpty else { return nil }
    return "\(Lex.nextUp.text(language)): " + parts.joined(separator: " · ")
  }
  private var streakLine: String { "\(Lex.streak.text(language)) \(plan.streak)" }

  /// "THU", "JUE".
  static func weekday(_ date: Date, _ language: Language) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: language == .english ? "en_US" : "es_ES")
    formatter.setLocalizedDateFormatFromTemplate("EEE")
    return formatter.string(from: date).uppercased().replacingOccurrences(of: ".", with: "")
  }
  /// A name on two lines as even as its words allow: "LEG\nDAY", "DÍA DE\nPIERNA".
  static func twoLines(_ name: String) -> String {
    let words = name.uppercased().split(separator: " ").map(String.init)
    guard words.count > 1 else { return words.first ?? "" }
    var best = (length: Int.max, cut: 1)
    for cut in 1..<words.count {
      let longest = max(
        words[..<cut].joined(separator: " ").count, words[cut...].joined(separator: " ").count)
      if longest < best.length { best = (longest, cut) }
    }
    return words[..<best.cut].joined(separator: " ") + "\n" + words[best.cut...].joined(separator: " ")
  }
}

extension Chip {
  /// The chip text itself never runs wider than this many design points.
  fileprivate func limited(_ width: CGFloat) -> some View {
    LimitedChip(chip: self, width: width)
  }
}
private struct LimitedChip: View {
  let chip: Chip
  let width: CGFloat
  var body: some View {
    let label = T(chip.text, .barlow(800), chip.size, tracking: 0.08).colour(chip.colour).limited(to: width)
    if let outline = chip.outline { label.outline(outline, chip.outlineWidth) } else { label }
  }
}

/// Words of the today page that neither `WristWord` nor `Lex` has.
private enum TodayWord {
  case minutes
  func text(_ language: Language) -> String {
    switch self {
    case .minutes: language == .english ? "MIN" : "MIN"
    }
  }
}
