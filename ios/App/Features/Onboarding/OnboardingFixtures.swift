// SPDX-License-Identifier: AGPL-3.0-only
// TASK-019: screen fixtures exist only in Debug and in the admin build (never in the normal Release app).
#if DEBUG || BARKBELL_ADMIN
import DesignSystem
import OpenGymCore
import SwiftUI

/// Screen fixtures for the first-run pages (DEBUG only: ShellRoot honours `-ui-fixture onboarding.<state>` under
/// `#if DEBUG`). Each state shows the real page with the mockup's choices so the simulator can be compared with the
/// reference render. Nothing is saved: the draft lives in this view only.
///
/// SEAM: the choices below are fixture data; the week preview comes from the real training store.
/// `-ui-fixture-device 390x844x47` lays the page out at another phone's size and status-bar height, scaled to fit.
struct OnboardingFixture: View {
    enum State: String, CaseIterable {
        case splash, coach, pact, chill, focus, calibrate, venue, gear, skip, week, resume
        // TASK-024: the pact's signature corner mid-hold and sealed; the venue's big-gym and home presets.
        case pactHold, pactSealed, venueGym, venueHome
        // TASK-029: the big gym with CABLES and every machine off; the venue step inside PLAN › NEW; the week with
        // three and six sessions.
        case venueOff, venueReplan, weekThree, weekSix
    }
    let state: State
    @Environment(TrainingStore.self) private var store
    @SwiftUI.State private var draft: SetupDraft?
    @SwiftUI.State private var plan: [TrainingDay] = []

    var body: some View {
        ZStack {
            BBColor.background.ignoresSafeArea()
            if let device = Self.deviceOverride {
                GeometryReader { screen in
                    let scale = min(screen.size.width / device.width, screen.size.height / device.height)
                    ZStack(alignment: .top) {
                        BBColor.background
                        content
                            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: device.top) }
                            .ignoresSafeArea()
                    }
                    .frame(width: device.width, height: device.height).clipped()
                    .scaleEffect(scale, anchor: .topLeading)
                }
                .ignoresSafeArea()
            } else {
                content
            }
        }
        .background(BBColor.background.ignoresSafeArea())
        .foregroundStyle(BBColor.text)
        // A container: without it the root identifier replaces the page's own (`onboarding.pact.stamp`, …).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fixture.onboarding." + state.rawValue)
        .task {
            guard draft == nil else { return }
            let made = Self.draft(state, store: store)
            if made.step == .week { plan = (try? store.previewWeek(made.setup)) ?? [] }
            draft = made
        }
    }

    @ViewBuilder private var content: some View {
        if let draft {
            OnboardingSteps(draft: Binding(get: { self.draft ?? draft }, set: { self.draft = $0 }), plan: plan, line: nil,
                            resuming: [.resume, .venueReplan].contains(state), openSample: nil,
                            actions: OnboardingActions(updatePlan: {
                                if let setup = self.draft?.setup { plan = (try? store.previewWeek(setup)) ?? [] }
                            }),
                            gearOpen: state == .gear,
                            pactHold: state == .pactHold ? 0.55 : state == .pactSealed ? 1 : nil)
        }
    }

    /// The mockup's choices for each page.
    static func draft(_ state: State, store: TrainingStore) -> SetupDraft {
        var setup = TrainingSetup()
        setup.coachID = "mack"
        setup.tier = "savage"
        setup.pactSigned = ![.coach, .pact, .chill, .splash, .pactHold, .pactSealed].contains(state)
        setup.goal = "build"
        setup.focusAreas = ["chest", "glutes", "legs", "shoulders"]
        setup.sex = "male"
        setup.weightUnit = "lb"
        setup.bodyweightKg = Mass(165, unit: .lb).kilograms
        setup.experience = "intermediate"
        store.chooseVenue("apartment", in: &setup)
        setup.trainingDays = [1, 2, 4, 5]
        setup.cardioPreference = "little"
        let step: SetupStep
        switch state {
        case .splash: step = .opening
        case .coach: step = .coach
        case .pact, .pactHold, .pactSealed: step = .pact
        case .chill: step = .pact; setup.tier = "chill"
        case .focus: step = .focus
        case .calibrate: step = .calibrate
        case .venue, .gear: step = .venue
        case .venueGym: step = .venue; store.chooseVenue("gym", in: &setup)
        case .venueHome: step = .venue; store.chooseVenue("home", in: &setup)
        case .venueOff:
            step = .venue; store.chooseVenue("gym", in: &setup)
            VenueTag.cables.toggle(in: &setup)
            var last: [String]?
            VenueMachines.toggle(in: &setup, last: &last)
        case .venueReplan: step = .venue
        case .weekThree: step = .week; setup.trainingDays = [1, 3, 5]
        case .weekSix: step = .week; setup.trainingDays = [1, 2, 3, 4, 5, 6]
        case .skip: step = .skip; setup = store.guessedSetup(from: setup, remaining: 3)
        case .week, .resume: step = .week
        }
        return SetupDraft(setup: setup, step: step, resuming: [.resume, .venueReplan].contains(state), profileID: nil)
    }

    static var deviceOverride: (width: CGFloat, height: CGFloat, top: CGFloat)? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-ui-fixture-device"), args.indices.contains(i + 1) else { return nil }
        let parts = args[i + 1].split(separator: "x").compactMap { Double($0) }
        guard parts.count == 3 else { return nil }
        return (parts[0], parts[1], parts[2])
    }
}
#endif
