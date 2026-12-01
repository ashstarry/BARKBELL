// SPDX-License-Identifier: AGPL-3.0-only
// TASK-019: screen fixtures exist only in Debug and in the admin build (never in the normal Release app).
#if DEBUG || BARKBELL_ADMIN
import BarkbellData
import DesignSystem
import SwiftData
import SwiftUI

/// DEBUG screen fixtures of the body / settings / low-sleep group (ShellRoot honours `-ui-fixture body.<state>`,
/// `settings.<state>` and `sleep.<state>` under `#if DEBUG`). Overrides: `-ui-fixture-coach <id>`,
/// `-ui-fixture-female`, `-ui-fixture-picture <n>` (the state's n-th picture, 0 = the first; `BodyArt.pictures`),
/// `-ui-fixture-device WxHxTop` (lay out at another phone's size, scaled to fit).
///
/// - `body.default` = `b5_body_settings.html` left phone; `body.<mood>` (fresh, praise, asleep, stone, upperOff,
///   vacation), `body.turned` (TURN pressed), `body.nogoal` (no weekly cardio goal) are designed from it;
///   `body.weight` (the weight sheet, no entries yet) and `body.weightlog` (the sheet with five entries and the
///   30-day line, height and body fat from Apple Health: b29 S1); `body.bottom` (b29 A2: scrolled to the muscle map)
///   and `body.freshBottom` (A3: a new user, nothing yet).
/// - `settings.<state>`: the page and each detail page (`SettingsFixtures.swift`).
/// - `sleep.prompt`, `sleep.rest`, `sleep.lighter`: the low-sleep care moment over the home fixture;
///   `sleep.tag`: the logger with the "25 % lighter" marker where the logger group would put it.
/// - `body.real`, `settings.real`, `sleep.live`: the real screens over the four-week sample gym (`DemoSeed`, in the
///   in-memory `-shell-testing` store); `sleep.live` forces a 280-minute night (add `-ui-fixture-autostart rest|lighter|go`).
///
/// SEAM: the fixed content (numbers, lines, statuses) is the mockup's, not the stores'.
enum BodyGroupFixture {
    static func argument(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: name), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
    }
    static var coach: String { argument("-ui-fixture-coach") ?? "mack" }
    static var female: Bool { ProcessInfo.processInfo.arguments.contains("-ui-fixture-female") }
    static var picture: Int { argument("-ui-fixture-picture").flatMap(Int.init) ?? 0 }

    static func view(arguments: [String]) -> AnyView? {
        guard let i = arguments.firstIndex(of: "-ui-fixture"), arguments.indices.contains(i + 1) else { return nil }
        let name = arguments[i + 1]
        let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let view: AnyView
        switch (parts[0], parts[1]) {
        case ("body", "real"): view = AnyView(Tabbed(tab: .body) { SampleGym { BodyScreen(profile: $0) } })
        case ("settings", "real"): view = AnyView(SampleGym { profile in SettingsScreen(profile: profile) {} })
        case ("sleep", "live"): view = AnyView(LiveSleep())
        case ("body", let state):
            guard let fixture = BodyFixture(state: state) else { return nil }
            view = AnyView(Tabbed(tab: .body) { fixture })
        case ("settings", let state):
            #if DEBUG || BARKBELL_ADMIN
            guard let fixture = SettingsFixtures.view(state) else { return nil }
            view = fixture
            #else
            return nil
            #endif
        case ("sleep", "tag"): view = AnyView(SleepTagFixture())
        case ("sleep", let state):
            guard ["prompt", "rest", "lighter"].contains(state) else { return nil }
            view = AnyView(SleepFixture(state: state))
        default: return nil
        }
        return AnyView(Emulated { view }.accessibilityIdentifier("fixture." + name))
    }
}

/// `-ui-fixture-device WxHxTop`: lays the screen out at another phone's size and safe-area top, scaled to fit.
private struct Emulated<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        if let device = LoggerFixture.deviceOverride {
            GeometryReader { screen in
                let scale = min(screen.size.width / device.width, screen.size.height / device.height)
                content.padding(.top, device.top).padding(.bottom, 34)
                    .environment(\.bbInterruptSafeTop, device.top)
                    .background(BBColor.background)
                    .frame(width: device.width, height: device.height).clipped()
                    .scaleEffect(scale, anchor: .topLeading)
            }
            .ignoresSafeArea()
        } else {
            content.background(BBColor.background.ignoresSafeArea())
        }
    }
}

/// A tab's page with the real tab bar under it.
private struct Tabbed<Content: View>: View {
    @State var tab: BBTab
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) {
            content.frame(maxHeight: .infinity)
            BBTabBar(selection: $tab)
        }
    }
}

/// 07A with the mockup's content (male figure, legs asleep 18 days, Mack, 20 / 40 cardio minutes).
private struct BodyFixture: View {
    let mood: BodyModel.Mood
    let turnedStart: Bool
    let goal: Int
    /// The weight sheet: nil = closed, false = no entries, true = with entries.
    let weightSheet: Bool?
    /// b29: the page scrolled to its foot (A2, A3) and the new user's empty numbers (A3).
    let bottom: Bool
    let empty: Bool
    @State private var turned = false
    @Environment(\.locale) private var locale

    init?(state: String) {
        weightSheet = state == "weight" ? false : state == "weightlog" ? true : nil
        bottom = ["bottom", "freshBottom"].contains(state)
        empty = state == "freshBottom"
        switch state {
        case "default", "weight", "weightlog", "bottom": mood = .asleep; turnedStart = false; goal = 40
        case "freshBottom": mood = .fresh; turnedStart = false; goal = 40
        case "turned": mood = .asleep; turnedStart = true; goal = 40
        case "nogoal": mood = .asleep; turnedStart = false; goal = 0
        default:
            guard let m = BodyModel.Mood(rawValue: state) else { return nil }
            mood = m; turnedStart = false; goal = 40
        }
    }

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        let days = [BodyModel.Mood.asleep: 18, .stone: 25, .upperOff: 9, .vacation: 16, .onARoll: 5, .cardioDusty: 15][mood] ?? 0
        let model = BodyModel(
            female: BodyGroupFixture.female, mood: mood, days: days, coachID: BodyGroupFixture.coach,
            line: copy.text("body.line." + mood.rawValue), cardioMinutes: mood == .fresh ? 0 : 20, cardioGoal: goal,
            stats: empty ? [
                .init(id: "weight", label: copy.text("WEIGHT · 7-DAY AVG"), value: "—"),
                .init(id: "bmi", label: copy.text("body.stat.bmi"), value: "—"),
                .init(id: "fat", label: copy.text("body.stat.fat"), value: "—"),
            ] : [
                .init(id: "weight", label: copy.text("WEIGHT · 7-DAY AVG"), value: "168.4", unit: "lb", change: "\u{2212}0.6",
                      trace: Self.trace),
                .init(id: "bmi", label: copy.text("body.stat.bmi"), value: "24.2", change: "\u{2212}0.1",
                      trace: Self.trace.map { $0 * 0.45359237 / (1.778 * 1.778) }, minPad: 0.05),
                .init(id: "fat", label: copy.text("body.stat.fat"), value: "18.2", unit: "%", change: "\u{2212}0.3",
                      trace: Self.fat),
            ],
            records: [
                lift("squat", "BEST SQUAT", "265", 1), lift("bench", "BEST BENCH", "185", 2),
                lift("deadlift", "BEST DEADLIFT", "315", 2), lift("press", "body.best.press", "115", 1),
            ],
            muscles: empty ? BodyModel.muscles([:], copy: copy) : BodyModel.Muscles(states: Self.muscles, keys: [
                (.recovering, [copy.text("muscle.chest"), copy.text("muscle.frontDelts"), copy.text("muscle.triceps")].joined(separator: "\u{00A0}· ")),
                (.ready, [copy.text("muscle.back"), copy.text("muscle.biceps"), copy.text("muscle.abs")].joined(separator: "\u{00A0}· ")),
                (.dusty, [copy.text("muscle.quads"), copy.text("muscle.hamstrings"), copy.text("muscle.glutes"), copy.text("muscle.calves")].joined(separator: "\u{00A0}· ")),
            ]),
            picture: BodyGroupFixture.picture)
        BodySurface(model: model, turned: $turned)
            .environment(\.bodyScrollsToFoot, bottom)
            .onAppear { turned = turnedStart }
            .loggerPaperSheet(isPresented: weightSheet != nil, onDismiss: {}) {
                BodyWeightSheet(unit: "lb", entries: weightSheet == true ? entries : [], trace: weightSheet == true ? Self.trace : [],
                                height: weightSheet == true ? .init(text: "5 ft 10 in", fromHealth: true) : nil,
                                bodyFat: weightSheet == true ? .init(text: "18.2 %", fromHealth: true) : nil)
            }
    }

    private func lift(_ id: String, _ key: String, _ value: String, _ level: Int) -> BodyModel.Record {
        let copy = TrainingCopy(locale: locale)
        let words = ["strength.level.beginner", "strength.level.novice", "strength.level.intermediate",
                     "strength.level.advanced", "strength.level.elite"]
        return .init(id: id, label: copy.text(key), value: empty ? "—" : value, unit: empty ? "" : "lb", gold: !empty,
                     level: empty ? (nil, nil) : (words[level], level))
    }

    /// The mock-up's muscles: upper body hit yesterday, legs asleep 18 days.
    static let muscles: [String: MuscleState] = [
        "chest": .recovering, "front-delts": .recovering, "side-delts": .recovering, "rear-delts": .recovering,
        "triceps": .recovering, "biceps": .ready, "lats": .ready, "upper-back": .ready, "trapezius": .ready,
        "forearm": .ready, "abs": .ready, "obliques": .ready, "serratus": .ready, "lower-back": .dusty,
        "gluteal": .dusty, "quadriceps": .dusty, "hamstring": .dusty, "calves": .dusty, "tibialis": .dusty,
        "adductors": .dusty, "hip-flexors": .dusty,
    ]
    /// 18 days of body fat (%).
    static let fat: [Double] = [18.8, 18.7, 18.9, 18.6, 18.6, 18.7, 18.5, 18.5, 18.6, 18.4, 18.4, 18.3, 18.5, 18.3, 18.2, 18.3,
                                18.1, 18.2]

    /// 18 days of a gently wandering weight (lb).
    static let trace: [Double] = [169.6, 169.4, 169.8, 169.2, 169.0, 169.3, 168.9, 168.8, 169.1, 168.6, 168.7, 168.4,
                                  168.9, 168.5, 168.3, 168.6, 168.2, 168.4]
    private var entries: [BodyWeightSheet.Entry] {
        let calendar = Calendar(identifier: .gregorian)
        let values = ["168.4", "168.2", "168.6", "168.3", "168.5"]
        return values.enumerated().map { i, value in
            let date = calendar.date(byAdding: .day, value: -i, to: .now)!
            return BodyWeightSheet.Entry(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", i))!, date: date.formatted(.dateTime.locale(locale).weekday(.abbreviated).month(.abbreviated).day()),
                                         value: value)
        }
    }
}

/// The low-sleep care moment over the home fixture, with lines from the coach's real pack (Mack or Roxie, SAVAGE).
private struct SleepFixture: View {
    let state: String
    @Environment(\.locale) private var locale
    var body: some View {
        let es = locale.language.languageCode?.identifier == "es"
        let roxie = BodyGroupFixture.coach == "roxie"
        let line: String = switch (state, roxie) {
        case ("prompt", false): es ? "¡¿4h 40m?! ¡Tank duerme más antes del desayuno! ¡A casa!" : "4h 40m?! Tank sleeps more before breakfast! Go home, rookie!"
        case ("prompt", true): es ? "¡¿4h 40m?! ¡Mis amplis descansan más que tú! ¡A dormir!" : "4h 40m?! My amps get more rest than you! Bed!"
        case ("rest", false): es ? "¡Por fin una decisión inteligente! La racha queda intacta. ¡Vete antes de que me ponga sentimental!"
            : "Finally, a smart decision! Streak's untouched. Now go, before I get sentimental!"
        case ("rest", true): es ? "¡¿De verdad me hiciste caso?! Racha a salvo. No te pongas cursi: ¡a dormir!"
            : "Whoa, you actually listened?! Streak's safe. Don't get mushy about it—go sleep!"
        case (_, false): es ? "¡Terco como Tank con correa! Un cuarto menos, cero récords." : "Stubborn as Tank on a leash! Quarter off, no records!"
        case (_, true): es ? "¡¿Te quedas?! Qué punk. Va: un cuarto menos, cero ego." : "Staying anyway?! Punk. Fine—quarter off, zero ego, go!"
        }
        let stage: LowSleepMoment.Stage = switch state {
        case "prompt": .ask(minutes: 280, line: line)
        case "rest": .rested(minutes: 280, line: line)
        default: .lighter(minutes: 280, line: line)
        }
        ZStack {
            HomeFixture(state: .default)
            LowSleepMoment(stage: stage, coachID: BodyGroupFixture.coach, actions: .init())
        }
    }
}

/// The logger's resting fixture on a train-lighter day: the real `LowSleepLoggerTag` in `LoggerSurface.header`.
private struct SleepTagFixture: View {
    var body: some View {
        LoggerFixture(state: .rest).environment(\.lowSleepTagForced, true)
    }
}

/// The real home over the sample gym on a forced 280-minute night: the start key goes through the real gate.
private struct LiveSleep: View {
    @Environment(TrainingStore.self) private var training
    @State private var tab: BBTab = .train
    @State private var forced = false
    var body: some View {
        SampleGym { profile in
            VStack(spacing: 0) {
                if forced {
                    TrainScreen(profile: profile, tab: $tab, settings: {}).frame(maxHeight: .infinity)
                } else { Color.clear }
                BBTabBar(selection: $tab)
            }
            .task {
                training.lowSleep.force(.low(280))
                try? training.refresh()
                forced = true
            }
        }
    }
}

/// Seeds the four-week sample gym into the (in-memory, `-shell-testing`) store once, then shows `content`.
struct SampleGym<Content: View>: View {
    @ViewBuilder let content: (UserProfile) -> Content
    @Environment(\.modelContext) private var context
    @Environment(TrainingStore.self) private var training
    @Environment(CardStore.self) private var cards
    @Environment(CoachSession.self) private var coach
    @Environment(\.locale) private var locale
    @Query private var profiles: [UserProfile]
    @State private var ready = false

    var body: some View {
        Group {
            if ready, let profile = profiles.first {
                content(profile).environment(\.locale, TrainingNumber.appLocale(for: profile.languageCode))
            } else {
                BBColor.background
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BBColor.background.ignoresSafeArea())
        .foregroundStyle(BBColor.text)
        .task {
            guard !ready else { return }
            _ = try? DemoSeed.populate(in: context.container, endingAt: .now)
            if let profile = try? context.fetch(FetchDescriptor<UserProfile>()).first {
                // `-AppleLanguages (es)` shows the Spanish screens.
                if Locale.preferredLanguages.first?.hasPrefix("es") == true { profile.languageCode = "es" }
                try? context.save()
                coach.configure(profile)
            }
            try? training.refresh(); try? cards.refresh()
            ready = true
        }
    }
}
#endif
