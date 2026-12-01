// SPDX-License-Identifier: AGPL-3.0-only
// TASK-019: screen fixtures exist only in Debug and in the admin build (never in the normal Release app).
#if DEBUG || BARKBELL_ADMIN
import BarkbellData
import DesignSystem
import SwiftUI

/// Screen fixtures for the PLAN tab (DEBUG only: ShellRoot honours `-ui-fixture plan.<state>`). The real
/// `PlanSurface` and `BBTabBar` with the mockup's content (`b5_plan_log.html` phone 1), so the simulator can be
/// compared with the reference render. `-ui-fixture-device WxHxTop` lays it out at another phone's size.
///
/// SEAM: everything here is fixture data (week, cardio minutes, sessions, coach line), not the stores.
struct PlanFixture: View {
    enum State: String, CaseIterable {
        /// b5_plan_log.html: Thursday, two sessions done, the cardio bar at 20 / 40.
        case `default`
        /// Designed: the LIBRARY half of the switch.
        case library
        /// Designed: today is a rest day — Friday's card and the two done this week, no "You are here".
        case rest
        /// Designed: Monday passed without a workout; no cardio planned this week.
        case missed
        /// Designed: nothing planned yet.
        case empty
        /// Robustness: the longest session names and a long coach line.
        case long
        /// Designed: a week with most kinds of day — missed Sunday, Monday made up on Tuesday (arrow tab), Wednesday
        /// under the shield, today, Saturday's session moved to Friday ("MOVED"). Built by the real `PlanWeekPresenter`.
        case week
        /// Designed: the swap key's move list open on today's session (Friday swaps, Saturday is free).
        case moveList
        /// Designed: a refused move — the one sentence under the strip; today holds Wednesday's make-up ("FROM WED").
        case refusal
        /// Designed: the library searched ("press"), my gym only.
        case librarySearch
        /// Designed: the library with "My gym" off (moves the gym lacks are dimmed).
        case libraryAll
        /// TASK-026: two chips picked — LEGS and MACHINES, my gym only (CLEAR shows, the list is one group).
        case libraryPicked
        /// TASK-026: the magnifier open with an empty field (the keyboard up).
        case libraryField
        /// TASK-028 A5: the list scrolled to the middle, the pull tab out on the paper's edge.
        case libraryScroll
        /// TASK-028 A5: the pull tab held two thirds down the rail — grown, the list on that group, its name by the finger.
        case libraryScrub
        /// TASK-026 item 4: the ADD sheet for the barbell bench press over the sample gym's real plan.
        case add
        /// TASK-026 item 4: the Plan tab's workout page (remove, drag to reorder) for the sample gym's first workout.
        case workout
        /// TASK-028 A4 (`b12_plan.png` phone 2): Thursday of a four-day week, Monday and Tuesday done — today's card,
        /// Friday's card, then DONE THIS WEEK. Built by the real `PlanWeekPresenter`.
        case midweek
        /// TASK-028 A4 (`b12_plan.png` phone 3): set up on a Friday, three days a week — today's card, then NEXT WEEK
        /// with Monday's and Wednesday's workouts.
        case friday
        /// TASK-028 A4: Saturday after a full week — every workout under DONE THIS WEEK, no card.
        case finished
        /// TASK-028 A4: the Rest Shield up from Wednesday to Saturday — Monday done, the shielded sessions under NEXT
        /// WEEK; Tuesday's session was missed.
        case shield
        /// b34 (`b34_superset_dropset_v4`, over the sample gym's "Lower body · Mon, Sat" with barbell squat 3 × 8, lever
        /// leg extension 3 × 12 and lever lying leg curl 3 × 12): C0 the list as a never-user sees it.
        case tuneC0 = "tune.c0"
        /// C1: the leg extension's TUNE IT sheet, both options off.
        case tuneC1 = "tune.c1"
        /// C2: the superset just switched on for the first time — the line and the explainer under the switch.
        case tuneC2 = "tune.c2"
        /// C3: the linked pair in the list (chain key, A1 / A2, "SUPERSET 3 rounds · rest 1:30 after each").
        case tuneC3 = "tune.c3"
        /// C4: the sheet reopened on a linked move (the line and the (i) only).
        case tuneC4 = "tune.c4"
        /// R3: barbell squat 3 × 8 + barbell hip thrust 4 × 10 linked — the yellow chain, HEAVY PAIR, the safer partner.
        case tuneR3 = "tune.r3"
        /// PL1c: the leg extension at 3 × 8, 100 lb, with the finisher on (two drops, 20 % lighter).
        case tuneFinisher = "tune.pl1c"

        /// b34: a `plan.tune.*` state (the workout page over the sample gym, `PlanTuneFixture`).
        var tunes: Bool { [.tuneC0, .tuneC1, .tuneC2, .tuneC3, .tuneC4, .tuneR3, .tuneFinisher].contains(self) }
    }
    let state: State
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    @SwiftUI.State private var tab: BBTab = .plan

    private var spanish: Bool { locale.language.languageCode?.identifier == "es" }
    private var copy: TrainingCopy { TrainingCopy(locale: locale) }

    private func day(_ en: String, _ es: String, _ kind: BBWeekDay.Kind, cardio: Bool = false) -> PlanModel.Day {
        PlanModel.Day(name: spanish ? es : en, kind: kind, cardio: cardio, spoken: spanish ? es : en)
    }
    private func session(_ day: (String, String), today: Bool, minutes: Int, title: (String, String), lifts: Int, cardio: Int?) -> PlanModel.Session {
        let weekday = spanish ? day.1 : day.0
        return PlanModel.Session(
            meta: copy.text(today ? "plan.meta.today" : "plan.meta.next", weekday, String(minutes)),
            title: spanish ? title.1 : title.0,
            lifts: copy.text("%@ lifts", String(lifts)),
            cardio: cardio.map { copy.text("+%@ cardio", String($0)) }, today: today)
    }

    /// The whole roster for a sample gym (the default equipment, a leg press and a smith machine).
    private var library: LibraryIndex {
        LibraryIndex(library: ExerciseLibrary(catalogue: store.catalogue, rules: store.planner.equipmentRules,
                                              equipment: UserProfile().equipment, machines: ["leg-press", "smith"],
                                              language: spanish ? .spanish : .english),
                     catalogue: store.catalogue)
    }

    private static let libraryStates: [State] = [.library, .librarySearch, .libraryAll, .libraryPicked, .libraryField,
                                                 .libraryScroll, .libraryScrub]

    private var libraryFilter: LibraryFilter {
        switch state {
        case .librarySearch: LibraryFilter(query: "press")
        case .libraryAll: LibraryFilter(mineOnly: false)
        case .libraryPicked: LibraryFilter(muscles: [.legs], gear: [.machines])
        default: LibraryFilter()
        }
    }

    /// A Sunday-first week around a Thursday "today" (Friday or Saturday for `friday` / `finished`), as
    /// `planWeek(containing:)` returns it; `later` as the store's coming days give it.
    private func presented(_ state: State) -> PlanModel {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.startOfDay(for: .now)
        let thursday = calendar.date(byAdding: .day, value: 5 - calendar.component(.weekday, from: now), to: now)!
        let dates = (0..<14).map { calendar.date(byAdding: .day, value: $0 - 4, to: thursday)! }
        let todayIndex = state == .friday ? 5 : state == .finished ? 6 : 4
        func session(_ en: String, _ es: String, from origin: Int, makeUp: Int? = nil) -> PlanSession {
            PlanSession(routineID: nil, name: spanish ? es : en, origin: dates[origin], makeUpOf: makeUp.map { dates[$0] })
        }
        let lowerA = ("Lower A: Squat & Thrust", "Inferior A: sentadilla y empuje")
        let upperB = ("Upper B: Press & Pull", "Superior B: empuje y jalón")
        let fullC = ("Full Body C: Hinge & Carry", "Cuerpo completo C: bisagra y acarreo")
        // The planner's own names (`TrainingCopy.plan` reads them as "Upper body A", "Tren superior A", …).
        let upperA = ("Upper A", "Upper A"), lowerB = ("Lower B", "Lower B")
        let lowerA2 = ("Lower A", "Lower A"), upperB2 = ("Upper B", "Upper B")
        let bodyA = ("Full Body A", "Cuerpo completo A"), bodyB = ("Full Body B", "Cuerpo completo B")
        let bodyC = ("Full Body C", "Cuerpo completo C")
        func day(_ i: Int, _ kind: PlanDayKind, _ s: PlanSession? = nil, targets: [Int] = []) -> PlanWeekDay {
            PlanWeekDay(date: dates[i], isToday: i == todayIndex, kind: kind, session: s, targets: targets.map { dates[$0] })
        }
        func session(_ name: (String, String), _ i: Int) -> PlanSession { session(name.0, name.1, from: i) }
        /// The store's coming days (today and the six after it) that hold a session.
        func later(_ plan: [Int: (String, String)]) -> [PlanLater] {
            (todayIndex..<(todayIndex + 7)).compactMap { i in
                plan[i % 7].map { PlanLater(date: dates[i], routineID: nil, name: spanish ? $0.1 : $0.0, lifts: 6, cardio: 20) }
            }
        }
        var days: [PlanWeekDay]
        var coming: [PlanLater] = []
        var shield: Date? = nil
        if state == .midweek {
            days = [day(0, .rest), day(1, .trained, session(upperA, 1)), day(2, .trained, session(lowerB, 2)), day(3, .rest),
                    day(4, .pending, session(lowerA2, 4), targets: [6]), day(5, .upcoming, session(upperB2, 5), targets: [4, 6]),
                    day(6, .upcoming)]
            coming = later([1: upperA, 2: lowerB, 4: lowerA2, 5: upperB2])
        } else if state == .friday {
            days = [day(0, .rest), day(1, .rest), day(2, .rest), day(3, .rest), day(4, .rest),
                    day(5, .pending, session(bodyC, 5), targets: [6]), day(6, .upcoming)]
            coming = later([1: bodyA, 3: bodyB, 5: bodyC])
        } else if state == .finished {
            days = [day(0, .rest), day(1, .trained, session(bodyA, 1)), day(2, .rest), day(3, .trained, session(bodyB, 3)),
                    day(4, .rest), day(5, .trained, session(bodyC, 5)), day(6, .rest)]
            coming = later([1: bodyA, 3: bodyB, 5: bodyC])
        } else if state == .shield {
            shield = dates[6]
            days = [day(0, .rest), day(1, .trained, session(upperA, 1)), day(2, .missed, session(lowerB, 2)),
                    day(3, .shield, session(lowerA2, 3)), day(4, .shield), day(5, .upcoming, session(upperB2, 5)), day(6, .upcoming)]
            coming = later([1: upperA, 2: lowerB, 3: lowerA2, 5: upperB2])
        } else if state == .moveList {
            days = [day(0, .rest), day(1, .trained, session(lowerA.0, lowerA.1, from: 1)), day(2, .trained, session(upperB.0, upperB.1, from: 2)),
                    day(3, .rest), day(4, .pending, session(fullC.0, fullC.1, from: 4), targets: [5, 6]),
                    day(5, .upcoming, session(lowerA.0, lowerA.1, from: 5), targets: [4, 6]), day(6, .upcoming)]
        } else if state == .refusal {
            // Wednesday was missed; its session is today's make-up ("FROM WED"), which cannot move.
            days = [day(0, .rest), day(1, .trained, session(lowerA.0, lowerA.1, from: 1)), day(2, .rest),
                    day(3, .pending), day(4, .pending, session(upperB.0, upperB.1, from: 3, makeUp: 3)),
                    day(5, .upcoming, session(fullC.0, fullC.1, from: 4), targets: [6]), day(6, .upcoming)]
        } else {
            days = [day(0, .missed), day(1, .madeUp), day(2, .trained, session(lowerA.0, lowerA.1, from: 1, makeUp: 1)),
                    day(3, .shield), day(4, .pending, session(upperB.0, upperB.1, from: 4), targets: [6]),
                    day(5, .upcoming, session(fullC.0, fullC.1, from: 6), targets: [4, 6]), day(6, .upcoming)]
        }
        let presenter = PlanWeekPresenter(copy: copy, locale: locale, calendar: calendar, shieldThrough: shield,
                                          today: dates[todayIndex])
        let built = presenter.build(days, later: coming) { day in
            if [.midweek, .friday, .finished, .shield].contains(state) {
                return ["Lower A", "Lower B"].contains(day.session?.name ?? "") ? (5, 17, 10) : (6, 20, 20)
            }
            return day.session?.origin == dates[4] || day.session?.origin == dates[1] ? (5, 17, 10) : (6, 20, 0)
        }
        let line = spanish ? "La semana se movió. El plan también. Tú no te muevas del gym."
            : "The week moved. The plan moved with it. You stay put in the gym."
        // The app's own PLAN line (`PlanScreen`), so the page is judged as it ships.
        let shortLine = copy.text("Today’s plan is on the board.")
        return PlanModel(days: built.strip, cardioDone: state == .finished ? 60 : 20, cardioTarget: built.cardioDays * 10,
                         sessions: built.sessions, coachID: "mack",
                         line: [.midweek, .friday, .finished, .shield].contains(state) ? shortLine : line, shareText: "BARKBELL",
                         library: library, note: state == .refusal ? copy.text("plan.refusal.makeUpSession") : nil,
                         targets: built.targets, done: built.done, next: built.next)
    }

    var model: PlanModel {
        if [.week, .moveList, .refusal, .midweek, .friday, .finished, .shield].contains(state) { return presented(state) }
        let lowerA = ("Lower A: Squat & Thrust", "Inferior A: sentadilla y empuje")
        let upperB = ("Upper B: Press & Pull", "Superior B: empuje y jalón")
        let longA = ("Full Body C: Romanian Deadlift & Incline Dumbbell Press", "Cuerpo completo C: peso muerto rumano y press inclinado con mancuernas")
        let longB = ("Upper Body B: Pull-ups, Rows & Shoulder Press", "Tren superior B: dominadas, remos y press de hombros")
        var days = [
            day("SUN", "DOM", .rest), day("MON", "LUN", .done, cardio: true), day("TUE", "MAR", .done, cardio: true),
            day("WED", "MIÉ", .rest), day("THU", "JUE", .today(trained: false), cardio: true),
            day("FRI", "VIE", .next, cardio: true), day("SAT", "SÁB", .rest),
        ]
        var sessions = [
            session(("THU", "JUE"), today: true, minutes: 50, title: lowerA, lifts: 5, cardio: 10),
            session(("FRI", "VIE"), today: false, minutes: 60, title: upperB, lifts: 6, cardio: 10),
        ]
        var line = spanish ? "Dos listas, faltan dos. No te pongas creativo." : "Two down, two to go. Don't get creative."
        var done = 20, target = 40
        // TASK-028 A4: Monday's and Tuesday's sessions, done (the strip's two ticks).
        func row(_ day: (String, String), _ title: (String, String), _ lifts: Int, cardio: Int? = nil) -> PlanModel.Row {
            PlanModel.Row(day: spanish ? day.1 : day.0, title: spanish ? title.1 : title.0, lifts: copy.text("%@ lifts", String(lifts)),
                          cardio: cardio.map { copy.text("+%@ cardio", String($0)) }, routineID: nil)
        }
        let upperA = ("Upper A: Bench & Row", "Superior A: banca y remo")
        var doneRows = [row(("MON", "LUN"), upperA, 6), row(("TUE", "MAR"), ("Lower B: Deadlift", "Inferior B: peso muerto"), 5)]
        var nextRows: [PlanModel.Row] = []
        switch state {
        case .default, .library, .librarySearch, .libraryAll, .libraryPicked, .libraryField, .libraryScroll, .libraryScrub,
             .week, .moveList, .refusal,
             .add, .workout, .midweek, .friday, .finished, .shield,
             .tuneC0, .tuneC1, .tuneC2, .tuneC3, .tuneC4, .tuneR3, .tuneFinisher: break
        case .rest:
            days[4] = day("THU", "JUE", .rest)
            // A three-day week (Mon, Tue, Fri): Friday's card and the two done; nothing waits for next week.
            sessions = [session(("FRI", "VIE"), today: false, minutes: 60, title: upperB, lifts: 6, cardio: 10)]
            line = spanish ? "Hoy toca descanso. Descansar no es tirarse en el sofá a ver memes." : "Rest day. Resting is not the same as lying on the couch watching reels."
            target = 30
        case .missed:
            days = days.map { PlanModel.Day(name: $0.name, kind: $0.kind, cardio: false, spoken: $0.spoken) }
            days[1] = day("MON", "LUN", .missed)
            sessions = sessions.map { PlanModel.Session(meta: $0.meta, title: $0.title, lifts: $0.lifts, cardio: nil, today: $0.today) }
            doneRows.removeFirst()
            nextRows = [row(("MON", "LUN"), upperA, 6)]
            line = spanish ? "El lunes se te escapó. Hoy no." : "Monday got away. Today doesn't."
            done = 0; target = 0
        case .empty:
            days = days.map { PlanModel.Day(name: $0.name, kind: .rest, cardio: false, spoken: $0.spoken) }
            days[4] = day("THU", "JUE", .rest)
            sessions = []
            doneRows = []
            line = spanish ? "Una pizarra en blanco. Me encanta. Llénala." : "A blank board. I love it. Fill it."
            done = 0; target = 0
        case .long:
            sessions = [session(("THU", "JUE"), today: true, minutes: 75, title: longA, lifts: 7, cardio: 20),
                        session(("FRI", "VIE"), today: false, minutes: 70, title: longB, lifts: 6, cardio: 20)]
            line = spanish ? "Dos listas, faltan dos. No te pongas creativo con el plan, y menos con el banco de al lado."
                : "Two down, two to go. Don't get creative with the plan, and don't get creative with the bench next door."
            done = 35; target = 80
        }
        return PlanModel(days: days, cardioDone: done, cardioTarget: target, sessions: sessions, coachID: "mack", line: line,
                         shareText: "BARKBELL", library: library, done: doneRows, next: nextRows)
    }

    var body: some View {
        let model = model
        let page = VStack(spacing: 0) {
            PlanSurface(model: model, actions: PlanActions(add: { _ in }), library: Self.libraryStates.contains(state),
                        libraryFilter: libraryFilter, librarySearching: state == .libraryField,
                        railPreview: state == .libraryScroll ? .init(at: 0.45, held: false)
                            : state == .libraryScrub ? .init(at: 0.66, held: true) : nil)
            BBTabBar(selection: $tab)
        }
        .loggerPaperSheet(isPresented: state == .moveList, onDismiss: {}) {
            if let card = model.sessions.first, let day = card.day {
                PlanMoveSheet(session: card.title, targets: model.targets[day] ?? [], pick: { _ in }, preview: {})
            }
        }
        return PlanLogFixtureFrame { page }.accessibilityIdentifier("fixture.plan." + state.rawValue)
    }
}

/// TASK-026 item 4 over the sample gym (`DemoSeed`, in the in-memory `-shell-testing` store): the ADD sheet or the
/// workout page with the real store behind them.
private struct PlanEditFixture: View {
    let state: PlanFixture.State
    /// Seeding the sample gym holds the main thread for a few seconds: draw one empty frame first, so the launch
    /// screen goes and the screenshot tools wait for the page instead of catching the launch screen (`plan.add`).
    @State private var drawn = false
    var body: some View {
        PlanLogFixtureFrame {
            if drawn {
                SampleGym { _ in
                    if state.tunes { PlanTuneFixture(state: state) } else { Content(state: state) }
                }
            } else {
                BBColor.background.task {
                    try? await Task.sleep(for: .milliseconds(150))
                    drawn = true
                }
            }
        }
        .accessibilityIdentifier("fixture.plan." + state.rawValue)
    }

    private struct Content: View {
        let state: PlanFixture.State
        @Environment(TrainingStore.self) private var store
        @Environment(\.locale) private var locale
        var body: some View {
            let spanish = TrainingCopy(locale: locale).spanish
            if state == .add {
                BBColor.background
                    .loggerPaperSheet(isPresented: true, onDismiss: {}) {
                        PlanAddSheet(exerciseID: "0025",
                                     name: store.displayName(exerciseID: "0025", language: spanish ? .spanish : .english)) { _, _ in }
                    }
            } else if let first = try? store.planWorkouts().first {
                PlanWorkoutSheet(routineID: first.id, fallbackName: first.name)
            }
        }
    }
}

/// Lays a fixture page out at the device size `-ui-fixture-device` asks for (scaled to fit), or full screen.
struct PlanLogFixtureFrame<Page: View>: View {
    @ViewBuilder var page: Page
    var body: some View {
        if let device = LoggerFixture.deviceOverride {
            GeometryReader { screen in
                let scale = min(screen.size.width / device.width, screen.size.height / device.height)
                VStack(spacing: 0) {
                    page.padding(.top, device.top)
                    BBColor.bar.frame(height: 34)
                }
                .background(BBColor.background)
                .frame(width: device.width, height: device.height).clipped()
                .scaleEffect(scale, anchor: .topLeading)
            }
            .ignoresSafeArea()
        } else {
            page.background(BBColor.background.ignoresSafeArea())
        }
    }
}

extension PlanFixture {
    /// `-ui-fixture plan.<state>` → `PlanFixture`; `log.<state>` → `LogFixture`; `rest.<state>` → `RestActivityFixture`;
    /// `import.<state>` → `ImportFixture`.
    static func view(arguments: [String]) -> AnyView? {
        guard let i = arguments.firstIndex(of: "-ui-fixture"), arguments.indices.contains(i + 1) else { return nil }
        let name = arguments[i + 1]
        if name.hasPrefix("plan."), let state = State(rawValue: String(name.dropFirst(5))) {
            if state == .add || state == .workout || state.tunes {
                return AnyView(PlanEditFixture(state: state))
            }
            return AnyView(PlanFixture(state: state))
        }
        if name.hasPrefix("log."), let state = LogFixture.State(rawValue: String(name.dropFirst(4))) {
            return AnyView(LogFixture(state: state))
        }
        #if DEBUG || BARKBELL_ADMIN
        // TASK-022: a finished workout's page (`log.detail`, `log.detail.edit`, `log.detail.cardio`, `log.detail.delete`).
        if name.hasPrefix("log."), let state = LogDetailFixture.State(rawValue: String(name.dropFirst(4))) {
            return AnyView(LogDetailFixture(state: state))
        }
        if name.hasPrefix("rest."), let state = RestActivityFixture.State(rawValue: String(name.dropFirst(5))) {
            return AnyView(RestActivityFixture(state: state))
        }
        if name.hasPrefix("import."), let state = ImportFixture.State(rawValue: String(name.dropFirst(7))) {
            return AnyView(ImportFixture(state: state))
        }
        #endif
        return nil
    }
}
#endif
