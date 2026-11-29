// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import OpenGymCore
import SwiftUI

/// The in-workout swap (`logger.swap`), laid out from `b8_gear_menu.html` (right phone, `.swap-sheet`): which lift,
/// "Swap this one", up to three stand-ins, and "I don't have this machine" for a machine the gym does not have.
/// Element numbers: `ios/build/ui/09_swap/INVENTORY.md`.
struct LoggerSwapSheet: View {
  struct Choice: Identifiable {
    let id: String
    let name: String
  }
  let lift: String
  let choices: [Choice]
  /// The machine can be remembered as missing (and that has not been chosen yet).
  let canRemoveMachine: Bool
  /// The user said the machine is missing: the next pick is remembered.
  let removing: Bool
  let pick: (String) -> Void
  let missing: () -> Void
  @Environment(\.locale) private var locale
  @State private var height: CGFloat = 0

  private func copy(_ key: String) -> String { WorkoutCopy.text(key, locale) }

  var body: some View {
    LoggerPaperSheet(height: $height) {
      // 2 · .lift-label
      BBLiftLabel(Text(verbatim: lift))
      // 3 · h1
      BBSwapTitle(copy("Swap this one")).padding(.top, 6).padding(.bottom, 13)
      // 4 · .subs
      VStack(spacing: 7) {
        if choices.isEmpty {
          Text(verbatim: copy("No matching swaps here.")).font(BBFont.face(.barlow(600), 17)).foregroundStyle(BBColor.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        ForEach(Array(choices.prefix(3).enumerated()), id: \.element.id) { ix, move in
          Button {
            pick(move.id)
          } label: {
            BBSwapRow(Text(verbatim: move.name))
          }
          .buttonStyle(BBPressStyle()).bbKeySound(.choice)
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier("logger.swap.option.\(ix)")
        }
      }
      // 5 · .missing
      if canRemoveMachine && !removing {
        Button(action: missing) {
          BBMissingKey(
            title: copy("I don't have this machine"),
            detail: Text(verbatim: copy("workout.swap.no_machine_sub")))
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.choice)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("logger.swap.missing")
        .padding(.top, 18)
      } else if removing {
        // Designed: after "I don't have this machine" the panel turns into the instruction for the next tap.
        BBMissingKey(title: copy("Choose a replacement to remember this change."), detail: nil, glyph: .check)
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier("logger.swap.remembering")
          .padding(.top, 18)
      }
    }
  }
}

/// "Workout exercises" (`logger.exercises`): designed in the swap sheet's language — no mockup. Each lift is a choice
/// row with its picture and how many sets are logged; the one in progress is lit, finished ones carry the logger's
/// lime tick. Mock-up b21: every exercise not finished has a grip before its count; dragging it changes this workout's
/// order (`ExerciseOrder`: finished exercises keep their places, the others trade places among the rest).
struct LoggerExerciseList: View {
  struct Row: Identifiable {
    let id: String
    let exerciseID: String
    let name: String
    let done: Int
    let total: Int
    let current: Bool
    /// Not finished: it can be dragged to another unfinished exercise's place.
    var movable: Bool { done < total }
  }
  let rows: [Row]
  let select: (Row) -> Void
  /// The unfinished exercises' ids in their new order (called once, when a drag ends somewhere new).
  var reorder: ([String]) -> Void = { _ in }
  let close: () -> Void
  @Environment(\.locale) private var locale
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var height: CGFloat = 0
  /// While a grip is held: the order on screen, the row held, where its centre started and the finger's travel.
  @State private var order: [String]?
  @State private var held: String?
  @State private var heldFrom: CGFloat = 0
  @State private var travel: CGFloat = 0
  @State private var heights: [String: CGFloat] = [:]

  private func copy(_ key: String) -> String { WorkoutCopy.text(key, locale) }
  private static let gap: CGFloat = 7

  private var shown: [Row] {
    guard let order else { return rows }
    return order.compactMap { id in rows.first { $0.id == id } }
  }

  var body: some View {
    LoggerPaperSheet(height: $height) {
      HStack(alignment: .top) {
        BBLiftLabel(
          Text(verbatim: String(format: copy("%@ exercises"), locale: locale, TrainingNumber.count(rows.count))),
          glyph: .down)
        Spacer(minLength: 8)
        Button(action: close) {
          BBIcon(.xmark, size: 22, stroke: 2.6).foregroundStyle(BBColor.ink).frame(width: 30, height: 26)
            .bbHitArea(width: 30, height: 26)
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.back)
        .accessibilityLabel(Text(verbatim: copy("Close")))
        .padding(.top, -4)
      }
      BBSwapTitle(copy("Workout exercises")).padding(.top, 6).padding(.bottom, 13)
      VStack(spacing: Self.gap) {
        ForEach(shown) { row in
          let lifted = held == row.id
          Button {
            select(row)
          } label: {
            BBSwapRow(Text(verbatim: row.name), lit: row.current) {
              BBSwapThumb(TrainingArt.exercise(row.exerciseID))
            } trailing: {
              HStack(spacing: 10) {
                if row.movable { grip(row) }
                BBSwapCount(Text(verbatim: "\(row.done)/\(row.total)"), done: row.total > 0 && row.done >= row.total)
              }
            }
          }
          .buttonStyle(BBPressStyle()).bbKeySound(.choice)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[row.id] = $0 }
          .scaleEffect(lifted ? 1.03 : 1)
          .offset(y: lifted ? offset(row.id) : 0)
          .zIndex(lifted ? 1 : 0)
          .accessibilityElement(children: .combine)
          .accessibilityValue(Text(verbatim: String(format: copy("%@ of %@"), locale: locale, String(row.done), String(row.total))))
          .accessibilityAddTraits(row.current ? .isSelected : [])
          .accessibilityIdentifier("logger.exercise.\(row.exerciseID)")
          .accessibilityAction(named: Text(verbatim: copy("Move up"))) { step(row.id, by: -1) }
          .accessibilityAction(named: Text(verbatim: copy("Move down"))) { step(row.id, by: 1) }
        }
      }
      .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: order)
      .sensoryFeedback(.selection, trigger: order)
    }
  }

  /// Two short ink bars (mock-up b21), with a 44 pt hold-and-drag area.
  private func grip(_ row: Row) -> some View {
    VStack(spacing: 4) {
      Capsule().frame(width: 22, height: 3)
      Capsule().frame(width: 22, height: 3)
    }
    .foregroundStyle(BBColor.ink.opacity(0.55))
    .frame(width: 30, height: 30)
    .contentShape(Rectangle().inset(by: -7))
    .highPriorityGesture(
      DragGesture(minimumDistance: 0, coordinateSpace: .global)
        .onChanged { drag in
          if held != row.id { begin(row.id) }
          travel = drag.translation.height
          follow(row.id)
        }
        .onEnded { _ in end() })
    .accessibilityHidden(true)
    .accessibilityIdentifier("logger.exercise.grip.\(row.exerciseID)")
  }

  private var finished: Set<UUID> { Set(rows.filter { !$0.movable }.compactMap { UUID(uuidString: $0.id) }) }

  /// The centre of `id` when the rows stand in `order`.
  private func centre(_ id: String, in order: [String]) -> CGFloat {
    var top: CGFloat = 0
    for other in order {
      let h = heights[other] ?? 49
      if other == id { return top + h / 2 }
      top += h + Self.gap
    }
    return top
  }

  private func begin(_ id: String) {
    let start = rows.map(\.id)
    order = start
    held = id
    heldFrom = centre(id, in: start)
    travel = 0
  }

  /// Puts the held row in the unfinished place nearest the finger (`ExerciseOrder.move`).
  private func follow(_ id: String) {
    guard let uuid = UUID(uuidString: id) else { return }
    let base = rows.compactMap { UUID(uuidString: $0.id) }
    let finger = heldFrom + travel
    var best: [String]? = nil
    var distance = CGFloat.infinity
    for slot in 0..<rows.filter(\.movable).count {
      let candidate = ExerciseOrder.move(base, finished: finished, id: uuid, toSlot: slot).map(\.uuidString)
      let d = abs(centre(id, in: candidate) - finger)
      if d < distance { (best, distance) = (candidate, d) }
    }
    if let best, best != order { order = best }
  }

  /// The held row follows the finger from wherever its place is now.
  private func offset(_ id: String) -> CGFloat {
    heldFrom + travel - centre(id, in: order ?? rows.map(\.id))
  }

  private func end() {
    let dropped = order
    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
      held = nil
      travel = 0
    }
    if let dropped, dropped != rows.map(\.id) { reorder(movable(dropped)) }
    order = nil
  }

  private func movable(_ ids: [String]) -> [String] {
    ids.filter { id in rows.first { $0.id == id }?.movable == true }
  }

  /// VoiceOver: one unfinished place up or down.
  private func step(_ id: String, by delta: Int) {
    guard let uuid = UUID(uuidString: id) else { return }
    let base = rows.compactMap { UUID(uuidString: $0.id) }
    let open = base.filter { !finished.contains($0) }
    guard let rank = open.firstIndex(of: uuid), open.indices.contains(rank + delta) else { return }
    reorder(movable(ExerciseOrder.move(base, finished: finished, id: uuid, toSlot: rank + delta).map(\.uuidString)))
  }
}

/// The `.swap-sheet` body: grip, then the content (padding 10 18 33 inside a 3 pt ink edge). Taller content scrolls.
/// Present it with `loggerPaperSheet(isPresented:onDismiss:content:)`, which draws the veil and the paper.
struct LoggerPaperSheet<Content: View>: View {
  @Binding var height: CGFloat
  @ViewBuilder let content: () -> Content
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) { content() }
        .padding(.horizontal, 18 + 3).padding(.top, 10 + 3 + 4 + 12).padding(.bottom, 33)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(maxHeight: height > 0 ? height : nil)
    .overlay(alignment: .top) {
      Capsule().fill(BBColor.swapGrip).frame(width: 36, height: 4).padding(.top, 13).accessibilityHidden(true)
    }
    .foregroundStyle(BBColor.ink)
  }
}

extension View {
  /// Presents a paper sheet the way the prototype draws `.swap-sheet`: a flat `rgba(7,7,9,.53)` veil over the whole
  /// screen and the paper rising from the bottom edge, full width (a system sheet at a partial height floats inset
  /// with all four corners rounded on iOS 26 and later). Tapping the veil, dragging the paper down or the escape
  /// gesture closes it.
  func loggerPaperSheet<Sheet: View>(
    isPresented: Bool, onDismiss: @escaping () -> Void, @ViewBuilder content: @escaping () -> Sheet
  ) -> some View {
    modifier(LoggerPaperSheetHost(isPresented: isPresented, onDismiss: onDismiss, sheet: content))
  }
}

private struct LoggerPaperSheetHost<Sheet: View>: ViewModifier {
  let isPresented: Bool
  let onDismiss: () -> Void
  let sheet: () -> Sheet
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.locale) private var locale
  @State private var drag: CGFloat = 0

  func body(content: Content) -> some View {
    content.overlay {
      GeometryReader { screen in
        ZStack(alignment: .bottom) {
          // The veil stays in the tree and only fades, so it never catches a tap meant for the page while it goes.
          Color(red: 7 / 255, green: 7 / 255, blue: 9 / 255).opacity(isPresented ? 0.53 : 0)
            .ignoresSafeArea()
            .onTapGesture(perform: onDismiss)
            .allowsHitTesting(isPresented)
            .accessibilityHidden(true)
          if isPresented {
            sheet()
              .background { BBSwapSheetFace() }
              .offset(y: max(0, drag))
              .frame(maxHeight: screen.size.height + screen.safeAreaInsets.bottom - 40, alignment: .bottom)
              .gesture(
                DragGesture(minimumDistance: 8)
                  .onChanged { drag = $0.translation.height }
                  .onEnded { value in
                    if value.translation.height > 90 || value.predictedEndTranslation.height > 220 { onDismiss() }
                    withAnimation(.snappy) { drag = 0 }
                  })
              .accessibilityElement(children: .contain)
              .accessibilityAddTraits(.isModal)
              .accessibilityAction(.escape, onDismiss)
              .transition(reduceMotion ? .opacity : .move(edge: .bottom))
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea(.container, edges: .bottom)
        // A sheet sliding away (removal transition) must not swallow taps on the page under it.
        .allowsHitTesting(isPresented)
      }
      .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.3), value: isPresented)
    }
  }
}

extension LoggerSwapSheet {
  /// Catalogue names are lower case ("dumbbell goblet squat"); a row starts with a capital, as the mockup's do.
  static func display(_ name: String) -> String { name.prefix(1).uppercased() + name.dropFirst() }
}

extension LoggerExerciseList {
  /// One row per planned lift: logged or missed sets out of all sets (warm-ups included, as the tally counts).
  @MainActor static func row(
    _ entry: TrainingEntryView, current: UUID?, catalogue: ExerciseCatalogue, locale: Locale
  ) -> Row {
    Row(
      id: entry.id.uuidString, exerciseID: entry.exerciseID,
      name: LoggerSwapSheet.display(WorkoutCopy.exercise(catalogue[entry.exerciseID], locale)),
      done: entry.rows.filter { $0.completedAt != nil || $0.isFailed }.count, total: entry.rows.count,
      current: entry.id == current)
  }
}
