// SPDX-License-Identifier: AGPL-3.0-only
// TASK-019: screen fixtures exist only in Debug and in the admin build (never in the normal Release app).
#if DEBUG || BARKBELL_ADMIN
import DesignSystem
import SwiftUI

/// Screen fixtures for the logger's sheets (`-ui-fixture swap.<state>`; ShellRoot honours it in DEBUG only): the real
/// `LoggerSwapSheet` / `LoggerExerciseList` presented over the logger fixture, as the logger presents them.
///
/// SEAM: the lift (`0739` sled 45° leg press), its three stand-ins and the workout's lifts are fixture data, not
/// `TrainingStore.swapChoices` / the session. Names come from the catalogue.
struct SwapFixture: View {
  enum State: String, CaseIterable {
    /// The mockup (`b8_gear_menu.html` right phone): three stand-ins and "I don't have this machine".
    case sheet
    /// Designed: after "I don't have this machine", the next pick is remembered.
    case missing
    /// Designed: no stand-in fits this gym.
    case none
    /// Designed: the workout's exercise list (`logger.exercises`).
    case exercises
  }
  let state: State
  @Environment(TrainingStore.self) private var store
  @Environment(\.locale) private var locale
  @SwiftUI.State private var shown = false
  /// Mock-up b21: a drag in the fixture reorders it as the store would (`ExerciseOrder.reordered`).
  @SwiftUI.State private var dragged: [String]?

  private func name(_ id: String) -> String { LoggerSwapSheet.display(WorkoutCopy.exercise(store.catalogue[id], locale)) }

  var body: some View {
    LoggerFixture(state: .ready)
      .accessibilityIdentifier("fixture.swap." + state.rawValue)
      .loggerPaperSheet(isPresented: shown, onDismiss: { shown = false }) { sheet }
      .onAppear { shown = true }
  }

  @ViewBuilder private var sheet: some View {
    if state == .exercises {
      LoggerExerciseList(rows: ordered(listRows), select: { _ in }, reorder: { dragged = $0 }, close: { shown = false })
    } else {
      LoggerSwapSheet(
        lift: WorkoutCopy.exercise(store.catalogue["0739"], locale),
        choices: state == .none ? [] : ["1760", "2960", "1197"].map { .init(id: $0, name: name($0)) },
        canRemoveMachine: true, removing: state == .missing, pick: { _ in }, missing: {})
    }
  }

  /// A finished leg press first (its tick), the squat in progress, then what is left.
  private var listRows: [LoggerExerciseList.Row] {
    let (session, entry) = LoggerFixture.session(.rest)
    func extra(_ id: String) -> TrainingEntryView {
      TrainingEntryView(id: UUID(uuidString: "00000000-0000-0000-0000-00000000\(id)")!, exerciseID: id, note: "", rows: [], targetKg: 0, targetReps: 10,
                        previousKg: nil, previousReps: nil, timed: false)
    }
    let lifts = [extra("0739")] + session.entries + [extra("2960")]
    return lifts.map { e in
      let row = LoggerExerciseList.row(e, current: entry.id, catalogue: store.catalogue, locale: locale)
      guard e.rows.isEmpty else { return row }
      let done = e.exerciseID == "0739" ? 3 : 0
      return .init(id: row.id, exerciseID: row.exerciseID, name: row.name, done: done, total: 3, current: false)
    }
  }

  private func ordered(_ rows: [LoggerExerciseList.Row]) -> [LoggerExerciseList.Row] {
    guard let dragged else { return rows }
    let ids = rows.compactMap { UUID(uuidString: $0.id) }
    let finished = Set(rows.filter { !$0.movable }.compactMap { UUID(uuidString: $0.id) })
    let order = ExerciseOrder.reordered(ids, finished: finished, proposed: dragged.compactMap(UUID.init(uuidString:)))
    return order.compactMap { id in rows.first { $0.id == id.uuidString } }
  }
}
#endif
