// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import DesignSystem

/// What the page header needs from the flow: the step number, going back, and the skip link (steps 3–5).
struct OnboardingChrome {
    var step: Int?
    /// How many numbered steps the flow has (5 on first run, 3 when replanning from inside the app).
    var total = 5
    var back: (() -> Void)?
    var skip: (() -> Void)?
}

private struct OnboardingChromeKey: EnvironmentKey { static let defaultValue = OnboardingChrome() }
private struct OnboardingRoomKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    /// The height an `OnboardingPage(fills: true)` leaves free below its content, for one view to take.
    var onboardingRoom: CGFloat {
        get { self[OnboardingRoomKey.self] }
        set { self[OnboardingRoomKey.self] = newValue }
    }
    var onboardingChrome: OnboardingChrome {
        get { self[OnboardingChromeKey.self] }
        set { self[OnboardingChromeKey.self] = newValue }
    }
}

/// One onboarding page as the prototypes lay it out (`.pad`: flex column, the action pinned `margin: auto 2px 26px`).
/// The column fills the screen below the status bar down to the bottom edge; when content is taller than the
/// screen (Spanish, large text, small phones) it scrolls and the action follows the content.
struct OnboardingPage<Content: View, Footer: View>: View {
    var horizontal: CGFloat = 16
    var top: CGFloat = 4
    var bottom: CGFloat = 26
    var minGap: CGFloat = 16
    /// TASK-029: no gap above the footer; the height the column leaves free is handed to the content as
    /// `onboardingRoom` (the week's gift tray grows by it). Inside the scroll view the column only ever gets its
    /// natural height, so a flexible view alone would not stretch.
    var fills = false
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    /// The column's height without the room handed out (fills only).
    @State private var natural: CGFloat?

    /// The home-indicator inset the page draws under (the room stops above it).
    @State private var homeInset: CGFloat = 0

    var body: some View {
        GeometryReader { screen in
            let room = fills ? max(0, screen.size.height - homeInset - (natural ?? screen.size.height)) : 0
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    content
                    if !fills { Spacer(minLength: minGap) }
                    footer
                }
                .padding(.horizontal, horizontal).padding(.top, top).padding(.bottom, bottom)
                .environment(\.onboardingRoom, room)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                    guard fills, abs((natural ?? -1) - (height - room)) > 0.5 else { return }
                    natural = height - room
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, minHeight: screen.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .background {
            if fills {
                GeometryReader { safe in
                    Color.clear.onAppear { homeInset = safe.safeAreaInsets.bottom }
                        .onChange(of: safe.safeAreaInsets.bottom) { _, inset in homeInset = inset }
                }
            }
        }
    }
}

/// `.steprow`: STEP n OF 5 (with a small back chevron in the left gutter) and, from step 3, the skip link.
struct OnboardingStepHeader: View {
    var size: CGFloat = 13
    @Environment(\.onboardingChrome) private var chrome
    @Environment(\.locale) private var locale
    private var copy: TrainingCopy { .init(locale: locale) }

    var body: some View {
        if let step = chrome.step {
            BBOnboard.StepRow(Text(verbatim: chrome.total == 5 ? copy.text("STEP %@ OF 5", String(step))
                                    : copy.text("STEP %@ OF %@", String(step), String(chrome.total))), size: size) {
                if let skip = chrome.skip {
                    // TASK-031: the skip link is a text link: a small key.
                    Button { skip() } label: { BBOnboard.SkipLink(Text(verbatim: copy.text("Skip. Guess for me."))) }
                        .buttonStyle(BBPressStyle()).contentShape(Rectangle().inset(by: -14))
                        .accessibilityIdentifier("onboarding.skip")
                }
            }
            .overlay(alignment: .leading) {
                if let back = chrome.back {
                    // DECISION: the mockups draw no back key; a 12 pt chevron sits in the 16 pt page gutter so the
                    // step label keeps its place, with a 44 pt hit area over it.
                    Button { back() } label: {
                        BBOnboard.Icon(.left, size: 12, stroke: 3.2).foregroundStyle(BBColor.dim)
                            .frame(width: 44, height: 44, alignment: .leading).padding(.leading, 1)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BBPressStyle()).bbKeySound(.back).offset(x: -15)
                    .accessibilityLabel(Text(verbatim: copy.text("Go back")))
                    .accessibilityIdentifier("onboarding.back")
                }
            }
        }
    }
}

/// The lime page action (`.btn`) with its label already localized. TASK-031: the step's big key clicks as the big
/// key (the style's level 1); a key whose press is a signature moment (the door kick) passes `.none` and cues its own.
struct OnboardingAction: View {
    let title: String
    var arrow = true
    var height: CGFloat = 60
    var fontSize: CGFloat = 24
    var key: BBKeySound = .big
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(verbatim: title) }
            .buttonStyle(BBOnboard.ActionStyle(height: height, fontSize: fontSize, arrow: arrow))
            .bbKeySound(key)
    }
}

/// The small round coach face beside a balloon (`.who`: 40 pt lime disc, 2.5 pt ink, `2 3 0 #000`, the idle
/// portrait at 240 % width, `margin: 4% 0 0 -65%`).
struct OnboardingCoachFace: View {
    let coach: String
    var size: CGFloat = 40
    var body: some View {
        // Percentages resolve against the box inside the border (Chrome draws the 2.5 pt border at 2 pt).
        let inner = size - 4, art = inner * 2.4
        BBColor.lime
            .overlay(alignment: .topLeading) {
                TrainingArt.coach(coach, "idle").scaledToFit().frame(width: art, height: art)
                    .offset(x: 2 - 0.65 * inner, y: 2 + 0.04 * inner)
            }
            .frame(width: size, height: size).clipShape(Circle())
        .overlay(Circle().strokeBorder(BBColor.ink, lineWidth: 2.5))
        .background(Circle().fill(Color.black).offset(x: 2, y: 3))
        .accessibilityHidden(true)
    }
}

