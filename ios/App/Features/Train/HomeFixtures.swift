// SPDX-License-Identifier: AGPL-3.0-only
// TASK-019: screen fixtures exist only in Debug and in the admin build (never in the normal Release app).
#if DEBUG || BARKBELL_ADMIN
import CardEngine
import DesignSystem
import SwiftUI

/// Screen fixtures for the Train home (DEBUG only: ShellRoot honours `-ui-fixture home.<state>` under `#if DEBUG`).
/// The real `HomeSurface` and `BBTabBar` with the mockup's content, so the simulator can be compared with the
/// reference render (`b1_training.html` phone 1; `skip` = `b7_skip_cardio.html` phone 2).
///
/// SEAM: coach line, streak, deck, day length and the setup count are fixture data, not the stores. Exercise names
/// come from the app's catalogue and all artwork from the app's catalog.
struct HomeFixture: View {
    enum State: String, CaseIterable {
        /// b1_training.html: 14-day streak, leg day.
        case `default`
        /// b7_skip_cardio.html: after a skipped setup, the "finish setup" sticker.
        case skip
        /// Designed: no streak yet (shield only).
        case zero
        /// b20: a planned rest day: "REST DAY", "NEXT: THURSDAY", the ghost key "Train anyway".
        case rest
        /// b20: today's workout done and counted: "TODAY'S DONE", the coach's done line, "Train again today".
        case done
        /// b20: the paper behind "Train again today" (one pack workout left today).
        case again
        /// b20: a workout started today was cut short: the normal home with the sticky note on START.
        case cutShort
        /// b20 part B: the Apple Watch install paper at START, waiting for the watch.
        case watch
        /// b20 part B: the same paper the moment the watch app is installed.
        case watchInstalled
        /// b20 part B: the home with the lime "watch is missing me" strip (the balloon carries it where it has no
        /// room, e.g. the iPhone 17e).
        case watchStrip
        /// b20 part B: the balloon variant on any screen.
        case watchBalloon
        /// Robustness: the longest catalogue names on the tiles and a long coach line.
        case long
        /// Designed: a Rest Shield is up — the key lit blue, the streak frozen, the coach's shield line.
        case shielded
        /// Designed: the shield key tapped with the shield down — "3 days", "A week", 10 days left.
        case shieldDown
        /// Designed: the shield key tapped with the shield up — the last day and "Lower the shield".
        case shieldUp
        /// Designed: 5 shield days left this month — "3 days" and the week clipped to "5 days".
        case shieldClipped
        /// Designed: no shield days left this month — the line says so, no keys.
        case shieldSpent
        /// TASK-025: a six-move day — the lane with the fourth tile cut at the card's edge.
        case six
        /// TASK-025: the START entrance at `-ui-fixture-t <seconds>` (default 0.7), over this home or the logger;
        /// `-ui-fixture-tier chill|drill|savage`, `-ui-fixture-coach <id>`, `-ui-fixture-reduce-motion`.
        case entrance
        /// START with the Rest Shield up: the paper that says so (docs/02 §5.55).
        case shieldStart
        /// The first START: the Apple Health paper before the system sheet (docs/02 §5.55).
        case healthStart
    }
    let state: State
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    @SwiftUI.State private var tab: BBTab = .train

    private var spanish: Bool { locale.language.languageCode?.identifier == "es" }
    private func copy(_ key: String, _ values: String...) -> String {
        let format = TrainingCopy(locale: locale).text(key)
        return values.isEmpty ? format : String(format: format, locale: locale, arguments: values)
    }
    private func name(_ id: String) -> String {
        store.displayName(exerciseID: id, language: spanish ? .spanish : .english)
    }
    private func move(_ id: String, _ sets: Int, _ reps: Int) -> HomeModel.Move {
        HomeModel.Move(id: id, image: TrainingArt.exercise(id), name: name(id), dose: "\(sets)×\(reps)", cardio: false)
    }
    private var walk: HomeModel.Move {
        HomeModel.Move(id: "cardio", image: TrainingArt.exercise("3666"), name: copy("Incline walk"), dose: "10 min", cardio: true)
    }
    private func card(_ n: Int) -> Image { Image(CardArtwork.name(for: n) ?? "card_back") }

    var model: HomeModel {
        let skip = state == .skip
        let line: String = switch state {
        case .skip: spanish ? "Adiviné tu configuración. Hoy empezamos ligero. Demuéstrame que me equivoqué."
            : "I guessed your setup. Light start today. Prove me wrong."
        case .long: spanish ? "¿Cinco horas de sueño? La sentadilla baja un 5%. La caminata se queda, y la terminas entera aunque llueva."
            : "Five hours of sleep? Squat's down 5%. The walk stays, and you finish every minute of it, rain or shine."
        case .shielded, .shieldUp, .shieldStart: spanish ? "Escudo arriba. Hoy no te persigo. Descansa de verdad."
            : "Shield's up. I'm not chasing you today. Rest for real."
        case .done, .again: HomeDoneLine.line(pack: LocalCoachState.pack, coachID: "mack", tier: "savage",
                                              languageCode: spanish ? "es" : "en", addressMode: "neutral",
                                              day: .now, calendar: .current) ?? ""
        default: spanish ? "¿Cinco horas de sueño? La sentadilla baja un 5%. La caminata se queda."
            : "Five hours of sleep? Squat's down 5%. The walk stays."
        }
        let title = skip ? copy("Full body") : spanish ? "Día de pierna" : "Leg day"
        let moves: [HomeModel.Move] = switch state {
        case .skip: [move("3593", 3, 8), move("0025", 3, 8), move("1060", 3, 10)]
        case .long: [move("0840", 4, 12), move("1060", 4, 10), walk]
        case .six, .entrance: Self.sixMoves.map { move($0.0, $0.1, $0.2) } + [walk]
        default: [move("3593", 4, 8), move("1060", 4, 10), walk]
        }
        let minutes = DaySummary.minutes(sets: moves.filter { !$0.cardio }.count * 4, cardioMinutes: moves.contains { $0.cardio } ? 10 : 0)
        let summary = DaySummary.line(moves: moves.count, minutes: minutes, copy: TrainingCopy(locale: locale))
        let meta = summary
        let deck = skip
            ? HomeModel.Deck(art: [card(41), card(42), card(9)], name: spanish ? "Novato de Barra Vacía" : "Empty Bar Rookie", chip: "+1,000")
            : HomeModel.Deck(art: [card(2), card(3), card(1)], name: spanish ? "Titán de la Sentadilla" : "Squat Titan", chip: "×3.0")
        let start = state == .rest ? copy("Start next workout") : copy("Start %@", title.lowercased(with: locale))
        let done = state == .done || state == .again
        let parts = copy("home.next.title").components(separatedBy: "%@")
        let after = done || state == .rest ? HomeModel.After(
            done: done, tag: copy(done ? "home.tag.done" : "home.tag.rest"),
            title: (parts.first ?? "", Self.thursday(locale).uppercased(with: locale), parts.count > 1 ? parts[1] : ""),
            line: title + " · " + summary, key: copy(done ? "home.again.key.done" : "home.again.key.rest"),
            note: copy("home.again.small")) : nil
        return HomeModel(
            coachID: "mack", coachName: "MACK", mode: copy("SAVAGE MODE"),
            streak: skip ? 2 : state == .zero ? 0 : 14, shield: state == .shielded || state == .shieldUp, line: line,
            setupRemaining: skip ? 3 : 0, day: .init(meta: meta, title: title, moves: moves), deck: deck, start: start,
            after: after, stickyNote: state == .cutShort ? copy("home.cutShort") : nil, watchStrip: state == .watchStrip || state == .watchBalloon, watchBalloonForced: state == .watchBalloon)
    }

    /// The fixtures' next training day: a Thursday (3 December 2026), named in the app's language.
    static func thursday(_ locale: Locale) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12)) ?? .now
        return TodayRule.weekdayName(date, calendar: calendar, locale: locale)
    }

    /// The shield moment over the home in the `shield…` states.
    private var shield: RestShieldMoment.Model? {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: .now)
        func grant(_ asked: Int, _ granted: Int) -> ShieldGrant {
            ShieldGrant(requested: asked, granted: granted, through: granted > 0 ? calendar.date(byAdding: .day, value: granted - 1, to: today) : nil,
                        refusal: granted > 0 ? nil : .allowanceSpent)
        }
        switch state {
        case .shieldDown: return .init(up: false, lastDay: nil, daysLeft: 10, raise3: grant(3, 3), raise7: grant(7, 7))
        case .shieldClipped: return .init(up: false, lastDay: nil, daysLeft: 5, raise3: grant(3, 3), raise7: grant(7, 5))
        case .shieldSpent: return .init(up: false, lastDay: nil, daysLeft: 0, raise3: grant(3, 0), raise7: grant(7, 0))
        case .shieldUp:
            return .init(up: true, lastDay: calendar.date(byAdding: .day, value: 2, to: today), daysLeft: 7,
                         raise3: ShieldGrant(requested: 3, granted: 0, through: nil, refusal: .alreadyCovered),
                         raise7: grant(7, 4))
        default: return nil
        }
    }

    /// The six-move day: squat, deadlift, hip thrust, leg press, bench (then the walk).
    static let sixMoves: [(String, Int, Int)] = [("3593", 4, 8), ("0032", 4, 5), ("1060", 4, 10), ("0840", 3, 12), ("0025", 3, 8)]

    var body: some View {
        if state == .entrance { EntranceFixture() } else { home }
    }

    private var home: some View {
        let page = ZStack {
            VStack(spacing: 0) {
                HomeSurface(model: model, actions: HomeActions())
                BBTabBar(selection: $tab)
            }
            if let shield { RestShieldMoment(model: shield, coachID: "mack", actions: .init()) }
        }
        .loggerPaperSheet(isPresented: state == .shieldStart, onDismiss: {}) { ShieldStartSheet(go: {}, stay: {}) }
        .loggerPaperSheet(isPresented: state == .healthStart, onDismiss: {}) { HealthStartSheet(allow: {}, notNow: {}) }
        .loggerPaperSheet(isPresented: state == .watch || state == .watchInstalled, onDismiss: {}) {
            WatchInstallSheet(mode: .start, presence: .fixture(state == .watch ? .available : .installed), go: {})
        }
        .loggerPaperSheet(isPresented: state == .again, onDismiss: {}) {
            AgainSheet(model: .init(done: true, weekday: Self.thursday(locale), packsLeft: 1), rest: {}, start: {})
        }
        return Group {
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
        .accessibilityIdentifier("fixture.home." + state.rawValue)
    }
}

/// TASK-025: the START entrance frozen at one instant over the home (before the panel has closed) or the logger
/// (after), for frame sequences. The title card is fixture data shaped like the one the home builds at START.
struct EntranceFixture: View {
    @Environment(\.locale) private var locale
    private static func argument(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: name), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
    }
    private var t: Double { Self.argument("-ui-fixture-t").flatMap(Double.init) ?? 0.7 }

    var card: WorkoutEntranceCard {
        let copy = TrainingCopy(locale: locale)
        let tier = Self.argument("-ui-fixture-tier") ?? "savage"
        return WorkoutEntranceCard(
            workoutID: UUID(), title: copy.plan("Upper body") + " A",
            stage: copy.text(WorkoutEntrance.stageKey(tier: tier), "12"),
            strip: DaySummary.line(moves: 6, minutes: 70, copy: copy), word: copy.text("entrance.word"),
            coachID: Self.argument("-ui-fixture-coach") ?? "mack", tier: tier)
    }

    var body: some View {
        let entrance = WorkoutEntranceView(card: card, frozen: t, topInset: LoggerFixture.deviceOverride?.top)
        ZStack {
            if t < WorkoutEntrance.covered { HomeFixture(state: .six) } else { LoggerFixture(state: .ready) }
            if let device = LoggerFixture.deviceOverride {
                GeometryReader { screen in
                    let scale = min(screen.size.width / device.width, screen.size.height / device.height)
                    entrance.frame(width: device.width, height: device.height).clipped()
                        .scaleEffect(scale, anchor: .topLeading)
                }
                .ignoresSafeArea()
            } else {
                entrance
            }
        }
        .accessibilityIdentifier("fixture.home.entrance")
    }
}

extension HomeFixture {
    /// `-ui-fixture home.<state>` → `HomeFixture`; `-ui-fixture coach.<state>` → `CoachFixture`.
    static func view(arguments: [String]) -> AnyView? {
        guard let i = arguments.firstIndex(of: "-ui-fixture"), arguments.indices.contains(i + 1) else { return nil }
        let name = arguments[i + 1]
        if name.hasPrefix("home."), let state = State(rawValue: String(name.dropFirst(5))) {
            return AnyView(HomeFixture(state: state))
        }
        if name.hasPrefix("coach."), let state = CoachFixture.State(rawValue: String(name.dropFirst(6))) {
            return AnyView(CoachFixture(state: state))
        }
        return nil
    }
}

/// Screen fixtures for the coach's full-screen moments (`-ui-fixture coach.<state>`, DEBUG only) over the logger's
/// resting fixture: `restover` and `pr` are `b1_coach_pop.html` phones 1 and 2, `savage` is the overtime phone of
/// `b3_cardio_overtime.html`; the rest are designed from them. `-ui-fixture-corner 0…3` (director order: top-left,
/// top-right, bottom-right, bottom-left) and `-ui-fixture-coach <id>` override the entry corner and the coach.
///
/// SEAM: lines and the overtime clock are fixture data (the coach director and rest clock are not running).
struct CoachFixture: View {
    enum State: String, CaseIterable { case restover, pr, savage, drill, care, speech }
    let state: State
    @Environment(\.locale) private var locale

    private static func argument(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: name), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
    }
    private var corner: Int {
        Self.argument("-ui-fixture-corner").flatMap(Int.init) ?? (state == .pr ? 0 : state == .savage || state == .drill ? 3 : 2)
    }
    private var line: String {
        let es = locale.language.languageCode?.identifier == "es"
        switch state {
        case .restover: return es ? "Se acabó el descanso. ¡Manos al hierro!" : "Rest's up. Hands on steel!"
        case .pr: return es ? "205 por 8. La semana pasada fueron 195. No sonrías. Te vi."
            : "205 for 8. Last week it was 195. Don't smile. I saw that."
        case .savage: return es ? "Ese rack no es una sala de espera." : "That rack is not a waiting room."
        case .drill: return es ? "Dos dieciocho de más. Muévete." : "Two-eighteen over. Move."
        case .care: return es ? "La repetición fallida también cuenta. Deja la barra, respira y vamos otra vez."
            : "A failed rep still counts. Rack it, breathe, we go again."
        case .speech: return es ? "Ese banco no es tu sofá. Siguiente serie." : "That bench is not your couch. Next set."
        }
    }

    var body: some View {
        let kind: CoachMomentView.Kind = switch state {
        case .restover: .shout
        case .pr: .record
        case .savage: .savageOvertime
        case .drill: .drillOvertime
        case .care: .care
        case .speech: .speech
        }
        let edges: [BBInterruptPlacement.Edge] = [.topLeading, .topTrailing, .bottomTrailing, .bottomLeading]
        let moment = CoachMomentView(
            kind: kind, coach: Self.argument("-ui-fixture-coach") ?? "mack", line: line,
            overtime: state == .savage || state == .drill ? 138 : nil, canExtend: true,
            placement: BBInterruptPlacement(edge: edges[corner % 4], angle: 0),
            dismiss: {}, nextSet: {}, extraRest: {})
        return ZStack {
            LoggerFixture(state: .rest)
            if let device = LoggerFixture.deviceOverride {
                GeometryReader { screen in
                    let scale = min(screen.size.width / device.width, screen.size.height / device.height)
                    moment.environment(\.bbInterruptSafeTop, device.top)
                        .frame(width: device.width, height: device.height).clipped()
                        .scaleEffect(scale, anchor: .topLeading)
                }
                .ignoresSafeArea()
            } else {
                moment
            }
        }
        .accessibilityIdentifier("fixture.coach." + state.rawValue)
    }
}
#endif
