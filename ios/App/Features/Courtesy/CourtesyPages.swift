// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

// Small how-to pages in the language of the settings pages (`SettingsSheet`, dark cards): the Apple Watch page
// (`docs/02` §5.41), and the widget and lock-screen how-tos the hints lead to (TASK-017 Part F).

/// Numbered steps (Anton numerals on lime tabs, Barlow 700 16), as on the import's pick page.
struct CourtesySteps: View {
    let steps: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: String(index + 1)).font(BBFont.face(.anton, 16, relativeTo: .headline)).foregroundStyle(BBColor.ink)
                        .frame(width: 26, height: 26).bbBox(6, fill: BBColor.lime, border: BBColor.ink, width: 2)
                        .rotationEffect(.degrees(index.isMultiple(of: 2) ? -3 : 2))
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 7 }
                        .accessibilityHidden(true)
                    Text(verbatim: step).font(BBFont.face(.barlow(700), 16, relativeTo: .body))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bbBox(14, fill: BBColor.card, border: BBColor.line, width: 1.5)
    }
}

/// Settings › Apple Watch. Paired without the app: the three steps (the phone cannot install the watch app or open
/// its install page) and what the wrist does. Installed: "Installed" and whether it is connected right now.
struct AppleWatchPanel: View {
    let state: WatchPresence.State
    var back = false
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SettingsSheet(title: "Apple Watch", closeID: "settings.watch.close", back: back) {
            if state == .available {
                SettingsCard {
                    HStack(spacing: 12) {
                        WatchSymbol(solid: true, size: 34)
                            .padding(6).bbBox(10, fill: BBColor.ink, border: BBColor.line, width: 1.5)
                            .rotationEffect(.degrees(-4))
                            .accessibilityHidden(true)
                        SettingsType.name(Text(verbatim: copy.text("courtesy.watch.lead")))
                    }
                    SettingsType.note(Text(verbatim: copy.text("courtesy.watch.does")))
                }
                .accessibilityElement(children: .combine)
                SettingsGroupLabel(text: copy.text("courtesy.watch.how"))
                CourtesySteps(steps: [copy.text("courtesy.watch.step1"), copy.text("courtesy.watch.step2"),
                                      copy.text("courtesy.watch.step3")])
                    .accessibilityIdentifier("settings.watch.steps")
                SettingsType.note(Text(verbatim: copy.text("courtesy.watch.later"))).padding(.horizontal, 2)
            } else {
                SettingsStatusRow(title: copy.text("courtesy.watch.app"), value: copy.text("courtesy.watch.installed"),
                                  id: "settings.watch.installed")
                SettingsCard {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        SettingsType.name(Text(verbatim: copy.text("courtesy.watch.now")))
                        Spacer(minLength: 0)
                        HStack(spacing: 6) {
                            if state == .connected || state == .following {
                                WatchSymbol(solid: state == .following, size: 16).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                            }
                            Text(verbatim: copy.text(Self.statusKey(state)))
                                .font(BBFont.face(.anton, 18, relativeTo: .headline)).tracking(18 * 0.04).textCase(.uppercase)
                                .foregroundStyle(state == .installed ? BBSettingsInk.quiet : BBColor.lime)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    SettingsType.note(Text(verbatim: copy.text("courtesy.watch.connects")))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings.watch.connection")
                SettingsTextCard(paragraphs: [copy.text("courtesy.watch.does")])
            }
        }
    }

    static func statusKey(_ state: WatchPresence.State) -> String {
        switch state {
        case .following: "courtesy.watch.following"
        case .connected: "courtesy.watch.connected"
        default: "courtesy.watch.offline"
        }
    }

    /// The main settings page's row status for a paired watch (nil: no row, no watch paired).
    static func rowStatus(_ state: WatchPresence.State, copy: TrainingCopy) -> String? {
        switch state {
        case .none: nil
        case .available: copy.text("courtesy.watch.row.available")
        default: copy.text("courtesy.watch.installed")
        }
    }
}

/// Where a how-to hint leads: putting the coach on the home screen, or logging from the lock screen.
struct CourtesyHowToPanel: View {
    enum Topic: String, Identifiable { case widget, lockScreen; var id: String { rawValue } }
    let topic: Topic
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        let prefix = "courtesy.howto." + topic.rawValue
        SettingsSheet(title: prefix + ".title", closeID: "courtesy.howto.close") {
            CourtesySteps(steps: [copy.text(prefix + ".step1"), copy.text(prefix + ".step2"), copy.text(prefix + ".step3")])
                .accessibilityIdentifier("courtesy.howto.steps")
            SettingsType.note(Text(verbatim: copy.text(prefix + ".note"))).padding(.horizontal, 2)
        }
    }
}
