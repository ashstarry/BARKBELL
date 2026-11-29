// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import CoachDirector
import DesignSystem
import OpenGymCore
import SwiftData
import SwiftUI

struct TrainScreen: View {
    var profile: UserProfile
    @Binding var tab: BBTab
    var settings: () -> Void
    @Environment(TrainingStore.self) private var store
    @Environment(CardStore.self) private var cards
    @Environment(TrainingNavigation.self) private var navigation
    @Environment(CoachSession.self) private var coaches
    @Environment(\.locale) private var locale
    @SoundFX private var effects
    @Environment(CourtesyQueue.self) private var courtesy: CourtesyQueue?
    @Query private var streaks: [StreakState]
    @Query(sort: \WorkoutSession.startedAt, order: .reverse) private var sessions: [WorkoutSession]
    @State private var sheet: HomeSheet?
    @State private var pending: HomeDestination?
    @State private var greeting: String?
    /// TASK-014: the coach's dry answer to "Not today" under a nudge, said once when the app next opens.
    @State private var notTodayAnswer: String?
    @Environment(\.scenePhase) private var phase
    /// The coach's low-sleep line for today, said once when the home opens on a short night.
    @State private var sleepLine: String?
    @State private var failed = false
    /// The Rest Shield moment is showing (the home's shield key).
    @State private var shieldShown = false
    /// START was pressed with the Rest Shield up: the start waiting for the user's answer (docs/02 §5.55).
    @State private var shieldedStart: Start?
    /// The first START on this device: the start waiting behind the Apple Health paper (`HealthStartAsk`).
    @State private var healthAsk: Start?
    /// b20: the paper behind the ghost key of a done or rest day (what it says is read when it opens).
    @State private var again: AgainSheet.Model?
    /// b20: the coach's delivered done line for today (`HomeDoneLine`), read when the home loads.
    @State private var doneLine: String?
    /// b20: START's gated start, for the paper's "Start anyway".
    @State private var againStart = GatedStart()
    /// b20 part B: the start waiting behind the Apple Watch install paper.
    @State private var watchAsk: Start?
    /// b20 part B: the same paper opened from the strip's HOW (counts nothing, starts nothing).
    @State private var watchHow = false
    /// b20 part B: bumped when the strip is dismissed or the first-launch grace runs out, so the home redraws.
    @State private var watchTick = 0
    private var watch: WatchPresence { WatchPresence.current }
    private var watchMemory: WatchInstallMemory { .standard }
    private func watchFacts() -> WatchInstallPrompt.Facts {
        watchMemory.facts(paired: watch.isPaired, installed: watch.isWatchAppInstalled, now: AppClock.now())
    }
    @Environment(WorkoutSystemServices.self) private var systemServices: WorkoutSystemServices?
    /// The three ways the home starts a workout.
    private enum Start { case today, cardio, quick(Int, String?) }
    private enum HomeSheet: String, Identifiable { case preview, quick; var id: String { rawValue } }
    private enum HomeDestination { case detail(String), quick(Int, String?) }
    private var copy: TrainingCopy { .init(locale: locale) }
    /// b20: the workout START begins: today's, or the next planned day's once today is done (`TodayRule.next`).
    private var workout: TrainingDay? { store.nextWorkout }
    private var isRest: Bool { store.today?.exercises.isEmpty == true }
    /// b20: the done or rest-day card replaces START (never while a workout runs).
    private var after: Bool { store.active == nil && [TodayState.done, .rest].contains(store.todayState) }

    var body: some View {
        // Low-sleep care moment (body / settings group, LowSleepPrompt.swift): start asks first on a short-sleep day.
        LowSleepGate { gate in
            // "Start anyway" runs START's own gated start (short night, then the papers in `begin`). Made first, so
            // the gate's last start stays START's.
            let _ = againStart.set(gate { begin(.today) })
            HomeSurface(model: model, actions: HomeActions(
            settings: settings,
            preview: { sheet = .preview },
            detail: { navigation.showDetail($0) },
            deck: { tab = .cards },
            start: gate { begin(.today) },
            quick: { sheet = .quick },
            cardio: { begin(.cardio) },
            setup: navigation.showSetup,
            shield: { presentShield(true) },
            again: openAgain,
            watchHow: { watchHow = true },
            watchDismiss: { watchMemory.dismiss(); watchTick += 1 })) }
        .onAppear {
            load()
            // TASK-017: the Train tab landing is one of the two places a courtesy moment may appear.
            courtesy?.trainLanded(busy: sheet != nil || shieldShown || store.lowSleep.prompt != nil)
        }
        .onChange(of: profile.coachID + profile.tier + profile.languageCode) { _, _ in load() }
        .onChange(of: phase) { _, now in if now == .active { answerNotToday() } }
        // The night is read in the background: when today turns out short, the coach switches to the care pose.
        .onChange(of: store.lowSleep.prompt) { _, prompt in if prompt != nil, sleepLine == nil { load() } }
        .onChange(of: store.todayState) { _, _ in readDoneLine() }
        .sheet(item: $sheet, onDismiss: completeSelection) { current in
            switch current {
            case .quick:
                QuickTrainingSheet(startKey: startsFresh ? .none : .big) { mins, focus in pending = .quick(mins, focus); sheet = nil }
            case .preview:
                if let day = workout {
                    TrainingDayPreview(day: day) { id in pending = .detail(id); sheet = nil }
                }
            }
        }
        .alert("Couldn’t open this workout", isPresented: $failed) { Button("Close") {} }
        .loggerPaperSheet(isPresented: shieldedStart != nil, onDismiss: { shieldedStart = nil }) {
            ShieldStartSheet(go: trainThroughShield, stay: { shieldedStart = nil })
        }
        // Closing the paper without an answer starts nothing and asks again at the next START.
        .loggerPaperSheet(isPresented: healthAsk != nil, onDismiss: { healthAsk = nil }) {
            HealthStartSheet(allow: allowHealthThenStart, notNow: startWithoutHealth)
        }
        .loggerPaperSheet(isPresented: again != nil, onDismiss: { again = nil }) {
            if let again { AgainSheet(model: again, rest: { self.again = nil }, start: startAgain) }
        }
        // Part B: closing the paper without an answer starts nothing (as the Health paper).
        .loggerPaperSheet(isPresented: watchAsk != nil || watchHow, onDismiss: { watchAsk = nil; watchHow = false }) {
            WatchInstallSheet(mode: watchHow ? .how : .start, presence: watch, go: answerWatch, later: answerWatch)
        }
        .task(id: watchTick) { await waitForWatchGrace() }
        .fullScreenCover(isPresented: $shieldShown) {
            RestShieldMoment(model: .init(store.shieldStatus), coachID: profile.coachID, actions: .init(
                raise: raiseShield, lower: lowerShield, close: { presentShield(false) }))
                .environment(\.locale, locale)
                .presentationBackground(.clear)
        }
    }

    // MARK: Rest Shield

    /// The moment draws its own entrance (as the low-sleep moment): no system slide.
    private func presentShield(_ show: Bool) {
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) { shieldShown = show }
    }

    private func raiseShield(_ days: Int) {
        do {
            try store.raiseShield(days: days)
            // TASK-021: the clang first; the coach's shield line waits for it.
            effects.cue(.shieldOn)
            // The director answers with its shield line (care voice); it becomes the home's line.
            greeting = coaches.send(.shieldChanged(true))?.text ?? greeting
            coaches.endPresentation()
        } catch { failed = !(error is ShieldRefusal) }
        presentShield(false)
    }

    /// "Lower it and train": the shield comes down, then the start that was waiting runs as usual.
    private func trainThroughShield() {
        guard let start = shieldedStart else { return }
        shieldedStart = nil
        do {
            try store.lowerShield()
            _ = coaches.send([.shieldChanged(false)], voice: false)
            coaches.endPresentation()
            greeting = nil
            begin(start)
        } catch { failed = true }
    }

    private func lowerShield() {
        do {
            try store.lowerShield()
            _ = coaches.send(.shieldChanged(false))
            coaches.endPresentation()
            greeting = nil
            load()
        } catch { failed = true }
        presentShield(false)
    }

    private var model: HomeModel {
        let streak = streaks.first
        let formatter = CardEffectFormatter(locale: locale)
        let deck = cards.deck.cards.first.map { lead in
            HomeModel.Deck(
                art: cards.deck.cards.map { Image(Int($0.card.id).flatMap(CardArtwork.name(for:)) ?? "card_back") },
                name: formatter.localized(lead.card.name),
                chip: lead.card.effects(at: lead.star).first.map(formatter.chip(for:)) ?? "")
        }
        let start = store.active != nil ? copy.text("Resume workout")
            : isRest ? copy.text("Start next workout")
            : workout.map { copy.text("Start %@", copy.plan($0.name)) } ?? copy.text("Start workout")
        return HomeModel(
            coachID: profile.coachID, coachName: profile.coachID.uppercased(),
            mode: copy.text(["drill": "DRILL MODE", "savage": "SAVAGE MODE"][profile.tier] ?? "CHILL MODE"),
            streak: streak?.currentDays ?? 0, shield: store.shieldStatus.isUp,
            line: lowSleepLine ?? notTodayAnswer ?? (store.todayState == .done && store.active == nil ? doneLine : nil)
                ?? greeting ?? copy.text("Today’s plan is on the board."),
            setupRemaining: store.setupRemaining, day: workout.map(day), deck: deck,
            start: workout == nil && store.active == nil ? "" : start,
            startKey: startsFresh && store.lowSleep.prompt == nil ? .none : .big,
            cardioKey: startsFresh ? .none : .small,
            pose: lowSleepLine == nil ? "idle" : "care",
            after: after ? workout.map(afterCard) : nil,
            // A brand-new user on a day the plan calls a rest day keeps the lime START (`TodayRule`'s newcomer); the
            // note says why the key reads "next workout": the plan has not gone wrong (founder, 2026-11-29).
            stickyNote: store.active != nil ? nil
                : store.todayState == .cutShort ? copy.text("home.cutShort")
                : isRest && !store.everTrained ? copy.text("home.restNote") : nil,
            watchStrip: watchTick >= 0 && WatchInstallPrompt.stripShown(watchFacts()),
            lineYields: lowSleepLine == nil && notTodayAnswer == nil)
    }

    /// Part B: the paper's two answers at START go on to the workout; from HOW the lime key only closes it.
    private func answerWatch() {
        if watchHow { watchHow = false; return }
        guard let start = watchAsk else { return }
        watchAsk = nil
        begin(start, watchAsked: true)
    }

    /// Part B: the strip may appear only after the first-launch grace: redraw once it has run out.
    private func waitForWatchGrace() async {
        let first = watchMemory.noteLaunch(AppClock.now())
        let left = first.addingTimeInterval(WatchInstallPrompt.grace).timeIntervalSince(AppClock.now())
        guard left > 0 else { return }
        try? await Task.sleep(for: .seconds(left + 1))
        guard !Task.isCancelled else { return }
        watchTick += 1
    }

    /// b20: when the next workout comes round (a week from today when it is today's own again).
    private func nextDate(_ day: TrainingDay) -> Date { TodayRule.date(of: day, now: AppClock.now(), calendar: .current) }

    /// b20_home_done: "TODAY'S DONE" / "REST DAY", "NEXT: THURSDAY" (or TOMORROW), the plan's line, the ghost key.
    private func afterCard(_ day: TrainingDay) -> HomeModel.After {
        let done = store.todayState == .done
        let value = TodayRule.weekday(nextDate(day), now: AppClock.now(), calendar: .current, locale: locale)
            ?? copy.text("home.next.tomorrow")
        let parts = copy.text("home.next.title").components(separatedBy: "%@")
        let summary = DaySummary.line(
            moves: DaySummary.moves(exercises: day.exercises.count, cardioMinutes: day.cardioMinutes),
            minutes: DaySummary.minutes(sets: day.exercises.reduce(0) { $0 + $1.sets }, cardioMinutes: day.cardioMinutes),
            copy: copy)
        return HomeModel.After(
            done: done, tag: copy.text(done ? "home.tag.done" : "home.tag.rest"),
            title: (parts.first ?? "", value.uppercased(with: locale), parts.count > 1 ? parts[1] : ""),
            line: copy.plan(day.name) + " · " + summary,
            key: copy.text(done ? "home.again.key.done" : "home.again.key.rest"), note: copy.text("home.again.small"))
    }

    /// The ghost key: the paper that asks first. The pack sentence is read now, from the card ledger.
    private func openAgain() {
        guard let day = workout else { return }
        again = AgainSheet.Model(
            done: store.todayState == .done,
            weekday: TodayRule.weekdayName(nextDate(day), calendar: .current, locale: locale),
            packsLeft: store.packWorkoutsLeftToday())
    }

    /// "Start anyway": the paper goes and the workout starts exactly as START does, with everything START shows
    /// first (the short-night moment, the Rest Shield, Health and watch papers).
    private func startAgain() {
        again = nil
        againStart.run()
    }

    private func readDoneLine() {
        doneLine = store.todayState == .done
            ? HomeDoneLine.line(pack: LocalCoachState.pack, coachID: profile.coachID, tier: profile.tier,
                                languageCode: profile.languageCode, addressMode: profile.addressMode,
                                day: AppClock.now(), calendar: .current)
            : nil
    }

    /// TASK-031: a start pressed now begins a fresh workout (its bell is its sound): nothing runs and the Rest Shield
    /// is down. Otherwise the key resumes, or asks first, and clicks.
    private var startsFresh: Bool { store.active == nil && !store.shieldStatus.isUp }

    /// On a short night still waiting for its choice (`docs/05` §8.5): the coach's low-sleep line, led by the measured
    /// sleep (`lowsleep.fact`) unless the line already says it.
    private var lowSleepLine: String? {
        guard case .prompt(let minutes) = store.lowSleep.prompt, let line = sleepLine else { return nil }
        let sleep = CoachTime.render(token: "sleep", value: Double(minutes)) ?? ""
        if sleep.isEmpty || line.contains(sleep) { return line }
        let fact = copy.text("lowsleep.fact", sleep)
        return line.isEmpty ? fact : fact + " " + line
    }

    private func day(_ day: TrainingDay) -> HomeModel.Day {
        // TASK-025 item 7: every move of the day, in order (the card's lane scrolls past three).
        let lifts = day.exercises.map { move in
            HomeModel.Move(id: move.id, image: TrainingArt.exercise(move.id), name: exerciseName(move.id),
                           dose: move.timed ? copy.text("%@ seconds", String(move.reps)) : "\(move.sets)×\(move.reps)",
                           cardio: false)
        }
        // The finisher the workbench will really suggest: what a running session already carries, else the planner's
        // pick for this day (`TrainingSwapCardio.suggestedMachine`).
        let machine = store.active.map(\.suggestedCardio).flatMap { $0.isEmpty ? nil : $0 }
            ?? store.suggestedMachine(profile, moves: day.exercises)
        let cardio = day.cardioMinutes > 0
            ? [HomeModel.Move(id: "cardio", image: TrainingArt.exercise(CardioWorkbenchView.artID(machine) ?? "3666"),
                              name: copy.text(CardioWorkbenchView.name(machine)),
                              dose: "\(day.cardioMinutes) min", cardio: true)] : []
        let minutes = DaySummary.minutes(sets: day.exercises.reduce(0) { $0 + $1.sets }, cardioMinutes: day.cardioMinutes)
        let summary = DaySummary.line(moves: DaySummary.moves(exercises: day.exercises.count, cardioMinutes: day.cardioMinutes),
                                          minutes: minutes, copy: copy)
        let meta = isRest && !after ? copy.text("home.today.next", summary) : summary
        return HomeModel.Day(meta: meta, title: copy.plan(day.name), moves: lifts + cardio)
    }

    /// START (and the two links): starts or resumes the workout. A fresh start is a moment (TASK-025): the bell and
    /// hit, and in the logger the entrance — the panel closes over the home, the title card, the panel opens.
    private func begin(_ start: Start, watchAsked: Bool = false) {
        // The founder, 2026-11-28: with the Rest Shield up a new workout first says so; training lowers the shield.
        if store.shieldStatus.isUp, store.active == nil {
            shieldedStart = start
            return
        }
        // The first START asks for Apple Health once, before anything starts (docs/02 §5.55).
        if HealthStartAsk.due(HealthStartAsk.facts(fresh: store.active == nil)) {
            healthAsk = start
            return
        }
        // b20 part B: a paired watch without BARKBELL: the install paper first (3 times a lifetime, once a day).
        if !watchAsked, store.active == nil, WatchInstallPrompt.sheetDue(watchFacts()) {
            watchMemory.noteShown(AppClock.now())
            watchAsk = start
            return
        }
        let before = store.active?.id
        do {
            let id: UUID
            switch start {
            case .today: id = try store.startToday()
            case .cardio: id = try store.startCardio()
            case let .quick(minutes, focus): id = try store.startQuick(minutes: minutes, focus: focus)
            }
            let logged = store.active.map { $0.entries.flatMap(\.rows).filter { $0.completedAt != nil }.count } ?? 0
            presentSession(id, fresh: WorkoutEntrance.plays(runningBefore: before, started: id, loggedSets: logged))
        } catch { failed = true }
    }

    /// "Allow in Health": the paper goes, the system sheet comes; the app is silent meanwhile. When that sheet has gone
    /// the workout starts as always (bell, entrance, opening line), whatever was chosen there.
    private func allowHealthThenStart() {
        guard let start = healthAsk else { return }
        healthAsk = nil
        UserDefaults.standard.set(true, forKey: HealthStartAsk.askedKey)
        Task { @MainActor in
            await HealthStartAsk.askSystem(services: systemServices)
            // The system sheet's way out, so the bell and the entrance are not played under it.
            try? await Task.sleep(for: .milliseconds(400))
            guard HealthStartAsk.appInFront, store.active == nil else { return }
            // DECISION: one paper per START: after the Health paper the watch paper waits for the next START.
            begin(start, watchAsked: true)
        }
    }

    /// "Not now": the workout starts at once; iOS's own sheet stays unused (Settings can still raise it).
    private func startWithoutHealth() {
        guard let start = healthAsk else { return }
        healthAsk = nil
        UserDefaults.standard.set(true, forKey: HealthStartAsk.askedKey)
        begin(start, watchAsked: true)
    }

    private func presentSession(_ id: UUID, fresh: Bool = false) {
        if fresh { effects.cue(.workoutStarted) }
        if store.active?.entries.isEmpty == true || (store.active?.cardioStartedAt != nil && store.active?.cardioDone == false) {
            navigation.showCardio(id)
        } else if fresh, WorkoutEntrance.enabled, let session = store.active, session.id == id {
            // The host presents the logger at once (no system slide): the entrance draws its own way in.
            WorkoutEntrance.prepare(entranceCard(session))
            navigation.showWorkout(id)
        } else {
            navigation.showWorkout(id)
        }
    }

    /// The title card for a workout that has just started.
    private func entranceCard(_ session: TrainingSessionView) -> WorkoutEntranceCard {
        let work = session.entries.flatMap(\.rows).filter { !$0.isWarmup }.count
        let minutes = DaySummary.minutes(sets: work, cardioMinutes: session.cardioMinutes)
        let moves = DaySummary.moves(exercises: session.entries.count, cardioMinutes: session.cardioMinutes)
        // The round: this is the athlete's Nth real workout (abandoned ones do not count).
        let round = sessions.filter { $0.endedAt != nil && $0.outcome != "abandoned" && $0.id != session.id }.count + 1
        let tier = profile.tier
        return WorkoutEntranceCard(
            workoutID: session.id, title: copy.plan(session.name),
            stage: copy.text(WorkoutEntrance.stageKey(tier: tier), round.formatted(.number.locale(locale))),
            strip: DaySummary.line(moves: moves, minutes: minutes, copy: copy),
            word: copy.text("entrance.word"), coachID: profile.coachID, tier: tier)
    }

    private func exerciseName(_ id: String) -> String { store.displayName(exerciseID: id, language: copy.spanish ? .spanish : .english) }
    /// "Not today" was the reply to a nudge since the app last opened: the coach answers it (once).
    private func answerNotToday() {
        guard NudgeSilence(defaults: .standard).takeAnswer(now: AppClock.now()) else { return }
        notTodayAnswer = NudgeSilence.answer(coach: profile.coachID, language: profile.languageCode, defaults: .standard)
    }
    private func load() {
        do { try store.refresh() } catch { failed = true }
        coaches.configure(profile)
        readDoneLine()
        answerNotToday()
        let recent = sessions.first { $0.endedAt != nil }?.endedAt ?? AppClock.now()
        let days = max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: recent), to: Calendar.current.startOfDay(for: AppClock.now())).day ?? 0)
        if case .prompt(let minutes) = store.lowSleep.prompt {
            // The care pose and the director's low-sleep line, as the start prompt says it (LowSleepPrompt.swift).
            sleepLine = coaches.send([.sleepPrompt(minutes: minutes)], voice: false)?.text ?? ""
            coaches.endPresentation()
            return
        }
        sleepLine = nil
        // The director keeps its own shield flag across launches; tell it the store's (a shield may have run out or
        // been raised elsewhere). With the shield up the greeting is the director's shield line.
        // Words only: the home's line is read, not heard (it ended at once anyway), and must not spend the clip START
        // opens with.
        greeting = coaches.send([.shieldChanged(store.shieldStatus.isUp), .appOpened(idleDays: days, plannedRest: isRest)],
                                voice: false)?.text
        if greeting != nil { coaches.endPresentation() }
    }
    private func completeSelection() {
        guard let route = pending else { return }; pending = nil
        switch route {
        case .detail(let id): navigation.showDetail(id)
        case let .quick(mins, focus):
            begin(.quick(mins, focus))
        }
    }
}

struct RoutineSheet: View {
    let routine: Routine
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SheetPage(title: "Workout preview") {
            Text(verbatim: copy.plan(routine.name)).font(BBFont.display)
            ForEach((routine.exercises ?? []).sorted { $0.position < $1.position }) { move in
                VStack(alignment: .leading) {
                    TrainingArt.exercise(move.exerciseID).scaledToFit().frame(maxHeight: 150)
                    Text(verbatim: store.displayName(exerciseID: move.exerciseID, language: copy.spanish ? .spanish : .english)).font(BBFont.body)
                    Text("\(move.targetSets) sets × \(move.targetReps) reps").font(BBFont.digits)
                }.inkPanel()
            }
            if routine.finisherMinutes > 0 { Label("Cardio finish", systemImage: "figure.walk").font(BBFont.body); Text("\(routine.finisherMinutes) min").font(BBFont.digits) }
        }
    }
}

/// START with the Rest Shield up (the founder, 2026-11-28): say so first; going on lowers the shield.
struct ShieldStartSheet: View {
    let go: () -> Void
    let stay: () -> Void
    @Environment(\.locale) private var locale
    @State private var height: CGFloat = 0
    private var copy: TrainingCopy { .init(locale: locale) }

    var body: some View {
        LoggerPaperSheet(height: $height) {
            BBSwapTitle(copy.text("shield.start.title")).padding(.top, 6)
            Text(verbatim: copy.text("shield.start.body"))
                .font(BBFont.face(.barlow(700), 16, relativeTo: .body)).foregroundStyle(BBColor.paperCaption)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4).padding(.bottom, 14)
            VStack(spacing: 7) {
                Button(action: go) {
                    BBSwapRow(Text(verbatim: copy.text("shield.start.go")), lit: true, leading: { EmptyView() }) {
                        BBIcon(.arrow, size: 18, stroke: 3)
                    }
                }
                // TASK-031: going on lowers the shield and starts fresh: START's bell is its sound.
                .buttonStyle(BBPressStyle()).bbKeySound(.none).accessibilityIdentifier("shield.start.go")
                Button(action: stay) {
                    BBSwapRow(Text(verbatim: copy.text("shield.start.stay")), leading: { EmptyView() }) { EmptyView() }
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.back).accessibilityIdentifier("shield.start.stay")
            }
        }
    }
}
