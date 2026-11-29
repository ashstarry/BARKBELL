// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// The phone said no to a tap (the set is gone, the workout already ended there, …): a red stamp for the three
/// seconds the engine keeps the refusal. The page under it is already the phone's truth again.
struct RefusalStamp: View {
  let language: Language
  var body: some View {
    Face(.clear) {
      Sticker(Lex.nope.text(language), tone: .red, size: 24, tilt: -7).atCentre(top: 102)
    }
    .allowsHitTesting(false)
    .accessibilityLabel(Text(Lex.nope.text(language)))
  }
}

/// The watch cannot write its journal: nothing tapped here is safe, so it says where to go on. Stays until
/// writing works again.
struct StorageNotice: View {
  let language: Language
  var body: some View {
    Face(.clear) {
      Sticker(Lex.usePhone.text(language), tone: .red, size: 15, tilt: -3).atCentre(top: 31)
    }
    .allowsHitTesting(false)
    .accessibilityLabel(Text(Lex.usePhone.text(language)))
  }
}

/// Before the phone has ever sent a plan (first launch, or the phone app was never opened): the name and where
/// to go. With the phone in reach this shows for a moment only.
struct FirstRunPage: View {
  let reachable: Bool
  let language: Language
  var body: some View {
    Face(backdrop: {
      ZStack {
        Ink.night
        Rays(cx: 150, cy: 60, from: 8, colour: Ink.lime.opacity(0.12), band: 6, period: 15)
      }
    }) {
      T("BARK\nBELL", .anton, 62, lineHeight: 0.92, tracking: 0.01)
        .colour(Ink.lime).outline(Ink.black, 8).hardShadow(Ink.black, x: 3, y: 4).at(12, 52)
      if !reachable {
        T(Lex.openPhone.text(language), .barlow(800), 14, tracking: 0.08)
          .colour(Ink.yellow).outline(Ink.black, 4).limited(to: 172).at(13, 190)
      }
    }
  }
}

/// Finished on the wrist while the phone is away: the tap is safe in the journal, the result (cards, streak)
/// arrives with the phone. No keys — there is nothing left to do here.
struct FinishingPage: View {
  let exit: WorkoutExit
  let coach: Coach
  let reachable: Bool
  let waiting: Int
  let language: Language
  var body: some View {
    Face(backdrop: {
      ZStack {
        Ink.night
        if exit != .unwell {
          Rays(cx: 30, cy: 58, from: 5, colour: Ink.lime.opacity(0.2), band: 6, period: 15)
        }
      }
    }) {
      CoachCut(coach: coach, pose: exit == .unwell ? .care : .proud, width: 190).at(-56, 58)
      if exit == .unwell {
        T(WristWord.restUp.text(language), .anton, 40, tracking: 0.01)
          .colour(Ink.paper).outline(Ink.black, 7).limited(to: 176).at(12, 40)
      } else {
        SoundWord(WristWord.done.text(language), size: 66, colour: Ink.lime).at(10, 38)
      }
      VStack(alignment: .trailing, spacing: 6) {
        LinkChip(waiting: waiting, reachable: reachable, language: language)
        if !reachable {
          T(Lex.outOfReach.text(language), .barlow(800), 12.5, tracking: 0.08)
            .colour(Ink.yellow).outline(Ink.black, 4).limited(to: 120).aligned(.trailing)
        }
      }
      .at(right: 12, bottom: 14)
    }
  }
}
