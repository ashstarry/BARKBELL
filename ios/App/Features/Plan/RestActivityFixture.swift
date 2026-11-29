// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import ActivityKit
import DesignSystem
import SwiftUI

/// DEBUG fixture for the rest Live Activity (`-ui-fixture rest.<state>`, routed through `PlanFixture.view`): starts
/// the real activity with fixture content so the lock screen, the compact / minimal island and the expanded island can
/// be screenshotted in any language and coach without walking through a workout.
///
/// SEAM: the captions are fixture lines in the director's format (`{seconds}` / `{overtime}` tokens), not the director.
struct RestActivityFixture: View {
    enum State: String, CaseIterable {
        /// Mack, English, 60 s of rest left.
        case running
        /// Mack, English, 2:18 over.
        case over
        /// Roxie, Spanish, 45 s left.
        case esRunning = "es-running"
        /// Rocco, Spanish, over.
        case esOver = "es-over"
        /// Vera, English, the longest caption, 90 s left.
        case long
    }
    let state: State
    @SwiftUI.State private var issue = ""

    var body: some View {
        VStack(spacing: 12) {
            BBPageTitle(Text(verbatim: "REST FIXTURE"))
            Text(verbatim: state.rawValue).font(BBFont.face(.mono(800), 15))
            if !issue.isEmpty { Text(verbatim: issue).font(BBFont.face(.barlow(700), 14)).foregroundStyle(BBColor.red) }
        }
        .foregroundStyle(BBColor.text)
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(BBColor.background.ignoresSafeArea())
        .accessibilityIdentifier("fixture.rest." + state.rawValue)
        .task { await start() }
    }

    private func start() async {
        for activity in Activity<BarkbellRestAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
        let now = Date()
        let (coach, language, left, running, overdue): (String, String, TimeInterval, String, String) = switch state {
        case .running: ("mack", "en", 60, "Reloading: {seconds} on clock, recruit.", "{overtime} over, recruit. Step under.")
        case .over: ("mack", "en", -138, "Reloading: {seconds} on clock, recruit.", "{overtime} over, recruit. Step under.")
        case .esRunning: ("roxie", "es", 45, "Quedan {seconds}. Ni se te ocurra sacar el celular.", "{overtime} de más. La barra no se levanta sola.")
        case .esOver: ("rocco", "es", -75, "Respira. {seconds} y volvemos.", "{overtime} de más, campeón. El banco no es tu sofá.")
        case .long: ("vera", "en", 90, "Breathe. You have {seconds} to stop scrolling and start remembering why the bar is loaded.",
                     "{overtime} past the bell. The bar has been waiting longer than your group chat.")
        }
        let deadline = now.addingTimeInterval(left)
        let content = BarkbellRestAttributes.ContentState(
            start: deadline.addingTimeInterval(-90), deadline: deadline, overtime: left <= 0, nearEnd: false,
            coach: coach, language: language,
            restLine: language == "es" ? "Recupera el aire." : "Catch your breath.",
            lateLine: language == "es" ? "Hora de la siguiente serie." : "Time for your next set.",
            runningCaption: .init(running), overdueCaption: .init(overdue))
        do {
            _ = try Activity.request(attributes: BarkbellRestAttributes(workoutID: UUID()),
                                     content: ActivityContent(state: content, staleDate: left > 0 ? deadline : nil), pushType: nil)
        } catch { issue = String(describing: error) }
    }
}
#endif
