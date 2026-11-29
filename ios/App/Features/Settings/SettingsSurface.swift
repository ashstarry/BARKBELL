// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// Everything screen 08 (COACH & SETTINGS) shows, already formatted. `SettingsScreen` builds it from the profile and
/// the stores; `SettingsFixtures` from fixed content.
struct SettingsModel {
    /// One tile of the app-icon picker.
    struct Icon: Identifiable {
        let choice: AppIconChoice
        let unlocked: Bool
        var id: String { choice.rawValue }
    }
    /// The line a coach says when a tier (or the coach) is picked here.
    struct Audition: Equatable {
        let coachID: String
        let text: String
    }
    let coachID: String
    let tier: String
    let voiceOn: Bool
    /// "2:00".
    let rest: String
    let unit: String
    /// The Reminders tile's status: the nudge time ("5:30 PM"), "Off", or "Off in iOS Settings".
    let reminders: String
    let data: String
    let icons: [Icon]
    /// The picked icon (nil while a mood icon, which the picker does not offer, is set).
    let icon: AppIconChoice?
    let spanish: Bool
    let version: String
    var audition: Audition? = nil
    /// An earned icon has not been seen on the icons page yet (the row's "new" sticker).
    var iconsNew = false
    /// The Apple Watch row's status ("Log from your wrist", "Installed"); nil hides the row (no watch paired).
    var watch: String? = nil
}

/// Every user action of the settings page; the host owns the sheets, the profile and saving.
struct SettingsActions {
    var close: () -> Void = {}
    var changeCoach: () -> Void = {}
    var tier: (String) -> Void = { _ in }
    var sound: () -> Void = {}
    var training: () -> Void = {}
    var reminders: () -> Void = {}
    var you: () -> Void = {}
    var data: () -> Void = {}
    var about: () -> Void = {}
    var icon: (AppIconChoice) -> Void = { _ in }
    /// The compact app-icon row: opens the icons page.
    var icons: () -> Void = {}
    var language: (Bool) -> Void = { _ in }
    var dismissAudition: () -> Void = {}
    /// The Apple Watch row (shown only while a watch is paired).
    var watch: () -> Void = {}
    /// DEBUG: long-press on the foot opens the developer tools.
    var debug: (() -> Void)?
}

/// Screen 08, laid out from `b5_body_settings.html` (right phone) and `v2.css`.
/// Element numbers refer to `ios/build/ui/08_settings/INVENTORY.md`.
struct SettingsSurface: View {
    let model: SettingsModel
    let actions: SettingsActions
    @Environment(\.locale) private var locale

    private func copy(_ key: String, _ values: CVarArg...) -> String {
        let format = TrainingCopy(locale: locale).text(key)
        return values.isEmpty ? format : String(format: format, locale: locale, arguments: values)
    }

    var body: some View {
        VStack(spacing: 0) {
            BBSettingsHead(title: Text(verbatim: copy("Coach & settings"))) {
                Button(action: actions.close) { BBCloseKey() }
                    .buttonStyle(BBPressStyle()).bbKeySound(.back)
                    .accessibilityLabel(Text(verbatim: copy("Close")))
                    .accessibilityIdentifier("settings.close")
            }
            .accessibilityElement(children: .contain)
            GeometryReader { page in
                ScrollView {
                    VStack(spacing: 9) {
                        cards.fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 24)
                        foot.padding(.bottom, 22)
                    }
                    .frame(maxWidth: 650)
                    .padding(.horizontal, 16).padding(.top, 2)
                    .frame(maxWidth: .infinity, minHeight: page.size.height, alignment: .top)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .foregroundStyle(BBColor.text)
    }

    /// Everything above the foot, at its own height (never squeezed to fit the page).
    private var cards: some View {
        VStack(spacing: 9) {
            coachCard.padding(.top, 16)
            if let line = model.audition { audition(line).transition(.scale(scale: 0.9, anchor: .top).combined(with: .opacity)) }
            pair(tile(.sound, "Sound", copy(model.voiceOn ? "Voice on" : "Voice off"), "settings.sound", actions.sound),
                 tile(.lift, "Training", copy("settings.training.status", model.rest, model.unit), "settings.training", actions.training))
            pair(tile(.bell, "Reminders", model.reminders, "settings.reminders", actions.reminders),
                 tile(.you, "You", copy("You, in numbers"), "settings.you", actions.you))
            look
            pair(tile(.cloud, "Data", model.data, "settings.data", actions.data),
                 tile(.info, "About", copy("Legal · credits"), "settings.about", actions.about))
            if let watch = model.watch { tile(.watch, "Apple Watch", watch, "settings.watch", actions.watch) }
            language
        }
    }

    // MARK: 2 · .coachcard

    private var coachCard: some View {
        BBCoachCard(bust: TrainingArt.coach(model.coachID, "idle"),
                    label: Text(verbatim: copy("YOUR COACH")),
                    name: Text(verbatim: model.coachID.uppercased())) {
            Button(action: actions.changeCoach) { BBSwapKey(Text(verbatim: copy("Change coach"))) }
                .buttonStyle(BBPressStyle())
                .accessibilityIdentifier("settings.changeCoach")
        } tiers: {
            HStack(spacing: 7) {
                ForEach(["chill", "drill", "savage"], id: \.self) { tier in
                    Button { actions.tier(tier) } label: {
                        BBTierKey(Text(verbatim: copy(tier.uppercased())), on: tier == model.tier)
                    }
                    .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                    .zIndex(tier == model.tier ? 1 : 0)
                    .accessibilityAddTraits(tier == model.tier ? .isSelected : [])
                    .accessibilityIdentifier("settings.tier." + tier)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: 3 · .grid .set

    private func pair<A: View, B: View>(_ a: A, _ b: B) -> some View {
        HStack(alignment: .top, spacing: 9) { a; b }.fixedSize(horizontal: false, vertical: true)
    }

    private func tile(_ glyph: BBSettingsGlyph, _ title: String, _ status: String, _ id: String,
                      _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            BBSetTile(glyph, title: Text(verbatim: copy(title)), status: Text(verbatim: status))
                .contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    // MARK: 2b · the audition balloon (designed: `.talk` of the coach picker, under the coach card)

    /// The line the coach says when a tier or a coach is picked: the onboarding picker's tail-less balloon with the
    /// "MACK SAYS" sticker. Tap to put it away; the host also clears it after a few seconds.
    private func audition(_ line: SettingsModel.Audition) -> some View {
        Button(action: actions.dismissAudition) {
            BBBalloonBox(fill: .white, radius: 20, border: 3, shadow: CGSize(width: 4, height: 5),
                         padding: EdgeInsets(top: 14, leading: 14, bottom: 12, trailing: 14), tail: nil) {
                Text(verbatim: line.text)
                    .font(BBFont.face(.barlow(800, italic: true), 18, relativeTo: .body)).tracking(0.18)
                    .textCase(.uppercase).foregroundStyle(BBColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .rotationEffect(.degrees(-1))
            .overlay(alignment: .topLeading) {
                BBSticker(Text(verbatim: copy("%@ says", line.coachID.capitalized)), size: 13, angle: -3).offset(x: 14, y: -13)
            }
            .padding(.top, 14).padding(.bottom, 4)
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.back)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: copy("settings.audition.hint")))
        .accessibilityIdentifier("settings.audition")
    }

    // MARK: 4 · the app-icon row (founder 2026-11-27: the 3 × 3 grid moved to its own page, `AppIconsPanel`)

    /// One compact row, a settings tile tall: the icon in use, its name, and "More icons · 4 of 9" on the right.
    private var look: some View {
        let copy = TrainingCopy(locale: locale)
        let current = model.icon ?? .main
        let earned = model.icons.filter(\.unlocked).count
        return Button(action: actions.icons) {
            HStack(spacing: 11) {
                BBAppIconTile(image: Image(current.preview), fill: BBColor.ink, crop: CGRect(x: 0, y: 0, width: 1, height: 1),
                              on: false)
                    .frame(width: 40, height: 40)
                    .rotationEffect(.degrees(-4))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: copy.text("APP ICON")).font(BBFont.face(.anton, 20, relativeTo: .title3)).tracking(20 * 0.04)
                        .lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: model.icon.map { $0.name(copy) } ?? copy.text("settings.icons.mood"))
                        .font(BBFont.face(.barlow(600), 15, relativeTo: .subheadline)).foregroundStyle(BBSettingsInk.status)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: copy.text("settings.icons.more")).font(BBFont.face(.barlow(800), 14, relativeTo: .subheadline))
                        .tracking(14 * 0.06).textCase(.uppercase).foregroundStyle(BBColor.lime).lineLimit(1).minimumScaleFactor(0.7)
                    Text(verbatim: copy.text("settings.icons.count", TrainingNumber.count(earned), TrainingNumber.count(model.icons.count)))
                        .font(BBFont.face(.barlow(600), 14, relativeTo: .subheadline)).foregroundStyle(BBSettingsInk.status)
                        .lineLimit(1)
                }
                BBIcon(.arrow, size: 20).foregroundStyle(BBColor.steel)
            }
            .padding(.leading, 11).padding(.trailing, 11).padding(.top, 10).padding(.bottom, 11)
            .frame(maxWidth: .infinity, minHeight: 68 - 3, alignment: .leading)
            .bbDarkCard()
            .overlay(alignment: .topLeading) {
                if model.iconsNew {
                    BBSticker(Text(verbatim: copy.text("settings.icons.new")), tint: BBColor.yellow, size: 11, angle: -6)
                        .offset(x: -4, y: -8)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: model.iconsNew ? copy.text("settings.icons.new") : ""))
        .accessibilityIdentifier("settings.icons.more")
    }

    // MARK: 5 · .darkcard.lang

    private var language: some View {
        BBLanguageRow(title: Text(verbatim: copy("LANGUAGE"))) {
            BBTwoWaySwitch {
                Button { actions.language(false) } label: { BBSwitchSide(Text(verbatim: "English"), on: !model.spanish) }
                    .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                    // The visible word stays in its own language; the spoken name keeps the shell tests' handle.
                    .accessibilityLabel(Text(verbatim: "ENGLISH"))
                    .accessibilityAddTraits(!model.spanish ? .isSelected : [])
                    .accessibilityIdentifier("ENGLISH")
            } right: {
                Button { actions.language(true) } label: { BBSwitchSide(Text(verbatim: "Español"), on: model.spanish) }
                    .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                    .accessibilityLabel(Text(verbatim: "ESPAÑOL"))
                    .accessibilityAddTraits(model.spanish ? .isSelected : [])
                    .accessibilityIdentifier("ESPAÑOL")
            }
        }
    }

    // MARK: 6 · .foot

    @ViewBuilder private var foot: some View {
        let text = BBPageFoot(Text(verbatim: "BARKBELL \(model.version) · " + copy("FREE FOREVER · NO SIGN-UP · NO ADS")))
        if let debug = actions.debug {
            // DECISION: long-pressing the foot reveals the development tools (DEBUG builds only).
            text.bbHitArea(width: 300, height: 15)
                .onLongPressGesture(minimumDuration: 1, perform: debug)
                .accessibilityIdentifier("debugImprint")
                .accessibilityAction(named: Text(verbatim: "Developer tools"), debug)
        } else {
            text
        }
    }
}

/// `.app.lock` with room for its rule: the locked tile (`#1C1C24`, 2 pt dashed `#4A4B58`, no drop), a 20 pt lock
/// over up to three short lines (Barlow 800 13, tracking .04em, `#8F90A0`), e.g. "7-day streak", "Pull a legendary".
struct SettingsLockedIcon: View {
    let text: String
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .circular)
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                VStack(spacing: 1) {
                    BBSettingsIcon(.lock, size: 20)
                    Text(verbatim: text)
                        .font(BBFont.face(.barlow(800), 13, relativeTo: .caption2)).tracking(13 * 0.04).textCase(.uppercase)
                        .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.7)
                        .lineSpacing(-1)
                }
                .foregroundStyle(BBSettingsInk.quiet)
                .padding(.horizontal, 6).padding(.vertical, 6)
            }
            .background(shape.fill(BBBodyInk.well))
            .overlay { shape.strokeBorder(BBColor.ghostLine, style: StrokeStyle(lineWidth: 2, dash: [6, 6])) }
    }
}
