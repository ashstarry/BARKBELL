// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import Foundation
import SwiftUI

/// Settings › App icon (founder 2026-11-27): the full 3 × 3 picker that used to sit on the main page — Tank icons
/// three to a row, each named under its tile, a locked tile saying what earns it, the picked one in the lime ring —
/// under "Earn the rest" / "All earned".
struct AppIconsPanel: View {
    let icons: [SettingsModel.Icon]
    let current: AppIconChoice?
    let pick: (AppIconChoice) -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SettingsSheet(title: "settings.icons.title", closeID: "settings.icons.back", back: true) {
            Text(verbatim: icons.allSatisfy(\.unlocked) ? copy.text("settings.icon.all") : copy.text("settings.icon.earn"))
                .font(BBFont.face(.barlow(600), 15, relativeTo: .subheadline)).foregroundStyle(BBSettingsInk.status)
                .padding(.horizontal, 2)
                .accessibilityIdentifier("settings.icons.note")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 14) {
                ForEach(icons) { icon in tile(icon, copy: copy) }
            }
            .padding(.horizontal, 13).padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .bbDarkCard()
        }
    }

    private func tile(_ icon: SettingsModel.Icon, copy: TrainingCopy) -> some View {
        let name = icon.choice.name(copy)
        let on = icon.unlocked && icon.choice == current
        return VStack(spacing: 7) {
            if icon.unlocked {
                Button { pick(icon.choice) } label: {
                    BBAppIconTile(image: Image(icon.choice.preview), fill: BBColor.ink,
                                  crop: CGRect(x: 0, y: 0, width: 1, height: 1), on: on)
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice)
            } else {
                SettingsLockedIcon(text: icon.choice.rule(copy) ?? "")
            }
            Text(verbatim: name)
                .font(BBFont.face(.barlow(800), 12.5, relativeTo: .caption)).tracking(12.5 * 0.06).textCase(.uppercase)
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? BBColor.lime : icon.unlocked ? BBSettingsInk.status : BBSettingsInk.quiet)
        }
        .frame(maxWidth: 96)
        .zIndex(on ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: icon.unlocked ? name : copy.text("settings.icon.locked.label", name, icon.choice.rule(copy) ?? "")))
        .accessibilityAddTraits(icon.unlocked ? (on ? [.isButton, .isSelected] : .isButton) : [])
        .accessibilityAction { if icon.unlocked { pick(icon.choice) } }
        .accessibilityIdentifier("settings.icon." + icon.choice.rawValue + (icon.unlocked ? "" : ".locked"))
    }
}

/// Which earned icons have been seen on the icons page (the row's "new" sticker; TASK-014 Part C uses the same set).
/// Stored in the app's defaults, so "Delete my data" clears it.
struct AppIconSeen {
    static let key = "settings.icons.seen"
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// The ids seen; nil before the first look.
    var seen: Set<String>? { (defaults.array(forKey: Self.key) as? [String]).map(Set.init) }

    /// An earned icon not seen yet. The first look ever records what is earned without calling it new.
    func hasNew(_ earned: [AppIconChoice]) -> Bool {
        guard let seen else {
            markSeen(earned)
            return false
        }
        return earned.contains { !seen.contains($0.rawValue) }
    }

    func markSeen(_ earned: [AppIconChoice]) {
        defaults.set(Array((seen ?? []).union(earned.map(\.rawValue))).sorted(), forKey: Self.key)
    }
}
