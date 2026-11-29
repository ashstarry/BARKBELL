// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// W18 — the small yellow mark a page shows while taps wait for the phone ("2 WAITING") or the phone is out of
/// reach (the crossed-out signal). Nothing when every tap is through and the phone is near. Put it over any
/// page with `.linkChip(…)`; it sits where the mock-up has it, at the right end of the row under the title.
struct LinkChip: View {
  @Environment(\.unit) private var unit
  let waiting: Int
  let reachable: Bool
  let language: Language

  var body: some View {
    if waiting > 0 || !reachable {
      HStack(spacing: 3 * unit) {
        if !reachable {
          ZStack {
            WifiOffGlyph(colour: Ink.black, weight: 6.5)
            WifiOffGlyph(colour: Ink.yellow, weight: 2.6)
          }
          .box(11, 11)
        }
        if waiting > 0 {
          Chip(
            "\(waiting) \(WristWord.waiting.text(language))", colour: Ink.yellow, outline: Ink.black)
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        Text(waiting > 0 ? "\(waiting) \(WristWord.waiting.text(language))" : Lex.outOfReach.text(language)))
    }
  }
}

extension View {
  /// Lays the link chip over this page at the mock-up's place (the right end of the 20-pt row at top 33).
  func linkChip(waiting: Int, reachable: Bool, language: Language) -> some View {
    overlay {
      Face(.clear) {
        LinkChip(waiting: waiting, reachable: reachable, language: language)
          .box(nil, 20).at(right: 12, top: 33)
      }
      .allowsHitTesting(false)
    }
  }
}
