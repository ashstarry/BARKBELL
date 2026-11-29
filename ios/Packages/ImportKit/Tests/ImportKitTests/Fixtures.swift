// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import Foundation
import ImportKit
import OpenGymCore
import SwiftData

/// Invented workouts that reproduce every layout quirk found in real Strong and Hevy exports
/// (see handoff/IMPORT-001.REPORT.md). Nothing here is copied from a downloaded file.
enum Fixture {
    static let utc = TimeZone(identifier: "UTC")!
    /// 2026-11-25 00:00 UTC: every fixture date is before it.
    static let now = Date(timeIntervalSince1970: 1_795_651_200)
    static func options(_ unit: MassUnit = .kg) -> ImportOptions { ImportOptions(assumedWeightUnit: unit, timeZone: utc, now: now) }
    static let catalogue = try! ExerciseCatalogue()
    static let importer = HistoryImporter(catalogue: catalogue)

    /// Strong, older comma layout: unit not stated, "1h 5m" durations, reps written as "8.0", quoted cells with
    /// separators and line breaks, empty weights, timed and distance sets, W/D/F set order.
    static let strongOld = #"""
    Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
    2025-03-04 07:12:45,"Morning Grind",1h 5m,"Bench Press (Barbell)",W,40.0,10.0,0,0.0,"","Slept fine, felt ""ok""",
    2025-03-04 07:12:45,"Morning Grind",1h 5m,"Bench Press (Barbell)",1,80.0,5.0,0,0.0,"Paused, then
    pressed",,8
    2025-03-04 07:12:45,"Morning Grind",1h 5m,"Bench Press (Barbell)",2,82.5,5.0,0,0.0,,,8.5
    2025-03-04 07:12:45,"Morning Grind",1h 5m,"Bench Press (Barbell)",D,60.0,8.0,0,0.0,,,
    2025-03-04 07:12:45,"Morning Grind",1h 5m,"Pull Up",1,,8.0,0,0.0,,,
    2025-03-04 07:12:45,"Morning Grind",1h 5m,"Pull Up",F,,6.0,0,0.0,,,10
    2025-03-04 07:12:45,"Morning Grind",1h 5m,"Plank",1,0,0,0,60.0,,,
    2025-03-04 07:12:45,"Morning Grind",1h 5m,"Running",1,0,0,5,1500,,,
    2025-03-04 07:12:45,"Morning Grind",1h 5m,"Snatch, Hang (Barbell)",1,30.0,3.0,0,0.0,,,
    2025-03-06 18:00:10,"Leg Day",52m,"Squat (Barbell)",1,100.0,5.0,0,0.0,,,
    2025-03-06 18:00:10,"Leg Day",52m,"Squat (Barbell)",2,105.0,5.0,0,0.0,,,
    2025-03-06 18:00:10,"Leg Day",52m,"Leg Extension (Machine)",1,45.0,12.0,0,0.0,,,
    """#

    /// Strong, newer layout: semicolons, quoted headers, "Workout #", duration in seconds, units in the column names,
    /// decimal commas, "Rest Timer" and "Note" rows.
    static let strongNew = #"""
    "Workout #";"Date";"Workout Name";"Duration (sec)";"Exercise Name";"Set Order";"Weight (kg)";"Reps";"RPE";"Distance (meters)";"Seconds";"Notes";"Workout Notes"
    1;"2025-05-10 09:30:00";"Push A";3720;"Bench Press (Barbell)";"Note";;;;;;"Elbows tucked";""
    1;"2025-05-10 09:30:00";"Push A";3720;"Bench Press (Barbell)";"W";40;10;;;;"";"Strong session; new belt"
    1;"2025-05-10 09:30:00";"Push A";3720;"Bench Press (Barbell)";"Rest Timer";;;;;120;"";""
    1;"2025-05-10 09:30:00";"Push A";3720;"Bench Press (Barbell)";1;62,5;8;7,5;;;"";""
    1;"2025-05-10 09:30:00";"Push A";3720;"Bench Press (Barbell)";2;62,5;7;8;;;"";""
    1;"2025-05-10 09:30:00";"Push A";3720;"Lateral Raise (Dumbbell)";1;7,5;15;;;;"";""
    2;"2025-05-12 17:45:00";"Cardio";1800;"Rowing (Machine)";1;;;;5000;1200;"";""
    """#

    /// The same newer layout in pounds.
    static let strongNewLb = #"""
    "Workout #";"Date";"Workout Name";"Duration (sec)";"Exercise Name";"Set Order";"Weight (lbs)";"Reps";"RPE";"Distance (meters)";"Seconds";"Notes";"Workout Notes"
    1;"2025-06-01 08:00:00";"Upper";2400;"Bench Press (Barbell)";1;135;10;;;;"";""
    1;"2025-06-01 08:00:00";"Upper";2400;"Bench Press (Barbell)";2;185,5;5;;;;"";""
    """#

    /// Hevy in kilograms: "4 Mar 2025, 18:30" dates, 0-based set index, set types, supersets, `\\n` in notes.
    static let hevyKg = #"""
    "title","start_time","end_time","description","exercise_title","superset_id","exercise_notes","set_index","set_type","weight_kg","reps","distance_km","duration_seconds","rpe"
    "Pull Day","4 Mar 2025, 18:30","4 Mar 2025, 19:42","Back, then arms","Lat Pulldown (Cable)",,"Full stretch\nslow negative",0,"warmup",30,12,,,
    "Pull Day","4 Mar 2025, 18:30","4 Mar 2025, 19:42","Back, then arms","Lat Pulldown (Cable)",,"Full stretch\nslow negative",1,"normal",55,10,,,8
    "Pull Day","4 Mar 2025, 18:30","4 Mar 2025, 19:42","Back, then arms","Lat Pulldown (Cable)",,"Full stretch\nslow negative",2,"dropset",40,12,,,
    "Pull Day","4 Mar 2025, 18:30","4 Mar 2025, 19:42","Back, then arms","Bicep Curl (Cable)",0,"",0,"normal",20,12,,,
    "Pull Day","4 Mar 2025, 18:30","4 Mar 2025, 19:42","Back, then arms","Hammer Curl (Dumbbell)",0,"",0,"failure",14,9,,,9.5
    "Pull Day","4 Mar 2025, 18:30","4 Mar 2025, 19:42","Back, then arms","Zorblax Pull (Cable)",1,"",0,"normal",15,15,,,
    "Pull Day","4 Mar 2025, 18:30","4 Mar 2025, 19:42","Back, then arms","Plank",,"",0,"normal",,,,75,
    "Pull Day","4 Mar 2025, 18:30","4 Mar 2025, 19:42","Back, then arms","Treadmill",,"",0,"normal",,,2.4,900,
    "Legs","6 Mar 2025, 07:05","6 Mar 2025, 08:01","","Squat (Barbell)",,"",0,"normal",100,5,,,
    """#

    /// Hevy in pounds and miles.
    static let hevyLb = #"""
    title,start_time,end_time,description,exercise_title,superset_id,exercise_notes,set_index,set_type,weight_lbs,reps,distance_miles,duration_seconds,rpe
    "Upper","1 Jun 2025, 08:00","1 Jun 2025, 09:00","","Bench Press (Barbell)",,"",0,"normal",135,10,,,
    "Upper","1 Jun 2025, 08:00","1 Jun 2025, 09:00","","Bench Press (Barbell)",,"",1,"normal",185.5,5,,,
    "Upper","1 Jun 2025, 08:00","1 Jun 2025, 09:00","","Running",,"",0,"normal",,,3.1,1680,
    """#

    /// Rows that must be skipped, each for its own reason, between two good rows.
    static let strongBad = #"""
    Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
    2025-04-01 10:00:00,Good,1h,Bench Press (Barbell),1,80,5,0,0,,,
    not-a-date,Broken,1h,Bench Press (Barbell),1,80,5,0,0,,,
    2025-02-30 10:00:00,Broken,1h,Bench Press (Barbell),1,80,5,0,0,,,
    2031-01-01 10:00:00,Future,1h,Bench Press (Barbell),1,80,5,0,0,,,
    2025-04-01 10:00:00,Good,1h,,1,80,5,0,0,,,
    2025-04-01 10:00:00,Good,1h,Bench Press (Barbell),2,eighty,5,0,0,,,
    2025-04-01 10:00:00,Good,1h,Bench Press (Barbell),3,Infinity,5,0,0,,,
    2025-04-01 10:00:00,Good,1h,Bench Press (Barbell),4,-5,5,0,0,,,
    2025-04-01 10:00:00,Good,1h,Bench Press (Barbell),5,5000,1,0,0,,,
    2025-04-01 10:00:00,Good,1h,Bench Press (Barbell),6,0,0,0,0,,,
    2025-04-01 10:00:00,Good,1h,Bench Press (Barbell),7,80,five,0,0,,,
    2025-04-01 10:00:00,Good,1h,Bench Press (Barbell),8,82.5,3,0,0,,,
    2025-04-01 10:00:00,Good,1h,Bench Press (Barbell),9,80
    """#

    /// A Strong file with the column names written in Spanish (no real sample found; names are a reasoned guess) and
    /// Hevy dates with Spanish month words.
    static let strongSpanish = #"""
    Fecha;Nombre del entrenamiento;Duración;Nombre del ejercicio;Orden de la serie;Peso;Repeticiones;Distancia;Segundos;Notas;Notas del entrenamiento;RPE
    2025-07-02 19:00:00;Pierna;1h 10m;Sentadilla (Barra);1;90,5;6;0;0;;;
    2025-07-02 19:00:00;Pierna;1h 10m;Extensión de piernas (Máquina);1;40;12;0;0;;;
    """#
    static let hevySpanishDates = #"""
    title,start_time,end_time,description,exercise_title,superset_id,exercise_notes,set_index,set_type,weight_kg,reps,distance_km,duration_seconds,rpe
    "Empuje","4 abr 2025, 18:30","4 abr 2025, 19:30","","Press de banca (Barra)",,"",0,"normal",70,8,,,
    "Empuje","15 sept 2025, 07:00","15 sept 2025, 08:00","","Press de banca (Barra)",,"",0,"normal",72.5,8,,,
    """#

    static func parse(_ text: String, unit: MassUnit = .kg) throws -> ImportResult {
        try importer.parse(text: text, options: options(unit))
    }

    static func store() throws -> ModelContainer { try BarkbellStore.makeContainer(inMemory: true) }

    /// Parses, plans against the store and applies, returning the plan.
    @discardableResult
    static func importInto(_ container: ModelContainer, _ text: String, unit: MassUnit = .kg, name: String = "file.csv") throws -> ImportPlan {
        let context = ModelContext(container)
        let plan = ImportPlanner.plan(try parse(text, unit: unit), fileName: name,
                                      existing: try ImportWriter.existingHistory(in: context), catalogue: catalogue)
        try ImportWriter.apply(plan, in: context, now: now)
        return plan
    }

    /// Hevy rows for workouts on the given days of March 2025, one bench set each, weights 60 + day.
    static func hevyDays(_ days: [Int]) -> String {
        var lines = [#"title,start_time,end_time,description,exercise_title,superset_id,exercise_notes,set_index,set_type,weight_kg,reps,distance_km,duration_seconds,rpe"#]
        for d in days {
            lines.append(#""Day \#(d)","\#(d) Mar 2025, 18:00","\#(d) Mar 2025, 19:00","","Bench Press (Barbell)",,"",0,"normal",\#(60 + d),5,,,"#)
        }
        return lines.joined(separator: "\n")
    }
}
