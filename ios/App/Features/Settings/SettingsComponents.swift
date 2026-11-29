// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

// The settings detail pages (Sound, Training, Reminders, Data, Apple Health, About, credits) in the language of
// COACH & SETTINGS (`b5_body_settings.html` right phone, `v2.css`): the page head with its 42 pt key, dark cards
// (`.darkcard`), Anton names, Barlow status lines in `#B9BAC6`, lime for "on". One row says one thing.

/// The settings typography, from the page's tiles: names in Anton, values and notes in Barlow Condensed.
enum SettingsType {
    /// A row's name (Barlow 700 17).
    static func name(_ text: Text) -> some View {
        text.font(BBFont.face(.barlow(700), 17, relativeTo: .body)).foregroundStyle(BBColor.text)
            .fixedSize(horizontal: false, vertical: true)
    }
    /// A row's explanation (`.set span`: Barlow 600 15 / 1.15, `#B9BAC6`).
    static func note(_ text: Text) -> some View {
        text.font(BBFont.face(.barlow(600), 15, relativeTo: .subheadline)).foregroundStyle(BBSettingsInk.status)
            .lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
    }
}

/// A detail page: the settings head (title and the 42 pt key: a cross that closes the sheet, or a back arrow on a
/// pushed page) over a scrolling column of cards, 9 pt apart like the main page.
struct SettingsSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    let title: String
    let closeID: String
    var back = false
    @ViewBuilder var content: Content
    var body: some View {
        let copy = TrainingCopy(locale: locale)
        VStack(spacing: 0) {
            BBSettingsHead(title: Text(verbatim: copy.text(title))) {
                Button { dismiss() } label: {
                    if back { SettingsBackKey() } else { BBCloseKey() }
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.back)
                .accessibilityLabel(Text(verbatim: copy.text(back ? "Back" : "Close")))
                .accessibilityIdentifier(closeID)
            }
            .padding(.top, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 9) { content }
                    .frame(maxWidth: 650, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 38)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(BBColor.background.ignoresSafeArea())
        .foregroundStyle(BBColor.text)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()
    }
}

/// The head key on a pushed page: `.shead .x` with a left arrow.
struct SettingsBackKey: View {
    var body: some View {
        BBIcon(.arrow, size: 22).rotationEffect(.degrees(180)).foregroundStyle(BBColor.steel)
            .frame(width: 42, height: 42)
            .bbBox(12, fill: BBColor.card, border: BBColor.line, width: 2)
            .bbHitArea(width: 42, height: 42)
    }
}

/// A small group label above cards (Barlow 800 13, tracking .1em, `#B9BAC6`), like the coach card's "YOUR COACH".
struct SettingsGroupLabel: View {
    let text: String
    var body: some View {
        Text(verbatim: text).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.1)
            .textCase(.uppercase).foregroundStyle(BBSettingsInk.status)
            .padding(.top, 10).padding(.leading, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A dark card (`.darkcard`, padding 12 13) holding one row.
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(.horizontal, 13).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bbDarkCard()
    }
}

/// The page's switch: a 52 × 30 ink-framed track (lime and ink when on, `#0F0F13` and `#8F90A0` when off) with a
/// square-ish knob that carries the 2 3 drop of the icon blocks.
struct SettingsSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .center, spacing: 12) {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                Track(on: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.choice)
    }

    private struct Track: View {
        let on: Bool
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 9, style: .circular)
            ZStack(alignment: on ? .trailing : .leading) {
                shape.fill(on ? BBColor.lime : BBSettingsInk.switchWell)
                shape.strokeBorder(BBColor.ink, lineWidth: 2.5)
                RoundedRectangle(cornerRadius: 6).fill(on ? BBColor.ink : BBSettingsInk.quiet)
                    .frame(width: 20, height: 20).padding(.horizontal, 5)
            }
            .frame(width: 52, height: 30)
            .background { RoundedRectangle(cornerRadius: 10.5).fill(BBBodyInk.wellRing).padding(-1.5) }
            .animation(.snappy(duration: 0.18), value: on)
            .accessibilityHidden(true)
        }
    }
}

/// One switch row: the name, an optional note under it, the switch on the right.
struct SettingsSwitchRow: View {
    let title: String
    var note: String?
    @Binding var isOn: Bool
    let id: String
    var body: some View {
        SettingsCard {
            Toggle(isOn: $isOn) {
                VStack(alignment: .leading, spacing: 3) {
                    SettingsType.name(Text(verbatim: title))
                    if let note { SettingsType.note(Text(verbatim: note)) }
                }
            }
            .toggleStyle(SettingsSwitchStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityHint(note.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
            .accessibilityValue(Text(verbatim: isOn ? "1" : "0"))
            .accessibilityAddTraits(.isToggle)
            .accessibilityAction { isOn.toggle() }
            .accessibilityIdentifier(id)
        }
    }
}

/// `.sw2` with any number of equal sides: an ink frame (radius 10, 2.5 pt) with the 1.5 pt `#30303B` ring; the
/// picked side lime on ink, the others `#8F90A0` on `#0F0F13`. Each side shrinks its word before it wraps.
struct SettingsSegments: View {
    struct Option: Identifiable { let id: String; let label: String }
    let options: [Option]
    let selected: String?
    let idPrefix: String
    let pick: (String) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                let on = option.id == selected
                Button { pick(option.id) } label: {
                    Text(verbatim: option.label)
                        .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).tracking(15 * 0.03)
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .foregroundStyle(on ? BBColor.ink : BBSettingsInk.quiet)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(minHeight: 36)
                        .background(on ? BBColor.lime : BBSettingsInk.switchWell)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier(idPrefix + option.id)
            }
        }
        .padding(2.5)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(BBColor.ink, lineWidth: 2.5) }
        .background { RoundedRectangle(cornerRadius: 11.5).fill(BBBodyInk.wellRing).padding(-1.5) }
    }
}

/// A row that opens another page: name, optional note, and the arrow on the right; `danger` letters it in red.
struct SettingsLinkRow: View {
    let title: String
    var note: String?
    var danger = false
    let id: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            SettingsCard {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: title).font(BBFont.face(.barlow(700), 17, relativeTo: .body))
                            .foregroundStyle(danger ? BBColor.red : BBColor.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if let note { SettingsType.note(Text(verbatim: note)) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    BBIcon(.arrow, size: 20).foregroundStyle(danger ? BBColor.red : BBColor.steel)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BBPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
    }
}

/// A plain statement card: a name over one or more paragraphs.
struct SettingsTextCard: View {
    var title: String?
    let paragraphs: [String]
    /// A list: each paragraph after a bullet, wrapped lines hanging under the text.
    var bullets = false
    var body: some View {
        SettingsCard {
            if let title { SettingsType.name(Text(verbatim: title)).accessibilityAddTraits(.isHeader) }
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, line in
                if bullets {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        SettingsType.note(Text(verbatim: "•"))
                        SettingsType.note(Text(verbatim: line)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    SettingsType.note(Text(verbatim: line))
                }
            }
        }
    }
}

/// A status card: a name on the left and its value in lime (or quiet) on the right.
struct SettingsStatusRow: View {
    let title: String
    let value: String
    var lit = true
    var id: String?
    var body: some View {
        SettingsCard {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    SettingsType.name(Text(verbatim: title)).layoutPriority(1)
                    Spacer(minLength: 0)
                    valueText.multilineTextAlignment(.trailing)
                }
                VStack(alignment: .leading, spacing: 3) {
                    SettingsType.name(Text(verbatim: title))
                    valueText
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id ?? "")
    }
    private var valueText: some View {
        Text(verbatim: value).font(BBFont.face(.anton, 18, relativeTo: .headline)).tracking(18 * 0.04)
            .textCase(.uppercase).foregroundStyle(lit ? BBColor.lime : BBSettingsInk.quiet)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A key inside a card that does one thing (export, restore, open iOS Settings): the ghost `.btn` of the app.
struct SettingsKey: View {
    let title: String
    var primary = false
    let id: String
    let action: () -> Void
    var body: some View {
        Group {
            if primary {
                Button(action: action) { Text(verbatim: title) }
                    .buttonStyle(BBActionButtonStyle(height: 50, fontSize: 19, radius: 14, drop: 5, arrow: nil))
            } else {
                Button(action: action) { Text(verbatim: title).frame(maxWidth: .infinity) }
                    .buttonStyle(BBButtonStyle(ghost: .init(height: 46, fontSize: 16, radius: 12)))
            }
        }
        .accessibilityIdentifier(id)
    }
}
