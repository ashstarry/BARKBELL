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
        /// b29 S5: pull-ups first — BW, BW+10, a BW+15 record, a missed BW+15 — with the day's body weight.
        case bodyweight = "detail.bodyweight"
        /// b34 H1c: the same workout with bench and rows done as a superset (3 rounds): chain, A1 / A2, rounds tag.
        case superset = "detail.superset"
        /// b34 H2b: the rows' third set (135 × 10) with two logged drops, 115 × 8 and 95 × 8.
        case drops = "detail.drops"
        /// b34: the H2b workout in edit mode (drop keys, the remove key, "Add a drop").
        case dropsEdit = "detail.drops.edit"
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
        var rows = WorkoutDraft.Move(id: UUID(), exerciseID: "0027", note: "", rows: [
            row(135, 10, at: 22), row(135, 10, rpe: 8, at: 26), row(135, 10, plan: true, at: 30),
        ], timed: false)
        let curl = WorkoutDraft.Move(id: UUID(), exerciseID: "0294", note: "", rows: [
            row(30, 12, at: 36), row(30, 12, at: 39),
        ], timed: false)
        let walk = WorkoutDraft.Cardio(id: UUID(), kind: "inclineWalk", exerciseID: "3666", durationSeconds: 20 * 60,
                                       distanceMeters: 1_770, speedKPH: 5.3, inclinePercent: 12, resistance: nil)
        let bike = WorkoutDraft.Cardio(id: UUID(), kind: "bike", exerciseID: nil, durationSeconds: 8 * 60 + 30,
                                       distanceMeters: nil, speedKPH: nil, inclinePercent: nil, resistance: 7)
        let pullUp = WorkoutDraft.Move(id: UUID(), exerciseID: "0652", note: "", rows: [
            row(0, 10, warm: true, at: 4), row(10, 8, at: 8), row(15, 8, pr: true, at: 12), row(15, 5, failed: true, at: 16),
        ], timed: false, bodyweight: true, assistsByDefault: false, bodyKg: Mass(168.4, unit: .lb).kilograms,
           countsBodyweight: true)
        switch state {
        case .superset:
            var a = bench, b = rows
            a.supersetGroup = "sg-0-1"
            b.supersetGroup = "sg-0-1"
            return WorkoutDraft(id: UUID(), name: "Upper A: Bench & Rows", startedAt: start, length: 52 * 60,
                                moves: [a, b, curl], cardio: [], isImported: false)
        case .drops, .dropsEdit:
            rows.rows[2].drops = [SetDrop(kg: Mass(115, unit: .lb).kilograms, reps: 8, done: true),
                                  SetDrop(kg: Mass(95, unit: .lb).kilograms, reps: 8, done: true)]
            return WorkoutDraft(id: UUID(), name: "Upper A: Bench & Rows", startedAt: start, length: 52 * 60,
                                moves: [bench, rows, curl], cardio: [], isImported: false)
        case .bodyweight:
            return WorkoutDraft(id: UUID(), name: "Upper A: Bench & Rows", startedAt: start, length: 52 * 60,
                                moves: [pullUp, rows, curl], cardio: [], isImported: false)
        case .cardio:
            return WorkoutDraft(id: UUID(), name: "Lower A: Squat & Thrust", startedAt: start, length: 64 * 60,
                                moves: [curl], cardio: [walk, bike], isImported: false)
        default:
            return WorkoutDraft(id: UUID(), name: "Upper A: Bench & Rows", startedAt: start, length: 52 * 60,
                                moves: [bench, rows, curl], cardio: [], isImported: false)
        }
    }

    var body: some View {
        LogWorkoutDetailView(original: Self.draft(state), editing: state == .edit || state == .dropsEdit, asking: state == .delete,
                             health: state == .delete ? .watch : .phone, unitOverride: .lb, distanceUnit: "mi",
                             actions: LogDetailActions())
            .accessibilityIdentifier("fixture.log." + state.rawValue)
    }
}
#endif
