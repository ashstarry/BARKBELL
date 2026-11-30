// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import CardEngine
import CoachDirector
import DesignSystem
import SwiftUI

/// DEBUG fixtures of COACH & SETTINGS, routed by `BodyGroupFixture` (`-ui-fixture settings.<state>`; the coach can be
/// overridden with `-ui-fixture-coach <id>`). Each detail page opens directly, presented as the sheet it is in the
/// app over the main page; pushed pages (Apple Health, Delete my data, credits) show with their back key.
///
/// - `default`: the mockup's page (Mack, SAVAGE, 2:00 · lb) with the icons a 28-day streak earns (the compact icon
///   row; tapping it opens the icons page).
/// - `roxie`: another coach and tier, more icons earned, the 30-day icon picked, the row's "new" sticker.
/// - `icons`: the icons page with every icon earned.
/// - `audition`: the line a picked tier plays (a real line from the bundled pack, seeded).
/// - `voices`: Sound with the Voices rows in every state (current coach downloading 43 %, a full voice that can be
///   removed, one waiting for a connection, one with the basics). `voicesReady`: the current coach's full voice.
/// - `coaches`, `sound`, `soundOff`, `training`, `trainingLb`, `reminders`, `remindersOff`, `remindersBlocked`,
///   `remindersAsk`, `data`, `delete`, `health`, `healthOn`, `about`, `credits`: one detail page each.
/// - `soundHeadphones`, `trainingAwake` (TASK-023): Sound with "Headphones only" on, Training with "Keep screen on
///   while training" on.
/// - `remindersTime` (b26): Reminders with the "When do I call?" paper open.
///
/// SEAM: the content is fixed (statuses, permission, Health state); `settings.real` shows the real page over the
/// sample gym.
enum SettingsFixtures {
    static let states = ["default", "roxie", "icons", "audition", "coaches", "sound", "soundOff", "voices", "voicesReady", "training", "trainingLb",
                         "reminders", "remindersOff", "remindersBlocked", "remindersAsk", "data", "delete", "health",
                         "healthOn", "about", "credits",
                         // TASK-017
                         "aboutLinks", "watch", "watchAvailable", "watchInstalled", "watchConnected", "trainingDays", "trainingLbPlates",
                         // TASK-023: the two switches on
                         "soundHeadphones", "trainingAwake",
                         // b26: the reminder time's "When do I call?" paper over Reminders
                         "remindersTime"]

    static func view(_ state: String) -> AnyView? {
        guard states.contains(state) else { return nil }
        return AnyView(Page(state: state))
    }

    private struct Page: View {
        let state: String
        @State private var spanish: Bool?
        @State private var tier: String?
        @State private var icon: AppIconChoice?
        @State private var showAudition = true
        @State private var showIcons = false
        @Environment(\.locale) private var locale

        var body: some View {
            let copy = TrainingCopy(locale: locale)
            let es = spanish ?? copy.spanish
            let roxie = state == "roxie"
            let coach = roxie ? "roxie" : BodyGroupFixture.coach
            let earned: Set<AppIconChoice> = switch state {
            case "icons": Set(AppIconChoice.allCases)
            case "roxie": [.main, .blackout, .limedog, .day7, .day30, .perfectMonth]
            default: [.main, .blackout, .limedog, .day7]
            }
            let pickedTier = tier ?? (roxie ? "chill" : "savage")
            let reminders = switch state {
            case "remindersOff": copy.text("settings.reminders.tile.off")
            case "remindersBlocked": copy.text("settings.reminders.tile.blocked")
            default: RemindersPanel.clock(1050, locale: locale)
            }
            SettingsSurface(
                model: SettingsModel(
                    coachID: coach, tier: pickedTier, voiceOn: state != "soundOff", rest: "2:00",
                    unit: "lb", reminders: reminders,
                    data: copy.text("settings.data.where.value"),
                    icons: AppIconChoice.allCases.map { .init(choice: $0, unlocked: earned.contains($0)) },
                    icon: icon ?? (roxie ? .day30 : .main), spanish: es, version: "0.1",
                    audition: state == "audition" && showAudition ? .init(coachID: coach, text: Self.line(coach, tier: pickedTier, es: es)) : nil,
                    iconsNew: roxie,
                    watch: state == "watch" ? AppleWatchPanel.rowStatus(.available, copy: TrainingCopy(locale: Locale(identifier: es ? "es" : "en_US"))) : nil),
                actions: SettingsActions(tier: { tier = $0 }, icon: { icon = $0 }, icons: { showIcons = true }, language: { spanish = $0 },
                                         dismissAudition: { showAudition = false }))
            .environment(\.locale, Locale(identifier: es ? "es" : "en_US"))
            .sheet(isPresented: Binding(get: { panel || showIcons }, set: { if !$0 { showIcons = false } })) {
                Panel(state: showIcons ? "icons" : state, earned: earned, icon: icon ?? (roxie ? .day30 : .main))
                    .environment(\.locale, Locale(identifier: es ? "es" : "en_US"))
            }
        }

        private var panel: Bool { !["default", "roxie", "audition", "watch"].contains(state) }

        /// The tier's real `coachHired` line from the bundled pack, picked with a fixed seed.
        static func line(_ coach: String, tier: String, es: Bool) -> String {
            guard let pack = LocalCoachState.pack else { return "" }
            var settings = CoachSettings()
            settings.coach = Coach(rawValue: coach) ?? .mack
            settings.tier = Tier(rawValue: tier) ?? .savage
            settings.language = es ? .es : .en
            settings.textOnly = true
            var director = CoachDirector(pack: pack, settings: settings, clock: Date.init, random: SeededCardGenerator(seed: 7))
            return director.handle(.coachHired)?.text ?? ""
        }
    }

    /// The detail page of a state, with its values in local state so the controls work.
    private struct Panel: View {
        /// Fixed Voices rows; sizes are the real packs' from the bundled index.
        static func voiceRows(_ state: String, language: String) -> [VoiceRow] {
            let current = BodyGroupFixture.coach
            let others = ["mack", "roxie", "rocco", "vera"].filter { $0 != current }
            func size(_ coach: String) -> Int64 {
                VoicePackIndex.bundled?.pack(VoicePackID(coach: coach, language: language))?.bytes ?? 18_000_000
            }
            if state == "voicesReady" {
                return [VoiceRow(coachID: current, state: .full(bytes: size(current)), current: true)]
                    + others.map { VoiceRow(coachID: $0, state: .basics, current: false) }
            }
            return [VoiceRow(coachID: current, state: .downloading(43), current: true),
                    VoiceRow(coachID: others[0], state: .full(bytes: size(others[0])), current: false),
                    VoiceRow(coachID: others[1], state: .waiting, current: false),
                    VoiceRow(coachID: others[2], state: .basics, current: false)]
        }

        let state: String
        var earned: Set<AppIconChoice> = []
        var icon: AppIconChoice = .main
        @State private var picked: AppIconChoice?
        @State private var voice = true
        @State private var volume = 0.8
        @State private var talk = CoachSettings.Talk.normal
        @State private var unit = "kg"
        @State private var rest = 120
        @State private var bar = 20.0
        @State private var plates: [Double] = [20, 15, 10, 5, 2.5, 1.25]
        @State private var moveMissed = true
        @State private var reminders = true
        @State private var reminderMinute = 1050
        @State private var sleep = false
        @State private var write = false
        @State private var ready = false
        @State private var voiceRows: [VoiceRow] = []
        @State private var lowerOthers = true
        @State private var effects = true
        @State private var headphonesOnly = false
        @State private var music = true
        @State private var keepAwake = false
        @Environment(\.locale) private var locale

        var body: some View {
            let copy = TrainingCopy(locale: locale)
            Group {
                switch state {
                case "coaches": CoachPickerPanel(selected: BodyGroupFixture.coach) { _ in }
                case "sound", "soundOff", "soundHeadphones":
                    SoundPanel(voiceOn: $voice, volume: $volume, talk: $talk, lowerOthers: $lowerOthers, effects: $effects,
                               headphonesOnly: $headphonesOnly, music: $music)
                case "voices", "voicesReady":
                    SoundPanel(voiceOn: $voice, volume: $volume, talk: $talk, lowerOthers: $lowerOthers, effects: $effects,
                               headphonesOnly: $headphonesOnly, music: $music, voices: voiceRows) { coach in
                        voiceRows = voiceRows.map { $0.coachID == coach ? VoiceRow(coachID: coach, state: .basics, current: false) : $0 }
                    }
                case "training", "trainingLb", "trainingDays", "trainingLbPlates", "trainingAwake":
                    TrainingPanel(unit: $unit, restSeconds: $rest, barKg: $bar, plates: $plates, moveMissed: $moveMissed,
                                  keepAwake: $keepAwake,
                                  days: [1, 3, 5], setDays: { days in
                                      if days.count != 3 { throw TrainingDaysRefusal.differentCount(current: 3) }
                                  }, daysDraft: state == "trainingDays" ? [1, 3] : nil)
                case "reminders", "remindersOff", "remindersBlocked", "remindersAsk", "remindersTime":
                    RemindersPanel(permission: state == "remindersBlocked" ? .denied : state == "remindersAsk" ? .notAsked : .allowed,
                                   enabled: $reminders,
                                   timeLine: RemindersPanel.line(ReminderTime(minute: reminderMinute, learned: true,
                                                                              chosen: reminderMinute != 1050),
                                                                 copy: copy, locale: locale),
                                   minute: reminderMinute, pickTime: { reminderMinute = $0 },
                                   timeSheetOpen: state == "remindersTime")
                case "data": DataPanel(healthStatus: HealthPanel.statusText(.connected, copy: copy), openImport: {})
                case "delete": NavigationStack { DeletePanel(delete: {}) }
                case "health", "healthOn":
                    NavigationStack {
                        HealthPanel(status: state == "healthOn" ? .connected : .notAsked, sleepCheck: $sleep, saveWorkouts: $write)
                    }
                case "about": AboutPanel(version: "0.1 (1)")
                case "aboutLinks":
                    AboutPanel(version: "0.1 (1)", rate: {}, feedback: {}, shareLink: URL(string: "https://apps.apple.com/app/id1"))
                case "icons":
                    AppIconsPanel(icons: AppIconChoice.allCases.map { .init(choice: $0, unlocked: earned.contains($0)) },
                                  current: picked ?? icon, pick: { picked = $0 })
                case "watchAvailable": AppleWatchPanel(state: .available)
                case "watchInstalled": AppleWatchPanel(state: .installed)
                case "watchConnected": AppleWatchPanel(state: .following)
                default: NavigationStack { CreditsPanel(document: NoticesDocument.bundled()) }
                }
            }
            .onAppear {
                guard !ready else { return }
                ready = true
                voice = state != "soundOff"
                unit = state == "trainingLb" || state == "trainingLbPlates" ? "lb" : "kg"
                if unit == "lb" { plates = state == "trainingLbPlates" ? [45, 25, 15, 5] : [45, 35, 25, 10, 5, 2.5] }
                if state == "trainingLb" { bar = 35 * 0.45359237 }
                if state == "training" { plates = [25, 20, 15, 10, 5, 2.5] }
                reminders = state != "remindersOff"
                headphonesOnly = state == "soundHeadphones"
                keepAwake = state == "trainingAwake"
                sleep = state == "healthOn"; write = state == "healthOn"
                voiceRows = Self.voiceRows(state, language: copy.spanish ? "es" : "en")
            }
        }
    }
}
#endif
