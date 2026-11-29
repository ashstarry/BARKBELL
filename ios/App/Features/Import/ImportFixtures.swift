// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import ImportKit
import SwiftUI

#if DEBUG || BARKBELL_ADMIN

/// Screen fixtures of the history import (DEBUG: `-ui-fixture import.<state>`, routed by `PlanFixture.view`). The
/// summaries are real: invented CSVs run through the real `HistoryImportService.preview` against the screenshot
/// store (nothing is written).
struct ImportFixture: View {
    enum State: String, CaseIterable {
        /// "Bring your history": the steps and the file key.
        case pick
        /// A Hevy file in kilograms: counts, range, matched, the unmatched list, one skipped row.
        case summary
        /// Strong's older file (no unit in it): the kg / lb switch.
        case assumed
        /// After "Import": the counts and what they mean, and "Undo this import".
        case done
        /// A file that is not a Strong or Hevy export.
        case error
    }
    let state: State
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale

    /// Invented Hevy export (kilograms), two weeks of a push / pull / legs split, with a few lifts the roster lacks
    /// and one unreadable row.
    static let hevy = #"""
    title,start_time,end_time,description,exercise_title,superset_id,exercise_notes,set_index,set_type,weight_kg,reps,distance_km,duration_seconds,rpe
    "Push","3 Nov 2026, 18:05","3 Nov 2026, 19:10","","Bench Press (Barbell)",,"",0,"warmup",40,10,,,
    "Push","3 Nov 2026, 18:05","3 Nov 2026, 19:10","","Bench Press (Barbell)",,"",1,"normal",80,6,,,8
    "Push","3 Nov 2026, 18:05","3 Nov 2026, 19:10","","Bench Press (Barbell)",,"",2,"normal",80,5,,,9
    "Push","3 Nov 2026, 18:05","3 Nov 2026, 19:10","","Overhead Press (Barbell)",,"",0,"normal",45,8,,,
    "Push","3 Nov 2026, 18:05","3 Nov 2026, 19:10","","Lateral Raise (Dumbbell)",,"",0,"normal",10,15,,,
    "Pull","5 Nov 2026, 18:00","5 Nov 2026, 19:02","","Lat Pulldown (Cable)",,"",0,"normal",55,10,,,
    "Pull","5 Nov 2026, 18:00","5 Nov 2026, 19:02","","Face Pull (Cable)",,"",0,"normal",20,15,,,
    "Pull","5 Nov 2026, 18:00","5 Nov 2026, 19:02","","Hammer Curl (Dumbbell)",,"",0,"normal",14,10,,,
    "Legs","7 Nov 2026, 10:30","7 Nov 2026, 11:35","","Squat (Barbell)",,"",0,"normal",100,5,,,
    "Legs","7 Nov 2026, 10:30","7 Nov 2026, 11:35","","Squat (Barbell)",,"",1,"normal",100,5,,,
    "Legs","7 Nov 2026, 10:30","7 Nov 2026, 11:35","","Bulgarian Split Squat",,"",0,"normal",20,8,,,
    "Legs","7 Nov 2026, 10:30","7 Nov 2026, 11:35","","Leg Extension (Machine)",,"",0,"normal",eighty,12,,,
    "Push","10 Nov 2026, 18:10","10 Nov 2026, 19:05","","Bench Press (Barbell)",,"",0,"normal",82.5,5,,,
    "Push","10 Nov 2026, 18:10","10 Nov 2026, 19:05","","Overhead Press (Barbell)",,"",0,"normal",47.5,6,,,
    "Pull","12 Nov 2026, 18:00","12 Nov 2026, 18:58","","Lat Pulldown (Cable)",,"",0,"normal",57.5,10,,,
    "Pull","12 Nov 2026, 18:00","12 Nov 2026, 18:58","","Cable Crunch",,"",0,"normal",30,15,,,
    """#

    /// Invented Strong export in the older layout (the unit is not in the file).
    static let strong = #"""
    Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
    2026-10-06 07:10:00,"Upper",58m,"Bench Press (Barbell)",1,135,8,0,0,,,
    2026-10-06 07:10:00,"Upper",58m,"Bench Press (Barbell)",2,155,5,0,0,,,
    2026-10-06 07:10:00,"Upper",58m,"Seated Row (Cable)",1,120,10,0,0,,,
    2026-10-08 07:05:00,"Lower",1h 2m,"Squat (Barbell)",1,185,5,0,0,,,
    2026-10-08 07:05:00,"Lower",1h 2m,"Romanian Deadlift (Barbell)",1,155,8,0,0,,,
    2026-10-10 08:00:00,"Upper",55m,"Bench Press (Barbell)",1,140,8,0,0,,,
    """#

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }

    private var stage: ImportFlowView.Stage {
        let service = HistoryImportService(container: store.container, catalogue: store.catalogue, lowSleep: store.lowSleep)
        switch state {
        case .pick: return .pick
        case .summary, .assumed:
            let csv = state == .summary ? Self.hevy : Self.strong
            do { return .summary(try service.preview(data: Data(csv.utf8), fileName: "export.csv")) }
            catch { return .error(ImportFlowView.message(for: error, copy: copy)) }
        case .done:
            return .done(.init(batchID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, workouts: 46, sets: 812))
        case .error: return .error(copy.text("import.error.notExport"))
        }
    }

    var body: some View {
        ImportFlowView(stage: stage, source: state == .assumed ? .data(Data(Self.strong.utf8), name: "strong.csv") : nil)
            .accessibilityIdentifier("fixture.import." + state.rawValue)
    }
}
#endif
