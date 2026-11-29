// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI
import UIKit

/// A Settings page a hint leads to.
enum SettingsDeepLink: Equatable {
    /// Data › Apple Health (where the Health permission is first offered: the system sheet appears only on a tap).
    case health
    /// The Apple Watch page.
    case watch
}

/// Draws the queue's current moment over the shell and carries out its keys. The shell shows it only when nothing
/// else covers the app (no workout, result, settings page or sheet).
struct CourtesyHost: View {
    let queue: CourtesyQueue
    let coachID: String
    /// Open a Settings page (the shell presents COACH & SETTINGS at that page).
    var openSettings: (SettingsDeepLink) -> Void = { _ in }
    /// Open a URL (the review page, iOS Settings); a seam for tests and fixtures.
    var open: (URL) -> Void = { UIApplication.shared.open($0) }
    /// "Wear it" on an icon unlock (TASK-014 Part C); a seam for fixtures.
    var wearIcon: @MainActor (AppIconChoice) async throws -> Void = { try await AppIconSwitcher.set($0) }
    @State private var howTo: CourtesyHowToPanel.Topic?
    @State private var sharing: ShareCardModel?
    @Environment(\.locale) private var locale
    @SoundFX private var effects

    var body: some View {
        ZStack(alignment: .bottom) {
            if let moment = queue.current { view(moment) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .sheet(item: $howTo) { topic in CourtesyHowToPanel(topic: topic).environment(\.locale, locale) }
        .sheet(item: Binding(get: { sharing.map(SharedCard.init) }, set: { sharing = $0?.model })) { card in
            ShareCardSheet(model: card.model).environment(\.locale, locale)
        }
    }

    private struct SharedCard: Identifiable { let model: ShareCardModel; var id: String { model.kicker + model.number } }

    @ViewBuilder private func view(_ moment: CourtesyMoment) -> some View {
        let copy = TrainingCopy(locale: locale)
        switch moment {
        case .rating:
            CourtesyRatingAsk(coachID: coachID, rate: {
                if let url = queue.config.reviewURL { open(url) }
                queue.rate()
            }, notNow: queue.notNow)
            .transition(.opacity)
        case .whatsNew(let version):
            CourtesyWhatsNewCard(coachID: coachID, version: version,
                                 lines: queue.whatsNewLines(version, spanish: copy.spanish), done: queue.close)
            .transition(.opacity)
        case .milestone(let m):
            CourtesyMilestoneMoment(milestone: m, coachID: coachID, share: {
                sharing = .milestone(m, coachID: coachID, copy: copy)
                queue.close()
            }, done: queue.close)
            .transition(.opacity)
            // TASK-021: the flourish as the celebration appears (its haptic is the interrupt's own).
            .onAppear { effects.cue(.milestone) }
        case .hint(let hint):
            CourtesyHintBalloon(hint: hint, coachID: coachID, go: { go(hint) }, later: queue.close)
                .padding(.bottom, 92)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        case .iconUnlock(let name):
            if let icon = AppIconChoice(rawValue: name) {
                CourtesyIconUnlock(icon: icon, coachID: coachID, wear: {
                    queue.close()
                    // iOS shows its own "You have changed the icon" alert.
                    Task { try? await wearIcon(icon) }
                }, later: queue.close)
                .transition(.opacity)
                .onAppear { effects.cue(.iconUnlocked) }
            } else {
                Color.clear.onAppear(perform: queue.close)
            }
        }
    }

    private func go(_ hint: CourtesyHint) {
        queue.close()
        switch hint {
        case .watch: openSettings(.watch)
        case .health: openSettings(.health)
        case .widget: howTo = .widget
        case .lockScreen: howTo = .lockScreen
        case .notifications:
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { open(url) }
        }
    }
}
