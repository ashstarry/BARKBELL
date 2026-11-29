// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// W14 / W15 / W16 — the workout is over. One vertical scroll: the hero first (DONE! with today's pack, or
/// REST UP. after the unwell exit), the stats below it (W15) with the crown.
struct FinishedPage: View {
  let summary: Summary
  let name: String
  /// The load unit label of the volume ("KG", "LB").
  let unitLabel: String
  let coach: Coach
  /// The coach's pose; by default proud after FINISH and caring after the unwell exit.
  var pose: Pose?
  let language: Language
  /// Design points scrolled at first appearance (fixtures only: 242 shows the stats).
  var initialScroll: CGFloat = 0

  var body: some View {
    ScrollingFace(initialOffset: initialScroll) {
      VStack(spacing: 0) {
        if summary.exit == .unwell { restUp } else { done }
        stats
      }
    }
  }

  // MARK: Hero

  private var done: some View {
    CanvasBand(height: Design.height, Ink.night) {
      Rays(cx: 30, cy: 58, from: 5, colour: Ink.lime.opacity(0.2), band: 6, period: 15)
        .box(Design.width, Design.height)
      CoachCut(coach: coach, pose: pose ?? .proud, width: 190).at(-56, 58)
      if summary.packs > 0 {
        cardsAndPacks
        T(cardsLabel, .anton, 26).colour(.white).outline(Ink.black, 6).limited(to: 150)
          .at(right: 12, bottom: 34)
        Chip(
          (summary.packs > 1 ? EndWord.ripThem : EndWord.ripIt).text(language), colour: Ink.lime,
          size: 12.5, outline: Ink.black)
          .at(right: 14, bottom: 13)
      } else {
        T(EndWord.packVoid.text(language), .anton, 26).colour(Ink.dim).outline(Ink.black, 6)
          .limited(to: 150)
          .at(right: 12, bottom: 34)
      }
      SoundWord(WristWord.done.text(language), size: 66, colour: Ink.lime).at(10, 38)
      // The figures are one crown turn below: say so, quietly (left: the pack's words take the right-hand foot).
      MoreBelow().at(left: 16, bottom: 5)
    }
  }

  private var cardsLabel: String {
    "\(summary.cards) \((summary.cards == 1 ? EndWord.card : EndWord.cards).text(language))"
  }

  /// Up to three card backs fanned behind today's pack, and the gold pack beside it when there is one.
  private static let fan: [(right: CGFloat, top: CGFloat, tilt: Double)] = [
    (74, 92, -24), (40, 80, -3), (6, 90, 19),
  ]
  private var shownCards: [Int] {
    switch min(summary.cards, 3) {
    case ...0: []
    case 1: [1]
    case 2: [0, 2]
    default: [0, 1, 2]
    }
  }
  @ViewBuilder private var cardsAndPacks: some View {
    ForEach(shownCards, id: \.self) { index in
      let spot = Self.fan[index]
      CardBack(width: 52, tilt: spot.tilt).at(right: spot.right, top: spot.top)
    }
    if summary.goldPack {
      PackArt(width: 104, tilt: -9).at(right: 52, top: 110)
      PackArt(width: 104, gold: true, tilt: 7).at(right: -4, top: 106)
    } else {
      PackArt(width: 124, tilt: -5).at(right: 6, top: 98)
    }
  }

  private var restUp: some View {
    CanvasBand(
      height: Design.height,
      backdrop: {
        ZStack {
          Color(hex: 0x16130C)
          Halftone(colour: Ink.paper.opacity(0.1), dot: 1.5, pitch: 8, angle: 200, fade: 60)
        }
      }
    ) {
      CoachCut(coach: coach, pose: pose ?? .care, width: 196).at(right: -58, top: 40)
      T(
        WristWord.restUp.text(language).replacingOccurrences(of: " ", with: "\n"), .anton, 42,
        lineHeight: 0.92
      )
      .colour(Ink.paper).outline(Ink.black, 7).limited(to: 122)
      .at(12, 86)
      Chip(EndWord.cardsKept.text(language), colour: Ink.paper, size: 13, outline: Ink.black)
        .at(13, 176)
      Chip(EndWord.streakSafe.text(language), colour: Ink.lime, size: 13, outline: Ink.black)
        .at(13, 196)
      MoreBelow(colour: Ink.paper).atCentre(bottom: 4)
    }
  }

  // MARK: Stats

  private var stats: some View {
    CanvasBand(height: Design.height, Color.black) {
      TitleLine(text: name)
      VStack(spacing: 0) {
        StatLine(label: EndWord.time.text(language), value: EndFmt.duration(summary.elapsed))
        StatLine(
          label: EndWord.sets.text(language), value: String(summary.logged + summary.byPlan), size: 36)
        StatLine(
          label: EndWord.volume.text(language),
          value: "\(EndFmt.whole(summary.volume, language)) \(unitLabel)")
        if let heart = summary.averageHeartRate {
          StatLine(label: EndWord.avgHeart.text(language), value: String(Int(heart.rounded())), lime: true)
        }
        StatLine(
          label: Lex.streak.text(language),
          value:
            "\(summary.streak) \((summary.streak == 1 ? EndWord.day : EndWord.days).text(language))",
          lime: true, rule: false)
        Scaled { unit in Chip(origin, size: 11.5).padding(.top, 7 * unit) }
      }
      .box(170).at(14, 36)
    }
  }

  /// "5 LOGGED · 7 BY PLAN": which sets were logged on the wrist or phone and which were filled in from the plan.
  private var origin: String {
    let logged = "\(summary.logged) \(WristWord.logged.text(language))"
    guard summary.byPlan > 0 else { return logged }
    return "\(logged) · \(summary.byPlan) \(WristWord.byPlan.text(language))"
  }
}

/// `.stat` with a value size of its own (the set count is the big one) and an optional rule under it.
private struct StatLine: View {
  @Environment(\.unit) private var unit
  let label: String
  let value: String
  var size: CGFloat = 22
  var lime = false
  var rule = true
  var body: some View {
    VStack(spacing: 0) {
      HStack(alignment: .bottom) {
        T(label, .barlow(800), 12, tracking: 0.14).colour(Ink.dim).padding(.bottom, 1 * unit)
        Spacer(minLength: 4 * unit)
        T(value, .anton, size, tracking: 0.02).colour(lime ? Ink.lime : Ink.text).limited(to: 120)
      }
      .padding(.top, 4 * unit).padding(.bottom, 5 * unit)
      Rectangle().fill(rule ? Color(hex: 0x26262F) : .clear).frame(height: 1.5 * unit)
    }
  }
}
