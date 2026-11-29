// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import DesignSystem
import SwiftUI

/// DEBUG fixtures of the courtesy moments (`-ui-fixture courtesy.<state>`, routed by `ShellRoot`). Each moment is
/// drawn by the real `CourtesyHost` over the Train home fixture; the coach can be changed with `-ui-fixture-coach`.
///
/// `journey` is the UI test's harness: the real `CourtesyQueue` and `CourtesyRules` with fixture facts and a fixture
/// clock (`-courtesy-now <ISO 8601>`), state kept in its own defaults suite between launches with `-courtesy-keep`.
/// `-courtesy-scenario rating` (8+ workouts, 14+ days, a record: "Close result" asks at a result close) or
/// `milestone` (the 10th workout and the Health hint both due: the Train landing asks).
struct CourtesyFixture: View {
    enum State: String, CaseIterable {
        case rating, whatsNew
        case milestoneFirstWorkout, milestone10, milestone50, milestone100, milestoneRecord, milestoneThreeStar, milestoneYear
        case hintWatch, hintHealth, hintWidget, hintNotifications, hintLockScreen
        // TASK-014 Part C: the icon-unlock moment.
        case iconDay7, iconDay30, iconDay100, iconDay365, iconPerfectMonth, iconLegendary
        case howtoWidget, howtoLockScreen
        case shareStory, shareSquare, shareSheet
        case journey
    }

    static func view(_ name: String) -> AnyView? {
        State(rawValue: name).map { AnyView(CourtesyFixture(state: $0)) }
    }

    let state: State
    @SwiftUI.State private var queue: CourtesyQueue?
    @Environment(\.locale) private var locale

    static var coach: String { argument("-ui-fixture-coach") ?? "mack" }
    static func argument(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: name), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
    }

    var body: some View {
        switch state {
        case .howtoWidget, .howtoLockScreen:
            HomeFixture(state: .default)
                .sheet(isPresented: .constant(true)) {
                    CourtesyHowToPanel(topic: state == .howtoWidget ? .widget : .lockScreen).environment(\.locale, locale)
                }
        case .shareStory, .shareSquare:
            ZStack {
                Color(bbRGB: 0x2A2A33).ignoresSafeArea()
                ShareCardView(model: Self.shareModel(locale: locale, milestone: state == .shareSquare),
                              ratio: state == .shareStory ? .story : .square)
                    .environment(\.dynamicTypeSize, .large)
                    .accessibilityIdentifier("courtesy.share.card")
            }
        case .shareSheet:
            HomeFixture(state: .default)
                .sheet(isPresented: .constant(true)) {
                    ShareCardSheet(model: Self.shareModel(locale: locale, milestone: false)).environment(\.locale, locale)
                }
        default:
            HomeFixture(state: .default)
                .overlay {
                    if let queue {
                        CourtesyHost(queue: queue, coachID: Self.coach, open: { _ in }, wearIcon: { _ in })
                    }
                }
                .overlay(alignment: .top) { if state == .journey { journeyKeys } }
                .onAppear(perform: start)
        }
    }

    /// A record for one coach, the 10th workout for the square.
    static func shareModel(locale: Locale, milestone: Bool) -> ShareCardModel {
        let copy = TrainingCopy(locale: locale)
        if milestone { return .milestone(.workouts10, coachID: coach, copy: copy) }
        return .record(exercise: copy.spanish ? "Sentadilla con barra" : "Barbell squat", line: "120 kg × 5",
                       coachID: coach, copy: copy)
    }

    private var moment: CourtesyMoment? {
        switch state {
        case .rating: .rating
        case .whatsNew: .whatsNew(version: CourtesyConfig.appVersion)
        case .milestoneFirstWorkout: .milestone(.firstWorkout)
        case .milestone10: .milestone(.workouts10)
        case .milestone50: .milestone(.workouts50)
        case .milestone100: .milestone(.workouts100)
        case .milestoneRecord: .milestone(.firstRecord)
        case .milestoneThreeStar: .milestone(.firstThreeStar)
        case .milestoneYear: .milestone(.pactYear)
        case .hintWatch: .hint(.watch)
        case .hintHealth: .hint(.health)
        case .hintWidget: .hint(.widget)
        case .hintNotifications: .hint(.notifications)
        case .hintLockScreen: .hint(.lockScreen)
        case .iconDay7: .iconUnlock(AppIconChoice.day7.rawValue)
        case .iconDay30: .iconUnlock(AppIconChoice.day30.rawValue)
        case .iconDay100: .iconUnlock(AppIconChoice.day100.rawValue)
        case .iconDay365: .iconUnlock(AppIconChoice.day365.rawValue)
        case .iconPerfectMonth: .iconUnlock(AppIconChoice.perfectMonth.rawValue)
        case .iconLegendary: .iconUnlock(AppIconChoice.legendary.rawValue)
        default: nil
        }
    }

    private func start() {
        guard queue == nil else { return }
        let suite = "courtesy.fixture." + (state == .journey ? "journey" : "moment")
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        if state != .journey || !ProcessInfo.processInfo.arguments.contains("-courtesy-keep") {
            defaults.removePersistentDomain(forName: suite)
        }
        let made = CourtesyQueue(defaults: defaults, config: CourtesyConfig(supportEmail: "", appStoreID: "1"),
                                 whatsNew: .bundled)
        queue = made
        if let moment {
            made.present(moment, CourtesyFacts(now: CourtesyQueue.clock()))
            return
        }
        // The journey: a launch, then the scenario's own place.
        made.launched()
        let scenario = Self.argument("-courtesy-scenario") ?? "rating"
        made.gather = { place, _ in Self.journeyFacts(place, scenario: scenario) }
        if scenario == "milestone" {
            // The 10th finished workout was just reached (the previous look saw 9).
            CourtesyRules.observe(&made.fixtureState, finishedWorkouts: 9, hasRecord: true)
            Task { await made.ask(.trainLanding, workout: nil) }
        }
    }

    static func journeyFacts(_ place: CourtesyPlace, scenario: String) -> CourtesyGathered {
        let now = CourtesyQueue.clock()
        var facts = CourtesyFacts(now: now)
        facts.place = place
        facts.appVersion = CourtesyConfig.appVersion
        facts.pactSignedAt = Calendar.current.date(byAdding: .day, value: -30, to: now)
        facts.hasAppStoreID = true
        facts.healthConnected = scenario != "milestone"
        facts.widgetAdded = true
        if scenario == "milestone" {
            facts.finishedWorkouts = 10
        } else {
            facts.finishedWorkouts = 12
            facts.happyMoment = place == .resultClosed
        }
        return CourtesyGathered(facts: facts, hasRecord: true)
    }

    /// The harness's one key: close a (record) workout's result.
    private var journeyKeys: some View {
        Button {
            guard let queue else { return }
            Task { await queue.ask(.resultClosed, workout: UUID()) }
        } label: {
            Text(verbatim: "Close result").font(BBFont.face(.barlow(800), 13, relativeTo: .caption))
                .padding(.horizontal, 10).padding(.vertical, 6).background(BBColor.chip, in: Capsule())
        }
        .buttonStyle(BBPressStyle())
        .padding(.top, 54)
        .accessibilityIdentifier("courtesy.journey.closeResult")
    }
}

extension CourtesyQueue {
    /// Fixtures only: edit the stored state directly.
    var fixtureState: CourtesyState {
        get { state }
        set { replaceState(newValue) }
    }
}
#endif
