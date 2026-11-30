// SPDX-License-Identifier: AGPL-3.0-only
import CoachDirector
import DesignSystem
import SwiftUI

// The settings detail pages as pure views: values come in as bindings, everything else as closures. The host
// (`SettingsScreen`) binds them to the profile and the services; the fixtures (`SettingsFixtures`) to fixed data.

// MARK: - Coach

struct CoachPickerPanel: View {
    let selected: String
    let pick: (String) -> Void
    var body: some View {
        SettingsSheet(title: "Choose a coach", closeID: "settings.coaches.close") {
            ForEach(["Mack", "Roxie", "Rocco", "Vera"], id: \.self) { name in
                let on = name.lowercased() == selected
                Button { pick(name.lowercased()) } label: {
                    SettingsCard {
                        HStack(spacing: 14) {
                            Image(name).resizable().scaledToFit().frame(width: 68, height: 68).accessibilityHidden(true)
                            Text(verbatim: name.uppercased()).font(BBFont.face(.anton, 26, relativeTo: .title2)).tracking(26 * 0.03)
                            Spacer(minLength: 0)
                            if on { BBIcon(.check, size: 24, stroke: 3).foregroundStyle(BBColor.lime) }
                        }
                    }
                    .overlay { if on { RoundedRectangle(cornerRadius: 16).strokeBorder(BBColor.lime, lineWidth: 2) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("settings.coach." + name.lowercased())
            }
        }
    }
}

// MARK: - Sound

struct SoundPanel: View {
    /// The old "Speech balloons" row (all / important / hidden), replaced by "Coach talk" (TASK-033); still read once
    /// to carry a choice over (`CoachTalk`) and cleared by "Delete my data".
    static let balloonsKey = "coach.balloons"
    @Binding var voiceOn: Bool
    @Binding var volume: Double
    /// TASK-033: "Coach talk" (Quiet / Normal / Chatty), stored under `CoachTalk.key`. It replaces the "Speech
    /// balloons" row (the plan: the row of how many balloons becomes the row of how much the coach talks).
    @Binding var talk: CoachSettings.Talk
    /// "Lower my audio while the coach talks" (`CoachAudio.lowerOthersKey`, default on; off mixes at full volume).
    @Binding var lowerOthers: Bool
    /// TASK-021: "Sound effects" (`SoundEffects.enabledKey`, default on): the bells, stamps and stings of the big
    /// moments. Off silences every one; haptics stay.
    @Binding var effects: Bool
    /// TASK-023: "Headphones only" (`HeadphonesOnly.key`, default off): nothing from the phone's own speaker, neither
    /// the coach nor the effects; the balloons still show.
    @Binding var headphonesOnly: Bool
    /// 2026-11-29: "Background music" (`MusicRule.settingKey`, default on): the workout music in the headphones when
    /// nothing else plays.
    @Binding var music: Bool
    /// The "Voices" list (TASK-013): one row per coach for the app language, the current coach first.
    var voices: [VoiceRow] = []
    /// Removes a coach's downloaded full voice (only offered for a coach who is not the current one).
    var removeVoice: (String) -> Void = { _ in }
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SettingsSheet(title: "Sound", closeID: "settings.sound.close") {
            // The user's music or podcast never stops for the coach (founder, 2026-11-26).
            SettingsSwitchRow(title: copy.text("Coach voice"),
                              note: copy.text(voiceOn ? "settings.sound.voice_mixes" : "settings.sound.voice_off"),
                              isOn: $voiceOn, id: "settings.sound.voice")
            SettingsSwitchRow(title: copy.text("settings.sound.lower"), isOn: $lowerOthers, id: "settings.sound.lower")
                .disabled(!voiceOn).opacity(voiceOn ? 1 : 0.5)
            SettingsCard {
                SettingsType.name(Text(verbatim: copy.text("Voice volume")))
                Slider(value: $volume, in: 0...1, step: 0.05)
                    .tint(BBColor.lime)
                    .accessibilityLabel(Text(verbatim: copy.text("Voice volume")))
                    .accessibilityValue(Text(verbatim: "\(Int(volume * 100))%"))
                    .accessibilityIdentifier("settings.sound.volume")
            }
            .disabled(!voiceOn).opacity(voiceOn ? 1 : 0.5)
            SettingsSwitchRow(title: copy.text("settings.sound.effects"), note: copy.text("settings.sound.effects_note"),
                              isOn: $effects, id: "settings.sound.effects")
            SettingsSwitchRow(title: copy.text("settings.sound.music"), note: copy.text("settings.sound.music_note"),
                              isOn: $music, id: "settings.sound.music")
            // DECISION: dimmed (like "Lower my audio" with the voice off) when neither the voice nor the effects are on,
            // since it then has nothing to hold back; its value is kept.
            SettingsSwitchRow(title: copy.text("settings.sound.headphones_only"),
                              note: copy.text("settings.sound.headphones_only_note"),
                              isOn: $headphonesOnly, id: "settings.sound.headphonesOnly")
                .disabled(!voiceOn && !effects).opacity(voiceOn || effects ? 1 : 0.5)
            // DECISION: never dimmed with the voice off: rest chatter still shows its words then.
            SettingsCard {
                SettingsType.name(Text(verbatim: copy.text("settings.talk.title")))
                SettingsSegments(options: CoachSettings.Talk.allCases.map { .init(id: $0.rawValue, label: copy.text("settings.talk." + $0.rawValue)) },
                                 selected: talk.rawValue, idPrefix: "settings.talk.") { picked in
                    talk = CoachSettings.Talk(rawValue: picked) ?? .normal
                }
                SettingsType.note(Text(verbatim: copy.text("settings.talk." + talk.rawValue + ".note")))
            }
            if !voices.isEmpty { VoicesCard(rows: voices, remove: removeVoice) }
        }
    }
}

/// One row of Sound → Voices: what this device holds of a coach's voice in the app language.
struct VoiceRow: Identifiable, Equatable {
    enum State: Equatable {
        /// "Basics built in": only the starter clips.
        case basics
        /// "Downloading 43 %" (0…100).
        case downloading(Int)
        /// "Full voice · 18 MB".
        case full(bytes: Int64)
        /// "Waiting for a connection".
        case waiting
    }
    let coachID: String
    let state: State
    /// The coach in use (listed first, never removable).
    let current: Bool
    var id: String { coachID }
    /// A pack that is not the current coach's can be removed once it is on the way or on the device.
    var removable: Bool {
        guard !current else { return false }
        if case .basics = state { return false }
        return true
    }

    /// The rows for the manager's packs in `language`, the current coach first, then the picker's order.
    @MainActor static func rows(_ manager: VoicePackManager, currentCoach: String, language: String) -> [VoiceRow] {
        let order = ["mack", "roxie", "rocco", "vera"]
        let current = currentCoach.lowercased()
        return ([current] + order.filter { $0 != current }).filter(order.contains).map { coach in
            let id = VoicePackID(coach: coach, language: language)
            let state: State = switch manager.status(id) {
            case .basics: .basics
            case .queued: .downloading(0)
            case .downloading(let fraction): .downloading(Int((fraction * 100).rounded(.down)))
            case .waiting: .waiting
            case .ready: .full(bytes: manager.bytes(id) ?? 0)
            }
            return VoiceRow(coachID: coach, state: state, current: coach == current)
        }
    }

    func status(_ copy: TrainingCopy, locale: Locale) -> String {
        switch state {
        case .basics: return copy.text("settings.voices.basics")
        case .downloading(let percent):
            return copy.text("settings.voices.downloading",
                             (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale)))
        case .full(let bytes):
            return copy.text("settings.voices.full", bytes.formatted(.byteCount(style: .file).locale(locale)))
        case .waiting: return copy.text("settings.voices.waiting")
        }
    }
}

/// Sound → "Voices": a dark card with a row per coach (face, name, status, a thin bar while downloading, "Remove"
/// on a pack that is not the current coach's) and the one-line explanation under it.
private struct VoicesCard: View {
    let rows: [VoiceRow]
    let remove: (String) -> Void
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SettingsGroupLabel(text: copy.text("settings.voices.title"))
        SettingsCard {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Rectangle().fill(BBColor.line).frame(height: 1.5).accessibilityHidden(true) }
                line(row, copy: copy)
            }
        }
        SettingsType.note(Text(verbatim: copy.text("settings.voices.note"))).padding(.horizontal, 2)
    }

    @ViewBuilder private func line(_ row: VoiceRow, copy: TrainingCopy) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            HStack(alignment: .center, spacing: 12) {
                Image(row.coachID.capitalized).resizable().scaledToFit().frame(width: 46, height: 46).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: row.coachID.uppercased())
                            .font(BBFont.face(.anton, 19, relativeTo: .headline)).tracking(19 * 0.03)
                        if row.current {
                            Text(verbatim: copy.text("YOUR COACH"))
                                .font(BBFont.face(.barlow(800), 12, relativeTo: .caption2)).tracking(12 * 0.08)
                                .foregroundStyle(BBColor.lime)
                        }
                    }
                    Text(verbatim: row.status(copy, locale: locale))
                        .font(BBFont.face(.barlow(600), 15, relativeTo: .subheadline))
                        .foregroundStyle(row.state.isFull ? BBColor.lime : BBSettingsInk.status)
                        .fixedSize(horizontal: false, vertical: true)
                    if case .downloading(let percent) = row.state { bar(percent) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: row.coachID.capitalized + (row.current ? ", " + copy.text("YOUR COACH").lowercased() : "")))
            .accessibilityValue(Text(verbatim: row.status(copy, locale: locale)))
            .accessibilityIdentifier("settings.voices." + row.coachID)
            if row.removable {
                Button { remove(row.coachID) } label: {
                    Text(verbatim: copy.text("settings.voices.remove"))
                        .font(BBFont.face(.barlow(800), 14, relativeTo: .footnote)).tracking(14 * 0.06).textCase(.uppercase)
                        .foregroundStyle(BBColor.steel)
                        .padding(.horizontal, 12).frame(minHeight: 34)
                        .bbBox(10, fill: BBSettingsInk.switchWell, border: BBColor.line, width: 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BBPressStyle())
                .frame(minWidth: 44, minHeight: 44)
                .padding(.leading, stacked ? 58 : 0)
                .accessibilityLabel(Text(verbatim: copy.text("settings.voices.remove.label", row.coachID.capitalized)))
                .accessibilityIdentifier("settings.voices." + row.coachID + ".remove")
            }
        }
    }

    private func bar(_ percent: Int) -> some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(BBSettingsInk.switchWell)
                Capsule().fill(BBColor.lime).frame(width: max(6, box.size.width * CGFloat(percent) / 100))
            }
        }
        .frame(height: 6)
        .overlay { Capsule().strokeBorder(BBColor.ink, lineWidth: 1) }
        .padding(.top, 3)
        .accessibilityHidden(true)
    }
}

private extension VoiceRow.State {
    var isFull: Bool { if case .full = self { true } else { false } }
}

// MARK: - Training

struct TrainingPanel: View {
    @Binding var unit: String
    @Binding var restSeconds: Int
    /// `UserProfile.barKg`; 20 means "the standard bar for the unit" (20 kg / 45 lb, as the logger reads it).
    @Binding var barKg: Double
    @Binding var plates: [Double]
    @Binding var moveMissed: Bool
    /// TASK-023: "Keep screen on while training" (`ScreenAwake.key`, default off).
    @Binding var keepAwake: Bool
    /// The plan's weekdays (ISO, Monday = 1) and the store's setter (`TrainingStore.setTrainingDays`): it refuses a
    /// different number of days. nil hides the row (screens without a plan).
    var days: [Int]? = nil
    var setDays: ([Int]) throws -> Void = { _ in }
    /// The existing "New plan" flow (setup).
    var newPlan: () -> Void = {}
    /// Fixtures: the day toggles as left mid-change.
    var daysDraft: [Int]? = nil
    @State private var platesShown: [Double]?
    @Environment(\.locale) private var locale

    static let kgPlates: [Double] = [25, 20, 15, 10, 5, 2.5, 1.25]
    /// The pound plates on offer (the store's default set is 45, 35, 25, 10, 5, 2.5).
    static let lbPlateChoices: [Double] = [45, 35, 25, 15, 10, 5, 2.5]
    /// The bar quick picks of the unit (openGym `BarSettings.quickPicks`), in that unit.
    static func barPicks(_ unit: String) -> [Double] { unit == "lb" ? [45, 35, 25, 15] : [20, 15, 10, 7.5] }
    /// The `barKg` a pick stores: the first pick is the standard bar (20), the others are converted to kilograms.
    static func barKg(for pick: Double, unit: String) -> Double {
        if pick == barPicks(unit)[0] { return 20 }
        return unit == "lb" ? pick * 0.45359237 : pick
    }
    static func barPick(for kg: Double, unit: String) -> Double? {
        barPicks(unit).first { abs(barKg(for: $0, unit: unit) - kg) < 0.01 }
    }

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SettingsSheet(title: "Training", closeID: "settings.training.close") {
            SettingsCard {
                SettingsType.name(Text(verbatim: copy.text("Weight unit")))
                SettingsSegments(options: ["kg", "lb"].map { .init(id: $0, label: copy.text($0)) }, selected: unit,
                                 idPrefix: "settings.unit.") { unit = $0 }
            }
            rest(copy)
            SettingsCard {
                SettingsType.name(Text(verbatim: copy.text("settings.training.bar")))
                let picked = Self.barPick(for: barKg, unit: unit)
                SettingsSegments(options: Self.barPicks(unit).map { .init(id: TrainingNumber.format($0), label: TrainingNumber.format($0) + " " + copy.text(unit)) },
                                 selected: picked.map { TrainingNumber.format($0) }, idPrefix: "settings.bar.") { id in
                    if let pick = Self.barPicks(unit).first(where: { TrainingNumber.format($0) == id }) { barKg = Self.barKg(for: pick, unit: unit) }
                }
                if picked == nil {
                    let now = unit == "lb" ? barKg / 0.45359237 : barKg
                    SettingsType.note(Text(verbatim: copy.text("settings.training.bar.custom", TrainingNumber.format(now) + " " + copy.text(unit))))
                }
            }
            platesCard(copy)
            if let days { TrainingDaysCard(saved: days, set: setDays, newPlan: newPlan, startDraft: daysDraft) }
            SettingsSwitchRow(title: copy.text("settings.training.move_missed"), isOn: $moveMissed, id: "settings.training.moveMissed")
            SettingsSwitchRow(title: copy.text("settings.training.keep_awake"), note: copy.text("settings.training.keep_awake.note"),
                              isOn: $keepAwake, id: "settings.training.keepAwake")
        }
    }

    private func rest(_ copy: TrainingCopy) -> some View {
        SettingsCard {
            HStack(spacing: 10) {
                SettingsType.name(Text(verbatim: copy.text("settings.training.rest"))).frame(maxWidth: .infinity, alignment: .leading)
                stepKey(.minus, enabled: restSeconds > 15, id: "settings.rest.minus") { restSeconds = max(15, restSeconds - 15) }
                Text(verbatim: WorkoutCopy.clock(TimeInterval(restSeconds)))
                    .font(BBFont.face(.anton, 22, relativeTo: .title3)).monospacedDigit()
                    .frame(minWidth: 54).accessibilityIdentifier("settings.rest.value")
                stepKey(.plus, enabled: restSeconds < 600, id: "settings.rest.plus") { restSeconds = min(600, restSeconds + 15) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: copy.text("settings.training.rest")))
            .accessibilityValue(Text(verbatim: WorkoutCopy.clock(TimeInterval(restSeconds))))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: restSeconds = min(600, restSeconds + 15)
                case .decrement: restSeconds = max(15, restSeconds - 15)
                @unknown default: break
                }
            }
            .accessibilityIdentifier("settings.rest")
        }
    }

    private func stepKey(_ glyph: BBGlyph, enabled: Bool, id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            BBIcon(glyph, size: 18, stroke: 2.8).foregroundStyle(BBColor.text)
                .frame(width: 40, height: 36)
                .bbBox(10, fill: BBColor.chip, border: BBColor.line, width: 2)
                .bbHitArea(width: 40, height: 36)
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.smallFelt).disabled(!enabled).opacity(enabled ? 1 : 0.4)
        .accessibilityIdentifier(id)
    }

    /// The plates the panel shows: the last toggle here (the pound set lives in the programme journal, which the
    /// page does not observe), else the binding's value.
    private var platesNow: [Double] { platesShown ?? plates }

    /// Toggle one plate in a set: off unless it is the last one on, on in descending order.
    static func toggled(_ plate: Double, in set: [Double]) -> [Double] {
        if set.contains(plate) { return set.count > 1 ? set.filter { $0 != plate } : set }
        return (set + [plate]).sorted(by: >)
    }

    private func platesCard(_ copy: TrainingCopy) -> some View {
        // TASK-017 G2: the same grid in both units; pounds read and write the store's pound set (host binding).
        let choices = unit == "lb" ? Self.lbPlateChoices : Self.kgPlates
        let unitWord = copy.text(unit)
        return SettingsCard {
            SettingsType.name(Text(verbatim: copy.text("settings.training.plates")))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(choices, id: \.self) { plate in
                    let on = platesNow.contains(plate)
                    Button {
                        let next = Self.toggled(plate, in: platesNow)
                        platesShown = next
                        plates = next
                    } label: {
                        Text(verbatim: TrainingNumber.format(plate, decimals: 2))
                            .font(BBFont.face(.anton, 18, relativeTo: .headline)).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(on ? BBColor.ink : BBSettingsInk.quiet)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .bbBox(10, fill: on ? BBColor.lime : BBSettingsInk.switchWell, border: BBColor.ink, width: 2.5,
                                   shadow: on ? CGSize(width: 2, height: 3) : .zero, shadowColor: .black)
                    }
                    .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                    .accessibilityLabel(Text(verbatim: TrainingNumber.format(plate, decimals: 2) + " " + unitWord))
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("settings.plate." + TrainingNumber.format(plate, decimals: 2))
                }
            }
            SettingsType.note(Text(verbatim: copy.text("settings.training.plates.note")))
        }
        .onChange(of: unit) { _, _ in platesShown = nil }
    }
}

// MARK: - Reminders

struct RemindersPanel: View {
    enum Permission { case allowed, denied, notAsked }
    let permission: Permission
    @Binding var enabled: Bool
    /// "Around 5:30 PM on training days, …" — `RemindersPanel.line`.
    let timeLine: String
    var openSettings: () -> Void = {}
    var askPermission: () -> Void = {}
    /// b26: the minute the nudges come (picked or estimated) and the pick from the "When do I call?" paper (nil: no row).
    var minute: Int = 1050
    var pickTime: ((Int) -> Void)? = nil
    /// Fixtures: the paper open on arrival.
    var timeSheetOpen = false
    @State private var sheetShown: Bool?
    @Environment(\.locale) private var locale

    /// The honest sentence under the switch, from the reminder plan's own time rule (`usualReminderTime`).
    static func line(_ time: ReminderTime, copy: TrainingCopy, locale: Locale) -> String {
        let key = time.chosen ? "settings.reminders.time.chosen"
            : time.learned ? "settings.reminders.time.learned" : "settings.reminders.time.default"
        return copy.text(key, clock(time.minute, locale: locale))
    }
    static func clock(_ minute: Int, locale: Locale) -> String {
        var parts = DateComponents(); parts.hour = minute / 60; parts.minute = minute % 60
        let date = Calendar(identifier: .gregorian).date(from: parts) ?? .now
        return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
    }

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SettingsSheet(title: "Reminders", closeID: "settings.reminders.close") {
            if permission == .denied {
                SettingsCard {
                    SettingsType.name(Text(verbatim: copy.text("settings.reminders.blocked")))
                    SettingsType.note(Text(verbatim: copy.text("settings.reminders.blocked.note")))
                    SettingsKey(title: copy.text("settings.reminders.open"), id: "settings.reminders.open", action: openSettings)
                }
            }
            SettingsSwitchRow(title: copy.text("settings.reminders.switch"), note: note(copy), isOn: $enabled,
                              id: "settings.reminders.toggle")
            if permission == .notAsked && enabled {
                SettingsCard {
                    SettingsType.note(Text(verbatim: copy.text("settings.reminders.ask.note")))
                    SettingsKey(title: copy.text("settings.reminders.ask"), id: "settings.reminders.ask", action: askPermission)
                }
            }
            // b26: the same time key and paper as the starter guide's "I call you" panel.
            if enabled, pickTime != nil {
                SettingsCard {
                    HStack(spacing: 12) {
                        SettingsType.name(Text(verbatim: copy.text("settings.reminders.time.row")))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button { sheetShown = true } label: {
                            ReminderTimeKey(time: Self.clock(minute, locale: locale), size: 20, height: 40).fixedSize()
                        }
                        .buttonStyle(BBPressStyle()).bbKeySound(.small)
                        .accessibilityLabel(Text(verbatim: copy.text("settings.reminders.time.row") + ", " + Self.clock(minute, locale: locale)))
                        .accessibilityIdentifier("settings.reminders.time")
                    }
                }
            }
            // Already the rule (no nudges on rest days): a plain fact, not a switch.
            SettingsCard {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    BBSettingsIcon(.moon, size: 18, stroke: 2.6).foregroundStyle(BBColor.lime)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                    VStack(alignment: .leading, spacing: 3) {
                        SettingsType.name(Text(verbatim: copy.text("courtesy.reminders.quiet")))
                        SettingsType.note(Text(verbatim: copy.text("courtesy.reminders.quiet.note")))
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings.reminders.quiet")
        }
        .loggerPaperSheet(isPresented: sheetShown ?? timeSheetOpen, onDismiss: { sheetShown = false }) {
            ReminderTimeSheet(minute: minute, pick: { pickTime?($0) }, close: { sheetShown = false })
        }
    }

    private func note(_ copy: TrainingCopy) -> String {
        guard enabled else { return copy.text("settings.reminders.off.note") }
        return permission == .allowed ? timeLine : copy.text("settings.reminders.waiting")
    }
}

// MARK: - Data

struct DataPanel: View {
    let healthStatus: String
    var restored = false
    var export: () -> Void = {}
    var restore: () -> Void = {}
    var openHealth: () -> Void = {}
    var openDelete: () -> Void = {}
    /// "Bring your history": presents the import flow (nil hides the row). The last import's undo row follows it.
    var openImport: (() -> Void)? = nil
    @Environment(\.locale) private var locale
    /// TASK-018: the honest iCloud line (the plain local line in a build without a container).
    @Environment(CloudSync.self) private var cloud: CloudSync?

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        let status = cloud?.status ?? .localOnly
        SettingsSheet(title: "Data", closeID: "settings.data.close") {
            SettingsCard {
                HStack(alignment: .firstTextBaseline) {
                    SettingsType.name(Text(verbatim: copy.text("settings.data.where")))
                    Spacer(minLength: 8)
                    Text(verbatim: copy.text(status.valueKey)).font(BBFont.face(.anton, 18, relativeTo: .headline))
                        .tracking(18 * 0.04).textCase(.uppercase).foregroundStyle(BBColor.lime).multilineTextAlignment(.trailing)
                }
                SettingsType.note(Text(verbatim: copy.text(status.noteKey)))
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("settings.data.where")
            SettingsLinkRow(title: copy.text("settings.health.title"), note: healthStatus, id: "settings.data.health", action: openHealth)
            if let openImport {
                SettingsLinkRow(title: copy.text("import.title"), note: copy.text("import.sticker"), id: "settings.data.import",
                                action: openImport)
                ImportUndoRow()
            }
            SettingsGroupLabel(text: copy.text("settings.data.backup"))
            SettingsCard {
                SettingsType.note(Text(verbatim: copy.text("Backups include workouts, cards, settings and device-only health records.")))
                SettingsKey(title: copy.text("Export backup"), primary: true, id: "settings.data.export", action: export)
                SettingsKey(title: copy.text("Restore backup"), id: "settings.data.restore", action: restore)
                if restored { SettingsType.note(Text(verbatim: copy.text("Backup restored."))) }
            }
            SettingsGroupLabel(text: copy.text("settings.data.start_over"))
            SettingsLinkRow(title: copy.text("settings.delete.title"),
                            note: copy.text(cloud?.isCloudBuild == true ? "settings.delete.row.note.icloud" : "settings.delete.row.note"),
                            danger: true, id: "settings.data.delete", action: openDelete)
        }
    }
}

/// "Delete my data": what goes, what stays, then the pact's thumbprint held for two seconds.
struct DeletePanel: View {
    var working = false
    let delete: () -> Void
    @State private var progress = 0.0
    @State private var sealed = false
    @State private var confirmAccessible = false
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(CloudSync.self) private var cloud: CloudSync?

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SettingsSheet(title: "settings.delete.title", closeID: "settings.delete.back", back: true) {
            SettingsTextCard(title: copy.text("settings.delete.goes"), paragraphs: [
                copy.text("settings.delete.goes.training"), copy.text("settings.delete.goes.cards"),
                copy.text("settings.delete.goes.coach"), copy.text("settings.delete.goes.system"),
            ], bullets: true)
            // TASK-018: in the iCloud build the gym also goes from iCloud (and so from the user's other devices).
            SettingsTextCard(paragraphs: (cloud?.isCloudBuild == true ? [copy.text("settings.delete.icloud")] : [])
                             + [copy.text("settings.delete.health_stays"), copy.text("settings.delete.final")])
            VStack(spacing: 12) {
                BBOnboard.Thumb(label: Text(verbatim: sealed ? copy.text("settings.delete.done") : copy.text("settings.delete.thumb")),
                                progress: progress, sealed: sealed)
                    .contentShape(Circle())
                    .sensoryFeedback(.warning, trigger: sealed)
                    .onLongPressGesture(minimumDuration: 2, maximumDistance: 45, perform: seal, onPressingChanged: { pressing in
                        guard !sealed else { return }
                        if pressing { withAnimation(.linear(duration: 2)) { progress = 1 } }
                        else { withAnimation(.easeOut(duration: 0.2)) { progress = 0 } }
                    })
                    .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
                    .accessibilityLabel(Text(verbatim: copy.text("settings.delete.hold")))
                    .accessibilityAction { confirmAccessible = true }
                    .accessibilityIdentifier("settings.delete.hold")
                    .disabled(working)
                SettingsType.note(Text(verbatim: copy.text(working ? "settings.delete.working" : "settings.delete.hold.note")))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.top, 18)
        }
        .alert(Text(verbatim: copy.text("settings.delete.confirm")), isPresented: $confirmAccessible) {
            Button(role: .destructive, action: seal) { Text(verbatim: copy.text("settings.delete.confirm.action")) }
            Button(role: .cancel) {} label: { Text(verbatim: copy.text("Cancel")) }
        }
    }

    private func seal() {
        guard !sealed else { return }
        sealed = true
        progress = 1
        Task { @MainActor in
            if !reduced { try? await Task.sleep(for: .milliseconds(320)) }
            delete()
        }
    }
}

// MARK: - Apple Health

struct HealthPanel: View {
    let status: HealthAccess.Status
    @Binding var sleepCheck: Bool
    @Binding var saveWorkouts: Bool
    var back = true
    @Environment(\.locale) private var locale

    static func statusText(_ status: HealthAccess.Status, copy: TrainingCopy) -> String {
        switch status {
        case .connected: copy.text("settings.health.connected")
        case .savingBlocked: copy.text("settings.health.blocked")
        case .notAsked: copy.text("settings.health.not_connected")
        case .unavailable: copy.text("settings.health.unavailable")
        }
    }

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SettingsSheet(title: "settings.health.title", closeID: "settings.health.back", back: back) {
            SettingsCard {
                HStack(alignment: .firstTextBaseline) {
                    SettingsType.name(Text(verbatim: copy.text("settings.health.status")))
                    Spacer(minLength: 8)
                    Text(verbatim: Self.statusText(status, copy: copy)).font(BBFont.face(.anton, 18, relativeTo: .headline))
                        .tracking(18 * 0.04).textCase(.uppercase).multilineTextAlignment(.trailing)
                        .foregroundStyle(status == .connected ? BBColor.lime : BBSettingsInk.quiet)
                }
                if status == .savingBlocked { SettingsType.note(Text(verbatim: copy.text("settings.health.blocked.note"))) }
                if status == .notAsked { SettingsType.note(Text(verbatim: copy.text("settings.health.ask.note"))) }
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("settings.health.status")
            Group {
                SettingsSwitchRow(title: copy.text("settings.sleep_check.title"), note: copy.text("settings.sleep_check.sub"),
                                  isOn: $sleepCheck, id: "settings.sleepCheck")
                SettingsSwitchRow(title: copy.text("settings.health.write"), note: copy.text("settings.health.write.note"),
                                  isOn: $saveWorkouts, id: "settings.health.write")
            }
            .disabled(status == .unavailable)
            SettingsTextCard(paragraphs: [copy.text("settings.health.reads"), copy.text("settings.health.writes")])
        }
    }
}

// MARK: - About

struct AboutPanel: View {
    let version: String
    var openCredits: () -> Void = {}
    var openTerms: () -> Void = {}
    /// "Rate BARKBELL" (nil while the App Store id is empty: the row is hidden).
    var rate: (() -> Void)? = nil
    /// "Tell us what's wrong" (nil while the support address is empty).
    var feedback: (() -> Void)? = nil
    /// "Share BARKBELL": the App Store link (nil while the App Store id is empty).
    var shareLink: URL? = nil
    @Environment(CloudSync.self) private var cloud: CloudSync?
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SettingsSheet(title: "About", closeID: "settings.about.close") {
            SettingsCard {
                HStack(alignment: .firstTextBaseline) {
                    SettingsType.name(Text(verbatim: copy.text("settings.about.version")))
                    Spacer(minLength: 8)
                    Text(verbatim: version).font(BBFont.face(.anton, 18, relativeTo: .headline)).tracking(18 * 0.04)
                        .foregroundStyle(BBColor.text)
                }
                SettingsType.note(Text(verbatim: copy.text("Free forever · No sign-up · No ads")))
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("settings.about.version")
            if let rate {
                SettingsLinkRow(title: copy.text("courtesy.about.rate"), note: copy.text("courtesy.about.rate.note"),
                                id: "settings.about.rate", action: rate)
            }
            if let feedback {
                SettingsLinkRow(title: copy.text("courtesy.about.feedback"), note: copy.text("courtesy.about.feedback.note"),
                                id: "settings.about.feedback", action: feedback)
            }
            if let shareLink {
                ShareLink(item: shareLink) {
                    SettingsCard {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                SettingsType.name(Text(verbatim: copy.text("courtesy.about.share")))
                                SettingsType.note(Text(verbatim: copy.text("courtesy.about.share.note")))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "square.and.arrow.up").font(.system(size: 18, weight: .bold))
                                .foregroundStyle(BBColor.steel).accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(BBPressStyle())
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("settings.about.share")
            }
            SettingsTextCard(title: copy.text("legal.safety.title"), paragraphs: [
                copy.text("legal.safety.not_medical"), copy.text("legal.safety.estimates"),
                copy.text("legal.safety.stop"), copy.text("legal.safety.coaches"),
            ])
            .accessibilityIdentifier("settings.about.safety")
            SettingsTextCard(title: copy.text("legal.privacy.title"), paragraphs: [
                copy.text("legal.privacy.no_tracking"), copy.text("legal.privacy.on_device"),
            ] + (cloud?.isCloudBuild == true
                ? [copy.text("legal.privacy.icloud"), copy.text("legal.privacy.icloud_health")] : []) + [
                copy.text("legal.privacy.health"), copy.text("legal.privacy.delete"),
            ])
            .accessibilityIdentifier("settings.about.privacy")
            SettingsTextCard(paragraphs: [copy.text("Code licensed under AGPL-3.0. Artwork, writing and voices are proprietary."),
                                          copy.text("settings.about.no_warranty"),
                                          copy.text("settings.about.voice_notice")])
            SettingsLinkRow(title: copy.text("pact.terms.terms"), note: copy.text("settings.about.terms.note"),
                            id: "settings.about.terms", action: openTerms)
            SettingsLinkRow(title: copy.text("settings.about.credits"), note: copy.text("settings.about.credits.note"),
                            id: "settings.about.credits", action: openCredits)
        }
    }
}

/// The Terms of Use, one card per section (Settings › About and the pact's link show the same cards).
struct TermsCards: View {
    var document: TermsDocument? = .bundled
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        if let document {
            let text = document.text(spanish: locale.language.languageCode?.identifier == "es")
            SettingsTextCard(title: copy.text("legal.terms.short"), paragraphs: text.summary, bullets: true)
                .accessibilityIdentifier("legal.terms.summary")
            ForEach(Array(text.sections.enumerated()), id: \.offset) { _, section in
                SettingsTextCard(title: section.title, paragraphs: section.paragraphs)
            }
            SettingsType.note(Text(verbatim: String(format: copy.text("legal.terms.version"), locale: locale,
                                                    String(document.version), document.updated)))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("legal.terms.version")
        }
    }
}

/// Settings › About › Terms of Use.
struct TermsPanel: View {
    var body: some View {
        SettingsSheet(title: "pact.terms.terms", closeID: "settings.terms.back", back: true) { TermsCards() }
            .accessibilityElement(children: .contain).accessibilityIdentifier("settings.terms")
    }
}

/// "Open-source credits": the bundled third-party notices, with the exercise catalogue's source link on top.
struct CreditsPanel: View {
    let document: NoticesDocument?
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SettingsSheet(title: "settings.about.credits", closeID: "settings.credits.back", back: true) {
            SettingsCard {
                SettingsType.note(Text(verbatim: copy.text("Exercise catalogue by Duarte Santos and contributors.")))
                Link(destination: URL(string: "https://github.com/DuarteSantos8/openGym")!) {
                    HStack(spacing: 8) {
                        Text(verbatim: copy.text("settings.credits.source")).font(BBFont.face(.barlow(700), 17, relativeTo: .body))
                        BBIcon(.arrow, size: 18)
                    }
                    .foregroundStyle(BBColor.lime).frame(minHeight: 44)
                }
                // TASK-031: a shared key style so the link clicks (small key).
                .buttonStyle(BBPressStyle())
                .accessibilityIdentifier("settings.credits.source")
            }
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(Array((document?.blocks ?? []).enumerated()), id: \.offset) { _, block in
                    NoticesBlockView(block: block)
                }
            }
            .padding(.horizontal, 2)
            .accessibilityIdentifier("settings.credits.notices")
        }
    }
}
