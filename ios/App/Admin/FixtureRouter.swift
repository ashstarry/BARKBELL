// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import SwiftUI

/// Every screen fixture by its name (`tools/gallery/fixtures.txt`, plus the `rest.*` Live Activity states), in the
/// order ShellRoot always tried them. One router for both doors: the `-ui-fixture <name>` launch argument (Debug,
/// screenshots and UI tests, `ShellRoot`) and the admin panel's "Every screen" browser (TASK-019).
@MainActor enum FixtureRouter {
    /// The launch argument that names a fixture.
    static let flag = "-ui-fixture"

    /// The fixture named in `arguments` (`[flag, name]`), with the environment ShellRoot gives it; nil when no fixture
    /// of that name exists.
    static func view(arguments: [String], cards: CardStore, training: TrainingStore, coach: CoachSession,
                     rest: RestSession, navigation: TrainingNavigation, rewards: RewardNavigation, locale: Locale)
        -> AnyView?
    {
        // TASK-021: a fixture never sounds (screenshots, UI tests and the admin browser alike); TASK-031: nor clicks.
        route(arguments: arguments, cards: cards, training: training, coach: coach, rest: rest, navigation: navigation,
              rewards: rewards, locale: locale).map { AnyView($0.soundEngine(.silent)) }
    }

    private static func route(arguments: [String], cards: CardStore, training: TrainingStore, coach: CoachSession,
                              rest: RestSession, navigation: TrainingNavigation, rewards: RewardNavigation, locale: Locale)
        -> AnyView?
    {
        guard let i = arguments.firstIndex(of: flag), arguments.indices.contains(i + 1) else { return nil }
        let name = arguments[i + 1]
        if name.hasPrefix("courtesy."), let fixture = CourtesyFixture.view(String(name.dropFirst("courtesy.".count))) {
            return AnyView(fixture.environment(cards).environment(training).environment(\.locale, locale))
        }
        // TASK-033: the admin page "Coach talk" (rest chatter and set talk), for its screenshot.
        if name.hasPrefix("admin."), let state = AdminChatterFixture.State(rawValue: String(name.dropFirst("admin.".count))) {
            return AnyView(AdminChatterFixture(state: state, spanish: locale.language.languageCode?.identifier == "es")
                .environment(\.locale, locale))
        }
        if name.hasPrefix("logger."), let state = LoggerFixture.State(rawValue: String(name.dropFirst("logger.".count))) {
            return AnyView(LoggerFixture(state: state).environment(training).environment(\.locale, locale))
        }
        if name.hasPrefix("logger."), let state = LoggerPairFixture.State(rawValue: String(name.dropFirst("logger.".count))) {
            return AnyView(LoggerPairFixture(state: state).environment(training).environment(\.locale, locale))  // b34
        }
        if let fixture = HomeFixture.view(arguments: arguments) {
            return AnyView(fixture.environment(training).environment(\.locale, locale))
        }
        if let fixture = PlanFixture.view(arguments: arguments) {
            // TASK-026: `plan.add` / `plan.workout` run over the sample gym, which needs the card store and the coach.
            return AnyView(fixture.environment(cards).environment(training).environment(coach).environment(\.locale, locale))
        }
        if name.hasPrefix("onboarding."),
           let state = OnboardingFixture.State(rawValue: String(name.dropFirst("onboarding.".count))) {
            return AnyView(OnboardingFixture(state: state).environment(training).environment(\.locale, locale))
        }
        if let fixture = GroupAFixture.view(arguments: arguments) {
            return AnyView(fixture.environment(cards).environment(training).environment(\.locale, locale))
        }
        if name.hasPrefix("packs."), let state = PacksFixture.State(rawValue: String(name.dropFirst("packs.".count))) {
            return AnyView(PacksFixture(state: state).environment(cards).environment(training).environment(\.locale, locale))
        }
        if let state = CardsFixture.State(name) {
            return AnyView(CardsFixture(state: state).environment(cards).environment(training).environment(\.locale, locale))
        }
        if let fixture = BodyGroupFixture.view(arguments: arguments) {
            return AnyView(fixture.environment(cards).environment(training).environment(coach).environment(rest)
                .environment(navigation).environmentObject(rewards).environment(\.locale, locale))
        }
        return nil
    }

    /// The fixture names the browser lists: the gallery's canonical list and the Live Activity states it leaves out.
    static func names(bundle: Bundle = .main) -> [String] {
        let listed = (bundle.url(forResource: "fixtures", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
            .split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        let rest = RestActivityFixture.State.allCases.map { "rest." + $0.rawValue }
        return (listed + rest).sorted()
    }
}
#endif
