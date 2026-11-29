// SPDX-License-Identifier: AGPL-3.0-only
// TASK-019: screen fixtures exist only in Debug and in the admin build (never in the normal Release app).
#if DEBUG || BARKBELL_ADMIN
import DesignSystem
import OpenGymCore
import SwiftUI

/// TASK-022 screen fixtures: a finished workout's page from LOG (`-ui-fixture log.detail…`). The real
/// `LogWorkoutDetailView` over fixture drafts; its actions do nothing.
struct LogDetailFixture: View {
    enum State: String, CaseIterable {
        /// Read first: Upper A with a warm-up, a record, an RPE, a missed set and a "by plan" set; a movement note.
        case detail = "detail"
        /// The same workout in edit mode: keys on every number, remove keys, "+ Add set", the date, "Delete workout".
        case edit = "detail.edit"
        /// A strength workout with an incline-walk finisher and a cardio-only block list (time, distance, speed, incline).
        case cardio = "detail.cardio"
        /// The delete confirmation, for a workout the watch saved to Apple Health (the extra line).
        case delete = "detail.delete"
    }
    let state: State

    static func draft(_ state: State) -> WorkoutDraft {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 18, minute: 42)) ?? .now
        func row(_ lb: Double, _ reps: Int, warm: Bool = false, pr: Bool = false, rpe: Double? = nil, failed: Bool = false,
                 plan: Bool = false, at minute: Double) -> WorkoutDraft.Row {
            WorkoutDraft.Row(id: UUID(), kg: Mass(lb, unit: .lb).kilograms, reps: reps, rpe: rpe, isWarmup: warm,
                             isFailed: failed, isFilledFromPlan: plan, completedAt: start.addingTimeInterval(minute * 60),
                             isPR: pr, hold: nil)
        }
        let bench = WorkoutDraft.Move(id: UUID(), exerciseID: "0025", note: "Elbows tucked", rows: [
            row(95, 10, warm: true, at: 4), row(185, 8, at: 8), row(195, 8, pr: true, rpe: 9, at: 12),
            row(195, 5, failed: true, at: 16),
        ], timed: false)
        let rows = WorkoutDraft.Move(id: UUID(), exerciseID: "0027", note: "", rows: [
            row(135, 10, at: 22), row(135, 10, rpe: 8, at: 26), row(135, 10, plan: true, at: 30),
        ], timed: false)
        let curl = WorkoutDraft.Move(id: UUID(), exerciseID: "0294", note: "", rows: [
            row(30, 12, at: 36), row(30, 12, at: 39),
        ], timed: false)
        let walk = WorkoutDraft.Cardio(id: UUID(), kind: "inclineWalk", exerciseID: "3666", durationSeconds: 20 * 60,
                                       distanceMeters: 1_770, speedKPH: 5.3, inclinePercent: 12, resistance: nil)
        let bike = WorkoutDraft.Cardio(id: UUID(), kind: "bike", exerciseID: nil, durationSeconds: 8 * 60 + 30,
                                       distanceMeters: nil, speedKPH: nil, inclinePercent: nil, resistance: 7)
        switch state {
        case .cardio:
            return WorkoutDraft(id: UUID(), name: "Lower A: Squat & Thrust", startedAt: start, length: 64 * 60,
                                moves: [curl], cardio: [walk, bike], isImported: false)
        default:
            return WorkoutDraft(id: UUID(), name: "Upper A: Bench & Rows", startedAt: start, length: 52 * 60,
                                moves: [bench, rows, curl], cardio: [], isImported: false)
        }
    }

    var body: some View {
        LogWorkoutDetailView(original: Self.draft(state), editing: state == .edit, asking: state == .delete,
                             health: state == .delete ? .watch : .phone, unitOverride: .lb, distanceUnit: "mi",
                             actions: LogDetailActions())
            .accessibilityIdentifier("fixture.log." + state.rawValue)
    }
}
#endif
