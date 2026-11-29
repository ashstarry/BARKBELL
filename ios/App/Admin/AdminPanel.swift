// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import BarkbellData
import CardEngine
import CoachDirector
import DesignSystem
import SwiftData
import ActivityKit
import SwiftUI

/// TASK-019: the admin panel. A plain searchable list in the app's dark style, English only; every action reports
/// what it did in one line at the top. Rows marked CHEAT reach states that playing cannot (clock, grants, forcing).
struct AdminPanel: View {
    @State private var center = AdminCenter.shared
    @State private var search = ""
    @State private var date = AppClock.now()
    @State private var days = 3
    @State private var cardNumber = 2
    @State private var stars = 1
    @State private var coachID = "mack"
    @State private var tier = "drill"
    @State private var confirm: Confirm?
    @State private var screen: Presented?

    private enum Confirm: String, Identifiable { case demo, wipe, reset; var id: String { rawValue } }
    enum Presented: Identifiable {
        case fixture(String, spanish: Bool)
        case cloud(String)
        var id: String {
            switch self {
            case .fixture(let name, let es): name + (es ? ".es" : "")
            case .cloud(let kind): "cloud." + kind
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let line = center.message {
                    Text(verbatim: line).font(.footnote.monospaced()).foregroundStyle(BBColor.lime)
                        .accessibilityIdentifier("admin.message")
                }
                clock
                workout
                history
                cardsSection
                coachSection
                health
                outside
                cloud
                screens
                info
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(BBColor.background)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search actions")
            .navigationTitle("Admin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { center.open = false }.accessibilityIdentifier("admin.close")
                }
            }
        }
        .tint(BBColor.lime)
        .accessibilityIdentifier("admin.panel")
        .confirmationDialog("Replace or delete the data in this admin app?", isPresented: Binding(
            get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { what in
            Button(what == .demo ? "Load the demo gym" : what == .wipe ? "Delete everything" : "Reset the collection",
                   role: .destructive) { perform(what) }
            Button("Cancel", role: .cancel) {}
        }
        .fullScreenCover(item: $screen) { presented in
            switch presented {
            case .fixture(let name, let spanish): AdminFixtureScreen(name: name, spanish: spanish)
            case .cloud(let kind): AdminCloudScene(kind: kind)
            }
        }
    }

    // MARK: rows

    private func matches(_ words: String...) -> Bool {
        search.isEmpty || words.contains { $0.localizedCaseInsensitiveContains(search) }
    }

    @ViewBuilder private func action(_ title: String, id: String, cheat: Bool = false,
                                     run: @escaping () -> Void) -> some View {
        if matches(title) { AdminActionRow(title: title, id: id, cheat: cheat, run: run) }
    }

    private func show(_ fixture: String, spanish: Bool = false) { screen = .fixture(fixture, spanish: spanish) }
    private var profile: UserProfile? { try? center.actions?.profile() }

    // MARK: 1 Clock

    @ViewBuilder private var clock: some View {
        Section {
            if matches("clock", "time", "date") {
                LabeledContent("App clock") {
                    Text(verbatim: AdminActions.describe(center.offset)).accessibilityIdentifier("admin.clock.state")
                }
            }
            action("+1 hour", id: "clock.hour", cheat: true) { center.run("Clock") { $0.jump(by: 3600) } }
            action("+1 day", id: "clock.day", cheat: true) { center.run("Clock") { $0.jump(by: 86_400) } }
            action("+1 week", id: "clock.week", cheat: true) { center.run("Clock") { $0.jump(by: 7 * 86_400) } }
            if matches("set date and time", "clock") {
                DatePicker("Set to", selection: $date)
                action("Set the clock to this date and time", id: "clock.set", cheat: true) {
                    let target = date
                    center.run("Clock") { $0.set(to: target) }
                }
            }
            action("Back to real time", id: "clock.real") { center.run("Clock") { $0.realTime() } }
        } header: { Text("1 Clock") } footer: {
            Text("Everything that reads the calendar follows; rest timers keep real time. A jump runs what a new day runs.")
        }
    }

    // MARK: 2 Workout

    @ViewBuilder private var workout: some View {
        Section("2 Workout") {
            action("Start today's workout", id: "workout.start") {
                center.run("Start") { actions in
                    let id = try actions.startToday()
                    center.closeAndShow { center.navigation?.showWorkout(id) }
                    return "Workout started."
                }
            }
            action("Log the next set as prescribed", id: "workout.logSet") { center.run("Log") { try $0.logNextSet() } }
            action("Log the whole exercise", id: "workout.logExercise") { center.run("Log") { try $0.logExercise() } }
            ForEach(AdminActions.Finish.allCases, id: \.self) { how in
                action(finishTitle(how), id: "workout.finish." + how.rawValue) {
                    center.run("Finish") { actions in
                        let (id, line) = try actions.finish(how)
                        center.closeAndShow { center.navigation?.finish(workoutID: id) }
                        return line
                    }
                }
            }
            action("Rest timer ends in 5 s", id: "workout.rest5") { center.run("Rest") { try $0.restEndsSoon() } }
            action("Put the rest into over-run", id: "workout.overrun") { center.run("Rest") { try $0.restOverrun() } }
            ForEach(["running", "over", "es-running", "es-over", "long"], id: \.self) { state in
                action("Rest Live Activity: \(state)", id: "workout.activity." + state) { show("rest." + state) }
            }
            hook("Lock-screen workout", AdminHooks.lockScreenWorkout, id: "workout.lockscreen")
            if matches("screen kept on", "keep awake", "idle timer") { AdminScreenAwakeRow(owner: ScreenAwake.shared) }
        }
    }

    private func finishTitle(_ how: AdminActions.Finish) -> String {
        switch how {
        case .complete: "Finish: complete"
        case .record: "Finish: with a personal record"
        case .abandoned: "Finish: abandon (under 60 % loses the pack)"
        case .unwell: "Finish: unwell"
        }
    }

    @ViewBuilder private func hook(_ title: String, _ feature: (any AdminFeatureHook)?, id: String) -> some View {
        if let feature {
            ForEach(feature.states, id: \.self) { state in
                action("\(title): \(state)", id: id + "." + state) { center.say(feature.show(state)) }
            }
            action("\(title): back to real state", id: id + ".reset") { center.say(feature.reset()) }
        } else if matches(title) {
            LabeledContent(title) { Text("not in this build").foregroundStyle(.secondary) }
        }
    }

    // MARK: 3 History

    @ViewBuilder private var history: some View {
        Section("3 History") {
            action("Load the four-week demo gym", id: "history.demo") { confirm = .demo }
            if matches("add days of training", "history") {
                Stepper("Days of training: \(days)", value: $days, in: 1...14)
                action("Add \(days) days of training before today", id: "history.addDays", cheat: true) {
                    let n = days
                    center.run("History") { try $0.addTrainingDays(n) }
                }
            }
            action("Add a missed day (clock +1 day)", id: "history.missed", cheat: true) { center.run("History") { $0.missDay() } }
            action("Add a made-up day (yesterday)", id: "history.madeUp", cheat: true) { center.run("History") { try $0.madeUpDay() } }
            action("Import the sample CSV", id: "history.import") { center.run("Import") { try $0.importSample() } }
            action("Wipe everything", id: "history.wipe") { confirm = .wipe }
        }
    }

    private func perform(_ what: Confirm) {
        switch what {
        case .demo: center.run("Demo") { try $0.loadDemoGym() }
        case .wipe: center.runAsync("Wipe") { try await $0.wipe() }
        case .reset: center.run("Reset") { try $0.resetCollection() }
        }
    }

    // MARK: 4 Cards

    @ViewBuilder private var cardsSection: some View {
        Section("4 Cards") {
            ForEach(PackType.allCases, id: \.self) { type in
                action("Give a \(type.rawValue) pack", id: "cards.pack." + type.rawValue, cheat: true) {
                    center.run("Pack") { try $0.grantPack(type) }
                }
            }
            action("Open the waiting packs", id: "cards.open") {
                center.closeAndShow { center.rewards?.showWaitingPacks() }
            }
            if matches("give a card", "star", "cards") {
                Picker("Card", selection: $cardNumber) {
                    ForEach(1...60, id: \.self) { n in Text(verbatim: cardLabel(n)).tag(n) }
                }
                Picker("Stars", selection: $stars) {
                    Text("★").tag(1); Text("★★").tag(2); Text("★★★").tag(3)
                }.pickerStyle(.segmented)
                action("Give this card at \(String(repeating: "★", count: stars))", id: "cards.give", cheat: true) {
                    let n = cardNumber, s = stars
                    center.run("Card") { try $0.giveCard(n, stars: s) }
                }
                action("Give the copies for its next star (as a pack)", id: "cards.starUp", cheat: true) {
                    let n = cardNumber
                    center.run("Star-up") { try $0.grantStarUp(n) }
                }
            }
            ForEach(WeeklyTier.allCases.dropFirst(), id: \.self) { tier in
                action("Weekly points: reach \(String(describing: tier).capitalized)", id: "cards.rank.\(tier.rawValue)",
                       cheat: true) { center.run("Rank") { try $0.reachRank(tier) } }
            }
            action("Pay this month's reward", id: "cards.month", cheat: true) { center.run("Month") { try $0.payMonthReward() } }
            // TASK-036: two workouts a day pay packs; this lets a third (and more) pay again today.
            action("Reset today's pack quota", id: "cards.quota", cheat: true) { center.run("Quota") { try $0.resetPackQuota() } }
            action("Reset the collection", id: "cards.reset", cheat: true) { confirm = .reset }
        }
    }

    private func cardLabel(_ n: Int) -> String {
        let id = String(format: "%03d", n)
        return "#\(id) " + (center.cards?.catalog[id]?.name.en ?? "")
    }

    // MARK: 5 Coach

    @ViewBuilder private var coachSection: some View {
        Section("5 Coach") {
            if matches("coach", "tier") {
                Picker("Coach", selection: $coachID) {
                    ForEach(["mack", "roxie", "rocco", "vera"], id: \.self) { Text(verbatim: $0.capitalized).tag($0) }
                }
                Picker("Tier", selection: $tier) {
                    ForEach(["chill", "drill", "savage"], id: \.self) { Text(verbatim: $0).tag($0) }
                }.pickerStyle(.segmented)
                action("Switch coach and tier now", id: "coach.switch") {
                    let c = coachID, t = tier
                    center.run("Coach") { try $0.setCoach(c, tier: t, coach: center.coach) }
                }
            }
            if matches("scenario", "moment", "line", "coach") {
                NavigationLink("Play a scenario's moment") { AdminCoachMoments(coachID: coachID, tier: tier) }
                    .accessibilityIdentifier("admin.coach.scenarios")
            }
            action("Care: low sleep", id: "coach.care.sleep") { show("sleep.prompt") }
            action("Care: shield up", id: "coach.care.shield") { show("home.shielded") }
            action("Care: shield offer", id: "coach.care.offer") { show("result.shield") }
            hook("Voice packs", AdminHooks.voicePacks, id: "coach.voice")
            // Device report 2026-11-28: what keeps the coach's lines or voice away right now.
            if matches("quiet", "silent", "voice", "coach", "why") {
                NavigationLink("Why the coach is quiet") { AdminFactList(title: "Why the coach is quiet") {
                    center.coach?.quietReport() ?? ["No coach yet."]
                } }
                .accessibilityIdentifier("admin.coach.quiet")
            }
            // TASK-032: the coach heard with the screen locked: the mechanism now, the five-minute test and its log.
            AdminLockedVoiceRows(coachID: coachID, search: search)
            // TASK-033: rest chatter and set talk: each rule's verdict now, the timing rules, every line to hear.
            if matches("chatter", "talk", "set talk", "hype", "cue", "coach"), let coach = center.coach {
                NavigationLink("Coach talk: rest chatter and set talk") { AdminChatterPage(coach: coach) }
                    .accessibilityIdentifier("admin.coach.talk")
            }
            // TASK-036: the rest tips: which were shown and when, and a reset so they show again.
            if matches("tip", "tips", "rest tips", "coach") {
                NavigationLink("Rest tips shown") { AdminFactList(title: "Rest tips shown") { RestTipLedger.standard.report() } }
                    .accessibilityIdentifier("admin.coach.tips")
            }
            action("Reset rest tips", id: "coach.tips.reset") {
                RestTipLedger.standard.reset()
                center.message = "Rest tips reset: every tip may show again (one per workout)."
            }
            // TASK-021: play every sound effect, see which files are missing and whether effects may play now.
            if matches("sound", "effects", "sfx", "audio") {
                NavigationLink("Sound effects") { AdminSoundList() }
                    .accessibilityIdentifier("admin.coach.sounds")
            }
        }
    }

    // MARK: 6 Health and sleep

    @ViewBuilder private var health: some View {
        Section("6 Health and sleep") {
            action("Last night: short (280 min)", id: "health.short", cheat: true) { center.run("Sleep") { try $0.forceSleep(.low(280)) } }
            action("Last night: fine (450 min)", id: "health.fine", cheat: true) { center.run("Sleep") { try $0.forceSleep(.ok(450)) } }
            action("Last night: no data", id: "health.none", cheat: true) { center.run("Sleep") { try $0.forceSleep(.noData) } }
            action("Body weight: 14 days of entries", id: "health.weight") { center.run("Weight") { try $0.bodyWeightSeries() } }
        }
    }

    // MARK: 7 Outside the app

    @ViewBuilder private var outside: some View {
        Section("7 Outside the app") {
            // Device report 2026-11-28: which process ran each lock-screen key, and how it ended.
            if matches("lock", "keys", "live activity", "intent") {
                // Device report 2026-11-28 (the lock-screen panel did not appear at all): what the app last did about it.
                Text(verbatim: "Lock-screen panel: allowed by iOS " + (ActivityAuthorizationInfo().areActivitiesEnabled ? "yes" : "NO")
                     + " · showing now \(Activity<BarkbellWorkoutAttributes>.activities.count)"
                     + " · last: " + ((LiveWorkout.shared.sink as? ActivityKitSink)?.lastShow ?? "not the system sink"))
                    .font(.footnote.monospaced()).accessibilityIdentifier("admin.outside.lockPanel")
                // Device report 2026-11-28 (iOS killed the widget extension for memory): the panel's last states and the
                // extension's own memory the last time it drew the card (the phone's limit is about 30 MB).
                Text(verbatim: WidgetHealthTrace.summary)
                    .font(.footnote.monospaced()).accessibilityIdentifier("admin.outside.widgetHealth")
                Text(verbatim: "Last lock-screen key: " + (LockKeyTrace.lines.last ?? "none since install"))
                    .font(.footnote.monospaced()).accessibilityIdentifier("admin.outside.lastLockKey")
                NavigationLink("Lock-screen keys received") { AdminFactList(title: "Lock-screen keys received") {
                    let lines = LockKeyTrace.lines.reversed().map { $0 }
                    return lines.isEmpty ? ["No lock-screen key has reached the app or its widget since install."] : lines
                } }
                .accessibilityIdentifier("admin.outside.lockKeys")
            }
            ForEach(ReminderLevel.allCases, id: \.self) { level in
                action("Reminder in 5 s: \(level == .last ? "last call" : level.rawValue)", id: "outside.nudge." + level.rawValue) {
                    let p = profile
                    Task { @MainActor in center.say(await AdminSystem.reminder(level, profile: p)) }
                }
            }
            action("Forgotten-workout notice in 5 s", id: "outside.forgotten") { center.say(AdminSystem.forgotten(rest: center.rest)) }
            action("Rest-over alert in 5 s", id: "outside.restOver") {
                center.say(AdminSystem.restOver(rest: center.rest, workoutID: center.training?.active?.id))
            }
            ForEach(WidgetFixtures.Kind.allCases, id: \.self) { kind in
                action("Widget: \(kind.rawValue)", id: "outside.widget." + kind.rawValue, cheat: true) {
                    center.say(AdminSystem.widget(kind.rawValue, profile: profile))
                }
            }
            action("App icons: unlock all", id: "outside.icons.all", cheat: true) {
                AdminOverrides.iconUnlock = true; center.say("All app icons unlocked (Settings → App icon).")
            }
            action("App icons: lock all", id: "outside.icons.none", cheat: true) {
                AdminOverrides.iconUnlock = false; center.say("Earned app icons locked.")
            }
            action("App icons: follow the real rules", id: "outside.icons.real") {
                AdminOverrides.iconUnlock = nil; center.say("App icons follow the real unlock rules.")
            }
            hook("Courtesy", AdminHooks.courtesy, id: "outside.courtesy")
            ForEach(["none", "available", "installed", "connected", "following"], id: \.self) { name in
                action("Apple Watch: \(name)", id: "outside.watch." + name, cheat: true) {
                    center.say(AdminSystem.presence(WatchPresence.State(rawValue: name) ?? .none))
                }
            }
        }
    }

    // MARK: 8 iCloud

    @ViewBuilder private var cloud: some View {
        Section {
            action("Arrival: welcome back", id: "cloud.welcome") { screen = .cloud("welcome") }
            action("Arrival: late (the gym comes after onboarding started)", id: "cloud.late") { screen = .cloud("late") }
            action("Arrival: none (no gym in iCloud)", id: "cloud.none") { screen = .cloud("none") }
        } header: { Text("8 iCloud") } footer: {
            Text("A new phone's first launch, on a separate in-memory gym; your data is not touched.")
        }
    }

    // MARK: 9 Every screen, 10 Info

    @ViewBuilder private var screens: some View {
        if matches("every screen", "fixture", "screens") {
            Section("9 Every screen") {
                NavigationLink("Browse all \(FixtureRouter.names().count) screens") {
                    AdminFixtureBrowser { name, spanish in screen = .fixture(name, spanish: spanish) }
                }
                .accessibilityIdentifier("admin.screens")
            }
        }
    }

    @ViewBuilder private var info: some View {
        if matches("info", "version", "log", "build") {
            Section("10 Info") {
                NavigationLink("Version, build, store, log") { AdminInfoView() }
                    .accessibilityIdentifier("admin.info")
            }
        }
    }
}

/// One panel row. Pressing it ends a search, so the action's line at the top of the list is in view.
private struct AdminActionRow: View {
    let title: String
    let id: String
    let cheat: Bool
    let run: () -> Void
    @Environment(\.dismissSearch) private var dismissSearch

    var body: some View {
        Button {
            run()
            dismissSearch()
        } label: {
            HStack {
                Text(verbatim: title).foregroundStyle(BBColor.text)
                Spacer()
                if cheat {
                    Text(verbatim: "CHEAT").font(.caption2.weight(.heavy)).foregroundStyle(.black)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color(red: 1, green: 0.42, blue: 0.2), in: Capsule())
                }
            }
        }
        .accessibilityIdentifier("admin." + id)
    }
}

/// One row of the screen browser (ends a search, like the panel's rows).
private struct AdminScreenRow: View {
    let name: String
    let open: () -> Void
    @Environment(\.dismissSearch) private var dismissSearch
    var body: some View {
        Button(name) { open(); dismissSearch() }
            .foregroundStyle(BBColor.text)
            .accessibilityIdentifier("admin.screen." + name)
    }
}

/// One fixture full screen, with a close key on top.
struct AdminFixtureScreen: View {
    let name: String
    let spanish: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var center = AdminCenter.shared
    @State private var sandbox = try? BarkbellStore.makeContainer(inMemory: true)

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let cards = center.cards, let training = center.training, let coach = center.coach, let rest = center.rest,
               let navigation = center.navigation, let rewards = center.rewards, let sandbox,
               let view = FixtureRouter.view(arguments: [FixtureRouter.flag, name], cards: cards, training: training,
                                             coach: coach, rest: rest, navigation: navigation, rewards: rewards,
                                             locale: Locale(identifier: spanish ? "es" : "en-US")) {
                // Fixtures that seed a sample gym write into this in-memory store, never into the app's.
                view.modelContainer(sandbox)
            } else {
                Text(verbatim: "No screen \(name)").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .black)).foregroundStyle(.black)
                    .frame(width: 34, height: 34).background(Color(red: 1, green: 0.42, blue: 0.2), in: Circle())
            }
            .padding(.trailing, 10).padding(.top, 52)
            .accessibilityLabel("Close screen")
            .accessibilityIdentifier("admin.fixture.close")
        }
        .background(BBColor.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}

/// TASK-023: the idle-timer flag as its one owner holds it, and the three things it follows.
struct AdminScreenAwakeRow: View {
    let owner: ScreenAwake

    var body: some View {
        LabeledContent("Screen kept on now") {
            Text(verbatim: owner.holding ? "yes" : "no · " + reason).foregroundStyle(owner.holding ? BBColor.lime : .secondary)
                .font(.footnote).multilineTextAlignment(.trailing)
        }
        .accessibilityIdentifier("admin.workout.keepAwake")
    }

    private var reason: String {
        var why: [String] = []
        if !owner.switchOn { why.append("switch off") }
        if !owner.workoutLive { why.append("no live workout") }
        if owner.phase != .active { why.append("app not active") }
        return why.isEmpty ? "deciding" : why.joined(separator: ", ")
    }
}

/// The list of every fixture state, grouped, searchable, in English or Spanish.
struct AdminFixtureBrowser: View {
    let open: (String, Bool) -> Void
    @State private var search = ""
    @State private var spanish = false
    private let names = FixtureRouter.names()

    var body: some View {
        let shown = names.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
        let groups = Dictionary(grouping: shown) { String($0.split(separator: ".").first ?? "") }
        List {
            Toggle("Spanish", isOn: $spanish).accessibilityIdentifier("admin.screens.spanish")
            ForEach(groups.keys.sorted(), id: \.self) { group in
                Section(group) {
                    ForEach(groups[group] ?? [], id: \.self) { name in
                        AdminScreenRow(name: name) { open(name, spanish) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(BBColor.background)
        .searchable(text: $search, prompt: "Search screens")
        .navigationTitle("\(shown.count) screens")
    }
}

/// Info: the build, the device, the store and the log; the share key exports them as text.
struct AdminInfoView: View {
    @State private var log: [String] = []
    private var container: ModelContainer? { AdminCenter.shared.container }

    var body: some View {
        List {
            Section("Build") {
                ForEach(AdminInfo.lines(container: container), id: \.0) { row in
                    LabeledContent(row.0) { Text(verbatim: row.1).font(.footnote.monospaced()).multilineTextAlignment(.trailing) }
                }
            }
            Section("Log (last \(log.count) lines)") {
                ForEach(Array(log.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line).font(.caption2.monospaced())
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(BBColor.background)
        .navigationTitle("Info")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: AdminInfo.report(container: container)) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityIdentifier("admin.info.share")
            }
        }
        .task { log = AdminLog.recent() }
        .accessibilityIdentifier("admin.info.list")
    }
}
/// A read-only list of facts, read again each time it appears and on Refresh.
struct AdminFactList: View {
    let title: String
    let facts: () -> [String]
    @State private var shown: [String] = []

    var body: some View {
        List(Array(shown.enumerated()), id: \.offset) { _, line in
            Text(verbatim: line).font(.footnote.monospaced())
        }
        .navigationTitle(title)
        .toolbar { Button("Refresh") { shown = facts() } }
        .onAppear { shown = facts() }
    }
}
#endif
