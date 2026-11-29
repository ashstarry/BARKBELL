// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink

/// W21 — the moves of the workout, one 54-pt row each, scrolled with the crown. The current move has the lime
/// edge; a move whose sets are all in is dimmed. Tapping a row selects that move and returns to the main page.
struct MovesPage: View {
  @Environment(\.wrist) private var wrist
  let moves: [Move]
  /// The move the main page is on (nil when every set is in).
  let current: Int?
  let language: Language
  /// Called after a move was chosen (the controls page closes the list).
  var chosen: (Int) -> Void = { _ in }

  var body: some View {
    ScrollingFace {
      Scaled { unit in
        VStack(spacing: 6 * unit) {
          ForEach(moves, id: \.id) { move in
            Pressable(action: {
              wrist.submit(.select(move: move.id), nil)
              wrist.showControls(false)
              chosen(move.id)
            }) { pressed in
              MoveRow(move: move, current: move.id == current, pressed: pressed)
            }
            .box(182, 54)
          }
        }
        .padding(.top, 32 * unit)
        .padding(.bottom, 30 * unit)
      }
    } overlay: {
      TitleLine(text: WristWord.moves.text(language))
    }
  }
}

/// One row of the move list: the name on the left, sets done / total on the right.
private struct MoveRow: View {
  @Environment(\.unit) private var unit
  let move: Move
  let current: Bool
  let pressed: Bool

  /// Working sets only, as "SET 2 / 4" counts them (warm-ups when a move has nothing else).
  private var counts: (done: Int, total: Int) {
    let working = move.rows.filter { !$0.warmup }
    let rows = working.isEmpty ? move.rows : working
    return (rows.filter { $0.status == .logged }.count, rows.count)
  }
  private var finished: Bool { !move.rows.isEmpty && move.rows.allSatisfy { $0.status != .pending } }

  /// Room for the name beside the count, in design points.
  private static let room: CGFloat = 118
  /// One line at 19 pt while it needs no more than a 20 % squeeze; a longer name breaks onto two lines at 16 pt
  /// (at the space nearest its middle), so that it is not cut off.
  private static func fit(_ name: String) -> (String, CGFloat) {
    func width(_ text: String, _ size: CGFloat) -> CGFloat {
      Lettering.layout(text, .anton, size: size, lineHeight: 0.98, tracking: 0.04, alignment: .leading).size
        .width
    }
    guard width(name, 19) * 0.8 > room else { return (name, 19) }
    let spaces = name.indices.filter { name[$0] == " " }
    let middle = name.count / 2
    guard
      let split = spaces.min(by: {
        abs(name.distance(from: name.startIndex, to: $0) - middle)
          < abs(name.distance(from: name.startIndex, to: $1) - middle)
      })
    else { return (name, 19) }
    var lines = name
    lines.replaceSubrange(split...split, with: "\n")
    return (lines, 16)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 18 * unit, style: .continuous)
    let letters = current ? Ink.lime : Ink.text
    ZStack {
      shape.fill(Color(hex: 0x17171D))
      shape.strokeBorder(current ? Ink.lime : Color(hex: 0x34343F), lineWidth: (current ? 2.5 : 2) * unit)
      HStack(spacing: 6 * unit) {
        let (text, size) = Self.fit(move.name.uppercased())
        T(text, .anton, size, lineHeight: 0.98, tracking: 0.04).colour(letters).limited(to: Self.room)
        Spacer(minLength: 0)
        Chip("\(counts.done)/\(counts.total)", colour: current ? Ink.lime : Ink.dim)
      }
      .padding(.horizontal, 14 * unit)
    }
    .opacity(finished && !current ? 0.5 : 1)
    .brightness(pressed ? 0.08 : 0)
    .scaleEffect(pressed ? 0.97 : 1)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(current ? [.isSelected, .isButton] : .isButton)
  }
}
