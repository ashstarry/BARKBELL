// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import DesignSystem
import StoreKit
import SwiftData
import SwiftUI

struct ShellRoot: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    /// TASK-018: the stores open once the first-launch search for the gym in iCloud is over (at once otherwise).
    @Environment(CloudSync.self) private var cloud: CloudSync?
    @Query private var profiles: [UserProfile]
    @State private var tab: BBTab = .train
    @State private var settings = false
    @State private var loadFailed = false
    @State private var cards: CardStore?
    @State private var training: TrainingStore?
    @StateObject private var rewards = RewardNavigation()
    @State private var navigation = TrainingNavigation()
    @State private var presentedReward: RewardRoute?
    @State private var cover = false
    @State private var storeFailed = false
    @State private var coach: CoachSession
    @State private var rest: RestSession
    @AppStorage("training.starterPending") private var starterPending = false
    /// TASK-017: the one arbiter of courtesy moments, and the Settings page a hint asked for.
    @State private var courtesy = CourtesyQueue.forLaunch()
    @State private var settingsLink: SettingsDeepLink?
    @State private var backgrounded = true
    /// 2026-11-29: Apple's own rating prompt, asked a second after a good workout's result closes (`ReviewPrompt`).
    @State private var review = ReviewPrompt.forLaunch()
    @Environment(\.requestReview) private var requestReview

    init() {
        let session = CoachSession()
        _coach = State(initialValue: session)
        _rest = State(initialValue: RestSession(coach: session))
    }

    var body: some View {
        Group {
            if let cards, let training, let fixture = launchFixture(cards, training) {
                fixture
            } else if let cards, let training {
                mainSurface
                    .fullScreenCover(isPresented: $cover, onDismiss: coverClosed) {
                        overlay.environment(\.locale, locale)
                    }
                    .environment(cards).environment(training).environment(coach).environment(rest)
                    .environment(navigation).environmentObject(rewards).environment(courtesy).environment(review)
                    .overlay { courtesyHost }
                    .task(id: reviewReady) { await askForReview() }
                    .onChange(of: phase, initial: true) { _, now in courtesyPhase(now, training: training) }
                    .onChange(of: navigation.route) { _, route in
                        if route != nil {
                            activateRoute(route)
                            // TASK-025: a fresh START draws its own entrance over the home, so no system slide.
                            var entrance = Transaction()
                            entrance.disablesAnimations = WorkoutEntrance.presentsInstantly(route)
                            withTransaction(entrance) { cover = true }
                        }
                        else if navigation.finishedWorkoutID == nil && presentedReward == nil { cover = false }
                    }
                    .onChange(of: navigation.finishedWorkoutID) { _, id in
                        guard let id else { return }
                        rest.finish()
                        rewards.showResult(workoutID: id)
                        navigation.finishedWorkoutID = nil
                    }
                    .onChange(of: rewards.request) { _, request in
                        guard request != nil else { return }
                        if settings { settings = false } else { presentReward() }
                    }
                    .onChange(of: profileState, initial: true) { _, _ in
                        do { try cards.refresh(); try training.refresh() } catch { loadFailed = true }
                        configure()
                    }
                    .onChange(of: training.active?.forgottenDeadline) { _, date in rest.scheduleForgotten(date.map(AppClock.real)) }
                    .task(id: phase) {
                        guard phase == .active else { return }
                        await Task.yield()
                        recover(training)
                        // TASK-034: the one-second loop lives in `WorkoutLoop` (a view's task does not run with the
                        // screen locked): the rest clock and set talk there; this view's part runs on screen only.
                        WorkoutLoop.shared.attach(training: training, rest: rest, coach: coach) { foregroundTurn(training) }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: TrainingAppDelegate.tapped)) { _ in openNotification(training) }
                    // TASK-014: "On my way" under the coach's text.
                    .onReceive(NotificationCenter.default.publisher(for: CoachReplyCenter.openToday)) { _ in openToday(training) }
                    .onOpenURL { url in
                        if url.scheme == BuildIdentity.urlScheme, url.host == "train" { tab = .train }
                        if url.scheme == BuildIdentity.urlScheme, url.host == "workout", let id = UUID(uuidString: url.lastPathComponent),
                           training.active?.id == id { navigation.showWorkout(id) }
                    }
            } else if storeFailed {
                VStack(spacing: 16) {
                    Text("Couldn’t open your gym").font(BBFont.display)
                    BBPrimaryButton("Try again") { openStores() }
                }.padding()
            } else { CloudLookingSplash() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(BBColor.background.ignoresSafeArea())
        // TASK-023: "Keep screen on while training" follows the scene (its one owner, `ScreenAwake`).
        .onChange(of: phase, initial: true) { _, now in ScreenAwake.shared.scene(now) }
        .task { if training == nil { await cloud?.untilReady(); openStores() } }
    }

    // MARK: Courtesy moments (TASK-017)

    /// The moment on screen, over the tabs (covers and sheets stay above it).
    @ViewBuilder private var courtesyHost: some View {
        CourtesyHost(queue: courtesy, coachID: profiles.first?.coachID ?? "mack",
                     openSettings: { link in settingsLink = link; settings = true })
            .environment(\.locale, locale)
    }

    /// A launch is a cold start or a return from the background; the facts reader is set once the stores exist.
    private func courtesyPhase(_ now: ScenePhase, training: TrainingStore) {
        if courtesy.gather == nil {
            let reader = CourtesyFactsReader(
                container: context.container, training: training, config: courtesy.config, whatsNew: courtesy.whatsNew,
                version: courtesy.version,
                busy: { [self] in cover || settings || rewards.request != nil || presentedReward != nil },
                starting: { [self] in
                    navigation.route != nil || UserDefaults.standard.string(forKey: TrainingAppDelegate.pendingKey) != nil
                        || UserDefaults.standard.bool(forKey: CoachReplyCenter.openTodayKey)
                },
                catalog: cards?.catalog,
                now: CourtesyQueue.clock)
            courtesy.gather = { place, workout in await reader.gather(place, workout: workout) }
        }
        if now == .background { backgrounded = true }
        if now == .active, backgrounded { backgrounded = false; courtesy.launched() }
    }

    // MARK: Rating request (founder 2026-11-29)

    /// A request is due and the home is on screen with nothing over it (no cover, settings page, reward waiting or
    /// courtesy moment), in the foreground.
    private var reviewReady: Bool {
        review.pending && phase == .active && !cover && !settings && presentedReward == nil && rewards.request == nil
            && navigation.route == nil && courtesy.current == nil
    }

    /// About a second of quiet home, then Apple's prompt (it may show nothing). Anything appearing meanwhile cancels
    /// the wait; the request stays due for the next quiet moment.
    private func askForReview() async {
        guard reviewReady else { return }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled, reviewReady, review.take() else { return }
        requestReview()
    }

    /// DEBUG screen fixture requested with `-ui-fixture <group>.<state>` (`FixtureRouter`); nil in release.
    private func launchFixture(_ cards: CardStore, _ training: TrainingStore) -> AnyView? {
        #if DEBUG
        return FixtureRouter.view(arguments: ProcessInfo.processInfo.arguments, cards: cards, training: training,
                                  coach: coach, rest: rest, navigation: navigation, rewards: rewards, locale: locale)
        #else
        return nil
        #endif
    }

    private var profileState: String {
        guard let p = profiles.first else { return "" }
        return [p.id.uuidString,p.coachID,p.tier,p.languageCode,p.addressMode,p.weightUnit,String(p.voiceEnabled)].joined(separator: "/")
    }
    private var locale: Locale {
        let language = profiles.first?.languageCode ?? Locale.preferredLanguages.first ?? "en"
        return TrainingNumber.appLocale(for: language)
    }

    private func openStores() {
        do {
            var seed: UInt64?
            var restDuration: Int?
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-shell-testing") { seed = 4_002 }
            if ProcessInfo.processInfo.arguments.contains("-training-fast-rest") { restDuration = 2 }
            if ProcessInfo.processInfo.arguments.contains("-training-system-rest") { restDuration = 28 }
            #endif
            let (cardStore, trainer) = try PhoneWatchService.stores(container: context.container, seed: seed, restDuration: restDuration, coach: coach, rest: rest)
            cards = cardStore
            training = trainer
            cloud?.attach(cards: cardStore, training: trainer)
            LiveWorkout.shared.attach(store: trainer, rest: rest, coach: coach)
            ScreenAwake.shared.follow(trainer)
            // TASK-032: the coach heard with the screen locked, while a workout is live.
            LockedVoice.shared.follow(trainer, coach: coach)
            // 2026-11-29: the workout music follows the live workout and this coach's speaker key.
            WorkoutMusic.shared.follow(trainer, coach: coach)
            #if BARKBELL_ADMIN
            // TASK-019: the admin panel works on these stores (App/Admin/AdminCenter.swift).
            AdminCenter.shared.attach(container: context.container, cards: cardStore, training: trainer, coach: coach,
                                      rest: rest, navigation: navigation, rewards: rewards) { choice in
                tab = switch choice { case .train: .train; case .plan: .plan; case .cards: .cards; case .log: .log; case .body: .body }
            }
            AdminHooks.courtesy = AdminCourtesyHook(queue: courtesy)
            AdminHooks.voicePacks = AdminVoiceHook(voices: coach.voices)
            #endif
            storeFailed = false
        } catch { storeFailed = true }
    }

    private func configure() {
        if let profile = profiles.first {
            coach.configure(profile); rest.configure(profile)
            // TASK-014: the quick replies speak the app's language.
            CoachReplies.register(language: profile.languageCode)
        }
    }

    /// The on-screen part of the workout loop's second (`WorkoutLoop`): never with the screen locked.
    private func foregroundTurn(_ training: TrainingStore) {
        // A workout finished on the wrist shows its result here once (FIXLIST-001 item 6).
        if let id = PhoneWatchService.shared?.finishedResults.take(
            appActive: true, presenting: settings || presentedReward != nil || rewards.request != nil,
            route: navigation.route, liveWorkout: training.active?.id)
        { navigation.finish(workoutID: id) }
        if let date = training.active?.forgottenDeadline, date <= AppClock.now() { recover(training) }
    }

    private func recover(_ training: TrainingStore) {
        do {
            try training.refresh()
            if let id = try training.recoverForgotten() {
                rest.finish()
                UserDefaults.standard.removeObject(forKey: TrainingAppDelegate.pendingKey)
                navigation.finish(workoutID: id)
                return
            }
            // TASK-012: judge the day only after a forgotten workout was auto-finished.
            try training.refreshDay()
            if let session = training.active {
                if let profile = profiles.first { coach.configure(profile); rest.configure(profile) }
                if coach.workoutID != session.id.uuidString { coach.send(.workoutStarted(id: session.id.uuidString)) }
                rest.restore(workoutID: session.id, deadline: session.restDeadline.map(AppClock.real))
                rest.scheduleForgotten(session.forgottenDeadline.map(AppClock.real))
            } else { rest.finish() }
            openNotification(training)
            openToday(training)
            if starterPending, profiles.first != nil, presentedReward == nil, rewards.request == nil {
                rewards.showStarterGift()
            }
        } catch { loadFailed = true }
    }
    private func openNotification(_ training: TrainingStore) {
        guard let raw = UserDefaults.standard.string(forKey: TrainingAppDelegate.pendingKey),
              let id = UUID(uuidString: raw) else { return }
        UserDefaults.standard.removeObject(forKey: TrainingAppDelegate.pendingKey)
        if training.active?.id == id {
            navigation.showWorkout(id)
        } else {
            let query = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id && $0.endedAt != nil })
            if (try? context.fetchCount(query)) == 1 { rewards.showResult(workoutID: id) }
        }
    }
    /// "On my way" (TASK-014): the app opens on today's workout, ready to begin — the live one if there is one, else
    /// the Train tab with today's workout and its Start key on top.
    // DECISION: "ready to begin" does not start the clock: a workout is started by the athlete's own Start tap (the
    // low-sleep check runs there too). A live workout is simply opened.
    private func openToday(_ training: TrainingStore) {
        guard UserDefaults.standard.bool(forKey: CoachReplyCenter.openTodayKey) else { return }
        UserDefaults.standard.removeObject(forKey: CoachReplyCenter.openTodayKey)
        guard profiles.first != nil else { return }
        settings = false
        tab = .train
        let active = training.active
        let cardio = active.map { $0.entries.isEmpty || ($0.cardioStartedAt != nil && !$0.cardioDone) } ?? false
        switch CoachReplyCenter.todayRoute(active: active?.id, cardio: cardio) {
        case .resume(let id): navigation.showWorkout(id)
        case .cardio(let id): navigation.showCardio(id)
        case .train: break
        }
    }
    private func activateRoute(_ route: TrainingRoute?) {
        switch route {
        case .workout(let id), .cardio(let id):
            review.drop()
            configure()
            if coach.workoutID != id.uuidString { coach.send(.workoutStarted(id: id.uuidString)) }
            if let session = training?.active, session.id == id { rest.restore(workoutID: id, deadline: session.restDeadline.map(AppClock.real)) }
        default: break
        }
    }
    private func presentReward() {
        guard !settings, let next = rewards.takeRequest() else { return }
        presentedReward = next
        navigation.route = nil
        cover = true
    }
    private func coverClosed() {
        if case .workout(let id) = presentedReward {
            courtesy.resultClosed(workout: id)
            review.resultClosed(workout: id, container: context.container, shieldDay: training?.shieldStatus.isUp ?? false)
        }
        if presentedReward == .starter { starterPending = false; tab = .train }
        presentedReward = nil
        navigation.route = nil
        if rewards.request != nil { presentReward() }
    }
    @ViewBuilder private var overlay: some View {
        if let route = presentedReward {
            RewardFlowView(route: route) {
                tab = route == .starter ? .train : .cards
                if route == .starter { starterPending = false }
                cover = false
            }
        } else if let route = navigation.route {
            switch route {
            case .setup: OnboardingScreen(resuming: true) { navigation.close() }
            case .workout(let id): WorkoutLoggerView(workoutID: id)
            case .cardio(let id): CardioWorkbenchView(workoutID: id)
            case .detail(let id): TrainingExerciseDetail(exerciseID: id)
            }
        }
    }
    private var mainSurface: some View {
        Group {
            if let profile = profiles.first {
                VStack(spacing: 0) {
                    switch tab {
                    case .train: TrainScreen(profile: profile, tab: $tab, settings: { settings = true })
                    case .plan: PlanScreen(profile: profile)
                    case .cards: CardsScreen()
                    case .log: LogScreen()
                    case .body: BodyScreen(profile: profile)
                    }
                    BBTabBar(selection: $tab)
                }
                // COACH & SETTINGS is a full page in the mockup (`b5_body_settings.html`), closed by `settings.close`.
                .fullScreenCover(isPresented: $settings, onDismiss: { settingsLink = nil; presentReward() }) {
                    SettingsScreen(profile: profile, open: settingsLink) { settings = false; tab = .train }
                }
            } else {
                #if DEBUG
                OnboardingScreen(openSample: openSample) { rewards.showStarterGift() }
                #else
                OnboardingScreen { rewards.showStarterGift() }
                #endif
            }
        }
        .environment(\.locale, locale).background(BBColor.background.ignoresSafeArea()).foregroundStyle(BBColor.text)
        .alert("Couldn’t open your gym", isPresented: $loadFailed) { Button("Try again") { openStores() } }
    }
    #if DEBUG
    private func openSample() {
        do {
            starterPending = false
            let seeded = try DemoSeed.populate(in: context.container, endingAt: AppClock.now())
            if !seeded, try context.fetchCount(FetchDescriptor<UserProfile>()) == 0 {
                context.insert(UserProfile()); try context.save()
            }
            try training?.refresh()
            try cards?.refresh()
        } catch { context.rollback(); loadFailed = true }
    }
    #endif
}

/// Shared scroll margins leave room for the raised center tab.
struct Page<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content }
                .frame(maxWidth: 650, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 38)
                .frame(maxWidth: .infinity)
        }
    }
}

struct SectionTitle: View {
    var title: LocalizedStringKey
    var size: CGFloat
    init(_ title: LocalizedStringKey, size: CGFloat = 34) {
        self.title = title
        self.size = size
    }
    var body: some View {
        Text(title).font(BBFont.font(.display, size: size, relativeTo: .title))
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    func inkPanel(_ fill: Color = BBColor.card, border: Color = BBColor.line) -> some View {
        padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(border, lineWidth: 1.5) }
    }
}
