// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// What the START entrance's title card says (TASK-025 item 1, the founder's "登场感": a fighter walking out).
/// Built by the Train home at START from the workout that was just created.
struct WorkoutEntranceCard: Equatable {
    let workoutID: UUID
    /// The day's own name, e.g. "UPPER BODY A".
    let title: String
    /// The small line above it that sets the stage ("ROUND 12 · NO EXCUSES").
    let stage: String
    /// What is coming ("6 MOVES · ABOUT 50 MIN").
    let strip: String
    /// The one action word on the sticker.
    let word: String
    let coachID: String
    let tier: String
}

/// The START entrance: decision, hand-off and timing.
@MainActor enum WorkoutEntrance {
    /// Only a fresh START gets the entrance: the workout was not running before the tap and nothing has been logged
    /// in it. Re-entering a running workout (the banner, the lock screen, after the app was closed) does not.
    nonisolated static func plays(runningBefore: UUID?, started: UUID, loggedSets: Int) -> Bool {
        runningBefore != started && loggedSets == 0
    }

    /// The coach's portrait for the tier's mood.
    // DECISION: chill = proud (the flex), drill = shout (the punch at the camera), savage = smirk (arms crossed).
    nonisolated static func pose(tier: String) -> String {
        switch tier { case "drill": "shout"; case "savage": "smirk"; default: "proud" }
    }

    /// The stage line's key for the tier ("ROUND %@ · …").
    nonisolated static func stageKey(tier: String) -> String {
        switch tier { case "drill": "entrance.stage.drill"; case "savage": "entrance.stage.savage"; default: "entrance.stage.chill" }
    }

    // MARK: Timing (seconds since START; every frame is a pure function of it, so fixtures can freeze one)

    /// The panel has closed over the home.
    static let covered = 0.2
    /// The wipe starts opening onto the logger.
    static let opens = 1.05
    /// The logger is all there.
    static let ends = 1.3
    /// Reduce Motion: the card fades in over this long, holds, and fades out over this long.
    static let fade = 0.25
    static let reducedEnds = 1.1

    // MARK: Hand-off from the home to the logger

    /// The card waiting for the logger that is about to appear (set by the home at START, taken once).
    private(set) static var pending: WorkoutEntranceCard?

    static func prepare(_ card: WorkoutEntranceCard) { pending = card }

    /// UI tests (`-shell-testing`) drive the logger the moment it exists; the entrance (whose first tap only skips it)
    /// stays out of their way unless a test asks for it with `-ui-entrance`.
    static var enabled: Bool {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-shell-testing") && !args.contains("-ui-entrance") { return false }
        #endif
        return true
    }
    /// The card for this workout, if its entrance has not been shown yet (read while the logger is created).
    static func peek(_ id: UUID) -> WorkoutEntranceCard? { pending?.workoutID == id ? pending : nil }
    /// The route opens a logger whose entrance is waiting: the host presents it without the system slide.
    static func presentsInstantly(_ route: TrainingRoute?) -> Bool {
        if case .workout(let id) = route { return peek(id) != nil }
        return false
    }
    /// The logger appeared: the entrance is spent.
    static func clear(_ id: UUID) { if pending?.workoutID == id { pending = nil } }
}

/// The entrance over the logger: the panel closes over the home, the title card plays on black, the panel opens onto
/// the logger. A tap anywhere skips to the logger. Reduce Motion: the card cross-fades in and out, no slams.
struct WorkoutEntranceView: View {
    let card: WorkoutEntranceCard
    /// Fixtures: show this instant (seconds since START) and stop.
    var frozen: Double? = nil
    /// Fixtures laid out at another phone's size: its safe-area top (the live screen reads its own).
    var topInset: CGFloat? = nil
    /// The panel covers the screen (the logger may show under it now).
    var covered: () -> Void = {}
    /// The wipe is opening (the logger's first card slams in).
    var opening: () -> Void = {}
    var done: () -> Void = {}
    @BBEntranceReduceMotion private var reduceMotion
    @State private var start = Date()
    @Environment(\.locale) private var locale

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: frozen != nil)) { tl in
            let t = frozen ?? tl.date.timeIntervalSince(start)
            frame(t)
                // Until the wipe opens, a tap anywhere skips to the logger; afterwards the logger takes the taps.
                .allowsHitTesting(t < WorkoutEntrance.opens)
        }
        .contentShape(Rectangle())
        .onTapGesture { done() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: card.stage + ". " + card.title + ". " + card.strip))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { done() }
        .accessibilityIdentifier("workout.entrance")
        .task {
            guard frozen == nil else { return }
            BBFXBackdrop.warm(Self.backdropFX(card.tier), size: CGSize(width: 300, height: 300))
            let ms = { (s: Double) in Int(s * 1000) }
            if reduceMotion {
                try? await Task.sleep(for: .milliseconds(ms(WorkoutEntrance.fade)))
                covered()
                try? await Task.sleep(for: .milliseconds(ms(WorkoutEntrance.reducedEnds - WorkoutEntrance.fade)))
                done()
                return
            }
            try? await Task.sleep(for: .milliseconds(ms(WorkoutEntrance.covered)))
            guard !Task.isCancelled else { return }
            covered()
            try? await Task.sleep(for: .milliseconds(ms(WorkoutEntrance.opens - WorkoutEntrance.covered)))
            guard !Task.isCancelled else { return }
            opening()
            try? await Task.sleep(for: .milliseconds(ms(WorkoutEntrance.ends - WorkoutEntrance.opens)))
            guard !Task.isCancelled else { return }
            done()
        }
    }

    @ViewBuilder private func frame(_ t: Double) -> some View {
        if reduceMotion {
            let a = WorkoutEntrance.fade, end = WorkoutEntrance.reducedEnds
            let alpha = min(BBFXTime.ramp(t, from: 0, to: a), 1 - BBFXTime.ramp(t, from: end - a, to: end))
            ZStack { BBColor.ink; titleCard(t: 10, settled: true) }
                .ignoresSafeArea()
                .opacity(alpha)
        } else {
            let lead = CGFloat(BBFXTime.ramp(t, from: 0, to: WorkoutEntrance.covered))
            let trail = CGFloat(BBFXTime.track(t, [(WorkoutEntrance.opens, 0), (WorkoutEntrance.ends, 1)]))
            ComicWipePanel(lead: easeIn(lead), trail: trail) {
                titleCard(t: t, settled: false)
            }
        }
    }

    private func easeIn(_ x: CGFloat) -> CGFloat { x * x * (3 - 2 * x) }

    // MARK: The title card

    static func backdropFX(_ tier: String) -> BBCardFX {
        // DECISION: the burst's mood follows the tier: chill a calm halftone pop, drill and savage the loud lines.
        switch tier {
        case "drill": BBCardFX(rarity: .legendary, intensity: 1)
        case "savage": BBCardFX(rarity: .epic, intensity: 1)
        default: BBCardFX(rarity: .common, intensity: 0.8)
        }
    }

    private func titleCard(t: Double, settled: Bool) -> some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let safeTop = topInset ?? geo.safeAreaInsets.top
            let fx = Self.backdropFX(card.tier)
            // Time since the panel closed: the card's own clock.
            let c = settled ? 10 : t - WorkoutEntrance.covered
            let portrait = min(w * 0.82, 340)
            ZStack(alignment: .topLeading) {
                // The halftone burst behind the coach, lime on black, over the lower right.
                BBFXBackdrop(fx, center: UnitPoint(x: 0.62, y: 0.68), reveal: settled ? BBFXTime.settled : c + 0.1,
                             inks: [BBColor.lime, Self.accent(card.tier)], dotInk: BBColor.lime.opacity(0.55), puff: false)
                    .frame(width: w, height: h)
                    .opacity(0.9)
                // The coach punches in from the right.
                let punch = settled ? 0 : BBFXTime.track(c, [(0.08, 1), (0.24, -0.06), (0.36, 0)])
                TrainingArt.coach(card.coachID, WorkoutEntrance.pose(tier: card.tier))
                    .resizable().scaledToFit()
                    .frame(width: portrait, height: portrait)
                    .shadow(color: BBColor.lime, radius: 0, x: -5, y: 0)
                    .offset(x: w - portrait * 0.92 + CGFloat(punch) * w, y: h - portrait - 40)
                    .opacity(settled || c >= 0.08 ? 1 : 0)
                // Stage line, the name slammed in, the strip.
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: card.stage)
                        .font(BBFont.face(.barlow(800), 15, relativeTo: .subheadline)).tracking(15 * 0.16)
                        .textCase(.uppercase).foregroundStyle(BBColor.lime)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(BBColor.ink)
                        .opacity(settled ? 1 : BBFXTime.ramp(c, from: 0, to: 0.1))
                        .offset(x: settled ? 0 : CGFloat(BBFXTime.track(c, [(0, -24), (0.12, 0)])))
                    let lines = Self.titleLines(card.title.uppercased(with: locale))
                    let size = min(88, (w - 46) / (0.47 * CGFloat(max(5, lines.map(\.count).max() ?? 5))))
                    BBStrokedLettering(Text(verbatim: lines.joined(separator: "\n")), face: .anton, size: size,
                                       fill: BBColor.text, stroke: 4, drop: CGSize(width: 6, height: 7),
                                       dropColor: BBColor.lime, tracking: 0.01)
                        .lineLimit(2)
                        .fixedSize()
                        .scaleEffect(settled ? 1 : BBFXTime.track(c, [(0.05, 1.7), (0.15, 0.94), (0.26, 1.02), (0.34, 1)]),
                                     anchor: .leading)
                        .rotationEffect(.degrees(settled ? -3 : -3 + BBFXTime.track(c, [(0.05, -6), (0.2, 1), (0.32, 0)])),
                                        anchor: .leading)
                        .opacity(settled || c >= 0.05 ? 1 : 0)
                    BBSticker(Text(verbatim: card.strip), size: 15, angle: -2)
                        .opacity(settled || c >= 0.24 ? 1 : 0)
                        .scaleEffect(settled ? 1 : BBFXTime.track(c, [(0.24, 1.4), (0.32, 0.95), (0.4, 1)]), anchor: .leading)
                }
                .frame(width: w - 40, alignment: .leading)
                .offset(x: 20, y: safeTop + h * 0.12)
                // The action word.
                BBSoundWord(Text(verbatim: card.word), color: BBColor.yellow, size: 46, angle: -10)
                    .scaleEffect(settled ? 1 : BBFXTime.track(c, [(0.34, 0.2), (0.42, 1.35), (0.52, 0.95), (0.6, 1)]))
                    .opacity(settled || c >= 0.34 ? 1 : 0)
                    .position(x: w * 0.34, y: h - portrait * 0.62)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
    }

    /// The name on one line when it is short, else broken at the space nearest its middle (at most two lines; the
    /// size then follows the longer line).
    nonisolated static func titleLines(_ title: String) -> [String] {
        guard title.count > 9, title.contains(" ") else { return [title] }
        let middle = title.count / 2
        let spaces = title.indices.filter { title[$0] == " " }
        guard let cut = spaces.min(by: { abs(title.distance(from: title.startIndex, to: $0) - middle)
                                         < abs(title.distance(from: title.startIndex, to: $1) - middle) }) else { return [title] }
        return [String(title[..<cut]), String(title[title.index(after: cut)...])]
    }

    static func accent(_ tier: String) -> Color {
        switch tier { case "drill": BBColor.yellow; case "savage": BBColor.red; default: BBColor.paper }
    }
}

/// Reduce Motion for the entrance: the system setting, or `-ui-fixture-reduce-motion` in DEBUG fixtures.
@propertyWrapper struct BBEntranceReduceMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    var wrappedValue: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ui-fixture-reduce-motion") { return true }
        #endif
        return system
    }
}
