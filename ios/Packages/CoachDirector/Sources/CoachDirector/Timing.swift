// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

// VOICE-003 (founder, 2026-11-29/30: "these lines are long — make sure they don't crash into other lines and feel
// natural"; then: a line that has started is always spoken to the end). The recorded lines run 1–14 s (median 5.2 s,
// p90 7.9 s). The director knows every clip's measured length (`CoachLine.audioSeconds`, the longest take, written
// by the content sync) and when the workout's timed cues are due:
//
// 1. A started line is never cut, faded or replaced: not by another line (chatter, a key moment, a timed shout, a care
//    line), not by the user's switches (skipping the rest, logging a set early, the next exercise, −15 / +15 s). Only
//    the user's own stops end it (mute, voice off, ending or discarding the workout) — and the system's (a call, the
//    app killed). A new line waits for it in the host's `VoiceQueue` (at most `queueCapacity`, timed and care lines
//    first) and starts after it plus a breather; one that went stale meanwhile (`stillDue`) is dropped.
// 2. Breathers: after any line, a line that is not urgent starts `breather` later; an urgent one (`Scenario.isUrgent`:
//    the timed shouts, the key moments, the care lines) `urgentBreather` later. The director plans with this
//    (`queueStart`), the host enforces it.
// 3. The screen shows the line being heard: a queued line (words only included) goes up when its turn comes.
// 4. A line is chosen only if it fits the room it has (`fitsRoom`): it ends `cueMargin` before the next timed cue
//    (`nextCue`: the rest's end with its countdown, bell and call; the overtime lines 30 s, 2 min, 4 min after the
//    set's window; a notice's scheduled clip), so a timed shout never waits long; set talk uses clips of at most
//    `setTalkMax`; a long clip (over `longClip`) only where there is real room: before the first set (START, the
//    warm-up, the first exercise's opener), in a rest with the clip plus `restMargin` still left, outside a workout
//    (the finish, the packs). A shorter recorded line that fits is dealt instead; none: words only.
// 5. Outside the workout and its results flow nobody talks: leaving the flow (Home, another tab, ending or
//    discarding the workout) ends the line with a soft exit (the host's half-second fade) and clears the queue; in
//    the pack flow a reveal line queued behind another goes stale once the next pack or star-up is revealed.
// 6. In a rest the coach speaks early (rest chatter from `ChatterRules.restSlot`'s start, right after the log's own
//    line), so a user who skips the rest is unlikely to land on a line still playing.

extension ChatterRules {
    /// A clip that is not itself a timed cue ends at least this long before the next one (the rest's last three
    /// ticks start 3 s before its end; a sound effect never plays over the coach).
    public static let cueMargin: TimeInterval = 5
    /// The silence after a line before one that is not urgent.
    public static let breather: TimeInterval = 3
    /// The silence after a line before an urgent one (a timed shout, a key moment, a care line).
    public static let urgentBreather: TimeInterval = 1
    /// Set talk (said while the set is under way) uses clips of at most this length.
    public static let setTalkMax: TimeInterval = 4
    /// A clip longer than this is a long one: only where there is real room (see the header).
    public static let longClip: TimeInterval = 6
    /// The host holds at most this many lines waiting behind the one being spoken (the lowest ranked goes first).
    public static let queueCapacity = 2
    /// How long a line may wait in the queue before it is past its moment: the rest-over call, the overtime lines,
    /// chatter (never meant to wait), events, and the key moments, care lines and pack reveals.
    public static let callWait: TimeInterval = 3
    public static let overtimeWait: TimeInterval = 6
    public static let chatterWait: TimeInterval = 2
    public static let eventWait: TimeInterval = 8
    public static let keyQueueWait: TimeInterval = 15
    /// An exercise's first line: the user has stayed on the exercise this long (browsing says nothing)…
    public static let settle: TimeInterval = 5
    /// …and this long has passed since the coach's last line, drawn afresh for each exercise (never on a trigger).
    public static let openerBeat: ClosedRange<TimeInterval> = 6...10
    /// A first line that has waited this long is past its moment.
    public static let openerWait: TimeInterval = 60
}

extension Scenario {
    /// A card pack's reveal lines (the reward sequence after a workout, one per pack or star-up).
    public var isReveal: Bool { [.pack, .duplicate, .gold, .star].contains(self) }
    /// The timed shouts: said at their own moment (the rest-over call, the overtime lines).
    public var isTimedCue: Bool { self == .cry || isOvertimeStage }
    /// Waits only `urgentBreather` after the line before: the timed shouts, the key moments, the care lines.
    public var isUrgent: Bool { isTimedCue || isKeyMoment || priority == .care }
    /// The queue's order (lower first): timed shouts, care lines, key moments, other events, chatter, and last an
    /// exercise's first line (it gives way to anything).
    public var queueRank: Int {
        if self == .exercise { return 5 }
        if isTimedCue { return 0 }
        if priority == .care { return 1 }
        if isKeyMoment { return 2 }
        if isChatter { return 4 }
        return 3
    }
}

extension CoachDirector {
    /// The next timed cue after `time` that the director knows of: the rest's end, the overtime lines (yellow 30 s,
    /// red 2 min, the interrupt 4 min after the set's window) still to come, a notice's scheduled clip. Nil: none.
    func nextCue(after time: Date) -> Date? {
        var due: [Date] = []
        if let rest = state.rest {
            if !rest.ended, rest.end > time { due.append(rest.end) }
            for (stage, offset) in [(1, 30.0), (2, 120.0), (3, 240.0)] where rest.stage < stage {
                let at = rest.lateFrom.addingTimeInterval(offset)
                if at > time { due.append(at) }
            }
        }
        if let reserved = state.reservedTimerVoice, reserved > time { due.append(reserved) }
        return due.min()
    }

    /// A clip of `seconds` starting at `start` ends `ChatterRules.cueMargin` before the next timed cue (or none is
    /// due).
    func fitsBeforeCue(start: Date, seconds: TimeInterval) -> Bool {
        guard let cue = nextCue(after: start) else { return true }
        return start.addingTimeInterval(seconds + ChatterRules.cueMargin) <= cue
    }

    /// The room rule (header, 4) for a line of `scenario` whose clip runs `seconds` from `start`. The timed shouts
    /// always have their room (they are the cue).
    func fitsRoom(_ scenario: Scenario, seconds: TimeInterval, start: Date) -> Bool {
        if scenario.isTimedCue { return true }
        guard fitsBeforeCue(start: start, seconds: seconds) else { return false }
        if scenario.isSetTalk && seconds > ChatterRules.setTalkMax { return false }
        guard seconds > ChatterRules.longClip, state.session != nil else { return true }
        // A long clip in a workout: only with real room.
        if let rest = state.rest, !rest.ended, start < rest.end {
            return rest.end.timeIntervalSince(start) >= seconds + ChatterRules.restMargin
        }
        guard state.rest == nil, !state.lifting else { return false }
        // Before the first set (START, the first exercise's opener), and the warm-up's end.
        if state.lastSetAt == nil || scenario == .warmup { return true }
        // At a set's log (its rest is about to start): the room of the last rest of this workout.
        return seconds + ChatterRules.restMargin <= (talk.lastRestLength ?? .infinity)
    }

    /// When a line asked for at `now` would start: now when the coach is quiet and the breather is over, else after
    /// the line being spoken (and the ones the director already queued behind it) plus the breather.
    func queueStart(urgent: Bool, at now: Date) -> Date {
        max(now, clipEnds.addingTimeInterval(urgent ? ChatterRules.urgentBreather : ChatterRules.breather))
    }

    /// The latest a line of `scenario` asked for at `now` may start (`ChatterRules` waits).
    func latestStart(_ scenario: Scenario, at now: Date) -> Date {
        let wait: TimeInterval
        if scenario == .cry { wait = ChatterRules.callWait }
        else if scenario.isOvertimeStage { wait = ChatterRules.overtimeWait }
        else if scenario.isChatter { wait = ChatterRules.chatterWait }
        else if scenario.isKeyMoment || scenario.priority == .care || scenario.isReveal { wait = ChatterRules.keyQueueWait }
        else { wait = ChatterRules.eventWait }
        return now.addingTimeInterval(wait)
    }

    /// What a moment is about, from the state as it is when it is issued.
    func about(_ opportunity: Opportunity) -> About {
        About(session: state.session, rest: state.rest?.id, set: talk.set?.id, exercise: opportunity.exercise?.key,
              lastSet: state.lastSetAt, reveal: opportunity.scenario.isReveal ? state.reveals : nil)
    }

    /// What a line was about still holds at `now` (the workout, its rest, its set, its exercise, its set's log, its
    /// pack reveal).
    func holds(_ about: About, _ key: Scenario, at now: Date) -> Bool {
        if about.session != nil && state.session != about.session { return false }
        switch key {
        case .ambient:
            guard let rest = state.rest, rest.id == about.rest, !rest.ended, now < rest.end else { return false }
        case .hype, .cue:
            guard let set = talk.set, set.id == about.set else { return false }
        case .exercise, .swapped:
            if let exercise = about.exercise, let shown = talk.previewed, shown != exercise { return false }
        case .over30, .over120, .over240:
            guard let rest = state.rest, rest.id == about.rest else { return false }
        case .record, .lastTwo, .half, .onTime, .shortSet, .reduced, .failure:
            if state.lastSetAt != about.lastSet { return false }
        case .pack, .duplicate, .gold, .star:
            // Tapping through the packs: only the latest reveal line is still worth saying.
            if about.reveal != state.reveals { return false }
        default: break
        }
        return true
    }

    /// Drop the planned clips that have not started and whose moment is gone (a switch made them stale): what is
    /// planned next starts after the rest only.
    mutating func prunePlan(at now: Date) {
        guard let planned = state.planned else { return }
        let keep = planned.filter { $0.end > now && ($0.start <= now || holds($0.about, $0.scenario, at: now)) }
        guard keep.count != planned.count else { return }
        state.planned = keep
        if let ends = state.voiceEnds, ends > now {
            state.voiceEnds = keep.filter { !$0.scenario.isChatter }.map(\.end).max() ?? now
        }
        if let ends = talk.ends, ends > now {
            talk.ends = keep.filter { $0.scenario.isChatter }.map(\.end).max() ?? now
        }
    }

    /// VOICE-003: the first line of the exercise the user settled on, when it may be said now: the user has stayed on
    /// it `settle` (browsing says nothing), its beat (`openerBeat`, random) has passed since the coach's last line,
    /// nothing plays or waits, and no set of it has begun. It stays pending until then, or is dropped once it is past
    /// its moment (another exercise, a set begun or logged, a swap, `openerWait`).
    mutating func pendingOpener(at now: Date) -> Opportunity? {
        guard let exercise = talk.pending, let since = talk.pendingSince, state.session != nil else { return nil }
        if now.timeIntervalSince(since) > ChatterRules.openerWait {
            dropOpener("it waited past its moment", at: now)
            return nil
        }
        let lastLine = max(clipEnds, talk.lastLineAt ?? .distantPast)
        guard now.timeIntervalSince(since) >= ChatterRules.settle,
              now >= lastLine.addingTimeInterval(talk.pendingBeat ?? ChatterRules.openerBeat.lowerBound),
              !(state.lifting && talk.set?.exercise.key == exercise.key) else { return nil }
        return Opportunity(.exercise, exercise: exercise)
    }

    /// An exercise's first line will not be said (at most one per exercise and workout).
    mutating func dropOpener(_ why: String, at now: Date) {
        guard let exercise = talk.pending else { return }
        talk.pending = nil
        talk.introduced = (talk.introduced ?? []) + [exercise.key]
        note("exercise (key moment): not said, \(why)", at: now)
    }

    /// The host asks this before it starts a queued line: false when it is past `latestStart` or what it is about is
    /// gone (the workout ended; set talk for a set already logged; rest chatter after its rest ended or was skipped;
    /// an exercise's line after the user moved to another; an overtime line after the next set began; a line about a
    /// logged set after the next one was logged), or its clip no longer fits its room. Pure.
    public func stillDue(_ moment: CoachMoment, at now: Date) -> Bool {
        guard now <= moment.latestStart else { return false }
        let key = moment.line.scenario
        if let about = moment.about, !holds(about, key, at: now) { return false }
        if moment.audioStem != nil, let seconds = moment.line.audioSeconds, key.priority != .care {
            if key == .ambient {
                guard let rest = state.rest, seconds <= rest.end.timeIntervalSince(now) - ChatterRules.restMargin
                else { return false }
            }
            if key.isSetTalk, let set = talk.set, now.addingTimeInterval(seconds) > set.start.addingTimeInterval(set.window) {
                return false
            }
            return fitsRoom(key, seconds: seconds, start: now)
        }
        return true
    }

    /// The host's coach is quiet with nothing waiting (a queued line was dropped, or a clip ended before the
    /// director's estimate): what the director expected to still be playing is over at `time`.
    /// An exercise's first line is waiting for the user to settle and for its beat: the host should keep the
    /// director informed (any event does; the logger's preview again is enough) until it is said or dropped.
    public var openerPending: Bool { talk.pending != nil }

    public mutating func voiceQuiet(at time: Date) {
        state.planned = nil
        if let ends = state.voiceEnds, ends > time { state.voiceEnds = time }
        if let ends = state.chatter?.ends, ends > time { state.chatter?.ends = time }
    }
}

/// VOICE-003: the host's line queue. One line is on air at a time and always plays to its end; the next starts when
/// the coach is quiet and its breather is over; at most `ChatterRules.queueCapacity` wait, ranked by
/// `Scenario.queueRank` (then first come); stale ones are dropped when their turn comes. Pure: the host drives it
/// with its own clock and tells it when a clip ends.
public struct VoiceQueue<Payload> {
    public struct Entry {
        public let moment: CoachMoment
        public let payload: Payload
        let order: Int
    }
    /// The lines waiting, in the order they will be tried.
    public private(set) var waiting: [Entry] = []
    /// The line on screen (and in the ear until `finished`).
    public private(set) var onScreen: CoachMoment?
    /// When the last clip ended, or the last words-only line went up.
    public private(set) var quietSince: Date = .distantPast
    private var counter = 0

    public init() {}

    /// Queue a line the director issued. Returns what had to go to keep the queue small (the lowest ranked).
    @discardableResult
    public mutating func add(_ moment: CoachMoment, _ payload: Payload) -> [Entry] {
        counter += 1
        let entry = Entry(moment: moment, payload: payload, order: counter)
        // An exercise's first line never waits behind another line, and gives way to any line that comes.
        if moment.line.scenario == .exercise && !waiting.isEmpty { return [entry] }
        var dropped = waiting.filter { $0.moment.line.scenario == .exercise && moment.line.scenario != .exercise }
        waiting.removeAll { $0.moment.line.scenario == .exercise && moment.line.scenario != .exercise }
        waiting.append(entry)
        waiting.sort { ($0.moment.line.scenario.queueRank, $0.order) < ($1.moment.line.scenario.queueRank, $1.order) }
        while waiting.count > ChatterRules.queueCapacity { dropped.append(waiting.removeLast()) }
        return dropped
    }

    /// The next line to start at `now`, if the coach is quiet (`speaking` false) and its breather is over; `due` is
    /// asked first and a line that is no longer due is dropped (returned in `dropped`).
    public mutating func next(at now: Date, speaking: Bool, due: (Entry) -> Bool) -> (start: Entry?, dropped: [Entry]) {
        guard !speaking else { return (nil, []) }
        // Self-correction: a clock that went back must not hold the queue for good.
        if quietSince > now.addingTimeInterval(60) { quietSince = now }
        var dropped: [Entry] = []
        while let head = waiting.first {
            guard due(head) else { dropped.append(waiting.removeFirst()); continue }
            let gap = head.moment.urgent ? ChatterRules.urgentBreather : ChatterRules.breather
            guard now >= quietSince.addingTimeInterval(gap) else { return (nil, dropped) }
            waiting.removeFirst()
            onScreen = head.moment
            if head.moment.audioStem == nil { quietSince = now }
            return (head, dropped)
        }
        return (nil, dropped)
    }

    /// The clip on air ended at `time` (on its own: it is never cut).
    public mutating func finished(at time: Date) { quietSince = max(quietSince, time) }

    /// The line on screen left (its time is up and its clip is over).
    public mutating func cleared() { onScreen = nil }

    /// The user's own stop (mute, voice off, ending the workout): everything waiting goes; returns it.
    public mutating func flush() -> [Entry] {
        defer { waiting = [] }
        return waiting
    }
}

// MARK: The pack flow

/// VOICE-003 (founder, 2026-11-30): what a reveal in the pack flow is, by how much it matters.
public enum RevealMoment: Int, Codable, Comparable, Sendable {
    case ordinary, duplicate, starTwo, gold, starThree
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    var scenario: Scenario {
        switch self {
        case .ordinary: return .pack
        case .duplicate: return .duplicate
        case .gold: return .gold
        case .starTwo, .starThree: return .star
        }
    }
}

/// A clip issued and not over yet (`DirectorState.planned`).
struct PlannedClip: Codable, Sendable {
    let start: Date
    let end: Date
    let scenario: Scenario
    let about: About
}

/// One visit to the pack flow (the results and packs after a workout, the starter packs): the packs revealed and
/// the reveal line given, with the time it was planned to start.
struct RevealVisit: Codable, Sendable {
    var packs = 0
    var said: RevealMoment?
    var saidStarts: Date?
    var last: Date?
}

/// VOICE-003 (founder, 2026-11-30: the coach must not steal the show at pack opening): at most one line per visit to
/// the pack flow, for its most important moment (★★★ star-up > gold pull > ★★ star-up > duplicate > ordinary). A
/// moment that matters more than the line given may take its place while that line has not started yet (the queued
/// one goes stale); once it has started, the rest of the visit is silent. An ordinary pack gets a line only as the
/// visit's first pack (the usual single pack after a workout; in the three starter packs, once). Pure.
public enum RevealRule {
    /// A visit ends when the user leaves the flow, a workout finishes, or nothing was revealed for this long.
    public static let visitGap: TimeInterval = 15 * 60

    /// `said`: the moment given this visit's line (nil: none yet); `started`: that line has begun; `pack`: this pack
    /// is the visit's `pack`-th (1-based; 0 for a star-up).
    public static func speaks(_ moment: RevealMoment, said: RevealMoment?, started: Bool, pack: Int) -> Bool {
        guard let said else { return moment != .ordinary || pack == 1 }
        return !started && said < moment
    }
}

extension CoachDirector {
    /// A reveal in the pack flow: a line only when `RevealRule` lets it (it then makes any reveal line still queued
    /// stale).
    mutating func reveal(_ moment: RevealMoment, now: Date) -> [Opportunity] {
        var visit = state.visit ?? RevealVisit()
        if let last = visit.last, now.timeIntervalSince(last) > RevealRule.visitGap { visit = RevealVisit() }
        visit.last = now
        let star = moment == .starTwo || moment == .starThree
        if !star { visit.packs += 1 }
        let started = visit.saidStarts.map { $0 <= now } ?? false
        defer { state.visit = visit }
        guard RevealRule.speaks(moment, said: visit.said, started: started, pack: star ? 0 : visit.packs) else { return [] }
        visit.said = moment
        // When it will start: after the line being spoken and its breather (`queueStart`).
        visit.saidStarts = queueStart(urgent: false, at: now)
        state.reveals = (state.reveals ?? 0) + 1
        return [Opportunity(moment.scenario)]
    }

    /// VOICE-003: the user left the workout's flow (Home, another tab, the results or packs closed): the visit is
    /// over and nothing stays on screen. The host stops the line with its soft exit and clears its queue.
    public mutating func leftFlow() {
        state.visit = nil
        state.active = nil
        state.activeScenario = nil
        state.deferred = nil
        voiceQuiet(at: clock())
    }
}

