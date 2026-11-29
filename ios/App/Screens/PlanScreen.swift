// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import DesignSystem
import OpenGymCore
import SwiftData
import SwiftUI

/// The PLAN tab: `PlanSurface` fed from the training store (`planWeek(containing:)`, `moveSession(from:to:)`,
/// `exerciseLibrary(language:)`) and the journal (this week's cardio minutes).
///
/// - The strip shows each day's ledger kind; a session that was moved or shifted carries the arrow tab.
/// - The cards are this week's sessions still to do (today first); a card can be dragged onto a day square, or its
///   swap key opens the list of days it may go to. Two sessions exchange days the same way.
/// - TASK-028 A4: under them, every other workout of the plan once, as a compact row that opens its page: "DONE THIS
///   WEEK" (trained this week) and "NEXT WEEK" (the rest, on the day they come next week).
/// - NEW opens the setup flow (`TrainingNavigation.showSetup`), the only way to rebuild the week today.
/// - SEAM: the coach line is a fixed neutral line ("Today's plan is on the board."): the coach director has no PLAN
///   moment.
struct PlanScreen: View {
    var profile: UserProfile
    @Environment(TrainingStore.self) private var store
    @Environment(TrainingNavigation.self) private var navigation
    @Environment(\.locale) private var locale
    @Query private var routines: [Routine]
    @Query private var sessions: [WorkoutSession]
    @State private var selection: Routine?
    @State private var quick = false
    @State private var pendingQuick: (Int, String?)?
    @State private var failed = false
    @State private var week: PlanWeek?
    @State private var library: LibraryIndex?
    @State private var note: String?
    /// The card whose swap key is open (index into `model.sessions`).
    @State private var moving: Int?
    /// TASK-026: why each session of this week may not go to each other day (`TrainingStore.moveRefusals`).
    @State private var refusals: [Date: [Date: SessionMoveRefusal]] = [:]
    /// TASK-026 item 4: the library move whose ADD sheet is open.
    @State private var adding: LibraryMove?
    /// The toast after an edit (what happened, and its undo).
    @State private var toast: (text: String, undo: () -> Void)?
    @State private var toastID = 0

    private var copy: TrainingCopy { TrainingCopy(locale: locale) }
    private var language: ExerciseLanguage { copy.spanish ? .spanish : .english }
    private var calendar: Calendar { store.ledgerCalendar }

    var body: some View {
        let model = model
        PlanSurface(model: model, actions: PlanActions(
            new: navigation.showSetup,
            open: { open(model, $0) },
            swap: { swap(model, $0) },
            quick: { quick = true },
            detail: { navigation.showDetail($0) },
            move: move,
            shared: { try? store.notePlanShared() },
            add: { adding = $0 },
            workout: { selection = routine($0) }))
        .onAppear { reload() }
        .onChange(of: store.week.map(\.date)) { _, _ in reloadWeek() }
        .onChange(of: store.shieldStatus) { _, _ in reloadWeek() }
        .onChange(of: copy.spanish) { _, _ in loadLibrary() }
        // TASK-026 item 4: the Plan tab's own workout page (remove, reorder, undo).
        .sheet(item: $selection, onDismiss: reloadWeek) { PlanWorkoutSheet(routineID: $0.id, fallbackName: $0.name) }
        .loggerPaperSheet(isPresented: adding != nil, onDismiss: { adding = nil }) {
            if let move = adding {
                PlanAddSheet(exerciseID: move.id, name: move.name) { workout, slot in
                    adding = nil
                    reloadWeek()
                    showToast(copy.text("plan.add.done", copy.plan(workout.name))) {
                        _ = try? store.removeMove(slot, from: workout.id)
                        reloadWeek()
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                PlanToast(text: toast.text) {
                    toast.undo()
                    withAnimation(.easeOut(duration: 0.2)) { self.toast = nil }
                }
                .padding(.bottom, 44)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .comicSlam(toastID)
            }
        }
        .sheet(isPresented: $quick, onDismiss: startQuick) {
            QuickTrainingSheet { minutes, focus in pendingQuick = (minutes, focus); quick = false }
        }
        .loggerPaperSheet(isPresented: moving != nil, onDismiss: { moving = nil }) {
            if let index = moving, model.sessions.indices.contains(index), let from = model.sessions[index].day {
                PlanMoveSheet(session: model.sessions[index].title, targets: Self.targets(model, from: from, copy: copy),
                              pick: { to in moving = nil; move(from, to) },
                              preview: { moving = nil; open(model, index) })
            }
        }
        .alert("Couldn’t open this workout", isPresented: $failed) { Button("Close") {} }
    }

    // MARK: Loading

    private func reload() {
        try? store.refresh()
        reloadWeek()
        if library?.library.language != language { loadLibrary() }
    }

    private func loadLibrary() {
        library = (try? store.exerciseLibrary(language: language)).map { LibraryIndex(library: $0, catalogue: store.catalogue) }
    }

    private func reloadWeek() {
        week = try? store.planWeek(containing: AppClock.now())
        let dates = week?.days.filter { $0.session != nil }.map(\.date) ?? []
        refusals = (try? store.moveRefusals(for: week?.days.map(\.date) ?? []))?.filter { dates.contains($0.key) } ?? [:]
    }

    private func showToast(_ text: String, undo: @escaping () -> Void) {
        toastID += 1
        let id = toastID
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { toast = (text, undo) }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if toastID == id { withAnimation(.easeOut(duration: 0.2)) { toast = nil } }
        }
    }

    // MARK: Model

    /// The routine of a session (for its length and lift count when it is not among the upcoming days).
    private func routine(_ id: UUID?) -> Routine? { id.flatMap { id in routines.first { $0.id == id } } }

    /// DECISION: the length is the same estimate as HOME — 3 minutes per planned set plus the cardio finisher,
    /// rounded to 5 minutes (the planner has no duration of its own).
    static func minutes(sets: Int, cardio: Int) -> Int { max(5, Int((Double(sets * 3 + cardio) / 5).rounded()) * 5) }

    /// The planned lifts and cardio of the session on `date`: the upcoming day when the store has it, else its routine.
    private func content(_ date: Date, routineID: UUID?) -> (lifts: Int, sets: Int, cardio: Int) {
        if let day = store.week.first(where: { calendar.isDate($0.date, inSameDayAs: date) }), !day.exercises.isEmpty {
            return (day.exercises.count, day.exercises.reduce(0) { $0 + $1.sets }, day.cardioMinutes)
        }
        let moves = routine(routineID)?.exercises ?? []
        return (moves.count, moves.reduce(0) { $0 + $1.targetSets }, routine(routineID)?.finisherMinutes ?? 0)
    }

    var model: PlanModel {
        let days = week?.days ?? []
        let builder = PlanWeekPresenter(copy: copy, locale: locale, calendar: calendar, shieldThrough: store.shieldStatus.lastDay,
                                        today: calendar.startOfDay(for: AppClock.now()))
        let refusals = self.refusals
        let later = store.week.filter { !$0.exercises.isEmpty }.map { day in
            PlanLater(date: calendar.startOfDay(for: day.date), routineID: day.routineID, name: day.name,
                      lifts: day.exercises.count, cardio: day.cardioMinutes)
        }
        let built = builder.build(days, later: later, content: { content($0.date, routineID: $0.session?.routineID) },
                                  refusal: { from, to in refusals[days[from].date]?[days[to].date] })
        let interval = days.first.map { DateInterval(start: $0.date, duration: 7 * 86_400) }
        let seconds = sessions.filter { interval?.contains($0.startedAt) == true }
            .flatMap { $0.segments ?? [] }.reduce(0) { $0 + $1.durationSeconds }
        let perSession = TrainingStore.cardioMinutes(profile.cardioPreference)
        let target = perSession > 0 ? built.cardioDays * perSession : 0
        let share = days.compactMap { day in
            day.session.map { copy.day(day.date).capitalized(with: locale) + " · " + copy.plan($0.name) }
        }.joined(separator: "\n")
        return PlanModel(
            days: built.strip, cardioDone: seconds / 60, cardioTarget: target, sessions: built.sessions,
            coachID: profile.coachID, line: copy.text("Today’s plan is on the board."),
            shareText: copy.text("plan.share.text", share), library: library, note: note, targets: built.targets,
            done: built.done, next: built.next)
    }

    /// The move list for the card on strip day `from`.
    static func targets(_ model: PlanModel, from: Int, copy: TrainingCopy) -> [PlanModel.Target] {
        model.targets[from] ?? []
    }

    // MARK: Actions

    private func move(_ from: Int, _ to: Int) {
        guard let days = week?.days, days.indices.contains(from), days.indices.contains(to) else { return }
        do {
            week = try store.moveSession(from: days[from].date, to: days[to].date)
            note = nil
        } catch let refusal as SessionMoveRefusal {
            note = copy.text("plan.refusal." + refusal.rawValue)
        } catch {
            note = copy.text("plan.refusal.failed")
        }
    }

    private func swap(_ model: PlanModel, _ index: Int) {
        guard model.sessions.indices.contains(index) else { return }
        let card = model.sessions[index]
        // TASK-026: a card of this week always opens its move list (all seven days, each dimmed one with its reason),
        // even when no day is left; a card of next week opens its preview.
        if card.day != nil {
            moving = index
        } else {
            // A card that cannot move this week (next week's, a make-up, a running workout) opens its preview; a
            // make-up says why first.
            if let day = card.day, week?.days.indices.contains(day) == true, week?.days[day].session?.makeUpOf != nil {
                note = copy.text("plan.refusal." + SessionMoveRefusal.makeUpSession.rawValue)
            }
            open(model, index)
        }
    }

    private func open(_ model: PlanModel, _ index: Int) {
        guard model.sessions.indices.contains(index) else { return }
        let id: UUID?
        if let day = model.sessions[index].day, let days = week?.days, days.indices.contains(day) {
            id = days[day].session?.routineID
        } else {
            id = nil
        }
        selection = routine(id)
    }

    private func startQuick() {
        guard let (minutes, focus) = pendingQuick else { return }
        pendingQuick = nil
        do {
            let id = try store.startQuick(minutes: minutes, focus: focus)
            if store.active?.entries.isEmpty == true { navigation.showCardio(id) } else { navigation.showWorkout(id) }
        } catch { failed = true }
    }
}

/// Turns `TrainingStore.planWeek(containing:)` into the strip, the session cards and the move lists (shared with
/// the PLAN fixtures, which feed it hand-made weeks).
struct PlanWeekPresenter {
    let copy: TrainingCopy
    let locale: Locale
    let calendar: Calendar
    /// The current shield's last day (upcoming days up to it draw as shield days).
    let shieldThrough: Date?
    let today: Date

    struct Built {
        let strip: [PlanModel.Day]
        let sessions: [PlanModel.Session]
        let targets: [Int: [PlanModel.Target]]
        let cardioDays: Int
        /// TASK-028 A4: the compact rows.
        var done: [PlanModel.Row] = []
        var next: [PlanModel.Row] = []
    }

    /// TASK-028 A4: which session lands in which group of the Plan page. Every workout of the plan shows once:
    /// - `cards`: today's session (not trained yet) and this week's still ahead (not under the shield), by day;
    /// - `done`: the sessions trained this week, by day;
    /// - `next`: every other workout, the first time it comes after this week, by day: from `later` (the store's
    ///   coming days) and, for a session of this week that is neither a card nor done (its day passed untrained, or
    ///   the shield covers it), its own weekday next week (`later` only reaches six days ahead).
    // DECISION: "once each" wins over "when the week has nothing left, the sessions as they come next week": a week
    // whose every session was trained lists them under DONE THIS WEEK only (their next-week days are not repeated).
    func groups(_ days: [PlanWeekDay], later: [PlanLater],
                content: (PlanWeekDay) -> (lifts: Int, sets: Int, cardio: Int) = { _ in (0, 0, 0) }) -> PlanGroups {
        var groups = PlanGroups()
        var shown = Set<String>()
        func key(_ id: UUID?, _ name: String) -> String { id?.uuidString ?? "name:" + name }
        for (index, day) in days.enumerated() {
            guard let session = day.session else { continue }
            if day.date >= today, day.kind != .trained, !isShield(kind(day)) {
                groups.cards.append(index)
            } else if day.kind == .trained {
                groups.done.append(index)
            } else {
                continue
            }
            shown.insert(key(session.routineID, session.name))
        }
        let end = days.map(\.date).max()
        var coming = later.filter { item in end.map { item.date > $0 } ?? true }
        for day in days {
            guard let session = day.session, day.kind != .trained, !(day.date >= today && !isShield(kind(day))),
                  let date = calendar.date(byAdding: .day, value: 7, to: day.date),
                  !coming.contains(where: { calendar.isDate($0.date, inSameDayAs: date) }) else { continue }
            let parts = content(day)
            coming.append(PlanLater(date: date, routineID: session.routineID, name: session.name, lifts: parts.lifts,
                                    cardio: parts.cardio))
        }
        for item in coming.sorted(by: { $0.date < $1.date }) {
            if shown.insert(key(item.routineID, item.name)).inserted { groups.next.append(item) }
        }
        return groups
    }

    func weekdayShort(_ date: Date) -> String {
        copy.day(date).uppercased(with: locale).replacingOccurrences(of: ".", with: "")
    }

    func kind(_ day: PlanWeekDay) -> BBWeekDay.Kind {
        let shieldAhead = shieldThrough.map { day.date <= $0 && day.date > today } ?? false
        if day.isToday {
            switch day.kind {
            case .trained: return .today(trained: true)
            case .shield: return .shield
            case .pending: return .today(trained: false)
            default: return day.session == nil ? .rest : .today(trained: false)
            }
        }
        switch day.kind {
        case .trained: return .done
        case .madeUp: return .madeUp
        case .shield: return .shield
        case .missed: return .missed
        case .pending: return .pending
        case .rest, .unwell, .sleepRest: return .rest
        case .upcoming: return shieldAhead ? .shield : day.session == nil ? .rest : .next
        }
    }

    private func spokenState(_ day: PlanWeekDay) -> String {
        if day.isToday { return copy.text("plan.today") }
        switch kind(day) {
        case .done: return copy.text("Trained")
        case .madeUp: return copy.text("plan.day.madeUp")
        case .shield: return copy.text("Rest Shield")
        case .missed: return copy.text("log.legend.missed")
        case .pending: return copy.text("plan.day.pending")
        case .next: return copy.text("Planned")
        default: return copy.text("Rest")
        }
    }

    private func isShield(_ kind: BBWeekDay.Kind) -> Bool { if case .shield = kind { true } else { false } }

    func moved(_ day: PlanWeekDay) -> Bool {
        guard let session = day.session else { return false }
        return session.makeUpOf != nil || !calendar.isDate(session.origin, inSameDayAs: day.date)
    }

    /// The two-or-three-word reason a day is dimmed in the move list (catalog key).
    static func reasonKey(_ refusal: SessionMoveRefusal) -> String {
        switch refusal {
        case .inThePast: "plan.move.why.past"
        case .sameDay: "plan.move.why.own"
        case .targetDone, .sessionDone: "plan.move.why.done"
        case .targetShielded: "plan.move.why.shield"
        case .makeUpSession: "plan.move.why.makeUp"
        case .sessionStarted: "plan.move.why.running"
        case .notThisWeek, .noSession: "plan.move.why.other"
        }
    }

    /// Without the ledger's answer (fixtures): the reason the week itself shows.
    static func guessRefusal(_ days: [PlanWeekDay], from: Int, to: Int, today: Date) -> SessionMoveRefusal {
        if to == from { return .sameDay }
        if days[to].date < today { return .inThePast }
        if days[to].kind == .trained { return .targetDone }
        if days[to].kind == .shield { return .targetShielded }
        if days[from].session?.makeUpOf != nil || days[to].session?.makeUpOf != nil { return .makeUpSession }
        return .notThisWeek
    }

    /// `content` gives a day's planned lifts, sets and cardio minutes; `refusal(from, to)` why the session on strip day
    /// `from` may not go to strip day `to` (nil: not known — the week's own signs decide the reason).
    func build(_ days: [PlanWeekDay], later: [PlanLater] = [], content: (PlanWeekDay) -> (lifts: Int, sets: Int, cardio: Int),
               refusal: (Int, Int) -> SessionMoveRefusal? = { _, _ in nil }) -> Built {
        var cardioDays = 0
        let strip: [PlanModel.Day] = days.map { day in
            let cardio = day.session != nil && content(day).cardio > 0
            if cardio { cardioDays += 1 }
            var spoken = day.date.formatted(.dateTime.locale(locale).weekday(.wide).day()) + ", " + spokenState(day)
            if let session = day.session { spoken += ", " + copy.plan(session.name) }
            if moved(day) { spoken += ", " + copy.text("plan.moved").lowercased(with: locale) }
            return PlanModel.Day(name: weekdayShort(day.date), kind: kind(day), cardio: cardio, spoken: spoken, moved: moved(day))
        }
        // This week's sessions still to do: today's (not trained yet) and the days after it.
        let grouping = groups(days, later: later, content: content)
        var cards: [PlanModel.Session] = []
        var targets: [Int: [PlanModel.Target]] = [:]
        for index in grouping.cards {
            let day = days[index]
            guard let session = day.session else { continue }
            let parts = content(day)
            let length = String(PlanScreen.minutes(sets: parts.sets, cardio: parts.cardio))
            let key = day.isToday ? "plan.meta.today" : cards.isEmpty ? "plan.meta.next" : "plan.meta.later"
            let tag = session.makeUpOf.map { copy.text("plan.from", weekdayShort($0)) } ?? (moved(day) ? copy.text("plan.moved") : nil)
            let reachable = day.targets.compactMap { target in days.firstIndex { $0.date == target } }
            cards.append(PlanModel.Session(
                meta: copy.text(key, weekdayShort(day.date), length), title: copy.plan(session.name),
                lifts: copy.text("%@ lifts", TrainingNumber.count(parts.lifts)),
                cardio: parts.cardio > 0 ? copy.text("+%@ cardio", String(parts.cardio)) : nil,
                today: day.isToday, tag: tag?.uppercased(with: locale), day: index, targets: reachable))
            // TASK-026: all seven days, the ones it may not go to dimmed with their reason.
            targets[index] = days.indices.map { to in
                let other = days[to]
                let title = weekdayShort(other.date) + " " + other.date.formatted(.dateTime.locale(locale).day())
                let weekday = other.date.formatted(.dateTime.locale(locale).weekday(.wide))
                if reachable.contains(to) {
                    let detail = other.session.map { copy.text("plan.move.swap", copy.plan($0.name)) } ?? copy.text("Rest day")
                    return PlanModel.Target(day: to, title: title, detail: detail, weekday: weekday)
                }
                let why = refusal(index, to) ?? Self.guessRefusal(days, from: index, to: to, today: today)
                return PlanModel.Target(day: to, title: title, detail: copy.text(Self.reasonKey(why)), open: false, weekday: weekday)
            }
        }
        let done = grouping.done.compactMap { index -> PlanModel.Row? in
            guard let session = days[index].session else { return nil }
            return PlanModel.Row(day: weekdayShort(days[index].date), title: copy.plan(session.name),
                                 lifts: copy.text("%@ lifts", TrainingNumber.count(content(days[index]).lifts)), cardio: nil,
                                 routineID: session.routineID)
        }
        let next = grouping.next.map { item in
            PlanModel.Row(day: weekdayShort(item.date), title: copy.plan(item.name),
                          lifts: copy.text("%@ lifts", TrainingNumber.count(item.lifts)),
                          cardio: item.cardio > 0 ? copy.text("+%@ cardio", String(item.cardio)) : nil, routineID: item.routineID)
        }
        return Built(strip: strip, sessions: cards, targets: targets, cardioDays: cardioDays, done: done, next: next)
    }
}

/// TASK-028 A4: a session after this week, from the store's coming days (`TrainingStore.week`).
struct PlanLater: Equatable {
    let date: Date
    let routineID: UUID?
    let name: String
    let lifts: Int
    let cardio: Int
}

/// TASK-028 A4: the Plan page's groups (strip day indexes for this week, coming sessions for next week).
struct PlanGroups: Equatable {
    var cards: [Int] = []
    var done: [Int] = []
    var next: [PlanLater] = []
}

extension PlanScreen {
    /// The catalog key of the coach's fixed greeting, as a String so the balloon can letter it with an exact line
    /// height. PLAN no longer uses it (its line is "Today's plan is on the board."); the LOG tab still does.
    static func greetingKey(_ coachID: String) -> String {
        switch coachID.lowercased() {
        case "roxie": "Phone. Down."
        case "rocco": "Ay, champ!"
        case "vera": "You’re late."
        default: "Boots planted firm—let’s own every inch of this set!"
        }
    }
}

struct WeeklyCardio: View {
    var profile: UserProfile
    var sessions: [WorkoutSession]

    var body: some View {
        let week = Calendar.current.dateInterval(of: .weekOfYear, for: AppClock.now())
        let seconds = sessions.filter { week?.contains($0.startedAt) == true }
            .flatMap { $0.segments ?? [] }.reduce(0) { $0 + $1.durationSeconds }
        let minutes = seconds / 60
        let target = Set(profile.trainingDays).count * TrainingStore.cardioMinutes(profile.cardioPreference)
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("CARDIO THIS WEEK").font(BBFont.body)
                Spacer()
                if target > 0 {
                    Text("\(minutes) / \(target) min").font(BBFont.font(.digits, size: 15))
                } else {
                    Text("\(minutes) min").font(BBFont.digits)
                }
            }
            if target > 0 {
                ProgressView(value: Double(min(minutes, target)), total: Double(target)).tint(BBColor.yellow)
            }
        }.inkPanel().accessibilityElement(children: .combine)
    }
}
