// SPDX-License-Identifier: AGPL-3.0-only
#if WATCH_LAB
import Foundation
import WatchLink

/// Self-contained deterministic prescription used by the isolated probe and scenario runners.
public enum ProbeFixture {
  /// Construct a three-exercise probe plan, optionally already running or supporting undo.
  public static func make(now: Date, running: Bool = false, undo: Bool = false) -> FakeTrainingPort
  {
    let moves = ["Back squat", "Hip thrust", "Leg curl"].enumerated().map { i, name in
      Move(
        id: i, name: name, unit: .kg, amountUnit: .reps, loads: [55, 57.5, 60, 62.5, 65],
        rows: (0..<4).map { SetRow(id: i * 4 + $0, weight: 60, amount: 8) })
    }
    var state = WorkoutState(
      session: UUID(), name: "Leg day", coach: .mack, started: now, moves: moves)
    state.running = running
    var widget = WidgetState(updated: now)
    widget.name = state.name
    widget.mode = running ? .live : .today
    widget.streak = 12
    widget.moves = 3
    widget.minutes = 45
    widget.planned = 12
    let calendar = Calendar.current
    widget.expectedTraining = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now)
    widget.lateAt = widget.expectedTraining?.addingTimeInterval(7200)
    widget.nextWorkout = "Push"
    widget.nextTrainingDay = calendar.date(byAdding: .day, value: 1, to: now)
    return FakeTrainingPort(snapshot: state, today: widget, supportsUndo: undo)
  }
}

#endif
