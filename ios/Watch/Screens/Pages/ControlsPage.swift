// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// W13 / W26 — the page a swipe away from the main page: FINISH, the secondary keys, and (scrolled down with
/// the crown) the elapsed time, sets, heart rate and today's pack. MOVES swaps in the move list (W21) in place;
/// swiping back to the main page closes it.
struct ControlsPage: View {
  @Environment(\.wrist) private var wrist
  let model: ControlsScreen
  let name: String
  let language: Language
  /// True while Health was never asked: the heart-rate line is a key that asks.
  var canAskHealth = false
  /// Design points scrolled at first appearance (fixtures only).
  var initialScroll: CGFloat = 0
  @State private var movesOpen = false

  var body: some View {
    ZStack {
      if movesOpen {
        MovesPage(moves: model.moves, current: currentMove, language: language) { _ in movesOpen = false }
          .transition(.move(edge: .trailing))
      } else {
        controls.transition(.move(edge: .leading))
      }
    }
    .animation(.snappy(duration: 0.22), value: movesOpen)
    .onDisappear { movesOpen = false }
  }

  /// The move holding the current row; nil once every set is in.
  private var currentMove: Int? {
    guard let row = model.currentRow else { return nil }
    return model.moves.first { $0.rows.contains { $0.id == row } }?.id
  }

  private var controls: some View {
    ScrollingFace(initialOffset: initialScroll) {
      Scaled { unit in
        VStack(spacing: 6 * unit) {
          Pressable(action: {
            wrist.requestFinish(.finish)
            wrist.showControls(false)
          }) { pressed in
            Slab(WristWord.finish.text(language), glyph: .flag, pressed: pressed, size: 26)
          }
          .box(182, 54)
          HStack(spacing: 6 * unit) {
            let addLabel = WristWord.add.text(language).replacingOccurrences(of: "+ ", with: "")
            if let target = model.addTarget {
              Pressable(action: {
                wrist.submit(.add(move: target), nil)
                wrist.showControls(false)
              }) { FitKey(addLabel, glyph: .plus, pressed: $0) }
              .box(88, 54)
            } else {
              FitKey(addLabel, glyph: .plus, tone: .off).box(88, 54)
            }
            if let row = model.currentRow {
              Pressable(action: {
                wrist.submit(.miss, row)
                wrist.showControls(false)
              }) { FitKey(WristWord.skip.text(language), pressed: $0) }
              .box(88, 54)
            } else {
              FitKey(WristWord.skip.text(language), tone: .off).box(88, 54)
            }
          }
          HStack(spacing: 6 * unit) {
            Pressable(action: { movesOpen = true }) { FitKey(WristWord.moves.text(language), pressed: $0) }
              .box(88, 54)
            if let row = model.undoRow {
              Pressable(action: {
                wrist.submit(.undo, row)
                wrist.showControls(false)
              }) { FitKey(WristWord.undo.text(language), glyph: .undo, tone: .warn, pressed: $0) }
              .box(88, 54)
            } else {
              FitKey(WristWord.undo.text(language), glyph: .undo, tone: .off).box(88, 54)
            }
          }
          Pressable(action: { wrist.requestFinish(.unwell) }) { pressed in
            FitKey(WristWord.unwell.text(language), tone: .care, pressed: pressed)
          }
          .box(182, 54)
          facts(unit).padding(.top, 26 * unit)
        }
        .padding(.top, 32 * unit)
        .padding(.bottom, 26 * unit)
        .frame(minHeight: (Design.height + 120) * unit, alignment: .top)
      }
    } overlay: {
      TitleLine(text: name)
      Notch(trailing: true)
    }
  }

  /// W26's lines under the keys: time and sets, heart rate, today's pack.
  private func facts(_ unit: CGFloat) -> some View {
    VStack(spacing: 9 * unit) {
      Chip(
        "\(EndFmt.duration(model.elapsed)) · \(model.logged) / \(model.planned) \(EndWord.sets.text(language))",
        colour: .white, size: 13)
      if let bpm = model.bpm {
        HStack(spacing: 4 * unit) {
          HeartGlyph(size: 12, colour: Ink.lime)
          Chip(String(Int(bpm.rounded())), colour: Ink.lime, size: 13)
        }
      } else if canAskHealth {
        Pressable(action: wrist.askHealth) { pressed in
          ZStack {
            FitKey("", pressed: pressed)
            HStack(spacing: 6 * unit) {
              HeartGlyph(size: 14, colour: Ink.lime)
              T(Lex.heartRate.text(language), .anton, 17, tracking: 0.04).colour(Ink.text)
            }
          }
        }
        .box(182, 44)
      }
      if let pack = model.packProgress {
        HStack(spacing: 4 * unit) {
          CardGlyph(colour: Ink.paper).box(8, 11)
          Chip(
            "\(min(pack.revealed, 3)) \(Lex.of.text(language)) 3 \(EndWord.cards.text(language))"
              + (pack.goldPending ? " · + \(EndWord.gold.text(language))" : ""),
            colour: Ink.paper, size: 13)
        }
      }
    }
    .box(182)
  }
}

/// A tiny card outline before the pack progress.
private struct CardGlyph: View {
  @Environment(\.unit) private var unit
  let colour: Color
  var body: some View {
    RoundedRectangle(cornerRadius: 1.5 * unit, style: .continuous)
      .strokeBorder(colour, lineWidth: 1.8 * unit)
  }
}
