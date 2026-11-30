// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Semantic labels from the exercise catalogue, already translated by the host.
public struct Exercise: Codable, Sendable {
    public let key: String
    public let group: ExerciseGroup
    public let en, es: String
    /// TASK-033: the set-talk cue family (nil: none, e.g. cardio, which gets hype only).
    public let cue: CueFamily?
    /// Bind the content key and fallback movement group to both catalogue labels.
    public init(key: String, group: ExerciseGroup, en: String, es: String, cue: CueFamily? = nil) {
        self.key = key; self.group = group; self.en = en; self.es = es; self.cue = cue
    }
}

/// One committed set. Unknown measurements stay nil. Use workout load in kg.
public struct LoggedSet: Sendable {
    public let exercise: Exercise
    public let kg: Double
    public let reps: Int
    public var rpe: Double?
    public var personalRecord = false
    public var previousKg: Double?
    public var targetReps: Int?
    public var rir: Int?
    public var startOffsetSeconds: Int?
    public var completedSets, plannedSets: Int?
    /// The set was logged on another device that already gave the feedback (a wrist log while the phone is locked
    /// or in the background, FIXLIST-001 item 7): the director updates its state exactly as for any logged set
    /// (rest over, last set time, progress milestones passed, failure protection, on-time run) but issues no moment
    /// for it, so nothing is spoken or shown and no line, voice or cool-down is spent.
    public var stateOnly = false
    /// Construct the minimum recorded set. Add optional telemetry only when known.
    public init(exercise: Exercise, kg: Double, reps: Int) {
        self.exercise = exercise; self.kg = kg; self.reps = reps
    }
}

/// Contents confirmed by the card engine.
public enum PackResult: Sendable { case ordinary, legendary, duplicate }

/// Confirmed application actions. Submit simultaneous inputs together to arbitrate one moment.
public enum CoachEvent: Sendable {
    case workoutStarted(id: String), workoutFinished(effectiveMinutes: Double? = nil, substantialIdle: Bool = false)
    case setLogged(LoggedSet), setFailed
    /// The user took back the most recently logged set. The running rest ends. Silent: never produces a moment.
    case setUndone
    case restStarted(id: String, duration: TimeInterval, heavy: Bool), restEnded, restOvertimeTick
    /// TASK-034: the rest reached zero with the phone locked and the host plays the coach's call in place of the
    /// rest-over notice's own sound. As `restEnded`, except: the call (`cry`) is always offered, not only at Coach
    /// talk's turn (TASK-035), up to 3 s after the deadline; and its voice keeps no budget and no spacing
    /// (it replaces a sound the notice would have made anyway). It still sets the spacing for what follows, and every
    /// rule that protects the athlete holds: voice off or volume 0 (words only), a short night or a failed set (care
    /// lines only), a dismissal's silence, an input sheet open.
    case restEndCalled
    case restPulse, extraRestRequested, nextSetStarted
    /// The user adjusted a running timer without starting another rest interval.
    case restDeadlineChanged(Date)
    /// TASK-027: the time the next set should take (seconds after the rest's end). Overtime counts from the end of
    /// that time, not from the rest's end: the over30 / over120 / over240 stages come 30 s, 2 min and 4 min after it.
    case liftingWindow(TimeInterval)
    case exercisePreview(Exercise), exerciseSwapped(Exercise), warmupCompleted
    case unwellExit, abandonAttempt(completion: Double, unlockedPacks: Int)
    case sleepPrompt(minutes: Int), sleepRestChosen, sleepLighterChosen
    case sleepKnown(hours: Double), heavyOutdoorYesterdayBeforeLegDay
    case appOpened(idleDays: Int, plannedRest: Bool), streakMilestone(days: Int)
    case packOpened(PackResult), cardStarredUp
    /// VOICE-003: a card stars up to `stars` (2 or 3); `cardStarredUp` alone counts as 2.
    case cardStarredUpTo(stars: Int)
    case shieldChanged(Bool), forgottenWorkoutSaved
    case coachHired, coachDeparting, coachArriving, tierChanged(from: Tier), portraitTapped(count: Int)
    case weightEntryFlagged(high: Bool)
    case inputChanged(editing: Bool), dismissed, presentationEnded
    /// TASK-033: about once a second while a set is under way and the app is on screen (the host sends none while
    /// the workout is paused). The director may answer with a line of set talk (`hype` or `cue`).
    case setPulse(SetUnderWay)
    /// TASK-033: the workout was paused (true) or resumed (false). Nothing of the chatter is said while paused.
    case pauseChanged(Bool)
}

/// Escalation level computed by the local training-calendar planner.
public enum ReminderLevel: String, Codable, CaseIterable, Sendable { case early, late, last }

/// User presentation preferences. Pure text and a zero voice volume disable ducking.
public struct CoachSettings: Codable, Sendable {
    /// Foreground presentation filter. Important includes factual and care events.
    public enum Visibility: String, Codable, Sendable { case all, important, hidden }
    public var coach: Coach = .mack
    public var tier: Tier = .chill
    public var language: Language = .en
    public var address: Address = .neutral
    public var textOnly = false
    public var volume: Double = 1
    public var visibility: Visibility = .all
    public var notifications = true
    public var pounds = false
    /// TASK-033: Settings › Sound › "Coach talk" (rest chatter and set talk; events are not affected).
    public var talk: Talk = .normal
    /// Start with English, neutral address and Chill intensity.
    public init() {}
}

/// Tunable defaults for the unspecified recent-days and dismissal windows.
public struct DirectorConfig: Sendable {
    // DECISION: rolling 3 × 24 hours, 90 seconds of silence after explicit dismissal.
    public var recentDays: Int = 3
    public var dismissalSilence: TimeInterval = 90
    public var calendar: Calendar
    /// Supply the user calendar for greetings and same-day protective state.
    public init(calendar: Calendar = .current) { self.calendar = calendar }
}

/// UI host chooses its renderer from form and priority, and uses the random
/// staging values for full-screen performances. One active foreground moment.
public struct CoachMoment: Sendable {
    /// Host action that clears this presentation.
    public enum Dismissal: String, Sendable { case tapOrNextSet, automatic, system }
    /// Deterministic visual variation supplied to the full-screen renderer.
    public struct Staging: Sendable {
        /// Clockwise from top-left. Reduced Motion may use a stationary portrait.
        public let corner: Int
        public let tiltDegrees: Int
        public let shapeVariant: Int
    }
    public let line: CoachLine
    public let text: String
    public let form: Form
    public let priority: Priority
    /// Relative path without extension. Nil means text only.
    public let audioStem: String?
    public let duckAudio: Bool
    public let dismissal: Dismissal
    public let staging: Staging?
    public let redOvertime: Bool
    public let voiceVolume: Double
    /// TASK-035: seconds the host waits before it shows the moment and plays its clip: a key moment that came while
    /// the coach's previous clip still plays (show it when that clip is over; never two clips at once). 0: now.
    public var delay: TimeInterval = 0
    /// VOICE-003: an urgent line (a timed shout, a key moment, a care line) waits only `ChatterRules.urgentBreather`
    /// after the line before it; any other waits `ChatterRules.breather`. Never over it, never cutting it.
    public var urgent = false
    /// VOICE-003: the latest the host may still start it (queued behind the line being spoken); past it, or once
    /// `CoachDirector.stillDue` says what it is about is gone, the host drops it (`VoiceQueue`).
    public var latestStart: Date = .distantFuture
    /// What the line is about, for `stillDue`.
    var about: About?
}

/// VOICE-003: what a moment refers to when it was issued (a queued line that outlived it is dropped).
struct About: Codable, Sendable {
    var session: String?
    var rest: String?
    var set: String?
    var exercise: String?
    var lastSet: Date?
    var reveal: Int?
}

/// Persist this snapshot locally after every event, including silent transitions.
/// It may contain sleep-derived state and belongs outside iCloud.
public struct DirectorState: Codable, Sendable {
    var decks: [String: ShuffleDeck] = [:]
    var recent: [String: Date] = [:]
    var spokenInSession: Set<String> = []
    var session: String?, lastSession: String?
    var voiceEnds: Date?
    var lastVoice, silentUntil, lastAmbient: Date?
    var voices = 0
    var activeScenario: Scenario?
    var active: Priority?
    var editing = false
    var deferred: Opportunity?
    var shield = false
    var sleepHours: Double?
    var sleepOn, protectedDay, reservedTimerVoice, lastSetAt: Date?
    var protectedSet = false
    var lifting = false
    var rest: Rest?
    var progress: Set<Scenario> = []
    var onTimeCount = 0
    /// TASK-033: the chatter's own memory for the workout followed (optional, so a state saved before it decodes).
    var chatter: ChatterState?
    /// TASK-035: care clips spent in the workout followed (`ChatterRules.careCap`; optional, as `chatter`).
    var careVoices: Int?
    /// VOICE-003: reveal lines issued so far (a queued reveal line is stale once a newer one was issued).
    var reveals: Int?
    /// VOICE-003: this visit to the pack flow (`RevealRule`).
    var visit: RevealVisit?
    /// VOICE-003: the clips issued and not over yet (playing, or waiting in the host's queue), so a line asked for
    /// next is planned after them, and one made stale by a switch (the next exercise, a skipped rest) stops counting.
    var planned: [PlannedClip]?
    /// Start with empty decks and no active workout.
    public init() {}
    /// Last issued foreground priority, cleared on dismissal, logging or completion.
    public var activePriority: Priority? { active }
    public var voiceCount: Int { voices }
    public var workoutID: String? { session }
    /// Diagnostics (the admin panel's "why is the coach quiet"): the director's own copy of the Rest Shield, the
    /// night's sleep it judges by, an RPE-10 set protecting the next lines, the last time a clip was spent, an input
    /// sheet holding lines back, and a dismissal's silence.
    public var shieldUp: Bool { shield }
    public var sleepHoursKnown: Double? { sleepHours }
    public var protectingFailedSet: Bool { protectedSet }
    public var lastVoiceAt: Date? { lastVoice }
    public var holdingForInput: Bool { editing }
    public var silentUntilDate: Date? { silentUntil }
    /// TASK-033 diagnostics: rest-chatter and set-talk clips spent in this workout.
    public var restChatterCount: Int { chatter?.restVoices ?? 0 }
    public var setTalkCount: Int { chatter?.setVoices ?? 0 }
    /// TASK-035 diagnostics: why the last line of the workout (chatter or key moment) was or was not spoken, and when.
    public var lastTalkVerdict: String? { chatter?.verdict }
    public var lastTalkVerdictAt: Date? { chatter?.verdictAt }
}

struct Rest: Codable, Sendable {
    let id: String
    let start: Date
    var end: Date
    let heavy: Bool
    var extended = false
    var stage = 0
    var ambientSent = false
    /// TASK-035: Chatty's second, shorter line around the middle of a long rest was offered (optional: old states).
    var secondSent: Bool?
    var ended = false
    /// TASK-027: seconds the set after this rest should take (nil: none known, overtime counts from `end`).
    var window: TimeInterval?
    /// When overtime starts counting: the end of the set after the rest.
    var lateFrom: Date { end.addingTimeInterval(max(0, window ?? 0)) }
}

struct Opportunity: Codable, Sendable {
    let scenario: Scenario
    var exercise: Exercise?
    var values: [String: Double] = [:]
    init(_ scenario: Scenario, exercise: Exercise? = nil, values: [String: Double] = [:]) {
        self.scenario = scenario; self.exercise = exercise; self.values = values
    }
}
