// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import Foundation
import Observation

@MainActor @Observable
final class RestSession {
    struct Saved: Codable {
        let workoutID: UUID
        let start: Date
        var end: Date
        var heavy: Bool
        var extended: Bool
        var runningCopy: String
        var lateCopy: String
        var runningCaption: BarkbellRestAttributes.Caption?
        var overdueCaption: BarkbellRestAttributes.Caption?
    }
    private(set) var end: Date?
    private(set) var startDate: Date?
    private(set) var heavy = false
    private(set) var usedExtension = false
    @ObservationIgnored private var snapshot: Saved?
    @ObservationIgnored private let coach: CoachSession
    /// TASK-021: the ring bell when rest reaches zero in the foreground (nil: `SoundEffects.shared`).
    @ObservationIgnored private let effects: SoundEffects?
    @ObservationIgnored private var address = Address.neutral
    @ObservationIgnored private var voiceEnabled = true
    @ObservationIgnored private var name = "mack"
    @ObservationIgnored private var language = "en"
    @ObservationIgnored private var tier = "chill"
    @ObservationIgnored private var deadlineSeen = false
    @ObservationIgnored private var nearEndShown = false
    @ObservationIgnored private var overtimeStage = 0
    @ObservationIgnored private var forgotten: Date?
    @ObservationIgnored private var osQueue: Task<Void, Never>?
    @ObservationIgnored private let storage = "training.rest.system.v1"
    /// Set by `LiveWorkout`: called whenever the rest's surface should be re-drawn.
    @ObservationIgnored var surfaceChanged: (() -> Void)?
    /// TASK-027, set by `LiveWorkout` from the store: the seconds the next set should take (the white part of the
    /// clock). Overtime (the coach's stages, the overtime notice) counts from its end. Nil: 0.
    @ObservationIgnored var liftingWindow: (@MainActor () -> TimeInterval?)?
    /// TASK-027, set by `LiveWorkout` from the store: the workout is paused (no ticks, no alerts, no coach).
    @ObservationIgnored var workoutPaused: (@MainActor () -> Bool)?
    /// Tests: every rest alert armed (kind, delivery) or withdrawn (kind, nil), in order, as it is queued.
    @ObservationIgnored var alertTrace: ((RestNotifications.Kind, Date?) -> Void)?
    @ObservationIgnored private var sentWindow: TimeInterval?
    @ObservationIgnored private var lastCountdown = 0
    @ObservationIgnored private var lastPhase: WorkoutClockPhase?
    private var paused: Bool { workoutPaused?() ?? false }
    private var window: TimeInterval { max(0, liftingWindow?() ?? 0) }
    /// WATCH-002: a deadline the watch rings itself; the phone schedules no end-of-rest alert for it.
    @ObservationIgnored private var watchRings: Date?
    /// FIXLIST-001 item 8: the store's rest generation for a workout's rest ending at a deadline (set by
    /// `PhoneWatchService.stores`); nil leaves the generation out of the notice.
    @ObservationIgnored var restGeneration: (@MainActor (UUID, Date) -> UInt64?)?

    // MARK: TASK-034: the coach in place of the notice's sound with the screen locked (`LockedRestEnd`)

    /// The two locked moments: a rest's end, and the change to red in overtime (the overtime notice's moment).
    enum LockedMoment: String { case restEnd = "rest end", red = "change to red" }
    /// The notice operations (a fake in tests).
    @ObservationIgnored var lockedNotices: any LockedNotices = SystemLockedNotices()
    /// The bell the coach's call follows at a locked rest end (nil: none).
    @ObservationIgnored var lockedBell: @MainActor () -> URL? = { RestSession.restBell() }
    /// What each locked moment did, in English (`WorkoutLoop` keeps the last for the admin panel).
    @ObservationIgnored var lockedReport: ((LockedMoment, String) -> Void)?
    @ObservationIgnored private var timerArm = LockedRestEnd.Armed.no
    @ObservationIgnored private var redArm = LockedRestEnd.Armed.no
    /// The moment of the overtime notice, while one with a line (and its sound) is scheduled.
    @ObservationIgnored private var redNotice: Date?
    /// Grows whenever the notices are scheduled again or withdrawn: a move or a call of before is then stale.
    @ObservationIgnored private var armGeneration = 0

    /// The rest bell through the coach's route: the bundled bell, unless Settings › Sound › "Sound effects" is off.
    // DECISION: "Sound effects" off means no bell here either (the call alone); the switch is the user's word on
    // effects wherever they play.
    static func restBell() -> URL? {
        guard UserDefaults.standard.object(forKey: SoundEffects.enabledKey) as? Bool ?? true else { return nil }
        return SoundEffects.bundledFile(.restBell)
    }

    /// WATCH-002: the watch armed this rest's deadline itself. Withdraw the phone's end-of-rest alert for exactly that
    /// deadline, also one still being added (the cancel runs after it on the same queue), so the wrist rings once.
    func yieldAlert(workoutID: UUID, deadline: Date) {
        guard let saved = snapshot, saved.workoutID == workoutID, abs(saved.end.timeIntervalSince(deadline)) < 0.5
        else { return }
        watchRings = deadline
        enqueue { RestNotifications.cancel(.timer) }
    }

    init(coach: CoachSession, effects: SoundEffects? = nil) {
        self.coach = coach
        self.effects = effects
        if let data = UserDefaults.standard.data(forKey: storage),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) { set(saved) }
    }
    func configure(_ profile: UserProfile) {
        address = Address(rawValue: profile.addressMode) ?? .neutral
        voiceEnabled = profile.voiceEnabled
        name = profile.coachID
        language = profile.languageCode
        if tier != profile.tier {
            tier = profile.tier
            if snapshot != nil { publish() }
        }
    }

    func start(workoutID: UUID, duration: Int, heavy: Bool) {
        start(workoutID: workoutID, deadline: Date().addingTimeInterval(Double(duration)), heavy: heavy)
    }
    func start(workoutID: UUID, deadline: Date, heavy: Bool) {
        let now = Date()
        coach.send(.restStarted(id: UUID().uuidString, duration: max(0, deadline.timeIntervalSince(now)), heavy: heavy))
        coach.send(.restDeadlineChanged(deadline))
        sentWindow = window
        coach.send(.liftingWindow(window))
        let es = language.hasPrefix("es")
        let activeLine = coach.liveLine(at: min(now, deadline.addingTimeInterval(-1)))
        let expiredLine = coach.liveLine(at: deadline.addingTimeInterval(1))
        let running = lastingCopy(activeLine) ?? SharedCopy.text("rest.fallback.running", .rest, language: language)
        let overdue = lastingCopy(expiredLine) ?? SharedCopy.text("rest.fallback.over", .rest, language: language)
        set(Saved(workoutID: workoutID, start: now, end: deadline, heavy: heavy,
                  extended: false, runningCopy: running, lateCopy: overdue,
                  runningCaption: .init(activeLine?.line.text[es ? .es : .en].resolve(address) ?? running),
                  overdueCaption: .init(expiredLine?.line.text[es ? .es : .en].resolve(address) ?? overdue)))
        resetTicks()
        publish()
        scheduleAlert()
    }
    func restore(workoutID: UUID, deadline: Date?) {
        guard let deadline else { if end != nil { stop() }; return }
        guard let saved = snapshot, saved.workoutID == workoutID else {
            start(workoutID: workoutID, deadline: deadline, heavy: false)
            return
        }
        if abs(saved.end.timeIntervalSince(deadline)) > 0.5 { adopt(deadline: deadline) }
        else { tick(at: Date()); publish() }
    }
    func adjust(by seconds: Int) {
        guard let end else { return }
        adopt(deadline: max(Date(),end.addingTimeInterval(Double(seconds))))
    }
    func adopt(deadline: Date) {
        guard var saved = snapshot, abs(saved.end.timeIntervalSince(deadline)) > 0.01 else { return }
        saved.end = deadline
        set(saved)
        deadlineSeen = false
        nearEndShown = false
        coach.send(.restDeadlineChanged(deadline))
        publish()
        scheduleAlert()
    }
    func extendHeavy() {
        guard var saved = snapshot, saved.heavy, !saved.extended, Date() >= saved.end else { return }
        saved.extended = true
        saved.end = Date().addingTimeInterval(60)
        set(saved)
        coach.send(.extraRestRequested)
        deadlineSeen = false
        nearEndShown = false
        publish()
        scheduleAlert()
    }
    /// TASK-027: the workout was paused. The clock stops where it is: the rest-over and overtime notices are
    /// withdrawn (`resume` arms them again) and the coach's line on screen goes.
    func pause() {
        resetArms()
        alertTrace?(.timer, nil); alertTrace?(.overtime, nil)
        enqueue { RestNotifications.cancel(.timer); RestNotifications.cancel(.overtime) }
        coach.endPresentation()
        // TASK-033: no rest chatter or set talk while paused.
        coach.pauseChanged(true)
        publish()
    }

    /// TASK-027: the pause ended and the store moved the rest's deadline by its length (nil: no rest runs). The clock
    /// goes on from where it stopped; what already happened (the bell, the coach's stages) does not happen again.
    func resume(deadline: Date?) {
        guard let deadline, var saved = snapshot else { publish(); return }
        if abs(saved.end.timeIntervalSince(deadline)) > 0.01 {
            saved.end = deadline
            set(saved)
            coach.send(.restDeadlineChanged(deadline))
            coach.send(.liftingWindow(window))
        }
        publish()
        scheduleAlert()
    }

    /// TASK-033: the pause ended (however the rest is picked up again): the coach's chatter may talk again.
    func coachResumed() { coach.pauseChanged(false) }

    func stop() {
        if snapshot != nil { set(nil) }
        resetTicks()
        resetArms()
        enqueue { RestNotifications.cancel(.timer); RestNotifications.cancel(.overtime) }
        publish()
    }

    /// One second of the rest. `onScreen`: the app is active (the shell's loop on screen, or a restore). Otherwise the
    /// locked loop (`WorkoutLoop`, only while the phone holds its workout session): no sound effects (they do not
    /// play in the background), and the rest's end and the change to red go through `LockedRestEnd`. `alive`: the
    /// locked loop ran within the last 2 seconds.
    func tick(at date: Date, onScreen: Bool = true, alive: Bool = false) {
        guard let end, let startDate, !paused else { return }
        let remaining = end.timeIntervalSince(date)
        let window = window
        if sentWindow.map({ abs($0 - window) >= 1 }) ?? true {
            // The next set changed (its reps, the exercise): the coach and the overtime notice follow the new length.
            let first = sentWindow == nil
            sentWindow = window
            coach.send(.liftingWindow(window))
            if !first && remaining > -window - WorkoutClockPhase.redAfter { scheduleAlert() }
        }
        // TASK-027: the last three seconds of the rest, one dry tick each (in the app only; TASK-034: on screen only).
        if onScreen && remaining > 0 && remaining <= 3 {
            let second = Int(remaining.rounded(.up))
            if second != lastCountdown {
                lastCountdown = second
                (effects ?? .shared).cue(.choiceTapped)
            }
        }
        let phase = WorkoutClockPhase.at(date, restEnd: end, window: window, gentle: tier == "chill")
        if phase != lastPhase {
            if lastPhase != nil { publish() }
            lastPhase = phase
        }
        // TASK-035: once a second while the rest runs: the coach's rest chatter waits there for its turn and its
        // spacing (and, on Chatty, for the middle of a long rest). VOICE-003: from early in the rest (the director's
        // `ChatterRules.restSlot`, 4 s in), so a user who skips the rest is unlikely to land on a line still playing.
        if remaining > 0, date.timeIntervalSince(startDate) >= ChatterRules.restSlot.lowerBound - 1 {
            coach.restPulse()
        }
        if remaining > 0 && remaining <= 10 && !nearEndShown { nearEndShown = true; publish() }
        // TASK-034: a few seconds before the end, with the screen locked and the app alive, the notice moves to its
        // backup (`LockedRestEnd`).
        if !onScreen, alive, !deadlineSeen, timerArm == .no, LockedRestEnd.armWindow.contains(remaining),
           LockedRestEnd.arm(onScreen: onScreen, alive: alive, voiceBlock: coach.voiceBlock(), untilMoment: remaining) {
            arm(.timer)
        }
        if remaining <= 0 && !deadlineSeen {
            deadlineSeen = true
            // The bell first; the coach's rest-over clip waits for it. Only at the moment itself: coming back to the app
            // long after the deadline rings nothing.
            // DECISION: "at zero" = within 3 s after the deadline (the loop ticks once a second).
            let decision = LockedRestEnd.atMoment(onScreen: onScreen, alive: alive, late: -remaining, armed: timerArm,
                                                  voiceBlock: onScreen ? nil : coach.voiceBlock())
            carry(decision, .timer, screen: .restEnded, called: .restEndCalled)
            publish()
        }
        // TASK-027: overtime counts from the end of the time the set should take: the gentle line 30 s into yellow,
        // the sharper one at the change to red (2 min), the full-screen interrupt at 4 min, then nothing more.
        let stage = WorkoutClockPhase.overtimeStage(lateness: WorkoutClockPhase.lateness(date, restEnd: end, window: window))
        // TASK-034: the change to red has its own notice with sound: the same hand-over as the rest's end.
        if !onScreen, alive, overtimeStage < 2, redArm == .no, let red = redNotice,
           LockedRestEnd.armWindow.contains(red.timeIntervalSince(date)),
           LockedRestEnd.arm(onScreen: onScreen, alive: alive, voiceBlock: coach.voiceBlock(),
                             untilMoment: red.timeIntervalSince(date)) {
            arm(.overtime)
        }
        if stage > overtimeStage {
            let crossedRed = overtimeStage < 2 && stage == 2
            overtimeStage = stage
            if crossedRed, let red = redNotice {
                let decision = LockedRestEnd.atMoment(onScreen: onScreen, alive: alive, late: date.timeIntervalSince(red),
                                                      armed: redArm, voiceBlock: onScreen ? nil : coach.voiceBlock())
                carry(decision, .overtime, screen: .restOvertimeTick, called: .restOvertimeTick)
            } else {
                coach.send(.restOvertimeTick)
            }
        }
    }

    /// TASK-034: the next moment the locked loop should wake for exactly (the rest's end, the change to red), if any.
    func nextMoment(after date: Date) -> Date? {
        guard !paused else { return nil }
        return [deadlineSeen ? nil : end, overtimeStage < 2 ? redNotice : nil].compactMap { $0 }.filter { $0 > date }.min()
    }

    /// TASK-034: the locked loop stopped (the session ended, the app left): a notice moved for a moment still to come
    /// goes back to its own moment, so nothing waits on a loop that no longer runs.
    func lockedLoopStopped() {
        // A move still under way is put back too: the queue runs the restore after it.
        let restore: [(RestNotifications.Kind, Date)] = [
            timerArm != .no && !deadlineSeen ? end.map { (.timer, $0) } : nil,
            redArm != .no && overtimeStage < 2 ? redNotice.map { (.overtime, $0) } : nil,
        ].compactMap { $0 }
        guard !restore.isEmpty else { return }
        for (kind, _) in restore { setArm(kind, .no) }
        armGeneration += 1
        let notices = lockedNotices
        enqueue { for (kind, moment) in restore { await notices.settle(kind, .restore, at: moment) } }
    }

    /// The notice of `kind` moves to its backup (`LockedRestEnd.grace` past its moment), on the notices' queue.
    private func arm(_ kind: RestNotifications.Kind) {
        setArm(kind, .moving)
        let generation = armGeneration, notices = lockedNotices
        enqueue { [weak self] in
            let moment = await notices.postpone(kind, by: LockedRestEnd.grace)
            let result = LockedRestEnd.armed(moment: moment, finished: Date())
            // Re-scheduled or withdrawn meanwhile: those operations come after this one and remove the backup.
            guard let self, generation == self.armGeneration else { return }
            self.setArm(kind, result)
        }
    }

    private func setArm(_ kind: RestNotifications.Kind, _ value: LockedRestEnd.Armed) {
        if kind == .timer { timerArm = value } else { redArm = value }
    }

    private func resetArms() {
        armGeneration += 1
        timerArm = .no
        redArm = .no
    }

    /// A backup whose moment has passed and that nobody has settled yet (the coach still being asked) rings now,
    /// before the notices are scheduled again (which withdraws every copy): never neither.
    private func ringUnsettledBackups() {
        let ring = [deadlineSeen && timerArm != .no ? RestNotifications.Kind.timer : nil,
                    overtimeStage >= 2 && redArm != .no ? .overtime : nil].compactMap { $0 }
        guard !ring.isEmpty else { return }
        let notices = lockedNotices
        enqueue { for kind in ring { await notices.settle(kind, .ringNow, at: nil) } }
    }

    /// Carries out the decision at a rest's end (`.timer`) or the change to red (`.overtime`).
    private func carry(_ decision: LockedRestEnd.AtMoment, _ kind: RestNotifications.Kind, screen: CoachEvent,
                       called: CoachEvent) {
        let notices = lockedNotices
        switch decision.notice {
        case .none: break
        case .withdraw: enqueue { await notices.settle(kind, .withdraw, at: nil) }
        case .ringNow: enqueue { await notices.settle(kind, .ringNow, at: nil) }
        }
        // Settled here unless the coach is asked (then once heard or not).
        if decision.action != .coach { setArm(kind, .no) }
        let moment: LockedMoment = kind == .timer ? .restEnd : .red
        if let line = decision.report { lockedReport?(moment, line) }
        switch decision.action {
        case .screen(let bell):
            if bell && kind == .timer { (effects ?? .shared).cue(.restOver) }
            coach.send(screen)
        case .wordsOnly:
            coach.send([screen], voice: false)
        case .coach:
            let armed = kind == .timer ? timerArm : redArm
            let generation = armGeneration
            coach.speak(called, bell: kind == .timer ? lockedBell() : nil) { [weak self] heard in
                guard let self else { return }
                let (settle, line) = LockedRestEnd.afterCall(heard: heard, armed: armed)
                self.lockedReport?(moment, line)
                let current = generation == self.armGeneration
                if current { self.setArm(kind, .no) }
                // Quiet only the rest it belongs to (re-scheduled or withdrawn since: nothing of before is left). A
                // ring is always safe: with no backup pending it does nothing.
                guard let settle, current || settle == .ringNow else { return }
                self.enqueue { await notices.settle(kind, settle, at: nil) }
            }
        }
    }
    func scheduleForgotten(_ deadline: Date?) {
        guard forgotten != deadline else { return }
        forgotten = deadline
        guard let deadline else { enqueue { RestNotifications.cancel(.forgotten) }; return }
        let line = coach.forgottenLine(at: deadline)?.text ?? SharedCopy.text("rest.fallback.forgotten", .rest, language: language)
        let currentID = coach.workoutID.flatMap(UUID.init(uuidString:))
        let (name, tier, language) = (name, tier, language)
        enqueue {
            await RestNotifications.schedule(.forgotten, at: deadline, coach: name, tier: tier, language: language, line: line,
                                             workoutID: currentID)
        }
    }
    /// Clear any orphaned OS requests after an empty database or a completed/recovered workout.
    func finish() {
        stop()
        forgotten = nil
        enqueue { RestNotifications.cancel(.forgotten) }
    }
    private func set(_ saved: Saved?) {
        snapshot = saved
        startDate = saved?.start
        end = saved?.end
        heavy = saved?.heavy ?? false
        usedExtension = saved?.extended ?? false
        if let saved, let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: storage) }
        else { UserDefaults.standard.removeObject(forKey: storage) }
    }
    private func resetTicks() {
        deadlineSeen = false; nearEndShown = false; overtimeStage = 0
        lastCountdown = 0; lastPhase = nil
        redNotice = nil
    }
    /// A cached caption must remain factual as the system-rendered clock advances, including during suspension.
    private func lastingCopy(_ moment: CoachMoment?) -> String? {
        guard let moment else { return nil }
        let variants = moment.line.text[language.hasPrefix("es") ? .es : .en]
        let forms = [variants.neutral, variants.male, variants.female].compactMap { $0 }
        if forms.contains(where: { $0.contains("{seconds}") || $0.contains("{overtime}") }) { return nil }
        return moment.text
    }
    private func scheduleAlert() {
        guard let saved = snapshot else { return }
        // TASK-027: nothing rings while the workout is paused; `resume` arms the alerts again.
        // TASK-034: every notice is scheduled again (or withdrawn): a move of before no longer holds.
        ringUnsettledBackups()
        resetArms()
        guard !paused else {
            redNotice = nil
            alertTrace?(.timer, nil); alertTrace?(.overtime, nil)
            enqueue { RestNotifications.cancel(.timer); RestNotifications.cancel(.overtime) }
            return
        }
        let delivery = saved.end
        // Select the director's timer wording for the boundary without delaying actual notification delivery.
        let line = coach.timerLine(at: delivery)
        let chosen = lastingCopy(line)
        let text = chosen ?? saved.lateCopy
        // TASK-027: the overtime notice comes when the clock turns red: 2 min after the time the set should take.
        let late = delivery.addingTimeInterval(window + WorkoutClockPhase.redAfter)
        let overdue = coach.timerLine(at: late)
        let doneSound = voiceEnabled ? RestNotifications.nextSound(coach: name, key: "rest_done", language: language) : nil
        let lateSound = voiceEnabled && overdue != nil ? RestNotifications.nextSound(coach: name, key: "overtime", language: language) : nil
        let watchRings = watchRings.map { abs($0.timeIntervalSince(delivery)) < 0.5 } ?? false
        let identity = RestNotifications.RestIdentity(
            workoutID: saved.workoutID, generation: restGeneration?(saved.workoutID, delivery), deadline: delivery)
        let (name, tier, language) = (name, tier, language)
        alertTrace?(.timer, watchRings ? nil : delivery)
        alertTrace?(.overtime, overdue == nil ? nil : late)
        redNotice = overdue == nil ? nil : late
        enqueue {
            if watchRings { RestNotifications.cancel(.timer) } else {
                await RestNotifications.schedule(.timer, at: delivery, coach: name, tier: tier, language: language, line: text,
                                                 sound: doneSound, workoutID: saved.workoutID, rest: identity)
            }
            RestNotifications.cancel(.overtime)
            if let overdue {
                await RestNotifications.schedule(.overtime, at: late, coach: name, tier: tier, language: language,
                                                 line: overdue.text, sound: lateSound, workoutID: saved.workoutID)
            }
        }
    }
    private func enqueue(_ op: @escaping @MainActor () async -> Void) {
        let previous = osQueue
        osQueue = Task { @MainActor in
            await previous?.value
            await op()
        }
    }
    /// The workout Live Activity (TASK-016, `LiveWorkout`) re-reads the rest from the store; this only tells it that
    /// the rest's look changed (started, moved, near its end, over, tier) so it can re-publish.
    private func publish() { surfaceChanged?() }
}
