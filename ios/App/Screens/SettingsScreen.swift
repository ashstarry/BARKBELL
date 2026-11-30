// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import DesignSystem
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// COACH & SETTINGS, opened from the coach's face on the home screen. Layout in `SettingsSurface`, the detail pages
/// in `SettingsPanels`; this view binds them to the profile, the stores and the system services.
struct SettingsScreen: View {
    var profile: UserProfile
    /// A page to open at once (a courtesy hint led here: Apple Health or Apple Watch).
    var open: SettingsDeepLink? = nil
    var returnHome: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(CoachSession.self) private var coachSession
    @Environment(RestSession.self) private var rest
    @Environment(CardStore.self) private var cards
    @EnvironmentObject private var rewards: RewardNavigation
    @Environment(TrainingStore.self) private var training
    @Environment(WorkoutSystemServices.self) private var systemServices: WorkoutSystemServices?
    @Environment(TrainingNavigation.self) private var navigation
    @Environment(CourtesyQueue.self) private var courtesyQueue: CourtesyQueue?
    @AppStorage(CoachTalk.key) private var talk = CoachTalk.current.rawValue
    @AppStorage(CoachAudio.lowerOthersKey) private var lowerOthers = true
    @AppStorage(SoundEffects.enabledKey) private var effectsOn = true
    @AppStorage(HeadphonesOnly.key) private var headphonesOnly = false
    @AppStorage(MusicRule.settingKey) private var musicOn = true
    @AppStorage(ScreenAwake.key) private var keepAwake = false
    @State private var permission: RemindersPanel.Permission?
    @State private var remindersOn = true
    @State private var reminderTime = ReminderTime(minute: 1050, learned: false)
    @State private var healthStatus: HealthAccess.Status = .notAsked
    @State private var healthWrite = false
    @State private var facts = AppIconFacts()
    @State private var currentIcon: AppIconChoice? = .main
    @State private var audition: SettingsModel.Audition?
    @State private var auditionTimer: Task<Void, Never>?
    @State private var panel: Panel?
    @State private var dataPath: [DataRoute] = []
    @State private var aboutPath: [AboutRoute] = []
    @State private var failure = false
    @State private var iconFailure = false
    @State private var wiping = false
    @State private var importing = false
    @State private var mail: SupportMail?
    @State private var opened = false
    @State private var iconsNew = false
    private let courtesy = CourtesyConfig.bundled
    #if DEBUG
    @State private var debugMessage: String?
    @State private var sleepDetails: String?
    @State private var action: DebugAction?
    #endif

    private enum Panel: String, Identifiable {
        case coaches, sound, training, reminders, data, about, watch, icons
        #if DEBUG
        case debug, gallery
        #endif
        var id: Self { self }
    }
    private enum DataRoute: Hashable { case health, delete }
    private enum AboutRoute: Hashable { case credits, terms }
    #if DEBUG
    private enum DebugAction { case load, reset }
    #endif
    private var copy: TrainingCopy { .init(locale: locale) }

    var body: some View {
        SettingsSurface(model: model, actions: actions)
            #if BARKBELL_ADMIN
            // TASK-019: the admin panel's row at the top of Settings (App/Admin/AdminSettingsRow.swift).
            .safeAreaInset(edge: .top, spacing: 0) { AdminSettingsRow() }
            #endif
            .background(BBColor.background.ignoresSafeArea())
            .task { await readSystem() }
            .task {
                // A hint led here: open its page once.
                guard !opened, let open else { return }
                opened = true
                switch open {
                case .health: dataPath = [.health]; panel = .data
                case .watch: panel = .watch
                }
            }
            .sheet(item: $panel, onDismiss: { Task { await readSystem() } }) { current in sheet(current) }
            .alert(Text(verbatim: copy.text("Couldn’t save changes")), isPresented: $failure) {
                Button {} label: { Text(verbatim: copy.text("Close")) }
            }
            .alert(Text(verbatim: copy.text("settings.icon.failed")), isPresented: $iconFailure) {
                Button {} label: { Text(verbatim: copy.text("Close")) }
            }
    }

    private var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return build.map { "\(short) (\($0))" } ?? short
    }

    private var model: SettingsModel {
        SettingsModel(
            coachID: artName(for: profile).lowercased(), tier: profile.tier, voiceOn: profile.voiceEnabled,
            rest: WorkoutCopy.clock(TimeInterval(profile.restSeconds)), unit: profile.weightUnit,
            reminders: reminderStatus, data: copy.text("settings.data.where.value"),
            icons: AppIconChoice.allCases.map { .init(choice: $0, unlocked: $0.unlocked(by: facts)) }, icon: currentIcon,
            spanish: profile.languageCode.hasPrefix("es"),
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0",
            audition: audition,
            iconsNew: iconsNew,
            watch: AppleWatchPanel.rowStatus(WatchPresence.current.state, copy: copy))
    }

    /// The Reminders tile: when the nudge comes, or why it does not.
    private var reminderStatus: String {
        if permission == .denied { return copy.text("settings.reminders.tile.blocked") }
        if !remindersOn { return copy.text("settings.reminders.tile.off") }
        return RemindersPanel.clock(reminderTime.minute, locale: locale)
    }

    private var actions: SettingsActions {
        var result = SettingsActions(
            close: { dismiss() },
            changeCoach: { panel = .coaches },
            tier: { tier in
                change { profile.tier = tier }
                playAudition()
            },
            sound: { panel = .sound },
            training: { panel = .training },
            reminders: { panel = .reminders },
            you: {
                // "You" is the setup's body, weight and experience steps: close this page, then reopen them.
                dismiss()
                Task { try? await Task.sleep(for: .milliseconds(450)); navigation.showSetup() }
            },
            data: { panel = .data },
            about: { panel = .about },
            icon: { choice in
                Task { @MainActor in
                    do { try await AppIconSwitcher.set(choice) } catch { iconFailure = true }
                    currentIcon = AppIconSwitcher.current
                }
            },
            icons: { panel = .icons },
            language: { spanish in change { profile.languageCode = spanish ? "es" : "en-US" } },
            dismissAudition: { withAnimation(.snappy) { audition = nil } },
            watch: { panel = .watch })
        #if DEBUG
        result.debug = { panel = .debug }
        #endif
        return result
    }

    /// Reads what the page shows from the system and the stores (on appear and whenever a detail page closes).
    private func readSystem() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        permission = switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
        remindersOn = systemServices?.notificationsEnabled ?? true
        if let time = systemServices?.reminderTime() { reminderTime = time }
        healthWrite = systemServices?.healthWriteEnabled ?? false
        healthStatus = await HealthAccess.status()
        facts = AppIconFacts.read(context, catalog: cards.catalog)
        currentIcon = AppIconSwitcher.current
        iconsNew = AppIconSeen().hasNew(AppIconChoice.allCases.filter { $0.unlocked(by: facts) })
    }

    /// The tier's audition line, played and shown the way the onboarding coach picker does it.
    private func playAudition() {
        guard let text = coachSession.audition(coachID: profile.coachID, tier: profile.tier, language: profile.languageCode) else { return }
        withAnimation(.snappy) { audition = .init(coachID: artName(for: profile).lowercased(), text: text) }
        auditionTimer?.cancel()
        auditionTimer = Task { @MainActor in
            try? await Task.sleep(for: .seconds(9))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { audition = nil }
        }
    }

    // MARK: detail sheets

    @ViewBuilder private func sheet(_ current: Panel) -> some View {
        switch current {
        case .coaches: coachPicker
        case .sound:
            SoundPanel(
                voiceOn: Binding(get: { profile.voiceEnabled }, set: { enabled in
                    change { profile.voiceEnabled = enabled }
                    coachSession.configure(profile)
                }),
                volume: Binding(get: { coachSession.volume }, set: { coachSession.setVolume($0, profile: profile) }),
                // TASK-033: "Coach talk"; the coach reads it in `LocalCoachState.settings(for:)`, at once.
                talk: Binding(get: { CoachSettings.Talk(rawValue: talk) ?? .normal }, set: {
                    talk = $0.rawValue
                    coachSession.configure(profile)
                }),
                lowerOthers: $lowerOthers,
                effects: $effectsOn,
                headphonesOnly: $headphonesOnly,
                music: $musicOn,
                voices: VoiceRow.rows(coachSession.voices, currentCoach: profile.coachID, language: profile.languageCode),
                removeVoice: { coach in coachSession.voices.remove(VoicePackID(coach: coach, language: profile.languageCode)) })
        case .training:
            TrainingPanel(
                unit: Binding(get: { profile.weightUnit }, set: { unit in change { profile.setUnits(unit) } }),
                restSeconds: Binding(get: { profile.restSeconds }, set: { value in change { profile.restSeconds = value } }),
                barKg: Binding(get: { profile.barKg }, set: { value in change { profile.barKg = value } }),
                // TASK-017 G2: pounds read and write the store's pound set (programme journal), kilograms the profile.
                plates: Binding(get: {
                    profile.weightUnit == "lb" ? ((try? training.poundPlateSizes()) ?? TrainingStore.defaultPoundPlates) : profile.plateSizesKg
                }, set: { value in
                    if profile.weightUnit == "lb" { try? training.setPoundPlateSizes(value) } else { change { profile.plateSizesKg = value } }
                }),
                moveMissed: Binding(get: { profile.rescheduleMissed }, set: { value in try? training.setRescheduleMissed(value) }),
                keepAwake: $keepAwake,
                days: profile.pactSignedAt == nil ? nil : profile.trainingDays,
                setDays: { try training.setTrainingDays($0) },
                newPlan: {
                    // The existing setup flow, as "You" opens it: close this page first.
                    panel = nil
                    dismiss()
                    Task { try? await Task.sleep(for: .milliseconds(450)); navigation.showSetup() }
                })
        case .reminders:
            RemindersPanel(
                permission: permission ?? .allowed,
                enabled: Binding(get: { remindersOn }, set: { value in
                    remindersOn = value
                    systemServices?.notificationsEnabled = value
                }),
                timeLine: RemindersPanel.line(reminderTime, copy: copy, locale: locale),
                openSettings: {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                },
                askPermission: {
                    Task { @MainActor in
                        await RestNotifications.requestPermission()
                        await readSystem()
                        systemServices?.notificationsEnabled = remindersOn
                    }
                },
                minute: reminderTime.minute,
                pickTime: { minute in
                    systemServices?.chosenReminderMinute = minute
                    if let time = systemServices?.reminderTime() { reminderTime = time }
                })
            .task { await readSystem() }
        case .data: dataPages
        case .about:
            NavigationStack(path: $aboutPath) {
                AboutPanel(version: version, openCredits: { aboutPath.append(.credits) },
                           openTerms: { aboutPath.append(.terms) },
                           rate: courtesy.reviewURL.map { url in { UIApplication.shared.open(url) } },
                           feedback: courtesy.hasSupportEmail ? { writeToUs() } : nil,
                           shareLink: courtesy.storeURL)
                    .navigationDestination(for: AboutRoute.self) { route in
                        switch route {
                        case .credits: CreditsPanel(document: NoticesDocument.bundled())
                        case .terms: TermsPanel()
                        }
                    }
            }
            .sheet(item: Binding(get: { mail.map(MailDraft.init) }, set: { mail = $0?.mail })) { draft in
                SupportMailView(mail: draft.mail) { mail = nil }.ignoresSafeArea()
            }
        case .watch:
            AppleWatchPanel(state: WatchPresence.current.state)
        case .icons:
            AppIconsPanel(icons: model.icons, current: currentIcon, pick: actions.icon)
                .onAppear {
                    AppIconSeen().markSeen(AppIconChoice.allCases.filter { $0.unlocked(by: facts) })
                    iconsNew = false
                }
        #if DEBUG
        case .debug: debugTools
        case .gallery: GallerySheet()
        #endif
        }
    }

    private var coachPicker: some View {
        CoachPickerPanel(selected: profile.coachID) { id in
            change { profile.coachID = id }
            panel = nil
            playAudition()
        }
    }

    private var dataPages: some View {
        NavigationStack(path: $dataPath) {
            BackupHost { export, restore, restored in
                DataPanel(healthStatus: HealthPanel.statusText(healthStatus, copy: copy), restored: restored,
                          export: export, restore: restore,
                          openHealth: { dataPath.append(.health) }, openDelete: { dataPath.append(.delete) },
                          openImport: { importing = true })
            }
            .sheet(isPresented: $importing) { ImportFlowView { importing = false }.environment(\.locale, locale) }
            .navigationDestination(for: DataRoute.self) { route in
                switch route {
                case .health:
                    HealthPanel(status: healthStatus, sleepCheck: sleepCheck, saveWorkouts: saveWorkouts)
                        .task { healthStatus = await HealthAccess.status() }
                case .delete:
                    DeletePanel(working: wiping, delete: wipe)
                }
            }
        }
        .task { healthStatus = await HealthAccess.status() }
    }

    /// The sleep check (`docs/05` §8.5): reads last night's watch sleep; off until the athlete turns it on.
    private var sleepCheck: Binding<Bool> {
        Binding(get: { training.lowSleep.sleepCheckEnabled }, set: { enabled in
            Task { @MainActor in
                do { try await training.setSleepCheckEnabled(enabled) } catch { failure = true }
                healthStatus = await HealthAccess.status()
            }
        })
    }

    /// Saving finished workouts to Apple Health (`HealthWriter`); asking for access happens in the same sheet.
    private var saveWorkouts: Binding<Bool> {
        Binding(get: { healthWrite }, set: { enabled in
            healthWrite = enabled
            Task { @MainActor in
                do { try await systemServices?.setHealthWriteEnabled(enabled) } catch { failure = true }
                healthWrite = systemServices?.healthWriteEnabled ?? false
                healthStatus = await HealthAccess.status()
            }
        })
    }

    /// "Delete my data": the system surfaces and the in-memory stores first, then every store on disk; the shell
    /// shows the first onboarding screen because no profile is left.
    private func wipe() {
        guard !wiping else { return }
        wiping = true
        Task { @MainActor in
            auditionTimer?.cancel()
            coachSession.endPresentation()
            coachSession.reset()
            rest.finish()
            if training.lowSleep.sleepCheckEnabled { try? await training.setSleepCheckEnabled(false) }
            do {
                try await DataWipe.live(container: context.container).run()
                training.lowSleep.reset()
                courtesyQueue?.reload() // the wipe removed its state with the app's defaults
                try? training.refresh()
                try? cards.refresh()
                panel = nil
                returnHome()
            } catch {
                wiping = false
                failure = true
            }
        }
    }

    /// "Tell us what's wrong": the mail composer, or a `mailto:` link when this device has no Mail account.
    private func writeToUs() {
        let draft = SupportMail.draft(to: courtesy.supportEmail,
                                      details: .current(language: profile.languageCode, coach: profile.coachID), copy: copy)
        if SupportMailView.canSend { mail = draft } else if let url = draft.mailtoURL { UIApplication.shared.open(url) }
    }

    private struct MailDraft: Identifiable { let mail: SupportMail; var id: String { mail.subject } }

    private func change(_ update: () -> Void) {
        update()
        do { try context.save() }
        catch { context.rollback(); failure = true }
    }

    #if DEBUG
    private var debugTools: some View {
        SettingsSheet(title: "Developer tools", closeID: "settings.debug.close") {
            BBPrimaryButton("Component gallery") { panel = .gallery }
            BBOutlinedButton("Finish a sample workout") {
                do {
                    let id = try cards.makeSampleWorkout()
                    panel = nil
                    rewards.showResult(workoutID: id)
                } catch { failure = true }
            }.accessibilityIdentifier("debug.finishSample")
            Button("Write last workout to Health") { Task { debugMessage = await systemServices?.writeLatest() } }
                .accessibilityIdentifier("debug.health.write")
            Button("Health records for last workout") {
                do { debugMessage = try systemServices?.healthWriter.latestRecords() }
                catch { debugMessage = error.localizedDescription }
            }.accessibilityIdentifier("debug.health.records")
            Button("Show reminder plan") { Task { debugMessage = await systemServices?.showPlan() } }
                .accessibilityIdentifier("debug.nudge.plan")
            Button("Send the next reminder in 5 s") { Task { debugMessage = await systemServices?.sendNext() } }
                .accessibilityIdentifier("debug.nudge.send")
                .alert("System check", isPresented: Binding(get: { debugMessage != nil }, set: { if !$0 { debugMessage = nil } })) {
                    if debugMessage == "skipped: Health writing is off" {
                        Button("Allow Health access") {
                            Task {
                                do {
                                    try await systemServices?.setHealthWriteEnabled(true)
                                    debugMessage = await systemServices?.writeLatest()
                                } catch { debugMessage = error.localizedDescription }
                            }
                        }
                    }
                    Button("Close") { debugMessage = nil }
                } message: { Text(verbatim: debugMessage ?? "") }
            Button("Force low sleep (280 min)") { training.lowSleep.force(.low(280)); try? training.refresh() }
            Button("Force no sleep data") { training.lowSleep.force(.noData); try? training.refresh() }
            Button("Show last night") {
                Task {
                    await training.lowSleep.refresh()
                    let result = training.lowSleep.assessment
                    sleepDetails = "\(result?.minutes ?? 0) min · HR gap \(result?.largestHeartRateGap.map { String(Int($0)) + " s" } ?? "—") · \(String(describing: result?.decision ?? .noData))"
                }
            }.alert("Last night", isPresented: Binding(get: { sleepDetails != nil }, set: { if !$0 { sleepDetails = nil } })) {
                Button("Close") { sleepDetails = nil }
            } message: { Text(verbatim: sleepDetails ?? "") }
            BBOutlinedButton("Load sample data") { action = .load }
            BBOutlinedButton("Reset gym") { action = .reset }
        }
        .confirmationDialog("Replace the data on this device?", isPresented: Binding(get: { action != nil },
                                                                                   set: { if !$0 { action = nil } }),
                            presenting: action) { pending in
            Button("Replace data", role: .destructive) { perform(pending) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func perform(_ action: DebugAction) {
        do {
            switch action {
            case .load:
                let demo = try BarkbellStore.makeContainer(inMemory: true)
                try DemoSeed.populate(in: demo, endingAt: AppClock.now())
                try BarkbellBackup.restore(BarkbellBackup.export(from: demo), into: context.container)
            case .reset:
                try BarkbellStore.reset(context.container)
            }
            returnHome()
        } catch { failure = true }
    }
    #endif
}

#if DEBUG
private struct GallerySheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack {
            Button { dismiss() } label: { Text("Close").frame(minWidth: 44, minHeight: 44) }
                .accessibilityIdentifier("dismissGallery")
            BBDesignGallery(characterImage: Image("Shout"))
        }
    }
}
#endif

private struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// The JSON export and restore behind the Data page (unchanged behaviour: export the whole store, restore after a
/// confirmation that replaces the data on this device).
private struct BackupHost<Content: View>: View {
    @ViewBuilder let content: (_ export: @escaping () -> Void, _ restore: @escaping () -> Void, _ restored: Bool) -> Content
    @Environment(\.modelContext) private var context
    @Environment(\.locale) private var locale
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var restore: Data?
    @State private var failed = false
    @State private var restored = false

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        content({
            do {
                try context.save()
                document = BackupDocument(try BarkbellBackup.export(from: context.container))
                exporting = true
            } catch { failed = true }
        }, { importing = true }, restored)
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "BARKBELL") {
            if case .failure(let error) = $0, !isCancellation(error) { failed = true }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                restore = try Data(contentsOf: url)
            } catch { if !isCancellation(error) { failed = true } }
        }
        .confirmationDialog(Text(verbatim: copy.text("Replace the data on this device?")),
                            isPresented: Binding(get: { restore != nil }, set: { if !$0 { restore = nil } }),
                            presenting: restore) { data in
            Button(role: .destructive) {
                do {
                    try context.save()
                    try BarkbellBackup.restore(data, into: context.container)
                    restored = true
                } catch { failed = true }
            } label: { Text(verbatim: copy.text("Restore backup")) }
            Button(role: .cancel) {} label: { Text(verbatim: copy.text("Cancel")) }
        }
        .alert(Text(verbatim: copy.text("Couldn’t read or write this backup")), isPresented: $failed) {
            Button {} label: { Text(verbatim: copy.text("Close")) }
        }
    }

    private func isCancellation(_ error: Error) -> Bool { (error as? CocoaError)?.code == .userCancelled }
}
