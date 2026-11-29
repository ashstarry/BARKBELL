// SPDX-License-Identifier: AGPL-3.0-only
import CoachDirector
import Foundation

// TASK-036 (`ui-screens-v2/b16_rest_tips.png`): like the tips a game shows while it loads, the coach's small dashed
// balloon in the logger's strip shows one tip about the app during a rest. Text only, never spoken. This file holds
// the rules (pure, unit-tested) and their device-only memory; `RestTipBalloon` draws the tip.

/// One rest tip. The ordinary ones are shown once in a lifetime each, in `ordinary` order; `awake` is behavioural.
enum RestTip: String, CaseIterable, Codable, Sendable {
    case awake, lock, swap, order, plates, more, talk, watch, widget, shield, packs

    /// The ordinary tips, in the order they are offered.
    static let ordinary: [RestTip] = [.lock, .swap, .order, .plates, .more, .talk, .watch, .widget, .shield, .packs]

    /// The tip carries a small lime key at its right end.
    var hasKey: Bool { [.awake, .swap, .order, .talk, .widget].contains(self) }
    /// The key answers in place (the balloon turns lime with a confirming line); the other keys open a sheet.
    var answersInPlace: Bool { self == .awake }

    var textKey: String { "tip.\(rawValue).text" }
    var keyKey: String { "tip.\(rawValue).key" }
    var doneKey: String { "tip.\(rawValue).done" }
}

/// What the app knows right now about the features the tips speak of (the caller reads the system and the stores).
struct RestTipFacts: Equatable, Sendable {
    /// "Keep screen on while training" (`ScreenAwake.key`).
    var screenAwakeOn = false
    /// During this workout the app came back on screen after the device was locked or the app left the screen.
    var cameBackThisWorkout = false
    /// A lock-screen key was ever used (`LockKeyTrace` has lines).
    var lockKeyUsed = false
    var liveActivitiesAllowed = true
    /// The current exercise shows a plate stack under its card.
    var platesOnScreen = true
    /// +15 s was used from the lock screen (`LockKeyTrace`); the logger's own key is noted in the memory.
    var moreRestUsed = false
    /// "Coach talk" was ever set (`CoachTalk.key` stored).
    var talkChanged = false
    var watchPaired = false
    /// A BARKBELL widget is on the home or lock screen.
    var widgetInstalled = false
    /// A Rest Shield is up or was raised this month (the memory keeps the raises the app saw).
    var shieldRaised = false
    /// Two or more of this workout's exercises are still to do: there is an order to change.
    var canReorder = true

    /// The tip does not apply, or its feature has been used (from these facts alone).
    func skips(_ tip: RestTip) -> Bool {
        switch tip {
        case .awake: screenAwakeOn
        case .lock: lockKeyUsed || !liveActivitiesAllowed
        case .swap: false
        case .order: !canReorder
        case .plates: !platesOnScreen
        case .more: moreRestUsed
        case .talk: talkChanged
        case .watch: !watchPaired
        case .widget: widgetInstalled
        case .shield: shieldRaised
        case .packs: false
        }
    }
}

/// The moment the tip would show in (all the caller's readings of the logger, the coach and the day).
struct RestTipMoment: Equatable, Sendable {
    /// A rest is running and the workout is not paused.
    var resting = false
    /// The app is active with the strength logger on screen and no sheet over it.
    var onScreen = false
    /// Seconds into the rest, and seconds left of it.
    var elapsed: TimeInterval = 0
    var remaining: TimeInterval = 0
    /// A coach line is in the balloon.
    var coachBusy = false
    /// The coach's voice is playing (or about to: a clip is claimed).
    var speaking = false
    /// This rest's number in the workout (1 = the rest after the first logged set).
    var rest = 0
    /// No workout has been finished on this device yet.
    var firstWorkout = false
    var shieldDay = false
    /// A low-sleep day's gentle mode ("train lighter").
    var gentleDay = false
    /// UI tests, screenshots and fixtures (`-shell-testing`, `-ui-fixt…`) unless a launch asks for tips.
    var testRun = false
}

/// What the tips remember, on this device only (`DeviceOnlyState`: `tips.*`).
struct RestTipMemory: Codable, Equatable, Sendable {
    /// When each tip was shown (the awake tip may show up to three times).
    var shown: [String: [Date]] = [:]
    /// The workout that last showed a tip (at most one per workout).
    var lastWorkout: String?
    /// The keep-screen-on tip is over for good: the switch has been on, or its key was tapped.
    var awakeRetired = false
    /// Tips whose feature the app saw used (a swap, +15 s in the logger, a set from the wrist, a shield raised).
    var used: Set<RestTip> = []

    func times(_ tip: RestTip) -> [Date] { shown[tip.rawValue] ?? [] }

    /// Facts that end a tip for good: the screen-awake switch seen on retires the awake tip.
    mutating func observe(_ facts: RestTipFacts) {
        if facts.screenAwakeOn { awakeRetired = true }
    }

    mutating func record(_ tip: RestTip, workout: String, at date: Date) {
        shown[tip.rawValue, default: []].append(date)
        lastWorkout = workout
    }
}

/// The rules.
enum RestTips {
    // The lead, 2026-11-28 (after TASK-035 made the coach talk in every rest on Chatty): the tip takes the balloon when
    // it is free. From 22 s into the rest it shows as soon as no coach line is on screen and none is being spoken,
    // while enough of the rest remains. A coach line that arrives sends it away at once; a tip up for less than
    // `countAfter` does not count and may come back when the balloon is free again. Nothing in the director is read or
    // changed (the logger watches `CoachSession.current` and `CoachSession.speaking`).
    static let showAfter: TimeInterval = 22
    /// The rest must still have this long to run: a tip with no key, and one with a key (time to reach for it).
    static let minimumLeft: TimeInterval = 10
    static let minimumLeftWithKey: TimeInterval = 12
    /// A tip counts as shown (once in a lifetime, one per workout) after this long on screen, or at once when the
    /// user taps it or its key.
    static let countAfter: TimeInterval = 3
    /// A tip with no key leaves by itself after this long; a key's confirming line after `doneTime`.
    static let readTime: TimeInterval = 8
    static let doneTime: TimeInterval = 2.5
    /// The keep-screen-on tip: at most this many times in a lifetime, at least `awakeSpacing` apart.
    static let awakeLimit = 3
    static let awakeSpacing: TimeInterval = 7 * 86_400
    /// The very first workout's first rests stay plain (the logger is being learned).
    static let firstWorkoutQuietRests = 2

    /// Whether this moment may carry a tip at all.
    static func open(_ m: RestTipMoment) -> Bool {
        m.resting && m.onScreen && !m.testRun && !m.coachBusy && !m.speaking && !m.shieldDay && !m.gentleDay
            && !(m.firstWorkout && m.rest <= firstWorkoutQuietRests)
            && m.elapsed >= showAfter && m.remaining >= minimumLeft
    }

    /// The keep-screen-on tip is due.
    static func awakeDue(_ memory: RestTipMemory, _ facts: RestTipFacts, now: Date) -> Bool {
        guard facts.cameBackThisWorkout, !facts.screenAwakeOn, !memory.awakeRetired else { return false }
        let times = memory.times(.awake)
        guard times.count < awakeLimit else { return false }
        return times.max().map { now.timeIntervalSince($0) >= awakeSpacing } ?? true
    }

    /// The next tip by the lifetime rules (the moment and the one-per-workout cap aside): the awake tip when due,
    /// else the first ordinary tip never shown whose feature is unused and which applies now.
    static func next(_ memory: RestTipMemory, _ facts: RestTipFacts, now: Date) -> RestTip? {
        if awakeDue(memory, facts, now: now) { return .awake }
        return RestTip.ordinary.first { tip in
            memory.times(tip).isEmpty && !memory.used.contains(tip) && !facts.skips(tip)
        }
    }

    /// The tip to show now in `workout`, if any.
    static func due(_ moment: RestTipMoment, _ facts: RestTipFacts, _ memory: RestTipMemory, workout: String,
                    now: Date) -> RestTip? {
        guard open(moment), memory.lastWorkout != workout, let tip = next(memory, facts, now: now) else { return nil }
        return moment.remaining >= (tip.hasKey ? minimumLeftWithKey : minimumLeft) ? tip : nil
    }

    /// Whether a tip that was on screen `upFor` seconds counts as shown (`userActed`: the user tapped it or its key).
    static func counts(upFor: TimeInterval, userActed: Bool) -> Bool { userActed || upFor >= countAfter }
}

/// The tips' memory in the app's own defaults (device only, never iCloud).
struct RestTipLedger {
    static let key = "tips.rest.v1"
    let defaults: UserDefaults

    static var standard: RestTipLedger { RestTipLedger(defaults: .standard) }

    func load() -> RestTipMemory {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(RestTipMemory.self, from: $0) }
            ?? RestTipMemory()
    }

    func save(_ memory: RestTipMemory) {
        if let data = try? JSONEncoder().encode(memory) { defaults.set(data, forKey: Self.key) }
    }

    func update(_ change: (inout RestTipMemory) -> Void) {
        var memory = load()
        let before = memory
        change(&memory)
        if memory != before { save(memory) }
    }

    /// The feature behind `tip` was used (a swap made, +15 s, a set logged from the wrist, a shield raised).
    func noteUsed(_ tip: RestTip) { update { $0.used.insert(tip) } }

    /// Admin: forget everything (every tip may show again).
    func reset() { defaults.removeObject(forKey: Self.key) }

    /// Admin: which tips were shown and when (English).
    func report(now: Date = AppClock.now()) -> [String] {
        let memory = load()
        var lines: [String] = []
        for tip in [RestTip.awake] + RestTip.ordinary {
            let times = memory.times(tip)
            let when = times.isEmpty ? "never shown"
                : times.map { $0.formatted(date: .abbreviated, time: .shortened) }.joined(separator: ", ")
            lines.append("\(tip.rawValue): \(when)" + (memory.used.contains(tip) ? " (feature used)" : ""))
        }
        lines.append("Keep-screen-on tip retired: " + (memory.awakeRetired ? "yes" : "no"))
        lines.append("Last workout with a tip: " + (memory.lastWorkout ?? "none"))
        lines.append("Next by the lifetime rules (no facts): " + (RestTips.next(memory, RestTipFacts(), now: now)?.rawValue ?? "none left"))
        return lines
    }
}

/// Workouts whose app came back on screen after a lock or a trip out of the app (memory only, this run).
@MainActor enum RestTipReturns {
    private static var workouts: Set<UUID> = []
    private static var away: Set<UUID> = []
    static func left(_ workout: UUID) { away.insert(workout) }
    static func returned(_ workout: UUID) { if away.remove(workout) != nil { workouts.insert(workout) } }
    static func cameBack(_ workout: UUID) -> Bool { workouts.contains(workout) }
}
