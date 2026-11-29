// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import Foundation
import SwiftData
import UIKit

/// The home-screen icons: TANK the bulldog (`assets/production/images/02_keyart/app_icon_*.png`; `docs/05` §8.3).
/// The main icon and two alternates are free; the others are earned. Each alternate is an app-icon set of the same name in `Artwork.xcassets`
/// (listed in `project.yml` → `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`), and `IconPreview…` is its small
/// copy for the picker.
enum AppIconChoice: String, CaseIterable, Identifiable {
    /// Picker order.
    case main, blackout, limedog, day7, day30, day100, day365, perfectMonth, legendary
    var id: String { rawValue }

    /// The name `UIApplication.setAlternateIconName` takes; nil is the main icon.
    var alternateName: String? {
        switch self {
        case .main: nil
        case .blackout: "AppIconBlackout"
        case .limedog: "AppIconLimeDog"
        case .day7: "AppIconDay7"
        case .day30: "AppIconDay30"
        case .day100: "AppIconDay100"
        case .day365: "AppIconDay365"
        case .perfectMonth: "AppIconPerfectMonth"
        case .legendary: "AppIconLegendary"
        }
    }
    var preview: String {
        switch self {
        case .main: "IconPreviewMain"
        case .blackout: "IconPreviewBlackout"
        case .limedog: "IconPreviewLimeDog"
        case .day7: "IconPreviewDay7"
        case .day30: "IconPreviewDay30"
        case .day100: "IconPreviewDay100"
        case .day365: "IconPreviewDay365"
        case .perfectMonth: "IconPreviewPerfectMonth"
        case .legendary: "IconPreviewLegendary"
        }
    }
    /// Streak days that unlock a day icon.
    var streakDays: Int? {
        switch self {
        case .day7: 7
        case .day30: 30
        case .day100: 100
        case .day365: 365
        default: nil
        }
    }
    init(alternateName: String?) {
        self = Self.allCases.first { $0.alternateName == alternateName } ?? .main
    }

    /// The icon's short name, shown under its tile ("Tank", "On Fire").
    func name(_ copy: TrainingCopy) -> String { copy.text("settings.icon.name." + rawValue) }

    /// What earns a locked icon, in three or four words ("7-day streak", "Pull a legendary"); nil for free icons.
    func rule(_ copy: TrainingCopy) -> String? {
        if let days = streakDays { return copy.text("settings.icon.rule.streak", String(days)) }
        switch self {
        case .perfectMonth: return copy.text("settings.icon.rule.perfect_month")
        case .legendary: return copy.text("settings.icon.rule.legendary")
        default: return nil
        }
    }

    func unlocked(by facts: AppIconFacts) -> Bool {
        if let days = streakDays { return facts.longestStreak >= days }
        switch self {
        case .perfectMonth: return facts.perfectMonth
        case .legendary: return facts.legendary
        default: return true
        }
    }
}

/// The three facts the unlock rules read, straight from the stores (read-only).
struct AppIconFacts: Equatable {
    /// The longest streak ever reached (`StreakState.longestDays`).
    var longestStreak = 0
    /// A monthly perfect-attendance pack has been earned at least once (a `CardPack` from `PackReason.attendance`).
    var perfectMonth = false
    /// A legendary card is in the collection (`CardOwnership.copies > 0` for a legendary number).
    var legendary = false

    static func read(_ context: ModelContext, catalog: CardCatalog?) -> AppIconFacts {
        var facts = AppIconFacts()
        facts.longestStreak = ((try? context.fetch(FetchDescriptor<StreakState>())) ?? []).map(\.longestDays).max() ?? 0
        let attendance = PackReason.attendance.rawValue
        facts.perfectMonth = ((try? context.fetchCount(FetchDescriptor<CardPack>(predicate: #Predicate { $0.source == attendance }))) ?? 0) > 0
        if let catalog {
            let legendaries = Set(catalog.cards.filter { $0.rarity == .legendary }.compactMap { Int($0.id) })
            let owned = (try? context.fetch(FetchDescriptor<CardOwnership>(predicate: #Predicate { $0.copies > 0 }))) ?? []
            facts.legendary = owned.contains { legendaries.contains($0.cardNumber) }
        }
        #if DEBUG || BARKBELL_ADMIN
        // TASK-019: the admin panel can unlock or lock every earned icon (App/Admin/AdminSystem.swift).
        if let forced = AdminOverrides.iconUnlock {
            facts = forced ? AppIconFacts(longestStreak: 365, perfectMonth: true, legendary: true) : AppIconFacts()
        }
        #endif
        return facts
    }
}

/// The four mood icons (`app_icon_mood_*.png`), registered as alternate icons for a later task that switches the
/// icon with the coach's mood. They are never offered in the picker; while one is set, the picker shows no tile picked.
enum AppIconMood: String, CaseIterable {
    case proud, sad, dusty, furious
    var alternateName: String { "AppIconMood" + rawValue.capitalized }
}

/// The system side of the picker. iOS shows its own "You have changed the icon" alert after every change.
@MainActor enum AppIconSwitcher {
    /// The picked icon, or nil while a mood icon (not offered in the picker) is set.
    static var current: AppIconChoice? {
        let name = UIApplication.shared.alternateIconName
        return AppIconChoice.allCases.first { $0.alternateName == name }
    }

    static func set(_ choice: AppIconChoice) async throws {
        guard UIApplication.shared.supportsAlternateIcons else { throw CocoaError(.featureUnsupported) }
        guard UIApplication.shared.alternateIconName != choice.alternateName else { return }
        try await UIApplication.shared.setAlternateIconName(choice.alternateName)
    }
}
