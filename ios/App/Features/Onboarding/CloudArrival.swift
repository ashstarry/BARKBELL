// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

// TASK-018: the two small screen parts of the iCloud gym search. Both keep the present look (the splash, the
// onboarding balloon and sticker); the words are in the string catalogue under `cloud.*`.

/// What the shell shows before its stores open: on a new phone during the search, the splash with one quiet line
/// ("Looking for your gym…") in place of its button; otherwise the spinner the shell always showed.
struct CloudLookingSplash: View {
    @Environment(CloudSync.self) private var cloud: CloudSync?

    var body: some View {
        if cloud?.lookup == .looking {
            let copy = TrainingCopy(locale: Locale(identifier: Locale.preferredLanguages.first?.hasPrefix("es") == true ? "es" : "en-US"))
            SetupOpening(openSample: nil, searchLine: copy.text("cloud.looking")) {}
                .environment(\.locale, copy.locale)
                .accessibilityIdentifier("cloud.looking")
        } else {
            ProgressView().tint(BBColor.lime)
        }
    }
}

/// The coach's one line when the gym arrives: the welcome-back beat (full screen, about two seconds, a tap skips
/// it) after the search found the gym, or a balloon at the top when it arrived later or two gyms were merged.
struct CloudNewsOverlay: View {
    @Environment(CloudSync.self) private var cloud
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var shown: CloudSync.News?
    @State private var dismissal: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .top) {
            if let news = shown {
                let copy = TrainingCopy(locale: Locale(identifier: news.languageCode))
                if news.kind == .welcomeBack {
                    welcome(news, copy: copy)
                        .transition(.opacity)
                        .onTapGesture { close() }
                } else {
                    balloon(news, copy: copy)
                        .padding(.horizontal, 16).padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: cloud.news) { _, news in
            guard let news else { return }
            cloud.news = nil
            withAnimation(reduced ? nil : .easeOut(duration: 0.25)) { shown = news }
            UIAccessibility.post(notification: .announcement, argument: TrainingCopy(locale: Locale(identifier: news.languageCode)).text(news.lineKey))
            dismissal?.cancel()
            dismissal = Task { @MainActor in
                try? await Task.sleep(for: news.kind == .welcomeBack ? .seconds(2.4) : .seconds(3.6))
                guard !Task.isCancelled else { return }
                close()
            }
        }
    }

    private func close() {
        dismissal?.cancel()
        withAnimation(reduced ? nil : .easeIn(duration: 0.25)) { shown = nil }
    }

    private func welcome(_ news: CloudSync.News, copy: TrainingCopy) -> some View {
        VStack(spacing: 18) {
            Spacer(minLength: 40)
            BBOnboard.Sticker(Text(verbatim: copy.text("cloud.welcome.sticker")), size: 15, angle: -3)
            TrainingArt.coach(news.coachID, "proud").resizable().scaledToFit()
                .frame(maxWidth: 260, maxHeight: 260)
                .accessibilityHidden(true)
            BBOnboard.Balloon(tail: .up) {
                Text(verbatim: copy.text(news.lineKey))
                    .onbType(.barlow(800, italic: true), 19, tracking: 0.01, lineHeight: 1.15)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .rotationEffect(.degrees(-1.5))
            .padding(.horizontal, 28)
            Spacer(minLength: 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BBColor.background.ignoresSafeArea())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: copy.text("cloud.welcome.sticker") + ". " + copy.text(news.lineKey)))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("cloud.welcome")
    }

    private func balloon(_ news: CloudSync.News, copy: TrainingCopy) -> some View {
        HStack(alignment: .center, spacing: 10) {
            TrainingArt.coach(news.coachID, "shout").resizable().scaledToFill()
                .frame(width: 44, height: 44).clipShape(Circle())
                .overlay(Circle().strokeBorder(BBColor.ink, lineWidth: 2.5))
                .accessibilityHidden(true)
            BBOnboard.Balloon(tail: .left(bottom: 10)) {
                Text(verbatim: copy.text(news.lineKey))
                    .onbType(.barlow(800, italic: true), 15, tracking: 0.01, lineHeight: 1.15)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 520, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cloud.arrived")
    }
}
