// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

// TASK-033 (`docs/15_COACH_CHATTER_PLAN.md`): the coach talks through the workout in two registers besides the events.
//
// - Rest chatter (`ambient`, the long lines): offered in each rest whose turn it is, from 4 s into it (VOICE-003; the
//   host's `restPulse`, once a second during the rest); on Chatty a second, shorter line around the middle of a long rest.
// - Set talk (`hype` by tier, `cue` by cue family for every tier; 1–3 s): offered while a set is under way
//   (`setPulse`), from 4 s into the set's window and, on Chatty, hype again from the middle of it.
//
// Both show as the small balloon (`banterBox`). Events outrank both and ignore their spacing; VOICE-003: a chatter
// clip that has started is never cut (an event waits for it, `Timing.swift`); chatter itself is never queued.
//
// TASK-035 (the owner's table, `docs/15` "话量 v2"): how much is said follows Settings › Sound › "Coach talk" only;
// the tier decides the tone, never the amount (`CoachSettings.Talk`'s numbers below). Key moments
// (`Scenario.isKeyMoment`) are always spoken: no budget, no spacing, only never two clips at once (queued behind).

/// The eight set-talk cue families (`<coach>.any.cue.<family>.<nnn>`). Cardio has none: it gets hype only.
public enum CueFamily: String, Codable, CaseIterable, Sendable {
    case squat, hinge, press, overhead, row, pulldown, core, isolation
}

extension CoachSettings {
    /// Settings › Sound › "Coach talk".
    public enum Talk: String, Codable, CaseIterable, Sendable {
        /// The key moments and the rest-over call one time in three; no rest chatter, no set talk, the other events
        /// show their words only.
        case quiet
        /// Rest chatter every second rest; set talk on the first set of each exercise (a cue) and on every second
        /// set after it (hype and cue in turn); the rest-over call every second rest.
        case normal
        /// Every rest and every set: rest chatter (and a second, shorter line in rests of 2 minutes or more), set
        /// talk, hype in the middle of each set of 30 s or more, the rest-over call.
        case chatty
    }
}

/// TASK-035: the owner's table as numbers, by Coach talk (the admin page shows them). Nothing about how much the
/// coach says reads the tier.
extension CoachSettings.Talk {
    /// The rest-over call on screen is said at one rest end in this many (the bell rings every time).
    public var restCallEvery: Int {
        switch self {
        case .quiet: return 3
        case .normal: return 2
        case .chatty: return 1
        }
    }
    /// Rest-chatter clips per workout (nil: no cap; 0: none at all).
    public var restChatterCap: Int? {
        switch self {
        case .quiet: return 0
        case .normal: return 12
        case .chatty: return nil
        }
    }
    /// Set-talk clips per workout (nil: no cap; 0: none at all).
    public var setTalkCap: Int? {
        switch self {
        case .quiet: return 0
        case .normal: return 16
        case .chatty: return nil
        }
    }
    /// Least time between two clips, start to start, when either is a short line (set talk, the rest-over call).
    /// Nil on Quiet: nothing that keeps spacing is said there.
    public var shortGap: TimeInterval? {
        switch self {
        case .quiet: return nil
        case .normal: return 15
        case .chatty: return 10
        }
    }
    /// Least time between two long clips (rest chatter, events other than the key moments), start to start.
    public var longGap: TimeInterval? {
        switch self {
        case .quiet: return nil
        case .normal: return 35
        case .chatty: return 25
        }
    }
    /// A second, shorter rest-chatter line around the middle of rests of `ChatterRules.longRest` or more.
    public var secondRestLine: Bool { self == .chatty }
    /// Hype in the middle of every set whose window is `ChatterRules.midSetWindow` or more.
    public var midSetHype: Bool { self == .chatty }

    /// TASK-035: Coach talk's numbers as the admin page shows them (one line each, English).
    public var rules: [String] {
        let talk = self
        func cap(_ value: Int?) -> String { value.map { $0 == 0 ? "none" : "\($0) a workout" } ?? "no cap" }
        func gap(_ value: TimeInterval?) -> String { value.map { "\(Int($0)) s" } ?? "n/a" }
        return [
            "Key moments (START's opener, an exercise's first line, a record, yellow, red, the last sets, the finish): always spoken; no cap, no spacing; a line still playing: queued behind it (never cut), \(Int(ChatterRules.urgentBreather)) s after it, at most \(Int(ChatterRules.keyQueueWait)) s.",
            "Rest-over call on screen: 1 in \(talk.restCallEvery)" + (talk == .normal ? " (the 2nd, 4th … rest)" : talk == .quiet ? " (at random)" : "") + "; no cap, no spacing. Locked: always.",
            "Rest chatter: " + (talk == .quiet ? "none" : talk == .normal ? "every second rest (the 1st, 3rd …)" : "every rest")
                + "; cap \(cap(talk.restChatterCap))" + (talk.secondRestLine ? "; rests of 2 min or more: a second, shorter line from the middle" : "") + ".",
            "Set talk: " + (talk == .quiet ? "none" : talk == .normal ? "the exercise's first set, then every second set" : "every set")
                + "; cap \(cap(talk.setTalkCap))" + (talk.midSetHype ? "; hype again from the middle of sets of 30 s or more" : "") + ".",
            "Spacing, start to start: short line \(gap(talk.shortGap)), long line \(gap(talk.longGap))." + (talk == .quiet ? " Quiet: the other events show their words only." : ""),
            "Care lines (short night, failed set, Shield, unwell, saved): 45 s after the last event clip, \(ChatterRules.careCap) a workout, as before.",
        ]
    }
}

/// One set under way, as the host sees it at a pulse.
public struct SetUnderWay: Codable, Sendable {
    /// The set (its row), so a new set starts its slots afresh.
    public let id: String
    public let exercise: Exercise
    /// Its place among the exercise's sets, warm-ups first (1 = the exercise's first set).
    public let ordinal: Int
    /// When its window began (the rest's end, or the first set's window start). Nil: the director's own record of
    /// the last "next set" tap (a rest ended early).
    public let start: Date?
    /// The time the set should take (the white clock), in seconds.
    public let window: TimeInterval
    public init(id: String, exercise: Exercise, ordinal: Int, start: Date?, window: TimeInterval) {
        self.id = id; self.exercise = exercise; self.ordinal = ordinal; self.start = start; self.window = window
    }
}

/// The timing rules as numbers (the admin page shows them).
public enum ChatterRules {
    /// Set talk's first slot: from this many seconds into the set's window. The line comes at the first pulse in it
    /// that the spacing lets through (TASK-035: on Chatty the rest-over call at the window's start would otherwise
    /// keep every set's talk away).
    // DECISION (TASK-035): the slot stays open until 16 s in (it was 4–7 s): the rest-over call starts the window and
    // the short gap after it is 10 s (Chatty) or 15 s (Normal), so "every set" can only hold if the set's line may
    // follow the call.
    public static let earlySlot: ClosedRange<TimeInterval> = 4...16
    /// Chatty's hype in the middle of a set: from this fraction of the window, while its clip still ends inside it.
    // DECISION (TASK-035): "in the middle of a set" is read literally (it was two thirds in, a 3 s slot).
    public static let midFraction = 0.5
    /// The shortest window that gets the middle hype.
    public static let midSetWindow: TimeInterval = 30
    /// Rest chatter's slot: seconds into the rest. The line comes at the first pulse in it that the spacing lets
    /// through; at the slot's end with no voice it is not said.
    // DECISION (TASK-035): the slot stays open to 40 s in (it was 15–20 s), so a key moment at the log (a record,
    // the last set) does not cost that rest its line: the long gap after it is 25 s (Chatty) or 35 s (Normal).
    // VOICE-003 (founder, 2026-11-30): early in the rest, right after the log's own line, so a user who skips the
    // rest is unlikely to land on a line still playing: from 4 s in (the clink and the bell before it).
    public static let restSlot: ClosedRange<TimeInterval> = 4...40
    /// A rest-chatter clip ends at least this long before the rest does (the last 10 s ticks and the bell).
    public static let restMargin: TimeInterval = 12
    /// Rests shorter than this pick only from the shorter half of the lines.
    public static let shortRest: TimeInterval = 90
    /// Chatty: rests of this length or more get a second, shorter line around their middle.
    public static let longRest: TimeInterval = 120
    /// The second line's slot: from the rest's middle for this many seconds.
    public static let secondSlotLength: TimeInterval = 10
    /// The care lines keep their own rule (as before TASK-035): 45 s after the last event clip, start to start.
    public static let careGap: TimeInterval = 45
    /// The care lines keep a cap of their own (they shared the tier's 6 / 10 / 14 with every event before).
    // DECISION (TASK-035): 6 care clips a workout, the old lowest, whatever the tier (care is never chattier).
    public static let careCap = 6
}

extension Scenario {
    /// Set talk: short lines while a set is under way.
    public var isSetTalk: Bool { self == .hype || self == .cue }
    /// Rest chatter or set talk.
    public var isChatter: Bool { self == .ambient || isSetTalk }
    /// TASK-035: the key moments, always spoken in a workout whatever Coach talk says (no budget, no spacing; never
    /// over another clip): the opening line at START, the first line of each new exercise, a personal record, the
    /// clock turning yellow (`over30`) and red (`over120`), the last set (`lastTwo`, the line the packs have for the
    /// end of the sets) and the finish. The short-night opener and finish are care lines and keep the care rules.
    public var isKeyMoment: Bool {
        switch self {
        case .start, .dawn, .lunch, .rush, .night, .weekday, .rested,
             .exercise, .record, .over30, .over120, .lastTwo, .finish, .shortFinish, .longFinish: return true
        default: return false
        }
    }
}

extension CoachLine {
    /// A cue line's family, from its id (`<coach>.any.cue.<family>.<nnn>`, checked by the content sync).
    public var cueFamily: CueFamily? {
        guard scenario == .cue else { return nil }
        let parts = id.split(separator: ".")
        return parts.count == 5 ? CueFamily(rawValue: String(parts[3])) : nil
    }
}

/// What the chatter remembers within one workout.
struct ChatterState: Codable, Sendable {
    var restVoices = 0
    var setVoices = 0
    /// Rests started in this workout (rest chatter's turn on Normal: the 1st, 3rd, 5th …).
    var rests = 0
    /// Starts of the last rest-chatter and set-talk clips, and the end of the last chatter clip.
    var lastRest: Date?
    var lastSet: Date?
    var ends: Date?
    var paused = false
    /// The last "next set" tap (a rest ended early): the set under way began there.
    var goAt: Date?
    var set: SetTalk?
    // TASK-035 (optional, so a state saved before it decodes): the starts of the last long clip (rest chatter, any
    // event but the rest-over call) and of the last short one (set talk, the rest-over call) in this workout, for
    // the spacing of Coach talk; and why the last line was or was not spoken (the admin page).
    var lastLong: Date?
    var lastShort: Date?
    var verdict: String?
    var verdictAt: Date?
    /// The exercises whose first line was shown in this workout (only that one is a key moment: the logger sends
    /// the preview again whenever it shows the exercise).
    var introduced: [String]?
    /// VOICE-003: the exercise the logger shows now (its last preview or swap): an opener queued for another is stale.
    var previewed: String?
    /// VOICE-003: the length of the last rest started in this workout (the room of a line said at a set's log).
    var lastRestLength: TimeInterval?
    /// VOICE-003: the exercise whose first line waits for the user to settle on it and for the coach's beat.
    var pending: Exercise?
    var pendingSince: Date?
    var pendingBeat: TimeInterval?
    /// The exercises with a set logged in this workout (coming back to one: silence).
    var started: [String]?
    /// When the last line (words included) went up.
    var lastLineAt: Date?
}

/// The set under way and its two slots (each said at most once; `early` / `late`: that slot is done).
struct SetTalk: Codable, Sendable {
    let id: String
    let start: Date
    var window: TimeInterval
    var ordinal: Int
    var exercise: Exercise
    var early = false
    var late = false
}

/// TASK-035: the value that marks which slot an opportunity of chatter belongs to (never a token of a line).
let slotKey = "slot"

/// One rule of the admin page: whether it lets a line through now, and why not.
public struct TalkCheck: Sendable, Identifiable {
    public let rule: String
    public let ok: Bool
    public let detail: String
    public var id: String { rule }
}

extension CoachDirector {
    var talk: ChatterState {
        get { state.chatter ?? ChatterState() }
        set { state.chatter = newValue }
    }

    /// Rest chatter's turn in this rest at the current density.
    func restTurn(_ rest: Int) -> Bool {
        switch settings.talk {
        case .quiet: return false
        case .normal: return rest % 2 == 1
        case .chatty: return true
        }
    }

    /// TASK-035: the rest-over call's turn at this rest's end (on screen; the locked call is always made).
    mutating func restCallTurn() -> Bool {
        switch settings.talk {
        // As before TASK-035: one rest end in three, at random.
        case .quiet: return Int.random(in: 0..<3, using: &rng) == 0
        // DECISION (TASK-035): "1 in 2" is every second rest, the ones without rest chatter (the 2nd, 4th …), so
        // the two take turns instead of meeting by chance.
        case .normal: return talk.rests % 2 == 0
        case .chatty: return true
        }
    }

    /// The kind of set talk this slot offers (nil: this set stays quiet at this density).
    func setTalkKind(ordinal: Int, late: Bool, exercise: Exercise) -> Scenario? {
        let kind: Scenario?
        switch (settings.talk, late) {
        case (.quiet, _): kind = nil
        // The middle slot is Chatty's only (the table: hype in the middle of a set, Chatty).
        case (.normal, true): kind = nil
        case (.chatty, true): kind = .hype
        // The first set of each exercise gets a cue; after it every second set speaks, hype and cue in turn.
        case (.normal, false): kind = ordinal <= 1 ? .cue : ordinal % 2 == 0 ? (ordinal / 2 % 2 == 1 ? .hype : .cue) : nil
        case (.chatty, false): kind = ordinal % 2 == 1 ? .cue : .hype
        }
        // Cardio (no cue family) gets hype only.
        if kind == .cue && exercise.cue == nil { return .hype }
        return kind
    }

    /// The reduction of a set pulse: a set-talk opportunity while a slot is open, this set's turn has come and the
    /// spacing lets a short line through now (otherwise the next pulse tries again, until the slot closes).
    mutating func reduceSetPulse(_ pulse: SetUnderWay, now: Date) -> [Opportunity] {
        // VOICE-003: a set of the exercise whose first line still waits has begun: its room is gone.
        if talk.pending?.key == pulse.exercise.key { dropOpener("a set began before it could be said", at: now) }
        guard state.session != nil, settings.talk != .quiet, !talk.paused, !state.shield, !pulse.id.isEmpty,
              pulse.window.isFinite, pulse.window > 0 else { return [] }
        // Still resting: the rest has its own chatter.
        if let rest = state.rest, now < rest.end { return [] }
        guard let from = pulse.start ?? talk.goAt else { return [] }
        if talk.set?.id != pulse.id || talk.set?.start != from {
            talk.set = SetTalk(id: pulse.id, start: from, window: pulse.window, ordinal: pulse.ordinal, exercise: pulse.exercise)
        } else {
            talk.set?.window = pulse.window
            talk.set?.ordinal = pulse.ordinal
            talk.set?.exercise = pulse.exercise
        }
        let elapsed = now.timeIntervalSince(from)
        // Past the window the clock is yellow (later red), or the forgiving first set counts "+m:ss": nothing.
        guard elapsed >= 0, elapsed < pulse.window, var set = talk.set else { return [] }
        let midFrom = pulse.window * ChatterRules.midFraction
        let middle = settings.talk.midSetHype && pulse.window >= ChatterRules.midSetWindow
        // The first slot closes at its end, or where the middle one opens.
        let earlyEnd = middle ? min(ChatterRules.earlySlot.upperBound, midFrom) : ChatterRules.earlySlot.upperBound
        var slot: Int?
        if !set.early {
            if elapsed >= earlyEnd {
                set.early = true
                note("set talk (set \(pulse.ordinal), first slot): not said, the slot passed while the spacing or the screen held it", at: now)
            } else if elapsed >= ChatterRules.earlySlot.lowerBound {
                slot = 0
            }
        }
        if slot == nil, !set.late {
            if !middle { set.late = true } else if elapsed >= midFrom { slot = 1 }
        }
        var kind: Scenario?
        if let open = slot {
            kind = setTalkKind(ordinal: pulse.ordinal, late: open == 1, exercise: pulse.exercise)
            // Not this set's turn: the slot is done.
            if kind == nil { if open == 0 { set.early = true } else { set.late = true } }
        }
        talk.set = set
        // The spacing is waited for here (a cheap check before any line is dealt).
        guard let kind, let open = slot, shortLineSpacingOK(at: now) else { return [] }
        return [Opportunity(kind, exercise: pulse.exercise, values: [slotKey: Double(open)])]
    }

    /// TASK-035: the reduction of a rest pulse (once a second during the rest): the first slot from 4 s in, in the
    /// rests whose turn it is; on Chatty, in rests of 2 minutes or more, the second slot from the rest's middle.
    /// Each slot is offered while the spacing lets a long line through now, until it closes.
    mutating func reduceRestPulse(now: Date) -> [Opportunity] {
        guard let rest = state.rest, !rest.ended, now < rest.end, state.session != nil, !talk.paused, !state.shield
        else { return [] }
        let elapsed = now.timeIntervalSince(rest.start), total = rest.end.timeIntervalSince(rest.start)
        if !rest.ambientSent {
            guard elapsed >= ChatterRules.restSlot.lowerBound else { return [] }
            guard restTurn(talk.rests) else { state.rest?.ambientSent = true; return [] }
            if elapsed > ChatterRules.restSlot.upperBound {
                state.rest?.ambientSent = true
                note("rest chatter (rest \(talk.rests)): not said, the slot passed while the spacing or the screen held it", at: now)
                return []
            }
            return longLineSpacingOK(at: now) ? [Opportunity(.ambient, values: [slotKey: 0])] : []
        }
        guard rest.secondSent != true, settings.talk.secondRestLine, total >= ChatterRules.longRest,
              elapsed >= total / 2 else { return [] }
        if elapsed >= total / 2 + ChatterRules.secondSlotLength {
            state.rest?.secondSent = true
            note("second rest line (rest \(talk.rests)): not said, the slot passed while the spacing or the screen held it", at: now)
            return []
        }
        return longLineSpacingOK(at: now) ? [Opportunity(.ambient, values: [slotKey: 1])] : []
    }

    /// Present a chatter opportunity that passed every moment rule of `handle` (its slot is then done).
    /// Set talk is voiced or not said at all. The first rest line is voiced when every voice rule lets it; otherwise
    /// it shows its words (as before TASK-033), except that nothing fitting is never forced into speech. The second
    /// rest line (Chatty) is voiced from the shorter half of the lines, or not said.
    mutating func chatterMoment(_ opportunity: Opportunity, now: Date) -> CoachMoment? {
        let slot = Int(opportunity.values[slotKey] ?? 0)
        if opportunity.scenario.isSetTalk {
            if slot == 0 { talk.set?.early = true } else { talk.set?.late = true }
        } else if slot == 0 {
            state.rest?.ambientSent = true
        } else {
            state.rest?.secondSent = true
        }
        // The rules are read from the state as it is now, before anything is dealt.
        let view = self
        let voiced: (CoachLine) -> Bool = { line in
            guard line.audioSeconds != nil,
                  let stem = line.clipStem(language: view.settings.language, address: view.settings.address),
                  view.hasClip(stem + ".m4a") else { return false }
            return view.mayVoice(line, form: .banterBox, foreground: true, now: now, voiceAt: nil)
        }
        let what = opportunity.scenario.isSetTalk ? "set talk (set \(talk.set?.ordinal ?? 0), \(slot == 0 ? "first" : "middle") slot)"
            : slot == 0 ? "rest chatter (rest \(talk.rests))" : "second rest line (rest \(talk.rests))"
        if opportunity.scenario.isSetTalk {
            // DECISION: set talk is a spoken register; with no voice to hear it shows nothing (the user is lifting).
            // A cue with every line of its family spent gives way to hype.
            let kinds: [Scenario] = opportunity.scenario == .cue ? [.cue, .hype] : [.hype]
            for kind in kinds {
                let next = Opportunity(kind, exercise: opportunity.exercise, values: opportunity.values)
                if let moment = deal(next, now: now, foreground: true, only: voiced) {
                    note("\(what): spoken, \(moment.line.id)", at: now)
                    return moment
                }
            }
            note("\(what): not said, \(chatterRefusal(opportunity.scenario, now: now))", at: now)
            return nil
        }
        let shortHalf = shortHalfLimit(always: slot == 1)
        if let moment = deal(opportunity, now: now, foreground: true, only: { line in
            if let limit = shortHalf, (line.audioSeconds ?? .infinity) > limit { return false }
            return voiced(line)
        }) {
            note("\(what): spoken, \(moment.line.id)", at: now)
            return moment
        }
        let why = chatterRefusal(.ambient, now: now)
        if slot == 1 {
            note("\(what): not said, \(why)", at: now)
            return nil
        }
        // DECISION: no line can be heard now (voice off or muted, no clip on the device, the cap, nothing fits):
        // the words show, as rest chatter did before.
        note("\(what): words only, \(why)", at: now)
        return deal(opportunity, now: now, foreground: true, voice: false)
    }

    /// The longest rest-chatter clip allowed (the median of this coach and tier's rest chatter): in rests under
    /// 90 s, and (`always`) for Chatty's second line. Nil: any length.
    func shortHalfLimit(always: Bool = false) -> TimeInterval? {
        guard always || (state.rest.map { $0.end.timeIntervalSince($0.start) < ChatterRules.shortRest } ?? false)
        else { return nil }
        let lengths = pools[.ambient, default: []].filter {
            $0.coach == settings.coach && $0.available(at: settings.tier)
        }.compactMap(\.audioSeconds).sorted()
        guard !lengths.isEmpty else { return nil }
        let middle = lengths.count / 2
        return lengths.count % 2 == 1 ? lengths[middle] : (lengths[middle - 1] + lengths[middle]) / 2
    }

    /// The end of the coach's clip playing now (an event's or the chatter's), if any.
    var clipEnds: Date { max(state.voiceEnds ?? .distantPast, talk.ends ?? .distantPast) }

    /// TASK-035: a short line (set talk) may start now: no clip playing, and Coach talk's short gap since the last
    /// clip of either length.
    func shortLineSpacingOK(at: Date) -> Bool {
        // VOICE-003: and a breather after the clip before it is over.
        guard let short = settings.talk.shortGap, at >= clipEnds.addingTimeInterval(ChatterRules.breather) else { return false }
        let t = talk
        let last = max(t.lastLong ?? .distantPast, t.lastShort ?? .distantPast)
        return at.timeIntervalSince(last) >= short
    }

    /// TASK-035: a long line (rest chatter, an event other than a key moment) may start now: no clip playing (the
    /// events cut a chatter clip instead, `chatter: false`), the long gap since the last long clip and the short gap
    /// since the last short one.
    func longLineSpacingOK(at: Date, chatter: Bool = true) -> Bool {
        // VOICE-003: and a breather after the clip before it is over.
        guard let long = settings.talk.longGap, let short = settings.talk.shortGap,
              at >= (chatter ? clipEnds : state.voiceEnds ?? .distantPast).addingTimeInterval(ChatterRules.breather)
        else { return false }
        let t = talk
        return at.timeIntervalSince(t.lastLong ?? .distantPast) >= long
            && at.timeIntervalSince(t.lastShort ?? .distantPast) >= short
    }

    /// The chatter's own voice rules (the route, the switch and the volume are checked by `mayVoice` first): the
    /// spacing, Coach talk's cap, and the clip ending inside the set's window (set talk) or `restMargin` before the
    /// rest does (rest chatter).
    func chatterMayVoice(_ line: CoachLine, seconds: TimeInterval, at: Date) -> Bool {
        guard state.session != nil, seconds.isFinite, seconds > 0 else { return false }
        let t = talk
        if line.scenario.isSetTalk {
            guard shortLineSpacingOK(at: at), t.setVoices < settings.talk.setTalkCap ?? .max,
                  let set = t.set, at.addingTimeInterval(seconds) <= set.start.addingTimeInterval(set.window) else { return false }
            // VOICE-003: a short clip only (`setTalkMax`), never into a timed cue.
            return fitsRoom(line.scenario, seconds: seconds, start: at)
        }
        guard line.scenario == .ambient, longLineSpacingOK(at: at), t.restVoices < settings.talk.restChatterCap ?? .max,
              let rest = state.rest, seconds <= rest.end.timeIntervalSince(at) - ChatterRules.restMargin else { return false }
        return fitsRoom(line.scenario, seconds: seconds, start: at)
    }

    /// Why no chatter line of `kind` could be voiced now (English, the admin page).
    func chatterRefusal(_ kind: Scenario, now: Date) -> String {
        if settings.textOnly { return "voice off (Settings or the speaker key)" }
        if settings.volume <= 0 { return "volume 0" }
        let t = talk
        if kind.isSetTalk, let cap = settings.talk.setTalkCap, t.setVoices >= cap { return "set talk cap \(cap) reached" }
        if kind == .ambient, let cap = settings.talk.restChatterCap, t.restVoices >= cap { return "rest chatter cap \(cap) reached" }
        if now < clipEnds { return "a clip is playing" }
        return kind.isSetTalk ? "no line left whose clip is on this device and ends inside the window"
            : "no line left whose clip is on this device and ends 12 s before the rest does"
    }

    /// Spend a chatter clip (its own counts and spacing; the events' budget stays untouched).
    mutating func spendChatter(_ line: CoachLine, seconds: TimeInterval, at now: Date) {
        talk.ends = now.addingTimeInterval(seconds)
        if line.scenario.isSetTalk {
            talk.lastSet = now
            talk.lastShort = now
            talk.setVoices += 1
        } else {
            talk.lastRest = now
            talk.lastLong = now
            talk.restVoices += 1
        }
    }

    /// TASK-035: remember why the last line was or was not spoken (the admin page).
    mutating func note(_ verdict: String, at now: Date) {
        guard state.session != nil || state.chatter != nil else { return }
        talk.verdict = verdict
        talk.verdictAt = now
    }

    // MARK: Admin

    /// A presentation of one line for the admin page's "play": its words and its clip when installed. Spends nothing
    /// and changes no state.
    public func sample(_ id: String) -> CoachMoment? {
        guard let line = pools.values.lazy.flatMap({ $0 }).first(where: { $0.id == id }) else { return nil }
        let text = line.text[settings.language].resolve(settings.address)
        let stem = line.clipStem(language: settings.language, address: settings.address).flatMap { hasClip($0 + ".m4a") ? $0 : nil }
        return CoachMoment(line: line, text: text, form: .banterBox, priority: .chatter, audioStem: stem,
                           duckAudio: stem != nil, dismissal: .automatic, staging: nil, redOvertime: false,
                           voiceVolume: stem == nil ? 0 : min(max(settings.volume, 0), 1))
    }

    /// The playable lines of a chatter scenario for the current coach (and tier, except cues), in id order.
    public func chatterLines(_ scenario: Scenario) -> [CoachLine] {
        pools[scenario, default: []].filter { $0.coach == settings.coach && $0.available(at: settings.tier) }
            .sorted { $0.id < $1.id }
    }

    /// The admin page's verdicts for rest chatter (`rest: true`) or set talk at the clock's current moment.
    public func talkChecks(rest: Bool) -> [TalkCheck] {
        let now = clock()
        let t = talk
        var checks: [TalkCheck] = []
        func add(_ rule: String, _ ok: Bool, _ detail: String) { checks.append(TalkCheck(rule: rule, ok: ok, detail: detail)) }
        func ago(_ date: Date?) -> String { date.map { "\(Int(now.timeIntervalSince($0))) s ago" } ?? "never" }
        add("Coach talk", settings.talk != .quiet, settings.talk == .quiet ? "Quiet: key moments only" : settings.talk.rawValue.capitalized)
        add("Workout followed", state.session != nil, state.session == nil ? "no workout" : "yes")
        let care = (state.sleepHours ?? 8) < 6 ? "short night: care lines only" : state.protectedSet ? "failed set: care lines only"
            : state.shield ? "Rest Shield up" : nil
        add("Care day", care == nil, care ?? "no")
        add("Paused", !t.paused, t.paused ? "workout paused" : "no")
        let held = state.editing ? "an input sheet is open (nothing is queued)"
            : (state.silentUntil ?? .distantPast) > now ? "waved off: quiet \(Int((state.silentUntil ?? now).timeIntervalSince(now))) s more"
            : state.active.map { "a line is on screen (\($0))" }
        add("Screen free", held == nil, held ?? "yes")
        let voiceOff = settings.textOnly ? "voice off (Settings or the speaker key)" : settings.volume <= 0 ? "volume 0" : nil
        add("Voice", voiceOff == nil, voiceOff ?? "on")
        let ends = clipEnds
        add("No clip playing", now >= ends, now >= ends ? "yes" : "a clip ends in \(Int(ends.timeIntervalSince(now)) + 1) s")
        let short = settings.talk.shortGap, long = settings.talk.longGap
        if rest {
            guard let r = state.rest else {
                add("Resting", false, "no rest running")
                return checks
            }
            let elapsed = now.timeIntervalSince(r.start), left = r.end.timeIntervalSince(now), total = r.end.timeIntervalSince(r.start)
            add("Resting", left > 0, left > 0 ? "\(Int(elapsed)) s in, \(Int(left)) s left" : "the rest is over")
            let second = settings.talk.secondRestLine && total >= ChatterRules.longRest
            let slotText = "first slot \(Int(ChatterRules.restSlot.lowerBound))–\(Int(ChatterRules.restSlot.upperBound)) s " + (r.ambientSent ? "(done)" : "(open)")
                + (second ? String(format: "; second %.0f–%.0f s ", total / 2, total / 2 + ChatterRules.secondSlotLength) + (r.secondSent == true ? "(done)" : "(open)") : "")
            let inSlot = (!r.ambientSent && ChatterRules.restSlot.contains(elapsed))
                || (second && r.secondSent != true && elapsed >= total / 2 && elapsed < total / 2 + ChatterRules.secondSlotLength)
            add("Slot", inSlot, slotText + "; \(Int(elapsed)) s into the rest")
            add("This rest's turn", restTurn(t.rests), "rest \(t.rests) of the workout at \(settings.talk.rawValue)")
            let cap = settings.talk.restChatterCap
            add("Clips this workout", t.restVoices < cap ?? .max, "\(t.restVoices) of " + (cap.map(String.init) ?? "no cap"))
            add("Spacing", longLineSpacingOK(at: now),
                "needs \(long.map { "\(Int($0)) s" } ?? "n/a") after a long clip (last \(ago(t.lastLong))), \(short.map { "\(Int($0)) s" } ?? "n/a") after a short one (last \(ago(t.lastShort)))")
            let room = left - ChatterRules.restMargin
            let limit = shortHalfLimit(always: r.ambientSent && second)
            let lines = chatterLines(.ambient)
            let fitting = lines.filter { line in
                let seconds = line.audioSeconds ?? .infinity
                return seconds <= room && seconds <= (limit ?? .infinity)
            }
            add("Fits before the rest ends", !fitting.isEmpty,
                "room \(Int(max(0, room))) s (ends 12 s before the rest); \(fitting.count) of \(lines.count) lines fit"
                    + (limit.map { String(format: "; shorter half: lines up to %.1f s", $0) } ?? ""))
        } else {
            guard let set = t.set else {
                add("Set under way", false, "no set pulse yet (resting, or no set open)")
                return checks
            }
            let elapsed = now.timeIntervalSince(set.start)
            let resting = state.rest.map { now < $0.end } ?? false
            add("Set under way", !resting && elapsed >= 0 && elapsed < set.window,
                resting ? "still resting" : elapsed >= set.window ? "past the window (yellow or later)" : "\(Int(elapsed)) s of \(Int(set.window)) s")
            let middle = settings.talk.midSetHype && set.window >= ChatterRules.midSetWindow
            let midFrom = set.window * ChatterRules.midFraction
            add("Slots", true, "first from 4 s " + (set.early ? "(done)" : "(open)")
                + (middle ? String(format: "; middle from %.0f s ", midFrom) + (set.late ? "(done)" : "(open)") : "; no middle slot"))
            let early = setTalkKind(ordinal: set.ordinal, late: false, exercise: set.exercise)
            let late = middle ? setTalkKind(ordinal: set.ordinal, late: true, exercise: set.exercise) : nil
            add("This set's turn", early != nil || late != nil,
                "set \(set.ordinal) of \(set.exercise.en): first slot \(early.map { "\($0)" } ?? "quiet"), middle \(late.map { "\($0)" } ?? "quiet")"
                    + " (cue family \(set.exercise.cue?.rawValue ?? "none: hype only"))")
            let cap = settings.talk.setTalkCap
            add("Clips this workout", t.setVoices < cap ?? .max, "\(t.setVoices) of " + (cap.map(String.init) ?? "no cap"))
            let gap = [t.lastLong, t.lastShort].compactMap { $0 }.max()
            add("Spacing", shortLineSpacingOK(at: now), "needs \(short.map { "\(Int($0)) s" } ?? "n/a") after any clip (last \(ago(gap)))")
            add("Ends inside the window", elapsed < set.window - 1.2, "\(Int(max(0, set.window - elapsed))) s of the window left")
        }
        return checks
    }
}
