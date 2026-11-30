// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Stateful, single-owner director. Supply a clock and RNG, restore the state
/// from disk, then process events serially on the host's chosen executor.
public struct CoachDirector<RNG: RandomNumberGenerator> {
    public var settings: CoachSettings
    public internal(set) var state: DirectorState
    public let config: DirectorConfig
    let clock: () -> Date
    let hasClip: (String) -> Bool
    var rng: RNG
    let pools: [Scenario: [CoachLine]]
    /// TASK-034: the line being dealt is the called cry of `restEndCalled` (its voice is outside the budget).
    private var calledCry = false
    /// TASK-035: the line being dealt is a key moment of the workout (`Scenario.isKeyMoment`): always spoken, no
    /// budget, no spacing; it only waits for a clip still playing.
    private var dealingKey = false
    /// VOICE-003: when the moment being dealt will start (after the line being spoken and its breather).
    private var queuedStart: Date?

    /// Build a serial event consumer with an injected clock and RNG. Pass
    /// hasClip to check the installed, content-root-relative clip path before
    /// spending a voice slot. Its default assumes declared files are installed.
    /// A dealt line whose clip is missing gives way, when the moment may speak,
    /// to a line of the same scenario and tier whose clip is installed.
    public init(pack: LinePack, settings: CoachSettings = .init(), state: DirectorState = .init(),
                config: DirectorConfig = .init(), clock: @escaping () -> Date, random: RNG,
                hasClip: @escaping (String) -> Bool = { _ in true }) {
        self.settings = settings
        self.state = state
        self.config = config
        self.clock = clock
        self.hasClip = hasClip
        self.rng = random
        pools = pack.playableByScenario
    }

    /// The coach picker's audition (onboarding, Settings), for a throwaway director: the hiring line when it can be
    /// heard on this device; otherwise a start-of-workout line, then a battle cry, of this coach and tier that can
    /// (the built-in starter set has them for every coach, tier and language), so picking a coach is heard and the
    /// words shown are the words spoken. Words only (the hiring line) when nothing can be heard.
    public mutating func audition() -> CoachMoment? {
        let now = clock()
        let hired = deal(Opportunity(.hired), now: now, foreground: true)
        if hired?.audioStem != nil { return hired }
        for scenario in [Scenario.start, .cry] {
            var sample = self
            sample.state = DirectorState()
            if let spoken = sample.deal(Opportunity(scenario), now: now, foreground: true), spoken.audioStem != nil {
                self = sample
                return spoken
            }
        }
        return hired
    }

    /// A line the person has already heard outside this director's own dealing (the coach picker's audition, which
    /// deals from a throwaway director): remembered as if dealt here, so the next days do not repeat it. The first
    /// workout's opener draws from the same start-of-workout lines the audition falls back to; hearing the same line
    /// twice in the first minutes would make the coaches sound thin (founder, 2026-11-29).
    public mutating func remember(_ moment: CoachMoment) {
        let now = clock()
        for key in historyKeys(moment.line) + ["\(settings.language.rawValue):\(moment.text.lowercased())"] {
            state.recent[key] = now
        }
    }

    /// Apply one observation and possibly issue a presentation.
    public mutating func handle(_ event: CoachEvent) -> CoachMoment? { handle([event]) }

    /// Reduce events in caller order, then choose the highest priority. Discard
    /// losing events. A care opportunity suppresses teasing even if its pool is dry.
    public mutating func handle(_ events: [CoachEvent]) -> CoachMoment? {
        let now = clock()
        reconcileTimerVoice(at: now)
        // VOICE-003 self-correction: no plan reaches this far (a clock that went back, a lost report): start clean.
        if clipEnds > now.addingTimeInterval(120) { voiceQuiet(at: now) }
        // A workout followed before these events (its finish clears the session while the events are reduced).
        let followedWorkout = state.session != nil
        var candidates: [Opportunity] = []
        var atRestBoundary = false
        /// The line a fresh START opens with (greeting, rested or short-night opener), when these events hold one.
        var opener: Scenario?
        for event in events {
            switch event {
            case .workoutStarted, .nextSetStarted, .setLogged, .restStarted,
                 .workoutFinished, .unwellExit, .forgottenWorkoutSaved:
                state.deferred = nil
            default: break
            }
            switch event {
            case .nextSetStarted, .setLogged, .workoutFinished, .unwellExit, .restStarted, .setFailed, .forgottenWorkoutSaved:
                candidates.removeAll { $0.scenario.isOvertimeStage || [.cry,.ambient,.abandon,.hype,.cue].contains($0.scenario) }
            default: break
            }
            let fresh = reduce(event, now: now)
            // A state-only set (logged on the wrist while the phone is away) changes the state, never the moment.
            if case let .setLogged(set) = event, set.stateOnly { continue }
            switch event {
            case .restEnded, .restEndCalled: atRestBoundary = fresh.contains { $0.scenario == .cry }
            default: break
            }
            if case .nextSetStarted = event { atRestBoundary = false }
            if case .workoutStarted = event, let first = fresh.first { opener = first.scenario }
            candidates += fresh
        }
        // VOICE-003: a switch (the next exercise, a skipped rest, a logged set) may have made a planned clip stale.
        prunePlan(at: now)
        // The first line of the exercise the user settled on: only when nothing else is to be said now.
        if candidates.isEmpty, let opener = pendingOpener(at: now) { candidates = [opener] }
        guard var best = candidates.first else { return nil }
        for other in candidates.dropFirst() where other.scenario.priority.rawValue > best.scenario.priority.rawValue {
            best = other
        }
        // User-initiated medical exit always wins ties with other care signals.
        if let exit = candidates.first(where: { $0.scenario == .unwell }) { best = exit }
        let key = best.scenario
        let care = key.priority == .care
        // DECISION (device report 2026-11-28): the Rest Shield quiets the coach on the days off, not inside a workout
        // the athlete chose to start anyway (`docs/02` §5: a day trained under the shield counts as a normal day). The
        // coach is back for that workout, its finish included; the shield's care line returns with the home. The
        // short-night rule stays as designed: after its own opener (the low-sleep care line) only care lines speak.
        let shieldQuiet = state.shield && state.session == nil && !followedWorkout
        if !care && (shieldQuiet || (state.session != nil && ((state.sleepHours ?? 8) < 6 || state.protectedSet))) { return nil }
        // TASK-035: the key moments of a workout (its START and finish included) are always said.
        var keyMoment = key.isKeyMoment && (followedWorkout || state.session != nil)
        // Only the first line of each exercise in the workout: the logger previews it again whenever it shows it.
        let introducing = key == .exercise ? best.exercise?.key ?? "" : nil
        if let introducing, (talk.introduced ?? []).contains(introducing) { keyMoment = false }
        let pastRest = state.rest.map { now >= $0.end } ?? false
        // While lifting only the overtime, the rest-over call and set talk speak; TASK-035: and the key moments (the
        // first line of an exercise picked after the rest ran out was silenced here).
        if (state.lifting || pastRest) && !key.isOvertimeStage && !(key == .cry && atRestBoundary) && !key.isSetTalk
            && !keyMoment { return nil }
        if care, let active = state.active, active != .care || key == .unwell { state.active = nil }
        guard settings.visibility != .hidden,
              settings.visibility != .important || key.priority.rawValue >= Priority.fact.rawValue,
              now >= (state.silentUntil ?? .distantPast) || key == .unwell else { return nil }
        // TASK-033: chatter is never queued (an input sheet open: it is simply not said).
        if state.editing && key.isChatter { return nil }
        if state.editing {
            if state.deferred == nil || key.priority.rawValue >= state.deferred!.scenario.priority.rawValue {
                state.deferred = best
            }
            return nil
        }
        let escalating = key.isOvertimeStage && state.activeScenario?.isOvertimeStage == true
        // TASK-035: a key moment takes the screen from any line but a care line (it is shown, and spoken, once the
        // clip before it is over: `CoachMoment.delay`). The chatter takes it from the rest-over call or a record once
        // their clip is over: both wait for a tap, and on Chatty the call comes at every rest's end.
        // DECISION: only those two full-screen lines give way to chatter (never a care line, the overtime, the
        // abandon warning); a tap's 90 s of silence still holds.
        let takesOver = (keyMoment && state.active != .care)
            || (key.isChatter && [.cry, .record].contains(state.activeScenario) && state.active != .care
                && now >= (state.voiceEnds ?? .distantPast))
        guard state.active == nil || escalating || takesOver || key.priority.rawValue > state.active!.rawValue else {
            if keyMoment { note("\(key) (key moment): not shown, a care line is on screen", at: now) }
            return nil
        }
        // VOICE-003: a line never starts over the one being spoken: it starts after it (and the lines already queued
        // behind it) plus its breather. One that would by then be past its moment is not said.
        let start = queueStart(urgent: key.isUrgent, at: now)
        if start > latestStart(key, at: now) {
            note("\(key): not said, the coach is still talking", at: now)
            return nil
        }
        queuedStart = start
        defer { queuedStart = nil }
        if key.isChatter { return stamp(chatterMoment(best, now: now), best, now: now) }
        if key == .exercise { talk.pending = nil }
        dealingKey = keyMoment
        defer { dealingKey = false }
        if let moment = deal(best, now: now, foreground: true) {
            if keyMoment, let introducing { talk.introduced = (talk.introduced ?? []) + [introducing] }
            if keyMoment {
                note("\(key) (key moment): " + (moment.audioStem != nil ? "spoken" + (moment.delay > 0 ? String(format: " after the line before it (%.1f s)", moment.delay) : "")
                    : settings.textOnly || settings.volume <= 0 ? "words only, the voice is off"
                    : moment.line.audioSeconds == nil ? "words only, no line of it has a recording on this device"
                    : !fitsRoom(key, seconds: moment.line.audioSeconds ?? 0, start: start)
                        ? "words only, no recorded line fits its room (the next timed cue, or a long line in a set)"
                    : "words only, its clip is not on this device"), at: now)
            }
            return stamp(moment, best, now: now)
        }
        // A fresh START always opens with the coach (device report 2026-11-28). A greeting window holds three or four
        // lines per coach and tier, and the home shows one from the same pool every time it appears, so the three-day
        // no-repeat history could leave START nothing to say (no words, no voice). The opener then may repeat a line
        // of those days (never one of this workout), in the deck's no-repeat order.
        guard let opener, key == opener else { return nil }
        return stamp(deal(best, now: now, foreground: true, allowRecent: true), best, now: now)
    }

    /// VOICE-003: what the host's queue needs to know of a moment (urgent, how long it may wait, what it is about).
    private mutating func stamp(_ moment: CoachMoment?, _ opportunity: Opportunity, now: Date) -> CoachMoment? {
        guard var moment else { return nil }
        moment.urgent = moment.line.scenario.isUrgent
        moment.latestStart = latestStart(moment.line.scenario, at: now)
        let about = about(opportunity)
        moment.about = about
        talk.lastLineAt = max(talk.lastLineAt ?? .distantPast, now.addingTimeInterval(moment.delay))
        if moment.audioStem != nil, let seconds = moment.line.audioSeconds {
            let start = now.addingTimeInterval(moment.delay)
            state.planned = (state.planned ?? []).filter { $0.end > now }
                + [PlannedClip(start: start, end: start.addingTimeInterval(seconds), scenario: moment.line.scenario, about: about)]
        }
        return moment
    }

    private mutating func reduce(_ event: CoachEvent, now: Date) -> [Opportunity] {
        switch event {
        case let .workoutStarted(id):
            guard !id.isEmpty, id != state.lastSession, id != state.session else { return [] }
            // A different workout may start while the state still follows an earlier one: that one ended without the
            // coach being told (its result never opened, the app was closed on it). One workout runs at a time, so
            // it is over and is replaced below; before, the state kept following it (it is saved, so it never
            // healed) and every later START opened in silence with that workout's spent voice budget.
            state.session = id
            state.lastSession = id
            state.lastSetAt = nil
            state.voices = 0
            state.spokenInSession.removeAll()
            state.progress.removeAll()
            state.onTimeCount = 0
            state.protectedSet = false
            state.active = nil
            // Nothing from before this START keeps its opener away (device report 2026-11-28): the 45 s between clips
            // and a dismissal's 90 s silence are rules inside a workout (the host stops any clip still playing when
            // the opener plays), and an input flag or rest left behind by an app closed mid-edit is not this
            // workout's.
            state.lastVoice = nil
            state.voiceEnds = nil
            state.silentUntil = nil
            state.editing = false
            state.deferred = nil
            state.lifting = false
            state.rest = nil
            state.reservedTimerVoice = nil
            state.chatter = ChatterState()
            state.careVoices = nil
            if let day = state.sleepOn, !config.calendar.isDate(day, inSameDayAs: now) { state.sleepHours = nil }
            if let hours = state.sleepHours {
                if hours < 6 { return [Opportunity(.lowSleep, values: ["sleep": (hours * 60).rounded()])] }
                if hours >= 8 { return [Opportunity(.rested)] }
            }
            return [Opportunity(greeting(now))]
        case let .sleepPrompt(minutes):
            guard (0..<360).contains(minutes) else { return [] }
            state.sleepHours = Double(minutes) / 60
            state.sleepOn = now
            state.active = nil
            return [Opportunity(.lowSleep, values: ["sleep": Double(minutes)])]
        case .sleepRestChosen, .sleepLighterChosen:
            guard let day = state.sleepOn, config.calendar.isDate(day, inSameDayAs: now),
                  (state.sleepHours ?? 24) < 6 else { return [] }
            state.active = nil
            if case .sleepRestChosen = event {
                state.protectedDay = now
                return [Opportunity(.lowSleepRest)]
            }
            return [Opportunity(.lowSleepPush)]
        case let .sleepKnown(hours):
            guard hours.isFinite, (0...24).contains(hours) else { return [] }
            state.sleepOn = now
            state.sleepHours = hours
            if hours < 6 { state.active = nil; state.deferred = nil; state.reservedTimerVoice = nil }
            return hours < 6 && state.session != nil ? [Opportunity(.lowSleep, values: ["sleep": (hours * 60).rounded()])] : []
        case .workoutFinished, .unwellExit, .forgottenWorkoutSaved:
            let scenario: Scenario
            switch event {
            case .unwellExit: scenario = .unwell
            case .forgottenWorkoutSaved: scenario = .saved
            case let .workoutFinished(minutes, idle):
                // The shield no longer changes the finish: the coach was back for the workout (see `handle`).
                if state.protectedSet { scenario = .failure }
                else if (state.sleepHours ?? 8) < 6 { scenario = .lowSleep }
                else if let minutes, minutes.isFinite, (0..<18).contains(minutes) { scenario = .shortFinish }
                else if let minutes, minutes.isFinite, minutes > 115, idle { scenario = .longFinish }
                else { scenario = .finish }
            default: return []
            }
            guard state.session != nil || scenario == .saved else { return [] }
            if scenario == .unwell { state.protectedDay = now }
            state.reservedTimerVoice = nil
            state.session = nil
            let sleepMinutes = (state.sleepHours ?? 0) * 60
            state.sleepHours = nil
            state.protectedSet = false
            state.lifting = false
            state.active = nil
            state.rest = nil
            state.chatter = nil
            // VOICE-003: the results and packs that follow are a fresh visit to the pack flow.
            state.visit = nil
            return [Opportunity(scenario, values: ["sleep": sleepMinutes.rounded()])]
        case .inputChanged(let editing):
            state.editing = editing
            if !editing, let pending = state.deferred {
                state.deferred = nil
                if pending.scenario.isOvertimeStage {
                    guard let rest = state.rest else { return [] }
                    let elapsed = floor(now.timeIntervalSince(rest.lateFrom))
                    guard elapsed >= 30 else { return [] }
                    let stage = overtimeStage(elapsed)
                    state.rest?.stage = max(rest.stage, stage)
                    return [overtimeOpportunity(stage, elapsed)]
                }
                return [pending]
            }
        case .dismissed:
            if state.active != nil { state.silentUntil = now.addingTimeInterval(config.dismissalSilence) }
            state.active = nil
            state.deferred = nil
            state.reservedTimerVoice = nil
        case .presentationEnded:
            state.active = nil
        case let .appOpened(days, rest):
            if state.shield { return [Opportunity(.shield)] }
            if isProtected(on: now) { return [] }
            if rest { return [Opportunity(.dayOff)] }
            if days >= 2 { return [Opportunity(.returning, values: ["days": Double(days)])] }
            if state.session == nil { return [Opportunity(greeting(now))] }
        case .shieldChanged(let enabled):
            state.reservedTimerVoice = nil
            state.shield = enabled
            state.active = nil
            state.deferred = nil
            if enabled { return [Opportunity(.shield)] }
        case .coachHired: return [Opportunity(.hired)]
        case .coachDeparting: return [Opportunity(.departing)]
        case .coachArriving: return [Opportunity(.arriving)]
        case .tierChanged(let previous):
            if previous != settings.tier { return [Opportunity(previous.rank > settings.tier.rank ? .tierDown : .tierUp)] }
        case .portraitTapped(let count):
            if count == 5 { return [Opportunity(.portrait)] }
        case .streakMilestone(let days):
            if days > 0 { return [Opportunity(.streak, values: ["days": Double(days)])] }
        case .packOpened(let result):
            let moment: RevealMoment = result == .legendary ? .gold : result == .duplicate ? .duplicate : .ordinary
            return reveal(moment, now: now)
        case .cardStarredUp: return reveal(.starTwo, now: now)
        case .cardStarredUpTo(let stars): return reveal(stars >= 3 ? .starThree : .starTwo, now: now)
        default:
            guard state.session != nil else { return [] }
            return workout(event, now: now)
        }
        return []
    }

    private func overtimeStage(_ elapsed: TimeInterval) -> Int {
        switch elapsed {
        case 240...: return 3
        case 120...: return 2
        case 30...: return 1
        default: return 0
        }
    }

    private func overtimeOpportunity(_ stage: Int, _ elapsed: TimeInterval) -> Opportunity {
        Opportunity([Scenario.over30,.over120,.over240][stage - 1], values: ["overtime": elapsed])
    }

    private func greeting(_ now: Date) -> Scenario {
        let parts = config.calendar.dateComponents([.weekday,.hour,.minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        switch minute {
        case 300...510: return .dawn
        case 690...810: return .lunch
        case 1050...1200: return .rush
        case 1290...1439: return .night
        default:
            // DECISION: outside the named hour bands, weekend evening begins at 18:00.
            return parts.weekday == 2 || ([6,7].contains(parts.weekday ?? 0) && minute >= 1080) ? .weekday : .start
        }
    }

    private mutating func workout(_ event: CoachEvent, now: Date) -> [Opportunity] {
        switch event {
        case let .restStarted(id, duration, heavy):
            guard state.rest?.id != id, !id.isEmpty, duration.isFinite, duration > 0 else { return [] }
            state.reservedTimerVoice = nil
            state.rest = Rest(id: id, start: now, end: now.addingTimeInterval(duration), heavy: heavy)
            state.lifting = false
            talk.rests += 1
            talk.lastRestLength = duration
            talk.set = nil
            talk.goAt = nil
            // A set was just logged, or a rest begun: the workout is not paused (a lost resume never mutes the rest).
            talk.paused = false
        case let .restDeadlineChanged(end):
            guard state.rest != nil else { return [] }
            state.rest?.end = end
            state.rest?.ended = false
            state.reservedTimerVoice = nil
            if end > now { state.lifting = false }
            return []
        case .restPulse:
            // TASK-033 / TASK-035: Coach talk decides whose rest it is and how many lines it gets.
            return reduceRestPulse(now: now)
        case .restEnded, .restEndCalled:
            guard let rest = state.rest, !rest.ended, now >= rest.end else { return [] }
            state.rest?.ended = true
            state.lifting = true
            if case .restEndCalled = event {
                // TASK-034: the host's locked loop may come a moment late (it wakes once a second at most).
                // DECISION: the called cry is offered up to 3 s after the deadline, the window the host's "at zero"
                // uses for the bell; later it is silent like a late `restEnded`.
                return now.timeIntervalSince(rest.end) < 3 ? [Opportunity(.cry, values: [restCallKey: 1])] : []
            }
            // The zero crossing is the pre-set boundary. A late timer callback is silent.
            // DECISION: accept subsecond timer jitter at the zero crossing.
            // TASK-035: whose rest end gets the call is Coach talk's (Quiet 1 in 3, Normal 1 in 2, Chatty every one).
            if now.timeIntervalSince(rest.end) < 1, restCallTurn() { return [Opportunity(.cry)] }
        case .nextSetStarted:
            // VOICE-003: the set has begun: an exercise's first line still waiting has lost its room.
            dropOpener("a set began before it could be said", at: now)
            state.reservedTimerVoice = nil
            state.rest = nil
            state.lifting = true
            state.active = nil
            talk.goAt = now
            talk.set = nil
            talk.paused = false
        case let .liftingWindow(seconds):
            guard state.rest != nil, seconds.isFinite, seconds >= 0 else { return [] }
            state.rest?.window = seconds
            return []
        case .restOvertimeTick:
            guard let rest = state.rest else { return [] }
            let elapsed = floor(now.timeIntervalSince(rest.lateFrom))
            let stage = overtimeStage(elapsed)
            guard stage > rest.stage else { return [] }
            state.rest?.stage = stage
            return [overtimeOpportunity(stage, elapsed)]
        case .extraRestRequested:
            guard let rest = state.rest, rest.heavy, !rest.extended, now >= rest.end else { return [] }
            state.reservedTimerVoice = nil
            state.rest?.end = now.addingTimeInterval(60)
            state.rest?.extended = true
            state.rest?.ended = false
            state.lifting = false
            state.active = nil
            state.deferred = nil
        case let .setLogged(set):
            guard set.kg.isFinite, set.kg >= 0, set.reps >= 0 else { return [] }
            state.active = nil
            state.lifting = false
            state.rest = nil
            state.reservedTimerVoice = nil
            state.lastSetAt = now
            talk.set = nil
            talk.goAt = nil
            talk.started = (talk.started ?? []) + [set.exercise.key]
            if talk.pending?.key == set.exercise.key { dropOpener("a set was logged before it could be said", at: now) }
            let previousFailure = state.protectedSet
            state.protectedSet = set.rpe == 10
            let values = ["weight": set.kg, "reps": Double(set.reps)]
            var result: [Opportunity] = []
            func add(_ scenario: Scenario) { result.append(Opportunity(scenario, exercise: set.exercise, values: values)) }
            if state.protectedSet { add(.failure) }
            if set.personalRecord { add(.record) }
            if let target = set.targetReps, let offset = set.startOffsetSeconds,
               (-15...15).contains(offset), set.reps >= target { state.onTimeCount += 1 }
            else { state.onTimeCount = 0 }
            if state.onTimeCount == 3 { add(.onTime) }
            if let previous = set.previousKg, previous > 0, set.kg < previous * 0.85, !previousFailure,
               let sleep = state.sleepHours, sleep >= 6 { add(.reduced) }
            if let target = set.targetReps, set.reps < target, (set.rir ?? 0) >= 4 { add(.shortSet) }
            if let done = set.completedSets, let total = set.plannedSets, done > 0, done < total {
                if total - done == 2, state.progress.insert(.lastTwo).inserted { add(.lastTwo) }
                if Double(done)/Double(total) >= 0.5, state.progress.insert(.half).inserted { add(.half) }
            }
            return result
        case .setUndone:
            // The set is open again and its rest is gone. Drop anything said about it; say nothing new.
            state.reservedTimerVoice = nil
            state.rest = nil
            state.lifting = true
            state.active = nil
            state.deferred = nil
            talk.set = nil
            talk.goAt = nil
            return []
        case .setFailed:
            state.reservedTimerVoice = nil
            state.lifting = false
            talk.set = nil
            talk.goAt = nil
            state.rest = nil
            state.protectedSet = true
            return [Opportunity(.failure)]
        case let .abandonAttempt(completion, packs):
            if (0..<0.6).contains(completion), packs > 0 { return [Opportunity(.abandon)] }
        case let .exercisePreview(exercise):
            // VOICE-003: browsing never makes the coach talk. Arriving on an exercise only starts the wait for its
            // first line (`pendingOpener`); showing it again changes nothing.
            if talk.previewed != exercise.key {
                talk.previewed = exercise.key
                let done = (talk.introduced ?? []).contains(exercise.key) || (talk.started ?? []).contains(exercise.key)
                talk.pending = done ? nil : exercise
                talk.pendingSince = now
                talk.pendingBeat = Double.random(in: ChatterRules.openerBeat, using: &rng)
            }
            return []
        case let .exerciseSwapped(exercise):
            // The swap has its own lines; the new exercise gets no first line on top.
            talk.previewed = exercise.key
            talk.pending = nil
            talk.introduced = (talk.introduced ?? []) + [exercise.key]
            return [Opportunity(.swapped, exercise: exercise)]
        case let .weightEntryFlagged(high): return [Opportunity(high ? .typoHigh : .typoLow)]
        case .heavyOutdoorYesterdayBeforeLegDay: return [Opportunity(.outdoor)]
        case .warmupCompleted: return [Opportunity(.warmup)]
        case let .setPulse(pulse): return reduceSetPulse(pulse, now: now)
        case let .pauseChanged(paused): talk.paused = paused
        default: break
        }
        return []
    }

    // Each delivered language/address resolves to the same semantic ID. Also
    // remember the neutral scripts to catch identical copy under different IDs.
    private func historyKeys(_ line: CoachLine) -> [String] {
        [line.id] + Language.allCases.flatMap { language in
            line.text[language].all.map { "\(language.rawValue):\($0.lowercased())" }
        }
    }

    private func render(_ line: CoachLine, for event: Opportunity) -> String? {
        let locale = Locale(identifier: "en_US")
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        var text = line.text[settings.language].resolve(settings.address)
        // Replace only tokens in the original script. Catalogue labels are opaque.
        for key in Set(text.tokens).sorted(by: { $0 == "exercise" ? false : $1 == "exercise" || $0 < $1 }) {
            let value: String
            if key == "exercise", let exercise = event.exercise {
                value = settings.language == .en ? exercise.en : exercise.es
            } else if let number = event.values[key], let time = CoachTime.render(token: key, value: number) {
                value = time
            } else if var number = event.values[key], number.isFinite {
                if key == "weight", settings.pounds { number *= 2.20462262185 }
                guard let digits = formatter.string(from: NSNumber(value: number)) else { return nil }
                value = key == "weight" ? digits + (settings.pounds ? " lb" : " kg") : digits
            } else { return nil }
            text = text.replacingOccurrences(of: "{\(key)}", with: value)
        }
        return text
    }

    private mutating func reconcileTimerVoice(at now: Date) {
        if let sent = state.reservedTimerVoice, sent <= now {
            state.voices += 1
            state.lastVoice = max(sent, state.lastVoice ?? .distantPast)
            state.reservedTimerVoice = nil
            // TASK-035: the notice's clip is a long line for the spacing of what follows.
            if state.session != nil { talk.lastLong = max(sent, talk.lastLong ?? .distantPast) }
        }
    }

    /// `only`: the lines this moment may use (TASK-033: the chatter's voiced lines); the others stay in their deck.
    /// `voice: false`: words only. `reuse`: TASK-035, the pool is spent inside the workout: its deck deals again
    /// (never the same line twice in a row), the workout's and the three days' history aside.
    mutating func deal(_ event: Opportunity, now: Date, foreground: Bool, voiceAt: Date? = nil,
                       allowRecent: Bool = false, only: ((CoachLine) -> Bool)? = nil, voice: Bool = true,
                       reuse: Bool = false) -> CoachMoment? {
        let scenario = event.scenario
        let form = scenario.form(for: settings.tier)
        calledCry = scenario == .cry && event.values[restCallKey] != nil
        defer { calledCry = false }
        reconcileTimerVoice(at: now)
        let cutoff = now.addingTimeInterval(-86400 * Double(max(0, config.recentDays)))
        state.recent = state.recent.filter { $0.value > cutoff }
        let withinWorkout = state.session != nil || [.finish,.shortFinish,.longFinish,.unwell,.saved,.lowSleep,.failure,.shield].contains(scenario)
        let candidates = pools[scenario, default: []].filter {
            $0.coach == settings.coach && $0.available(at: settings.tier) && $0.fits(form, at: settings.tier) &&
            ($0.exercise == nil || $0.exercise == event.exercise?.key) && ($0.group == nil || $0.group == event.exercise?.group) &&
            ($0.scenario != .cue || $0.cueFamily == event.exercise?.cue)
        }
        let targeted = Dictionary(grouping: candidates) { (line: CoachLine) -> String in
            if let exercise = line.exercise { return "1." + exercise }
            if let group = line.group { return "2." + group.rawValue }
            if let family = line.cueFamily { return "2.cue." + family.rawValue }
            return "3.any"
        }
        let selectors = targeted.keys.sorted()
        // TASK-033: the chatter does not repeat within a workout (the deck and the workout's history); the
        // three-day history would soon leave its small decks nothing to say.
        let anyRecent = allowRecent || scenario.isChatter
        var eligible: [String: [String: String]] = [:]
        for selector in selectors {
            var scripts: [String: String] = [:]
            for line in targeted[selector]! {
                guard only?(line) ?? true, let text = render(line, for: event) else { continue }
                let keys = historyKeys(line) + ["\(settings.language.rawValue):\(text.lowercased())"]
                // TASK-035: the chatter's own deck alone keeps it from repeating: once a pool is spent inside a
                // workout it is shuffled again (never the same line twice in a row) instead of falling silent.
                guard reuse || !keys.contains(where: { (!anyRecent && state.recent[$0] != nil)
                        || (withinWorkout && !scenario.isChatter && state.spokenInSession.contains($0)) }),
                      // DECISION (TASK-035): the 45 s "ambient" cool-down (every rest-chatter line carries it) gives way
                      // to Coach talk's own spacing for the chatter (Chatty: 25 s between long lines).
                      line.cooldown != .ambient || scenario.isChatter
                        || now.timeIntervalSince(state.lastAmbient ?? .distantPast) >= 45,
                      text.wordCount <= form.limit,
                      !(scenario.isOvertimeStage && settings.tier == .drill && text.wordCount > 6)
                else { continue }
                scripts[line.id] = text
            }
            eligible[selector] = scripts
        }
        // The eligible lines that can be heard now: a clip on this device and every voice rule (VOICE-003: the time
        // before the next timed cue included). Pure: nothing is spent.
        var heard: [String: Set<String>] = [:]
        if voice {
            for selector in selectors {
                let lines = targeted[selector]!.filter {
                    eligible[selector]![$0.id] != nil && installedClip($0)
                        && mayVoice($0, form: form, foreground: foreground, now: now, voiceAt: voiceAt)
                }
                // TASK-013's rule kept: the listener's own tier first (a line shared down from a gentler tier only
                // when none of this tier can be heard).
                let own = lines.filter { $0.tier == settings.tier }
                heard[selector] = Set((own.isEmpty ? lines : own).map(\.id))
            }
        }
        // VOICE-003 (founder, 2026-11-29): a key moment is always spoken when any of its lines can be heard: the
        // exercise's own first line, else its group's, else a general one; words only when none can be heard. (An
        // exercise whose own lines are not recorded yet opens with its group's recorded line, not with words.)
        let keyVoice = voice && dealingKey && scenario.isKeyMoment && heard.values.contains { !$0.isEmpty }
        // Not one line can be heard among the fresh ones: a recorded key line of the last days that this workout has
        // not said beats words (the deck keeps its order, so the longest unheard comes first).
        if voice && dealingKey && scenario.isKeyMoment && !keyVoice && !anyRecent && !reuse && state.session != nil {
            var probe = self
            if let spoken = probe.deal(event, now: now, foreground: foreground, voiceAt: voiceAt, allowRecent: true,
                                       only: only, voice: voice), spoken.audioStem != nil {
                self = probe
                return spoken
            }
        }
        for selector in selectors {
            let rows = targeted[selector]!
            let scripts = eligible[selector]!
            let audible = heard[selector] ?? []
            if keyVoice && audible.isEmpty { continue }
            let pool = "\(settings.coach).\(settings.tier).\(scenario).\(selector)"
            let weights = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.weight) })
            let untouched = state.decks[pool, default: ShuffleDeck()]
            var deck = untouched
            var allowed = keyVoice ? audible : Set(scripts.keys)
            // VOICE-003: the pack flow's line keeps to the shorter half of the clips that can be heard (preferred,
            // not required: with one clip, that one).
            if voice && scenario.isReveal && audible.count > 1 {
                let lengths = rows.filter { audible.contains($0.id) }.compactMap(\.audioSeconds).sorted()
                let median = lengths[(lengths.count - 1) / 2]
                allowed = Set(rows.filter { audible.contains($0.id) && ($0.audioSeconds ?? .infinity) <= median }.map(\.id))
            }
            let dealt = deck.deal(weights: weights, eligible: allowed, using: &rng)
            state.decks[pool] = deck
            guard let dealt, var line = rows.first(where: { $0.id == dealt }) else { continue }
            // Voice fallback (TASK-013, VOICE-003): the dealt line is recorded but cannot be heard now (its coach's
            // full pack is not downloaded yet, or its clip would not end before the next timed cue). Deal again from
            // the same deck among this selector's lines that can (the built-in starter set; a shorter line). The deck
            // keeps its no-repeat order, so the most recently used one comes last. None: the dealt line shows its
            // words without voice. A line without a recording is not "missing" one and keeps its words.
            if voice, line.audioSeconds != nil, !audible.contains(line.id), !audible.isEmpty {
                var retry = untouched
                if let other = retry.deal(weights: weights, eligible: audible, using: &rng),
                   let replacement = rows.first(where: { $0.id == other }) {
                    state.decks[pool] = retry
                    line = replacement
                }
            }
            guard let text = scripts[line.id] else { continue }
            for key in historyKeys(line) + ["\(settings.language.rawValue):\(text.lowercased())"] {
                state.recent[key] = now
                if withinWorkout { state.spokenInSession.insert(key) }
            }
            if line.cooldown == .ambient { state.lastAmbient = now }
            return present(line, text: text, form: form, foreground: foreground, now: now, voiceAt: voiceAt, voice: voice)
        }
        // TASK-035: a pool spent inside a workout is shuffled again rather than falling silent (the rest-over call on
        // Chatty, a key moment that comes more often than its pool has lines).
        if !reuse && state.session != nil {
            return deal(event, now: now, foreground: foreground, voiceAt: voiceAt, allowRecent: allowRecent, only: only,
                        voice: voice, reuse: true)
        }
        return nil
    }

    private mutating func present(_ line: CoachLine, text: String, form: Form, foreground: Bool, now: Date, voiceAt: Date?,
                                  voice: Bool = true) -> CoachMoment {
        let key = line.scenario
        // VOICE-003: every line waits for the one being spoken and its breather (the host shows it, and plays it,
        // when its turn comes).
        let wait = foreground ? max(0, (queuedStart ?? now).timeIntervalSince(now)) : 0
        let stem = voice ? voiceStem(for: line, form: form, foreground: foreground, now: now, voiceAt: voiceAt) : nil
        // DECISION: four corners, three silhouettes and integer tilts from −6° through +6°.
        let staging: CoachMoment.Staging? = form == .interrupt ? .init(corner: Int.random(in: 0..<4, using: &rng),
            tiltDegrees: Int.random(in: -6...6, using: &rng), shapeVariant: Int.random(in: 0..<3, using: &rng)) : nil
        if foreground { state.active = key.priority; state.activeScenario = key }
        return CoachMoment(line: line, text: text, form: form, priority: key.priority, audioStem: stem,
                           duckAudio: foreground && stem != nil, dismissal: !foreground ? .system : form == .interrupt ? .tapOrNextSet : .automatic,
                           staging: staging, redOvertime: key == .liveOver || (key.isOvertimeStage && settings.tier == .savage),
                           voiceVolume: stem == nil ? 0 : min(settings.volume, 1), delay: wait)
    }


    /// The line has a recording for this language and address and the host has it installed.
    private func installedClip(_ line: CoachLine) -> Bool {
        guard line.audioSeconds != nil, let stem = line.clipStem(language: settings.language, address: settings.address) else { return false }
        return hasClip(stem + ".m4a")
    }

    /// Every voice rule except the installed file: the moment may speak (route, settings, lifting, spacing, caps).
    /// Pure: it spends nothing.
    func mayVoice(_ line: CoachLine, form: Form, foreground: Bool, now: Date, voiceAt: Date?) -> Bool {
        let key = line.scenario
        guard foreground || form == .notification, !settings.textOnly, settings.volume > 0,
              let seconds = line.audioSeconds,
              seconds.isFinite, seconds > 0 else { return false }
        // VOICE-003: judged at the moment it will start (after the line being spoken and its breather).
        let playAt = voiceAt ?? queuedStart ?? now
        // TASK-034: the called cry stands in for the rest-over notice's own sound: no budget, no spacing before it.
        if calledCry && key == .cry { return true }
        switch key {
        case .forgotten: return false
        case .backgroundOver:
            guard let rest = state.rest, playAt.timeIntervalSince(rest.lateFrom) >= 120,
                  state.reservedTimerVoice == nil else { return false }
        default: break
        }
        // TASK-033: rest chatter and set talk have their own counts and spacing (`chatterMayVoice`).
        if key.isChatter { return chatterMayVoice(line, seconds: seconds, at: playAt) }
        // TASK-035: a key moment: no budget, no spacing, no lifting rule; it never meets a notice's scheduled clip.
        // VOICE-003: it waits for the line being spoken (queued), and fits its room.
        if dealingKey && key.isKeyMoment {
            if let reserved = state.reservedTimerVoice, abs(playAt.timeIntervalSince(reserved)) < seconds { return false }
            return fitsRoom(key, seconds: seconds, start: playAt)
        }
        let inWorkout = state.session != nil
        // TASK-035: the rest-over call on screen: whose rest end gets it is Coach talk's (`restCallTurn`); like the
        // locked call it takes no budget and keeps no spacing, and it never starts over an event's clip.
        // DECISION: the table gives the call its own row ("every time" on Chatty), so the spacing does not thin it.
        if key == .cry && inWorkout { return playAt >= (state.voiceEnds ?? .distantPast) }
        if state.lifting && ![.over240,.backgroundOver].contains(key) { return false }
        // VOICE-003: a breather after the clip before it.
        let gap = key.isUrgent ? ChatterRules.urgentBreather : ChatterRules.breather
        guard playAt >= (state.voiceEnds ?? .distantPast).addingTimeInterval(gap) else { return false }
        if let reserved = state.reservedTimerVoice, abs(playAt.timeIntervalSince(reserved)) < max(45, seconds) { return false }
        // VOICE-003: a pack's reveal (ordinary, duplicate, gold, a star-up) comes a few seconds after the finish line,
        // once per pack, when the user opens it: only "never over a clip" and the breather hold it (the 45 s below
        // left the ordinary-pack and duplicate recordings unheard whenever the pack was opened soon after the finish).
        if !inWorkout && key.isReveal { return true }
        if key.priority == .care || key == .backgroundOver || !inWorkout {
            // The care lines (and the overtime notice, and lines outside a workout) keep their rules: 45 s after the
            // last event clip; in a workout the care lines' own cap.
            if inWorkout && key.priority == .care && (state.careVoices ?? 0) >= ChatterRules.careCap { return false }
            // VOICE-003: never into a timed cue (a care line is never held back for its length otherwise).
            if inWorkout && key.priority == .care && !fitsBeforeCue(start: playAt, seconds: seconds) { return false }
            return playAt.timeIntervalSince(state.lastVoice ?? .distantPast) >= ChatterRules.careGap
        }
        // VOICE-003: it fits its room (the next timed cue; a long line only where there is real room); a shorter
        // line may.
        guard fitsRoom(key, seconds: seconds, start: playAt) else { return false }
        // TASK-035: the other events of a workout keep Coach talk's spacing for a long line; on Quiet they show
        // their words only ("only the big moments").
        // DECISION: Quiet's "no spacing (n/a)" and "no cap (only key moments)" read as: nothing else is spoken.
        return longLineSpacingOK(at: playAt, chatter: false)
    }

    private mutating func voiceStem(for line: CoachLine, form: Form, foreground: Bool,
                                    now: Date, voiceAt: Date?) -> String? {
        let key = line.scenario
        guard mayVoice(line, form: form, foreground: foreground, now: now, voiceAt: voiceAt),
              let seconds = line.audioSeconds else { return nil }
        guard let stem = line.clipStem(language: settings.language, address: settings.address) else { return nil }
        // The budget is spent only for a clip that is on the device.
        guard hasClip(stem + ".m4a") else { return nil }
        // A notice's clip, scheduled for later (it reserves its time; see `reconcileTimerVoice`).
        if let voiceAt, voiceAt > now {
            state.reservedTimerVoice = voiceAt
            return stem
        }
        // VOICE-003: it starts after the line being spoken and its breather (nothing is ever cut).
        let start = queuedStart ?? now
        if key.isChatter {
            spendChatter(line, seconds: seconds, at: start)
            return stem
        }
        state.voiceEnds = start.addingTimeInterval(seconds)
        state.lastVoice = start
        if calledCry && key == .cry {
            // Spacing for what follows, as for any clip; not counted toward the workout's clips.
            if state.session != nil { talk.lastShort = start }
            return stem
        }
        let countsTowardWorkout = state.session != nil || [.unwell,.finish,.shortFinish,.longFinish,.saved,.lowSleep,.failure,.shield].contains(key)
        if dealingKey && key.isKeyMoment {
            state.voices += 1
            if state.session != nil { talk.lastLong = start }
            return stem
        }
        if countsTowardWorkout { state.voices += 1 }
        if state.session != nil {
            if key.priority == .care { state.careVoices = (state.careVoices ?? 0) + 1 }
            if key == .cry { talk.lastShort = start } else { talk.lastLong = start }
        }
        return stem
    }

}


/// TASK-034: the value that marks the cry of `restEndCalled` in its opportunity (never a token of a line).
let restCallKey = "restCall"

/// Local training-day observations used to build a widget timeline or reminder.
public struct DayStatus: Sendable {
    /// The local timeline period supplied by the widget scheduler.
    public enum Period: Sendable { case morning, afternoon, evening }
    public var period: Period
    public var completed = false
    public var plannedRest = false
    public var shield = false
    /// Consecutive unprotected missed training days.
    public var missed = 0
    /// Start a training-day timeline entry for the given local period.
    public init(period: Period) { self.period = period }
}

extension CoachDirector {
    /// Deal widget caption once per timeline transition, then cache it for redraws.
    public mutating func widget(_ day: DayStatus, at entry: Date? = nil) -> CoachMoment? {
        let now = clock()
        let key: Scenario
        if day.shield || state.shield { key = .widgetShield }
        else if isProtected(on: entry ?? now) { key = .widgetUnwell }
        else if day.completed { key = .widgetDone }
        else if day.plannedRest { key = .widgetRest }
        else if day.missed >= 2 { key = .widgetIdle }
        else {
            switch day.period {
            case .morning: key = .widgetMorning
            case .afternoon: key = .widgetAfternoon
            case .evening: key = .widgetEvening
            }
        }
        return deal(Opportunity(key, values: ["days": Double(day.missed)]), now: clock(), foreground: false)
    }

    private func isProtected(on day: Date) -> Bool {
        state.protectedDay.map { config.calendar.isDate($0, inSameDayAs: day) } ?? false
    }

    /// Selects the approved reminder at the requested level using the current coach and address.
    public mutating func reminder(level: ReminderLevel, days: Int) -> CoachMoment? {
        guard settings.notifications else { return nil }
        let scenario: Scenario = level == .early ? .notifyEarly : level == .late ? .notifyLate : .notifyLast
        return deal(Opportunity(scenario, values: days < 2 ? [:] : ["days": Double(days)]), now: clock(), foreground: false)
    }

    /// Create a Live Activity caption at a rest-state transition. Host animates
    /// its timer using the deadline and changes to the red stale presentation.
    public mutating func liveActivity(at entry: Date? = nil) -> CoachMoment? {
        guard let rest = state.rest, state.session != nil else { return nil }
        let now = clock()
        let remaining = rest.end.timeIntervalSince(entry ?? now)
        let late = (entry ?? now).timeIntervalSince(rest.lateFrom)
        return deal(remaining > 0 ? Opportunity(.liveRest, values: ["seconds": ceil(remaining)]) :
                        Opportunity(.liveOver, values: ["overtime": floor(max(0, late))]), now: now, foreground: false)
    }

    /// Prepare one local timer alert for the given delivery time (default now).
    /// The deadline supplies the actual overrun. Scheduling a voice reserves its
    /// budget and gap; the host cancels its OS request on the same rest transitions.
    public mutating func timerNotification(at delivery: Date? = nil) -> CoachMoment? {
        let now = clock()
        let at = delivery ?? now
        // A workout started under the shield has its coach (see `handle`), its rest alerts included.
        guard settings.notifications, state.session != nil, let rest = state.rest,
              !state.protectedSet, (state.sleepHours ?? 8) >= 6, at >= now,
              at >= (state.silentUntil ?? .distantPast) else { return nil }
        let overdue = floor(at.timeIntervalSince(rest.end))
        guard overdue >= 0 else { return nil }
        // TASK-027: the overtime a line names counts from the end of the set after the rest.
        let late = floor(at.timeIntervalSince(rest.lateFrom))
        return deal(Opportunity(.backgroundOver, values: late >= 30 ? ["overtime": late] : [:]), now: now, foreground: false, voiceAt: at)
    }

    /// Copy for a local reminder before the app confirms auto-settlement.
    public mutating func forgottenReminder(at delivery: Date? = nil) -> CoachMoment? {
        let now = clock(), lastSet = state.lastSetAt
        let at = delivery ?? now
        guard settings.notifications, state.session != nil, let lastSet, at >= now,
              at >= (state.silentUntil ?? .distantPast), at.timeIntervalSince(lastSet) >= 2700 else { return nil }
        return deal(Opportunity(.forgotten), now: now, foreground: false)
    }
}
