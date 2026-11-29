// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import SwiftData
import BarkbellData
import DesignSystem
import CoachDirector

struct OnboardingScreen: View {
    var resuming = false
    var openSample: (() -> Void)? = nil
    /// A replan closed from its first step (nothing changed). Nil: `onFinish` (which closes the flow in the app).
    var onCancel: (() -> Void)? = nil
    var onFinish: () -> Void
    @Environment(TrainingStore.self) private var store
    @Environment(CoachSession.self) private var coaches
    @Query private var profiles: [UserProfile]
    @AppStorage("training.starterPending") private var starterPending = false
    @State private var draft = SetupDraft()
    @State private var ready = false
    @State private var finishing = false
    @State private var failed = false
    @State private var plan: [TrainingDay] = []
    @State private var previewLine: String?
    private var copy: TrainingCopy { .init(locale: Locale(identifier: draft.setup.languageCode)) }

    var body: some View {
        Group {
            if ready {
                OnboardingSteps(draft: $draft, plan: plan, line: previewLine, resuming: resuming,
                                openSample: openSample.map { sample in { try? SetupDraft.clear(); sample() } },
                                actions: .init(back: back, skip: skip, audition: audition, signed: signed,
                                               reveal: reveal, updatePlan: updatePlan, finish: finish))
            } else if failed {
                BBOutlinedButton("Try again") { restore() }
            } else { ProgressView() }
        }
        .background(BBColor.background.ignoresSafeArea()).foregroundStyle(BBColor.text)
        .environment(\.locale, copy.locale)
        .task { if !ready { restore() } }
        // TASK-013: the coach is confirmed ("Go with …"): start fetching their full voice for the setup language.
        .onChange(of: draft.step) { old, new in if old == .coach, new == .pact { coaches.voices.choose(coach: draft.setup.coachID, language: draft.setup.languageCode) } }
        .onChange(of: draft) { _, _ in
            guard ready, !finishing else { return }
            do { try draft.save() } catch { failed = true }
        }
        .alert("Couldn’t save your setup", isPresented: $failed) { Button("Close") {} }
    }

    private func signed() {
        guard !draft.setup.pactSigned else { draft.step = .calibrate; return }
        draft.setup.pactSigned = true
        draft.step = .calibrate
        Task { await RestNotifications.requestPermission() }
    }

    private func restore() {
        do {
            let profileID = resuming ? profiles.first?.id : nil
            let flow = SetupFlow(resuming: resuming)
            // TASK-024: a replan never resumes onto the splash, the coach or the pact (an older build's back key
            // could leave a draft there).
            if let saved = try? SetupDraft.load(), saved.resuming == resuming, saved.profileID == profileID,
               flow.allows(saved.step) {
                draft = saved
            } else {
                var setup = try store.existingSetup()
                if !resuming { setup.languageCode = Locale.preferredLanguages.first?.hasPrefix("es") == true ? "es" : "en-US" }
                // DECISION: a replan always opens on a plan step; a profile exists only after the pact was signed.
                if resuming { setup.pactSigned = true }
                draft = SetupDraft(setup: setup, step: flow.entry(remaining: setup.skippedSteps), resuming: resuming,
                                   profileID: profileID)
            }
            if draft.step == .week { plan = try store.previewWeek(draft.setup) }
            ready = true
        } catch { failed = true }
    }

    private func back() {
        switch SetupFlow(resuming: resuming).back(from: draft.step) {
        case .step(let step): draft.step = step
        case .close:
            // Back on a replan's first step: leave with the plan as it was.
            finishing = true
            try? SetupDraft.clear()
            (onCancel ?? onFinish)()
        case .none: break
        }
    }

    private func audition() {
        previewLine = coaches.audition(coachID: draft.setup.coachID, tier: draft.setup.tier, language: draft.setup.languageCode)
    }

    private func skip() {
        guard let number = draft.step.number, number >= 3, draft.setup.pactSigned else { return }
        draft.setup = store.guessedSetup(from: draft.setup, remaining: 6 - number)
        draft.step = .skip
    }

    private func updatePlan() { do { plan = try store.previewWeek(draft.setup) } catch { failed = true } }
    private func reveal() {
        if resuming { draft.setup.skippedSteps = 0 }
        if !resuming && draft.step == .venue { draft.setup.skippedSteps = 0 }
        do { plan = try store.previewWeek(draft.setup); draft.step = .week } catch { failed = true }
    }
    private func finish() {
        guard !finishing, draft.setup.pactSigned, !plan.isEmpty else { return }
        finishing = true
        if !resuming { starterPending = true }
        do {
            try store.completeSetup(draft.setup)
            try? SetupDraft.clear()
            onFinish()
        } catch {
            if !resuming { starterPending = false }
            finishing = false; failed = true
        }
    }
}

/// The flow's callbacks, so the same pages can run from the real store or from a screen fixture.
struct OnboardingActions {
    var back: () -> Void = {}
    var skip: () -> Void = {}
    var audition: () -> Void = {}
    var signed: () -> Void = {}
    var reveal: () -> Void = {}
    var updatePlan: () -> Void = {}
    var finish: () -> Void = {}
}

/// The page for the draft's current step, with the step header's back / skip wiring.
struct OnboardingSteps: View {
    @Binding var draft: SetupDraft
    var plan: [TrainingDay]
    var line: String?
    var resuming: Bool
    var openSample: (() -> Void)?
    var actions: OnboardingActions
    var gearOpen = false
    /// Screen fixtures only: the pact's thumbprint frozen mid-hold (0…1) or sealed (1).
    var pactHold: Double? = nil

    var body: some View {
        page
            .environment(\.onboardingChrome, chrome)
            .background(BBColor.background.ignoresSafeArea())
    }

    private var chrome: OnboardingChrome {
        let flow = SetupFlow(resuming: resuming)
        guard let number = flow.number(of: draft.step) else { return OnboardingChrome() }
        return OnboardingChrome(step: number, total: flow.total, back: flow.back(from: draft.step) == .none ? nil : actions.back,
                                skip: number >= 3 && flow == .firstRun ? actions.skip : nil)
    }

    @ViewBuilder private var page: some View {
        switch draft.step {
        case .opening: SetupOpening(openSample: openSample) { draft.step = .coach }
        case .coach: SetupCoachPicker(setup: $draft.setup, line: line, audition: actions.audition) { draft.step = .pact }
        case .pact: SetupPact(setup: $draft.setup, audition: actions.audition, signed: actions.signed, frozenHold: pactHold)
        case .focus: SetupFocus(setup: $draft.setup) { draft.step = .venue }
        case .calibrate: SetupCalibration(setup: $draft.setup) { draft.step = .focus }
        case .venue: SetupVenue(setup: $draft.setup, next: actions.reveal, gridOpen: gearOpen)
        case .skip: SetupSkip(setup: draft.setup, next: actions.reveal)
        case .week: SetupWeek(setup: $draft.setup, days: plan, resuming: resuming, update: actions.updatePlan, finish: actions.finish)
        }
    }
}
