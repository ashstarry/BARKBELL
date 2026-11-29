// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import DesignSystem
import OpenGymCore
import SwiftData
import SwiftUI

/// The LOG tab: `LogSurface` fed from the journal (sessions, the planned days, the Rest Shield and the profile).
///
/// SEAMS (listed in the screens report):
/// - "Dropped:" and the card picture come from `CardStore.workoutDrops(for:)` (one workout pack of 1–3 cards since
///   docs/06 §5.3 v1.1, plus record, deck, rank and monthly packs; older days keep their three-card packs).
/// - The coach line is the coach's fixed greeting (the director has no LOG moment).
/// - Day marks come from the day ledger (`TrainingStore.dayLedger()`, docs/06 §6): trained, made up, rest, rest after a
///   short night, unwell, shield, pending, missed. A trained day is refined from its workouts (record, cardio only);
///   a day the ledger leaves open (before the plan, or a rest day) shows the workouts it holds — imported ones too.
/// - The perfect month follows `TrainingStore.monthProgress(for:)` (rows 1–7, 8–14, 15–21, 22–end: clean / broken /
///   upcoming) and its rule: no missed day and at least 8 trained days. Without a plan the screen falls back to the
///   old count of weeks without a missed day.
struct LogScreen: View {
    @Query private var profiles: [UserProfile]
    @Environment(TrainingStore.self) private var store
    @Environment(CardStore.self) private var cards
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @Query private var plans: [PlannedWorkout]
    @Query private var streaks: [StreakState]
    @Environment(\.locale) private var locale
    @Environment(WorkoutSystemServices.self) private var systemServices: WorkoutSystemServices?
    @State private var selected: Date = AppClock.now()
    @State private var didSelect = false
    /// TASK-022: the finished workout whose page is open (and whether it opens at its delete confirmation).
    @State private var opened: OpenedWorkout?
    /// TASK-022: the coach's dry line after an edit or a deletion (shown instead of the greeting, at most once a day).
    @State private var remark: String?

    struct OpenedWorkout: Identifiable {
        let draft: WorkoutDraft
        let asking: Bool
        let health: HealthWorkoutOrigin
        var id: UUID { draft.id }
    }

    private var profile: UserProfile? { profiles.first }

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.firstWeekday = 1
        return calendar
    }
    private var monthStart: Date { calendar.dateInterval(of: .month, for: selected)?.start ?? selected }

    var body: some View {
        LogSurface(model: model, actions: LogActions(
            previous: { step(-1) }, next: { step(1) }, select: { selected = $0; didSelect = true },
            open: { open($0, asking: false) }, delete: { open($0, asking: true) }))
        .onAppear {
            if !didSelect, let latest = sessions.first(where: { $0.endedAt != nil }) { selected = latest.startedAt; didSelect = true }
        }
        .fullScreenCover(item: $opened) { item in
            LogWorkoutDetailView(
                original: item.draft, asking: item.asking, health: item.health,
                distanceUnit: profile?.distanceUnit == "mi" ? "mi" : "km",
                actions: LogDetailActions(
                    close: { opened = nil },
                    save: { draft in
                        let outcome = try store.saveHistoryEdit(draft)
                        selected = draft.startedAt
                        if outcome.changed { say(.edited) }
                    },
                    delete: {
                        try store.deleteHistoryWorkout(item.id)
                        opened = nil
                        say(.deleted)
                    },
                    typo: { move, row, kg, reps in
                        (try? store.historyTypoWarnings(workoutID: item.id, exerciseID: move.exerciseID, kg: kg, reps: reps,
                                                        before: (row.kg, row.reps))) ?? []
                    }))
            .environment(store).environment(\.locale, locale)
        }
    }

    /// Open a finished workout's page; the delete confirmation names Apple Health only once the origin is known.
    private func open(_ id: UUID, asking: Bool) {
        guard let draft = try? store.historyWorkout(id) else { return }
        guard let writer = systemServices?.healthWriter else {
            opened = OpenedWorkout(draft: draft, asking: asking, health: .none)
            return
        }
        Task { @MainActor in
            let origin = await writer.origin(of: id)
            opened = OpenedWorkout(draft: draft, asking: asking, health: origin)
        }
    }

    /// TASK-022: the coach's moments on LOG (a balloon, no voice): one dry line, at most once a day each.
    enum Remark: String { case edited, deleted }

    private func say(_ moment: Remark) {
        let key = "log.coach." + moment.rawValue + ".day"
        let today = Calendar.current.startOfDay(for: AppClock.now()).timeIntervalSinceReferenceDate
        guard UserDefaults.standard.double(forKey: key) != today else { return }
        UserDefaults.standard.set(today, forKey: key)
        remark = copy.text(Self.remarkKey(moment, coach: profile?.coachID ?? "mack"))
    }

    static func remarkKey(_ moment: Remark, coach: String) -> String {
        let known = ["mack", "roxie", "rocco", "vera"].contains(coach) ? coach : "mack"
        return "log.coach." + moment.rawValue + "." + known
    }

    private func step(_ months: Int) {
        guard let date = calendar.date(byAdding: .month, value: months, to: monthStart) else { return }
        // TASK-028 B1: no further back than 36 months before the current month.
        guard date >= HistoryWindow.earliestMonth(today: AppClock.now(), calendar: calendar) else { return }
        // Land on the latest workout of that month, or its first day.
        let interval = calendar.dateInterval(of: .month, for: date)
        selected = sessions.first { $0.endedAt != nil && interval?.contains($0.startedAt) == true }?.startedAt ?? date
        didSelect = true
    }

    // MARK: Model

    private func finished(on date: Date) -> [WorkoutSession] {
        sessions.filter { $0.endedAt != nil && calendar.isDate($0.startedAt, inSameDayAs: date) }
    }
    private func hasRecord(_ session: WorkoutSession) -> Bool {
        (session.entries ?? []).contains { ($0.sets ?? []).contains(where: \.isPR) }
    }
    private func cardioOnly(_ session: WorkoutSession) -> Bool {
        !(session.entries ?? []).contains { !($0.sets ?? []).isEmpty } && !(session.segments ?? []).isEmpty
    }
    private func shielded(_ date: Date) -> Bool {
        streaks.contains { state in
            guard let from = state.shieldFrom, let until = state.shieldUntil else { return false }
            return date >= calendar.startOfDay(for: from) && date <= calendar.startOfDay(for: until)
        }
    }
    private func planned(_ date: Date) -> (planned: Bool, status: String?) {
        let rows = plans.filter { calendar.isDate($0.day, inSameDayAs: date) && !["rescheduled", "cancelled"].contains($0.status) }
        if let row = rows.first { return (true, row.status) }
        guard let profile, let pact = profile.pactSignedAt, date >= calendar.startOfDay(for: pact) else { return (false, nil) }
        let iso = (calendar.component(.weekday, from: date) + 5) % 7 + 1
        return (profile.trainingDays.contains(iso), nil)
    }

    /// The cell for a day: the ledger's kind, refined by the day's workouts.
    /// FIXLIST-002: "rested after a short night" only where this device's sleep diary says so; a day excused on
    /// another device reads as a plain rest day.
    private func restedForSleep(_ date: Date) -> Bool { store.lowSleep.choice(on: date) == .restToday }

    private func kind(_ date: Date, today: Date, ledger: DayLedger?) -> BBCalendarDay.Kind {
        guard let ledger else { return kind(date, today: today) }
        let logs = finished(on: date)
        if date == today { return .today(trained: !logs.isEmpty || [.trained, .madeUp].contains(ledger.kind(on: date))) }
        func sessions() -> BBCalendarDay.Kind {
            if logs.contains(where: hasRecord) { return .record }
            return logs.allSatisfy(cardioOnly) ? .cardio : .trained
        }
        switch ledger.kind(on: date) {
        case .trained: return logs.isEmpty ? .trained : sessions()
        case .madeUp: return .madeUp
        case .shield, .unwell: return .shield
        case .missed: return .missed
        case .pending: return .future
        case .sleepRest: return .rest
        case .rest, nil:
            if !logs.isEmpty { return sessions() }
            return date > today ? .future : .rest
        }
    }

    /// The screen's own rule, kept for a journal without a plan (no ledger).
    private func kind(_ date: Date, today: Date) -> BBCalendarDay.Kind {
        let logs = finished(on: date)
        if date == today { return .today(trained: !logs.isEmpty) }
        if !logs.isEmpty {
            if logs.contains(where: hasRecord) { return .record }
            return logs.allSatisfy(cardioOnly) ? .cardio : .trained
        }
        if date > today { return .future }
        let plan = planned(date)
        if ["shielded", "unwell"].contains(plan.status ?? "") || (plan.planned && shielded(date)) { return .shield }
        if ["completed", "madeUp"].contains(plan.status ?? "") { return .trained }
        return plan.planned ? .missed : .rest
    }

    var model: LogModel {
        let today = calendar.startOfDay(for: AppClock.now())
        let count = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let ledger = try? store.dayLedger()
        // TASK-028 B2: the first day (setup, or older history), the next training day, and whether anything is logged.
        let firstDay = LogFirstMonth.firstDay(pact: profile?.pactSignedAt,
                                              earliestWorkout: sessions.last { $0.endedAt != nil }?.startedAt, calendar: calendar)
        // DECISION: the faint bolt marks the next training day in every month that shows it, not only the first month
        // (the task lists it under B2 and says "only that one day"; the ordinary-month mock-up does not show that day).
        let nextTraining = LogFirstMonth.nextTrainingDay(after: today, calendar: calendar) { date in
            ledger?.holdsSession(date) ?? planned(date).planned
        }
        let logged = sessions.contains { $0.endedAt != nil }
        let days: [LogModel.Day] = (0..<count).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: monthStart) else { return nil }
            let kind = kind(date, today: today, ledger: ledger)
            let entry = ledger?.kind(on: date)
            let next = date == nextTraining
            let spoken: String = switch kind {
            case .shield where entry == .unwell: copy.text("log.day.unwell")
            case .rest where entry == .sleepRest && restedForSleep(date): copy.text("log.day.sleepRest")
            case .future where entry == .pending: copy.text("log.day.pending")
            case .future where next: copy.text("log.day.next")
            case .madeUp: copy.text("log.day.madeUp")
            case .trained: copy.text("Trained")
            case .record: copy.text("Record")
            case .cardio: copy.text("Cardio")
            case .shield: copy.text("log.legend.shield")
            case .missed: copy.text("log.legend.missed")
            case .today(let trained): trained ? copy.text("Trained") : copy.text("plan.today")
            case .rest, .future: copy.text("No workout logged.")
            }
            return LogModel.Day(number: offset + 1, date: date, kind: kind, spoken: spoken,
                                beforeStart: firstDay.map { date < $0 } ?? false, nextTraining: next)
        }
        func isMissed(_ day: LogModel.Day) -> Bool { if case .missed = day.kind { true } else { false } }
        func isLogged(_ day: LogModel.Day) -> Bool {
            switch day.kind {
            case .trained, .record, .cardio, .madeUp: true
            case .today(let trained): trained
            default: false
            }
        }
        let thisMonth = calendar.isDate(monthStart, equalTo: today, toGranularity: .month)
        let progress = ledger == nil ? nil : try? store.monthProgress(for: monthStart)
        let legacyPips: [(BBWeekPip.Kind, Int)] = (0..<4).map { week in
            let range = week < 3 ? (week * 7 + 1)...(week * 7 + 7) : 22...count
            let members = days.filter { range.contains($0.number) }
            if members.contains(where: isMissed) { return (.missed, week + 1) }
            if thisMonth, members.contains(where: { $0.date == today }) { return (.now, week + 1) }
            if members.allSatisfy({ $0.date > today }) { return (.later, week + 1) }
            return (.clean, week + 1)
        }
        let pips: [(BBWeekPip.Kind, Int)] = progress.map { month in
            month.rows.enumerated().map { index, row -> (BBWeekPip.Kind, Int) in
                let holdsToday = thisMonth && row.days.contains(calendar.component(.day, from: today))
                switch row.state {
                case .broken: return (.missed, index + 1)
                case _ where holdsToday: return (.now, index + 1)
                case .clean: return (.clean, index + 1)
                case .upcoming: return (.later, index + 1)
                case .notStarted: return (.later, index + 1)
                }
            }
        } ?? legacyPips
        let perfect = progress.map { LogModel.perfectLine($0, copy: copy, locale: locale) }
            ?? String(format: copy.text("log.perfect_month.sub"), locale: locale, legacyPips.filter { $0.0 != .missed }.count)
        let day = calendar.component(.day, from: selected)
        return LogModel(
            month: selected.formatted(.dateTime.locale(locale).month(.wide)).uppercased(with: locale),
            year: selected.formatted(.dateTime.locale(locale).year()),
            trained: days.filter(isLogged).count,
            canGoBack: HistoryWindow.canGoBack(from: monthStart, today: today, calendar: calendar), canGoForward: monthStart < (calendar.dateInterval(of: .month, for: today)?.start ?? today),
            weekdays: calendar.veryShortStandaloneWeekdaySymbols,
            leading: calendar.component(.weekday, from: monthStart) - 1,
            days: days, selected: day, pips: pips, perfect: perfect,
            detail: detail(days.first { $0.number == day }, ledger: ledger),
            coachID: profile?.coachID ?? "mack",
            line: remark ?? copy.text(PlanScreen.greetingKey(profile?.coachID ?? "mack")),
            workouts: finished(on: days.first { $0.number == day }?.date ?? selected)
                .sorted { $0.startedAt < $1.startedAt }.map(workoutKey),
            dayOne: !logged && thisMonth && firstDay != nil)
    }

    private func workoutKey(_ session: WorkoutSession) -> LogModel.Workout {
        var meta: [String] = []
        if let length = session.knownDuration {
            meta.append(String(format: copy.text("%lld min"), locale: locale, max(1, Int(length / 60))).uppercased(with: locale))
        }
        meta.append(session.startedAt.formatted(.dateTime.locale(locale).hour().minute()).uppercased(with: locale))
        return LogModel.Workout(id: session.id, title: copy.plan(session.name), meta: meta.joined(separator: " · "))
    }

    private func detail(_ day: LogModel.Day?, ledger: DayLedger?) -> LogModel.Detail {
        let date = day?.date ?? selected
        let tag = date.formatted(.dateTime.locale(locale).weekday(.abbreviated).month(.abbreviated).day())
            .uppercased(with: locale).replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "")
        guard let session = finished(on: date).max(by: { ($0.entries ?? []).count < ($1.entries ?? []).count }) else {
            let entry = ledger?.kind(on: date)
            let note: String = switch day?.kind {
            case .shield: copy.text(entry == .unwell ? "log.day.unwell" : "Rest Shield")
            case .rest: copy.text(entry == .sleepRest && restedForSleep(date) ? "log.day.sleepRest" : "Rest day")
            case .madeUp: copy.text("log.day.madeUp")
            default: copy.text(sessions.isEmpty ? "empty.log.calendar" : "No workout logged.")
            }
            return LogModel.Detail(tag: tag, length: nil, title: nil, facts: [], note: note, card: nil)
        }
        // An imported workout without a known length shows no duration at all.
        let minutes = session.knownDuration.map { max(1, Int($0 / 60)) }
        var facts: [(label: String, value: String)] = []
        let sets = (session.entries ?? []).flatMap { entry in (entry.sets ?? []).map { (entry.exerciseID, $0) } }
        if let best = sets.filter({ $0.1.isPR }).max(by: { $0.1.kg < $1.1.kg }) {
            let name = store.displayName(exerciseID: best.0, language: copy.spanish ? .spanish : .english)
            let weight = TrainingNumber.format(Mass.kilograms(best.1.kg).value(in: store.unit))
            facts.append((copy.text("log.detail.record"), name + " " + weight + " × " + String(best.1.reps)))
        }
        let cardio = (session.segments ?? []).reduce(0) { $0 + $1.durationSeconds } / 60
        if cardio > 0 { facts.append((copy.text("log.detail.cardio"), String(format: copy.text("%lld min"), locale: locale, cardio))) }
        let drops = self.drops(session.id)
        if let line = drops.line(copy) { facts.append((copy.text("log.detail.dropped"), line)) }
        // Sets filled in from the plan at the finish are not "logged": say both counts when there are any.
        let logged = session.loggedWorkingSets, filled = session.filledWorkingSets
        let note: String? = filled > 0
            ? copy.text("%@ logged · %@ by plan", TrainingNumber.count(logged), TrainingNumber.count(filled))
            : facts.isEmpty && logged > 0 ? String(format: copy.text("%lld sets logged"), locale: locale, logged) : nil
        return LogModel.Detail(
            tag: tag, length: minutes.map { String(format: copy.text("%lld min"), locale: locale, $0).uppercased(with: locale) },
            title: copy.plan(session.name), facts: facts, note: note,
            card: drops.picture, sticker: session.isImported ? copy.text("log.detail.imported") : nil)
    }

    /// The packs this workout earned, in award order, with the names of the cards already pulled.
    private func drops(_ workoutID: UUID) -> LogDrops {
        let rows = (try? cards.workoutDrops(for: workoutID)) ?? []
        return LogDrops(packs: rows.map { drop in
            let items = drop.cards ?? []
            return LogDrops.Pack(
                opened: drop.opened,
                names: items.compactMap { cards.catalog[$0.copy.id].map { rewardName($0.name, locale) } },
                art: items.first.flatMap { Int($0.copy.id) }.flatMap(CardArtwork.name(for:)))
        })
    }
}
