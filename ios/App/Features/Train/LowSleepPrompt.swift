// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import DesignSystem
import SwiftData
import SwiftUI

/// The low-sleep care moment (`docs/05` §8.5, `docs/02` §5.24): when last night's watch sleep was under six hours
/// and the athlete taps start, the coach steps in — caring, never mocking — with the measured sleep, a main key
/// "Rest today" and a second key "Train anyway, 25 % lighter". At most once a day (the store forgets the prompt
/// once a choice is made).
///
/// Use: wrap the home and pass its start action through `gate` —
/// `LowSleepGate { gate in HomeSurface(…, start: gate { …start… }) }`.
struct LowSleepGate<Content: View>: View {
    @ViewBuilder let content: (_ gate: @escaping (@escaping () -> Void) -> () -> Void) -> Content
    @Environment(TrainingStore.self) private var training
    @Environment(CoachSession.self) private var coach
    @Query private var profiles: [UserProfile]
    @State private var moment = MomentState()
    @State private var showing = false
    private var stage: LowSleepMoment.Stage? { moment.stage }
    @State private var pending = PendingStart()

    var body: some View {
        content(gate)
            .fullScreenCover(isPresented: $showing, onDismiss: runPending) {
                // The stage is read through an observed object: a cover's content can be built before a plain
                // state change reaches it (it then showed an empty, opaque cover).
                MomentHost(state: moment, coachID: profiles.first?.coachID ?? "mack", actions: actions(for:))
                    .presentationBackground(.clear)
            }
            #if DEBUG
            .task { await autostart() }
            #endif
    }

    /// The start action, or — on a low-sleep day still waiting for its choice — the care moment first.
    private func gate(_ start: @escaping () -> Void) -> () -> Void {
        let gated = {
            guard case .prompt(let minutes) = training.lowSleep.prompt else { start(); return }
            pending.start = start
            let line = coach.send(.sleepPrompt(minutes: minutes))?.text
            present(.ask(minutes: minutes, line: line ?? ""))
        }
        pending.last = gated
        return gated
    }

    private func present(_ next: LowSleepMoment.Stage?) {
        // The moment draws its own entrance; the cover itself appears without the system slide.
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            if let next { moment.stage = next; showing = true } else { showing = false }
        }
    }

    private func actions(for current: LowSleepMoment.Stage) -> LowSleepMoment.Actions {
        LowSleepMoment.Actions(
            rest: { choose(.restToday, minutes: current.minutes) },
            lighter: { choose(.trainLighter, minutes: current.minutes) },
            start: { coach.endPresentation(); present(nil) },
            close: {
                // Waving the moment away leaves the choice open; the next start asks again.
                pending.start = nil
                coach.endPresentation()
                present(nil)
            })
    }

    private func choose(_ choice: LowSleepDay.Choice, minutes: Int) {
        let chosen = (try? training.chooseLowSleep(choice, coach: coach)) ?? false
        let line = chosen ? coach.current?.text : nil
        if choice == .restToday {
            pending.start = nil
            present(.rested(minutes: minutes, line: line ?? ""))
        } else {
            present(.lighter(minutes: minutes, line: line ?? ""))
        }
    }

    /// After the cover is gone: open the workout the athlete chose to train lighter in.
    private func runPending() {
        guard let start = pending.start, case .trainLighter = training.lowSleep.choice(on: AppClock.now()) else { pending.start = nil; return }
        pending.start = nil
        start()
    }

    #if DEBUG
    /// `-ui-fixture-autostart [rest|lighter|go]`: press start once the screen is up (and then pick), so the real
    /// gate, store and coach can be shot without a UI test.
    private func autostart() async {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-ui-fixture-autostart") else { return }
        let pick = args.indices.contains(i + 1) ? args[i + 1] : ""
        try? await Task.sleep(for: .seconds(1.5))
        pending.last?()
        guard ["rest", "lighter", "go"].contains(pick), case .ask(let minutes, _)? = stage else { return }
        try? await Task.sleep(for: .seconds(2.5))
        choose(pick == "rest" ? .restToday : .trainLighter, minutes: minutes)
        guard pick == "go" else { return }
        try? await Task.sleep(for: .seconds(2.5))
        coach.endPresentation(); present(nil)
    }
    #endif
}

/// The moment's current stage, observed by the cover's content.
@Observable private final class MomentState {
    var stage: LowSleepMoment.Stage?
}

private struct MomentHost: View {
    let state: MomentState
    let coachID: String
    let actions: (LowSleepMoment.Stage) -> LowSleepMoment.Actions
    var body: some View {
        if let current = state.stage {
            LowSleepMoment(stage: current, coachID: coachID, actions: actions(current)).id(current.id)
        }
    }
}

/// Holds the start action across the presentation (not observed: changing it never redraws the home).
private final class PendingStart {
    var start: (() -> Void)?
    var last: (() -> Void)?
}

/// The full-screen care moment in its three stages, drawn with `BBCoachInterrupt` (care style: the coach's caring
/// pose from the bottom-right, a big balloon with the line, the flat veil) plus the sleep sticker and the keys.
struct LowSleepMoment: View {
    enum Stage: Identifiable, Equatable {
        /// The question: rest or train lighter.
        case ask(minutes: Int, line: String)
        /// The answer after "Rest today".
        case rested(minutes: Int, line: String)
        /// The answer after "Train anyway": the key opens the workout.
        case lighter(minutes: Int, line: String)
        var id: String {
            switch self { case .ask: "ask"; case .rested: "rested"; case .lighter: "lighter" }
        }
        var minutes: Int {
            switch self { case .ask(let m, _), .rested(let m, _), .lighter(let m, _): m }
        }
        var line: String {
            switch self { case .ask(_, let l), .rested(_, let l), .lighter(_, let l): l }
        }
    }
    struct Actions {
        var rest: () -> Void = {}
        var lighter: () -> Void = {}
        var start: () -> Void = {}
        var close: () -> Void = {}
    }
    let stage: Stage
    let coachID: String
    let actions: Actions
    @Environment(\.locale) private var locale

    private func copy(_ key: String, _ values: String...) -> String {
        TrainingCopy(locale: locale).text(key, values)
    }
    private var sleep: String { CoachTime.render(token: "sleep", value: Double(stage.minutes)) ?? "" }
    private var line: String {
        if !stage.line.isEmpty { return stage.line }
        switch stage {
        case .ask: return copy("lowsleep.fact", sleep)
        case .rested: return copy("lowsleep.home_rest_done")
        case .lighter: return copy("lowsleep.logger_tag")
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            BBCoachInterrupt(
                style: .care, line: line,
                hint: hint.map { Text(verbatim: $0) },
                placement: BBInterruptPlacement(edge: .bottomTrailing, angle: 0),
                portraitFace: TrainingArt.headBounds(coachID, "care"), onDismiss: actions.close
            ) {
                TrainingArt.coach(coachID, "care").scaledToFit()
            } actions: {
                keys
            }
            .accessibilityIdentifier("lowSleep." + stage.id)
            // Under the (veiled) header, above the balloon (which starts 300 pt below the mockup's 48 pt status row).
            sticker
                .padding(.leading, 18).padding(.top, 140)
                .allowsHitTesting(false)
        }
    }

    private var hint: String? {
        switch stage {
        case .rested: copy("Tap anywhere")
        default: nil
        }
    }

    private var sticker: some View {
        let title: String, detail: String
        switch stage {
        case .ask: (title, detail) = (copy("lowsleep.title"), copy("lowsleep.fact", sleep))
        case .rested: (title, detail) = (copy("lowsleep.cta_rest"), copy("lowsleep.cta_rest_sub"))
        case .lighter: (title, detail) = (copy("lowsleep.logger_tag"), copy("lowsleep.fact", sleep))
        }
        return BBBodySticker(title: Text(verbatim: title), detail: Text(verbatim: detail), angle: -3)
            .fixedSize()
            .accessibilityIdentifier("lowSleep.fact")
    }

    @ViewBuilder private var keys: some View {
        switch stage {
        case .ask:
            BBCareKeys(note: Text(verbatim: copy("lowsleep.cta_rest_sub"))) {
                Button(action: actions.rest) { Text(verbatim: copy("lowsleep.cta_rest")) }
                    .buttonStyle(BBActionButtonStyle(arrow: nil))
                    .accessibilityIdentifier("lowSleep.rest")
            } secondary: {
                Button(action: actions.lighter) { Text(verbatim: copy("lowsleep.cta_push")) }
                    .buttonStyle(BBButtonStyle(ghost: .init(height: 48, fontSize: 17)))
                    .accessibilityIdentifier("lowSleep.lighter")
            }
        case .rested:
            EmptyView()
        case .lighter:
            BBCareKeys(note: nil) {
                // TASK-031: this key starts the workout: START's bell is its sound.
                Button(action: actions.start) { Text(verbatim: copy("Start workout")) }
                    .buttonStyle(BBActionButtonStyle()).bbKeySound(.none)
                    .accessibilityIdentifier("lowSleep.start")
            } secondary: { EmptyView() }
        }
    }
}

/// The logger's one marker on a "train lighter" day (SEAM for the logger group: place it in the logger's header).
struct LowSleepLoggerTag: View {
    /// The workout's start; the tag shows only when that day's choice was "train lighter".
    let day: Date
    @Environment(TrainingStore.self) private var training
    @Environment(\.locale) private var locale
    @Environment(\.lowSleepTagForced) private var forced
    var body: some View {
        if forced || training.lowSleep.choice(on: day) == .trainLighter {
            BBSleepTag(Text(verbatim: TrainingCopy(locale: locale).text("lowsleep.logger_tag")))
                .accessibilityIdentifier("logger.lowSleepTag")
        }
    }
}

private struct LowSleepTagForcedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// DEBUG fixtures only (`sleep.tag`): draw the logger's lighter-today tag without a low-sleep day in the store.
    var lowSleepTagForced: Bool {
        get { self[LowSleepTagForcedKey.self] }
        set { self[LowSleepTagForcedKey.self] = newValue }
    }
}

private extension TrainingCopy {
    func text(_ key: String, _ values: [String]) -> String {
        let format = text(key)
        return values.isEmpty ? format : String(format: format, locale: locale, arguments: values)
    }
}
