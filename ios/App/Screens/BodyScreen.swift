// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import DesignSystem
import OpenGymCore
import SwiftData
import SwiftUI

/// Tab 5, BODY: the figure for what the user has (not) been doing, the weekly cardio goal, the 7-day bodyweight
/// average (`TrainingStore.bodyWeightTrend()`; the tile opens `BodyWeightSheet`) and three lift records. Layout in
/// `BodySurface`; this view reads the stores and saves body weights.
struct BodyScreen: View {
    var profile: UserProfile
    @Query private var sessions: [WorkoutSession]
    @Query private var weights: [BodyweightEntry]
    @Query private var calibrations: [BodyCalibration]
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    @State private var turned = false
    @State private var weighing = false
    /// Bumped after a save or a delete, so the tile and the sheet read the store again at once.
    @State private var revision = 0
    /// b29: the muscle map and the lifts' strength levels, worked out off the drawing path (the recovery engine runs
    /// JavaScript) whenever the workouts or the body data change.
    @State private var muscleStates: [String: MuscleState] = [:]
    @State private var strength: (byLift: [StandardLift: StrengthAssessment], hasWeighIn: Bool, sex: String?) = ([:], false, nil)

    var body: some View {
        BodySurface(model: model, turned: $turned, actions: BodyActions(weight: { weighing = true }))
            .loggerPaperSheet(isPresented: weighing, onDismiss: { weighing = false }) {
                BodyWeightSheet(unit: profile.weightUnit, entries: entries, trace: trend?.points.map { display($0.kg) } ?? [],
                                height: measure(try? store.height(), height: true),
                                bodyFat: measure(try? store.bodyFat(), height: false),
                                save: save, delete: { try? store.deleteBodyWeight($0); revision += 1 },
                                saveMeasure: saveMeasure)
                .task { await readHealth(ask: true) }
            }
            .task { await readHealth(ask: false) }
            .task(id: "\(sessions.count)-\(sessions.filter { $0.endedAt != nil }.count)-\(weights.count)-\(revision)-\(calibrations.first?.sex ?? "")") {
                muscleStates = (try? store.muscleStates(now: AppClock.now())) ?? [:]
                strength = (try? store.strengthAssessments()) ?? ([:], false, nil)
            }
    }

    // MARK: b29 · Apple Health, height and body fat (kept on this device)

    /// Reads body mass, height and body fat from Apple Health into the body store. `ask`: the weight sheet is open, so
    /// Health's own sheet may come up once for these types (only for a user who already answered Health before).
    private func readHealth(ask: Bool) async {
        if ask { await HealthBodyReader.askIfNeeded() }
        guard let read = await HealthBodyReader.read(now: AppClock.now()) else { return }
        try? store.storeHealthReadings(read)
        revision += 1
    }

    private func measure(_ value: BodyMeasureValue?, height: Bool) -> BodyWeightSheet.Measure? {
        value.map {
            BodyWeightSheet.Measure(text: height ? BodyStats.height($0.value, unit: profile.weightUnit)
                                                 : TrainingNumber.format($0.value) + " %", fromHealth: $0.fromHealth)
        }
    }

    private func saveMeasure(_ height: Bool, _ text: String) -> Bool {
        let value = height ? BodyStats.parseHeight(text, unit: profile.weightUnit) : BodyStats.parseBodyFat(text)
        guard let value else { return false }
        defer { revision += 1 }
        return (try? store.saveMeasurement(height ? BodyMeasurement.heightKind : BodyMeasurement.bodyFatKind, value: value)) != nil
    }

    // MARK: body weight (TASK-012 Part G)

    /// Recomputed whenever an entry is added or removed (`weights` is observed).
    private var trend: BodyWeightTrend? { _ = (weights.count, revision); return try? store.bodyWeightTrend() }

    private var entries: [BodyWeightSheet.Entry] {
        _ = (weights.count, revision)
        let rows = (try? store.bodyWeightEntries(days: 30)) ?? []
        // DECISION: the sheet lists the five latest entries of the last 30 days.
        return rows.prefix(5).map { row in
            BodyWeightSheet.Entry(id: row.id,
                                  date: row.measuredAt.formatted(.dateTime.locale(locale).weekday(.abbreviated).month(.abbreviated).day()),
                                  value: TrainingNumber.format(display(row.kg)), fromHealth: row.fromHealth)
        }
    }

    private func save(_ value: Double) -> Bool {
        let kg = profile.weightUnit == "lb" ? Measurement(value: value, unit: UnitMass.pounds).converted(to: .kilograms).value : value
        defer { revision += 1 }
        return (try? store.logBodyWeight(kg, at: AppClock.now())) != nil
    }

    private var copy: TrainingCopy { .init(locale: locale) }
    private var calendar: Calendar { .current }

    private var model: BodyModel {
        let finished = sessions.filter { $0.endedAt != nil }
        let (mood, days) = BodyMoodRule.figure(sessions: finished, now: AppClock.now(), calendar: calendar,
                                               cardioGoal: cardioGoal) { id in
            store.catalogue[id]?.movement.bodyPart
        }
        return BodyModel(
            female: calibrations.first?.sex == "female", mood: mood, days: days, coachID: profile.coachID,
            line: copy.text("body.line." + mood.rawValue),
            cardioMinutes: cardioMinutes, cardioGoal: cardioGoal,
            stats: BodyModel.stats(weight: trend, heightCm: (try? store.height())?.value,
                                   fat: try? store.bodyFatTrend(), unit: profile.weightUnit, copy: copy),
            records: [lift("squat", copy.text("BEST SQUAT"), BodyRecords.squat, .squat),
                      lift("bench", copy.text("BEST BENCH"), BodyRecords.bench, .bench),
                      lift("deadlift", copy.text("BEST DEADLIFT"), BodyRecords.deadlift, .deadlift),
                      lift("press", copy.text("body.best.press"), BodyRecords.press, .press)],
            muscles: BodyModel.muscles(muscleStates, copy: copy),
            picture: BodyArt.picture(mood, day: BodyArt.day(AppClock.now(), calendar: calendar)))
    }

    // MARK: cardio (the same week and goal as the plan's weekly cardio)

    private var cardioMinutes: Int {
        let week = calendar.dateInterval(of: .weekOfYear, for: AppClock.now())
        let seconds = sessions.filter { week?.contains($0.startedAt) == true }
            .flatMap { $0.segments ?? [] }.reduce(0) { $0 + $1.durationSeconds }
        return seconds / 60
    }
    private var cardioGoal: Int {
        Set(profile.trainingDays).count * TrainingStore.cardioMinutes(profile.cardioPreference)
    }

    // MARK: records

    private func display(_ kg: Double) -> Double {
        profile.weightUnit == "lb" ? Measurement(value: kg, unit: UnitMass.kilograms).converted(to: .pounds).value : kg
    }

    private func lift(_ id: String, _ label: String, _ exercises: Set<String>, _ standard: StandardLift) -> BodyModel.Record {
        // Imported workouts count; sets filled from the plan and open rows do not (FIXLIST-001 item 10).
        let best = BodyRecords.heaviest(exercises, in: sessions)
        // b29: the level row only with a weigh-in and a sex (the founder's rule); no graded lift yet = empty ticks.
        let line = StrengthLine.make(strength.byLift[standard], hasWeighIn: strength.hasWeighIn, sex: strength.sex)
        return BodyModel.Record(id: id, label: label, value: best.map { TrainingNumber.format(display($0)) } ?? "—",
                                unit: best == nil ? "" : profile.weightUnit, gold: best != nil,
                                level: line.map { ($0.word, $0.level) })
    }
}

extension BodyModel {
    /// b29: the three columns of the body-numbers strip, in the user's unit. BMI from the 7-day average and the height
    /// (nil height: "—"); body fat from its own 7-day rule. Plain numbers, no category words.
    static func stats(weight: BodyWeightTrend?, heightCm: Double?, fat: BodyWeightTrend?, unit: String, copy: TrainingCopy) -> [Stat] {
        func display(_ kg: Double) -> Double { unit == "lb" ? kg / 0.45359237 : kg }
        var weightStat = Stat(id: "weight", label: copy.text("WEIGHT · 7-DAY AVG"), value: "—", unit: unit)
        if let avg = weight?.averageKg {
            weightStat = Stat(id: "weight", label: weightStat.label, value: TrainingNumber.format(display(avg)), unit: unit,
                              change: BodyStats.change(display(avg), weight?.changeKg.map(display)),
                              trace: (weight?.points.count ?? 0) >= 3 ? weight!.points.map { display($0.kg) } : [])
        }
        var bmiStat = Stat(id: "bmi", label: copy.text("body.stat.bmi"), value: "—")
        if let weight, let bmi = BodyStats.bmiTrend(weight, heightCm: heightCm) {
            bmiStat = Stat(id: "bmi", label: bmiStat.label, value: TrainingNumber.format(bmi.value),
                           change: BodyStats.change(bmi.value, bmi.change),
                           trace: bmi.points.count >= 3 ? bmi.points : [], minPad: 0.05)
        }
        var fatStat = Stat(id: "fat", label: copy.text("body.stat.fat"), value: "—", unit: "%")
        if let avg = fat?.averageKg {
            fatStat = Stat(id: "fat", label: fatStat.label, value: TrainingNumber.format(avg), unit: "%",
                           change: BodyStats.change(avg, fat?.changeKg),
                           trace: (fat?.points.count ?? 0) >= 3 ? fat!.points.map(\.kg) : [])
        }
        return [weightStat, bmiStat, fatStat]
    }

    /// b29: the muscle map from the engine's states: up to three legend keys (recovering, ready, dusty, then never),
    /// each naming up to four muscle groups. Nothing trained: every muscle blank, no keys.
    static func muscles(_ states: [String: MuscleState], copy: TrainingCopy) -> Muscles {
        guard states.values.contains(where: { $0 != .never }) else {
            return Muscles(states: Dictionary(uniqueKeysWithValues: MuscleMap.muscles.map { ($0, .never) }), keys: [])
        }
        let keys: [(MuscleState, String)] = [MuscleState.recovering, .ready, .dusty, .never].compactMap { state in
            let names = MuscleMap.legend(states, state).map { copy.text($0) }
            return names.isEmpty ? nil : (state, names.joined(separator: "\u{00A0}· "))
        }
        return Muscles(states: states, keys: Array(keys.prefix(3)))
    }
}

/// DECISION: which figure the BODY tab shows (the docs name the pictures, not the thresholds). Checked in order:
/// no counting workout → fresh start; no workout for 14 days → vacation; legs untrained 21+ days → stone legs;
/// legs untrained 8+ days → legs asleep; upper body untrained 8+ days → upper body off duty; otherwise praise.
/// "Untrained" counts from the last finished workout with an exercise for that part, or from the first workout.
/// TASK-025 (docs/02 §5.52): only real training counts — an abandoned or unwell workout, or one with nothing the
/// user logged (filled-from-plan, warm-up, failed and open rows do not count), is not training for the figure.
enum BodyMoodRule {
    /// A set the user really did: a completed working set they logged themselves.
    static func trained(_ set: SetEntry) -> Bool {
        !set.isWarmup && !set.isFailed && !set.isFilledFromPlan && set.completedAt != nil && set.reps > 0
    }

    /// The workout counts as training for the BODY figure.
    static func counts(_ session: WorkoutSession) -> Bool {
        guard session.endedAt != nil, !["abandoned", "unwell"].contains(session.outcome) else { return false }
        return (session.entries ?? []).contains { ($0.sets ?? []).contains(where: trained) }
            || (session.segments ?? []).contains { $0.durationSeconds > 0 }
    }

    static func resolve(sessions: [WorkoutSession], now: Date, calendar: Calendar,
                        bodyPart: (String) -> String?) -> (BodyModel.Mood, Int) {
        let finished = sessions.filter(counts).sorted { $0.startedAt < $1.startedAt }
        guard let first = finished.first, let last = finished.last else { return (.fresh, 0) }
        func days(_ date: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        }
        func lastTrained(_ match: (String) -> Bool) -> Date {
            finished.last { session in
                (session.entries ?? []).contains { entry in
                    (entry.sets ?? []).contains(where: trained) && bodyPart(entry.exerciseID).map(match) == true
                }
            }?.startedAt ?? first.startedAt
        }
        let idle = days(last.startedAt)
        if idle >= 14 { return (.vacation, idle) }
        let legs = days(lastTrained { $0.contains("legs") })
        if legs >= 21 { return (.stone, legs) }
        if legs >= 8 { return (.asleep, legs) }
        let upper = days(lastTrained { ["chest", "back", "shoulders", "upper arms", "lower arms", "neck"].contains($0) })
        if upper >= 8 { return (.upperOff, upper) }
        return (.praise, 0)
    }

    // MARK: more pictures (docs/02 §5.53)

    /// The picture the BODY tab shows: `resolve`, with the praise told apart by what the training looked like.
    /// A tease from `resolve` stands. Otherwise, in order: the latest workout is from today or yesterday → a record in
    /// it; cardio only; legs or upper body with two thirds of its sets. Then: the plan has cardio and none was done
    /// for 14 days → the dusty treadmill; four training days out of the last seven → on a roll; else the classic.
    static func figure(sessions: [WorkoutSession], now: Date, calendar: Calendar, cardioGoal: Int,
                       bodyPart: (String) -> String?) -> (BodyModel.Mood, Int) {
        let base = resolve(sessions: sessions, now: now, calendar: calendar, bodyPart: bodyPart)
        guard base.0 == .praise else { return base }
        let finished = sessions.filter(counts).sorted { $0.startedAt < $1.startedAt }
        guard let first = finished.first, let last = finished.last else { return base }
        func days(_ date: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        }
        func done(_ session: WorkoutSession) -> [(String, [SetEntry])] {
            (session.entries ?? []).map { ($0.exerciseID, ($0.sets ?? []).filter(trained)) }.filter { !$0.1.isEmpty }
        }
        if days(last.startedAt) <= 1 {
            let lifts = done(last)
            // A record is the logger's own mark on the set (`SetEntry.isPR`).
            let record = lifts.contains { $0.1.contains(where: \.isPR) }
            if record { return (.record, 0) }
            if lifts.isEmpty { return (.cardioDone, 0) }
            let upperParts = ["chest", "back", "shoulders", "upper arms", "lower arms", "neck"]
            var legs = 0, upper = 0
            for (id, sets) in lifts {
                guard let part = bodyPart(id) else { continue }
                if part.contains("legs") { legs += sets.count } else if upperParts.contains(part) { upper += sets.count }
            }
            if legs + upper > 0 {
                if legs * 3 >= (legs + upper) * 2 { return (.legsDone, 0) }
                if upper * 3 >= (legs + upper) * 2 { return (.upperDone, 0) }
            }
        }
        if cardioGoal > 0 {
            let cardio = finished.last { ($0.segments ?? []).contains { $0.durationSeconds > 0 } }?.startedAt ?? first.startedAt
            if days(cardio) >= 14 { return (.cardioDusty, days(cardio)) }
        }
        let week = Set(finished.map { days($0.startedAt) }.filter { $0 < 7 }).count
        return week >= 4 ? (.onARoll, week) : base
    }
}
