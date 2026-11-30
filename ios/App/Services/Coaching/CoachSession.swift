// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import CoachDirector
import Foundation
import OpenGymCore
import Observation

/// Serial owner of the foreground director, notification copy and local no-repeat decks.
@MainActor @Observable
final class CoachSession {
    private(set) var current: CoachMoment?
    private(set) var lastHomeLine: String?
    private(set) var workoutID: String?
    private(set) var volume: Double = 1
    /// The workout whose voice the athlete switched off from a coach moment (words still show). Ends with it.
    private(set) var voiceMutedWorkout: String?
    /// Shown for a moment after that tap: "Voice off for this workout."
    private(set) var voiceMuteNotice = false
    /// The workout whose voice the athlete switched on from the logger's top bar although Settings says off. Ends with it.
    private(set) var voiceForcedWorkout: String?
    /// The top bar's own notice for a moment after a tap on its speaker key (true: the voice is back on).
    private(set) var voiceBarNotice: Bool?
    /// 2026-11-29: the workout whose music the athlete switched off from the logger's speaker key. Ends with it.
    private(set) var musicOffWorkout: String?
    /// The coach's own word about the speaker key's three states, in the logger's balloon for a few seconds: words
    /// only, never spoken, and not a director line (no cooldown, no deck, no voice budget).
    private(set) var keyLine: KeyLine?
    /// The workout music (`WorkoutMusic`): its natural moments come from here, and the speaker key reads whether it is
    /// in play.
    @ObservationIgnored let music: WorkoutMusic
    @ObservationIgnored private var director: CoachDirector<SeededCardGenerator>?
    /// Lines the coach picker's audition played before there was a director to remember them (`remember`).
    @ObservationIgnored private var auditioned: [CoachMoment] = []
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let content: () -> LinePack?
    private var pack: LinePack? { content() }
    @ObservationIgnored private let audio: CoachAudio
    /// The full voice packs (TASK-013). `configure` keeps it on the profile's coach and language.
    @ObservationIgnored let voices: VoicePackManager
    @ObservationIgnored private let seed: UInt64
    @ObservationIgnored private var profileID: UUID?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var language = "en"
    @ObservationIgnored private let persist: Bool
    @ObservationIgnored private let automaticDismissal: Bool
    /// The profile's own "text only" (voice off in Settings), before the per-workout switch. Observed: the top bar's
    /// speaker key shows it.
    private var profileTextOnly = false
    @ObservationIgnored private var noticeTimer: Task<Void, Never>?
    /// VOICE-003: the lines waiting for the one being spoken (`VoiceQueue`): a started line always plays to its end;
    /// the next starts when the coach is quiet and its breather is over; a line that went stale is dropped.
    @ObservationIgnored private var queue = VoiceQueue<Pending>()
    /// The loop that starts the queued lines (running while any waits).
    @ObservationIgnored private var pump: Task<Void, Never>?
    /// The current line's time is up; it leaves as soon as its clip is over.
    @ObservationIgnored private var ending: Task<Void, Never>?
    /// VOICE-003: once a second while an exercise's first line waits for the user to settle and for its beat.
    @ObservationIgnored private var openerWatch: Task<Void, Never>?

    init(clock: @escaping () -> Date = Date.init, seed: UInt64 = UInt64.random(in: .min ... .max),
         persist: Bool = true, automaticDismissal: Bool = true, audio: CoachAudio? = nil, voices: VoicePackManager? = nil,
         music: WorkoutMusic? = nil) {
        self.music = music ?? .shared
        self.audio = audio ?? CoachAudio()
        self.voices = voices ?? .shared
        self.clock = clock
        self.seed = seed
        if ProcessInfo.processInfo.isFreshGalleryFixture {
            self.persist = false
            // Most fixture surfaces have authored dialogue. If a real sample screen asks for
            // the director, it still receives the same complete production pack.
            self.content = { LocalCoachState.pack }
        } else {
            self.persist = persist
            let installed = LocalCoachState.pack
            self.content = { installed }
        }
        self.automaticDismissal = automaticDismissal
    }

    func configure(_ profile: UserProfile) {
        // Trigger (TASK-013 point 4): app start and every coach or language change reach here through the shell.
        voices.choose(coach: profile.coachID, language: profile.languageCode)
        guard let pack else { return }
        var settings = LocalCoachState.settings(for: profile)
        let key = "training.voiceVolume." + profile.id.uuidString
        volume = UserDefaults.standard.object(forKey: key) == nil ? 1 : UserDefaults.standard.double(forKey: key)
        settings.volume = volume
        language = settings.language.rawValue
        profileTextOnly = settings.textOnly
        if voiceMuted { settings.textOnly = true } else if voiceForced { settings.textOnly = false }
        // VOICE-003: voice off is one of the user's own stops: the line playing fades out (soft exit).
        if (settings.textOnly || volume == 0) && audio.busy { audio.softStop() }
        if profileID == profile.id, director != nil {
            director?.settings = settings
            return
        }
        expiry?.cancel()
        for gone in queue.flush() { gone.payload.heard?(false) }
        audio.stop()
        let state = persist ? LocalCoachState.load(for: profile.id) : DirectorState()
        director = CoachDirector(pack: pack, settings: settings, state: state, clock: clock,
                                 random: SeededCardGenerator(seed: seed), hasClip: audio.canPlay)
        profileID = profile.id
        current = nil
        lastHomeLine = nil
        _ = director?.handle(.presentationEnded)
        for line in auditioned { director?.remember(line) }
        auditioned.removeAll()
        checkpoint()
    }

    func setVolume(_ value: Double, profile: UserProfile) {
        UserDefaults.standard.set(min(1,max(0,value)), forKey: "training.voiceVolume." + profile.id.uuidString)
        configure(profile)
    }

    func audition(coachID: String, tier: String, language: String) -> String? {
        guard let pack else { return nil }
        var settings = director?.settings ?? .init()
        settings.coach = Coach(rawValue: coachID) ?? .mack
        settings.tier = Tier(rawValue: tier) ?? .drill
        settings.language = language.hasPrefix("es") ? .es : .en
        var sample = CoachDirector(pack: pack, settings: settings, clock: clock,
                                   random: SystemRandomNumberGenerator(), hasClip: audio.canPlay)
        guard let line = sample.audition() else { return nil }
        audio.play(line)
        // The first workout must not open with the line just heard here (founder, 2026-11-29).
        if director != nil { director?.remember(line); checkpoint() } else { auditioned.append(line) }
        return line.text
    }

    /// The director's current state (nil before `configure(_:)` or after `reset()`), for tests and diagnostics.
    var directorState: DirectorState? { director?.state }

    /// What the last START opened with, for the admin panel (device report 2026-11-28).
    @ObservationIgnored private(set) var lastStart: String?

    /// The admin panel's "Why the coach is quiet" (device report 2026-11-28): everything that can keep a line or its
    /// voice away right now, one fact per line, English only.
    func quietReport(now: Date = Date()) -> [String] {
        guard let director else { return ["No coach yet (no profile)."] }
        let state = director.state, settings = director.settings
        var lines: [String] = []
        lines.append("Last START: " + (lastStart ?? "none since the app opened"))
        lines.append(settings.textOnly ? (voiceMuted ? "Voice: off for this workout (speaker key)" : "Voice: OFF in Settings")
                     : volume == 0 ? "Voice: volume 0" : "Voice: on")
        lines.append("Speech balloons: \(settings.visibility)")
        lines.append("Workout followed: " + (state.workoutID.map { String($0.prefix(8)) } ?? "none"))
        lines.append("Rest Shield in the coach: " + (state.shieldUp ? "UP (quiet outside a workout)" : "down"))
        lines.append("Sleep it judges by: " + (state.sleepHoursKnown.map { String(format: "%.1f h", $0) + ($0 < 6 ? " (SHORT: care lines only in a workout)" : "") } ?? "none"))
        if state.protectingFailedSet { lines.append("A failed set is protected: care lines only until the next set") }
        if state.holdingForInput { lines.append("Lines wait for an input sheet to close") }
        if let until = state.silentUntilDate, until > now { lines.append("Waved off: quiet for \(Int(until.timeIntervalSince(now))) s more") }
        // TASK-035: the amounts follow Coach talk, never the tier.
        func cap(_ value: Int?) -> String { value.map(String.init) ?? "no cap" }
        lines.append("Event clips this workout: \(state.voiceCount) (key moments take no budget)")
        lines.append("Coach talk: \(settings.talk.rawValue); rest chatter \(state.restChatterCount) of \(cap(settings.talk.restChatterCap)), "
                     + "set talk \(state.setTalkCount) of \(cap(settings.talk.setTalkCap))")
        if let last = state.lastVoiceAt {
            lines.append("Last event clip spent \(Int(now.timeIntervalSince(last))) s ago")
        }
        if let verdict = state.lastTalkVerdict {
            let ago = state.lastTalkVerdictAt.map { " (\(Int(now.timeIntervalSince($0))) s ago)" } ?? ""
            lines.append("Last line: " + verdict + ago)
        }
        if let pack = voices.current { lines.append("Voice pack \(pack): \(voices.status(pack))") }
        if audio.gate.blocked { lines.append("A call or another app's audio interruption is in progress") }
        if audio.headphonesOnly.silencesNow { lines.append("Headphones only is on and no headphones are connected") }
        lines.append("Workout music: " + music.verdict.rawValue)
        return lines
    }

    /// How long a moment's balloon stays when nobody touches it: six seconds to read, or longer while its clip still
    /// plays (the clip waits for the moment's sound effect first). The screens' balloons end the presentation after
    /// this, so a spoken line is never cut off by its own balloon leaving (device report 2026-11-28: the logger and
    /// the cardio workbench ended every balloon after 6 s, which stopped any opener longer than about 5 s mid-word;
    /// the openers run 3 to 8 s after the START bell).
    func showTime(_ moment: CoachMoment) -> TimeInterval {
        max(6, (moment.audioStem == nil ? 0 : moment.line.audioSeconds ?? 0) + audio.leadIn)
    }

    @discardableResult func send(_ event: CoachEvent) -> CoachMoment? { send([event]) }

    /// `voice: false`: a line the screen shows as words only (the home's line). The director spends no clip on it,
    /// so the 45 s between clips and the voice budget stay for the moments that speak: before this the home dealt a
    /// spoken greeting, cut it at once, and a START within 45 s opened in silence (device report 2026-11-28).
    @discardableResult func send(_ events: [CoachEvent], voice: Bool) -> CoachMoment? {
        guard !voice, let spoken = director?.settings.textOnly else { return send(events) }
        director?.settings.textOnly = true
        defer { director?.settings.textOnly = spoken }
        return send(events)
    }

    @discardableResult func send(_ events: [CoachEvent]) -> CoachMoment? { deliver(events, bell: nil, heard: nil) }

    /// TASK-034 (the screen locked, the app in place of a notice's sound): `send(event)` whose clip follows `bell`
    /// (nil: none) through the coach's route. `heard` is told once: true as soon as the bell or the clip sounds,
    /// false when nothing will (no moment, words only, the voice refused).
    @discardableResult func speak(_ event: CoachEvent, bell: URL?, heard: @escaping (Bool) -> Void) -> CoachMoment? {
        deliver([event], bell: bell, heard: heard)
    }

    /// TASK-034: why the coach could not be heard right now, in the order the voice's own rules check it (English,
    /// for the admin panel); nil when it can. The rules that protect the athlete: voice off in Settings, muted for
    /// this workout, volume 0, a call or another audio interruption, "Headphones only" without headphones, and the
    /// director's short-night and failed-set care.
    func voiceBlock() -> String? {
        guard let director else { return "no coach yet" }
        if voiceMuted { return "muted for this workout" }
        if director.settings.textOnly { return "voice off in Settings" }
        if volume <= 0 { return "volume 0" }
        if audio.gate.blocked { return "a call or another audio interruption" }
        if audio.headphonesOnly.silencesNow { return "Headphones only, no headphones" }
        if director.state.protectingFailedSet { return "after a failed set: care lines only" }
        if let hours = director.state.sleepHoursKnown, hours < 6, director.state.workoutID != nil {
            return "a short night: care lines only"
        }
        return nil
    }

    private func deliver(_ events: [CoachEvent], bell: URL?, heard: ((Bool) -> Void)?) -> CoachMoment? {
        guard director != nil else { heard?(false); return nil }
        // VOICE-003: ending the workout is one of the user's own stops: the line playing fades out (soft exit) and
        // nothing waiting is said; the finish line follows.
        if events.contains(where: Self.endsWorkout) { stopForUser() }
        let display = director?.handle(events)
        // 2026-11-29: the workout music may come back after the user's own audio only at a moment like these.
        if events.contains(where: Self.natural) { music.naturalMoment() }
        if events.contains(where: { if case .workoutStarted = $0 { true } else { false } }) {
            let time = clock().formatted(date: .omitted, time: .standard)
            lastStart = time + " " + (display.map { "\($0.line.id), " + ($0.audioStem == nil ? "words only" : "spoken") }
                                      ?? "no line")
        }
        if director?.openerPending == true { watchOpener() }
        if let display {
            if events.contains(where: { if case .appOpened = $0 { true } else { false } }) { lastHomeLine = display.text }
            enqueue(display, bell: bell, heard: heard)
        } else {
            heard?(false)
            // VOICE-003: a switch (a set logged, the next set, the next exercise) never cuts the line being spoken;
            // the screen keeps it while it plays and lets it go after. A full-screen moment that the next set or a
            // log dismisses leaves the screen at once (it must never hold the page); its voice finishes.
            let moves = events.contains { if case .nextSetStarted = $0 { true } else if case .setLogged = $0 { true } else { false } }
            if moves, current?.dismissal == .tapOrNextSet {
                _ = director?.handle(.presentationEnded)
                ending?.cancel()
                ending = nil
                clear()
            } else if director?.state.activePriority == nil, current != nil { endPresentation() }
            pumpSoon()
        }
        checkpoint()
        return display
    }

    /// VOICE-003: an exercise's first line waits (the user settling, the coach's beat): the director is asked once a
    /// second, with no event, until it is said or dropped.
    private func watchOpener() {
        guard openerWatch == nil else { return }
        openerWatch = Task { [weak self] in
            while let self, !Task.isCancelled, self.director?.openerPending == true {
                try? await Task.sleep(for: .seconds(1))
                if let moment = self.director?.handle([]) {
                    self.enqueue(moment)
                    self.checkpoint()
                }
            }
            self?.openerWatch = nil
        }
    }

    /// What a queued line carries for the host: the locked call's bell and its "heard" report.
    private struct Pending {
        let bell: URL?
        let heard: ((Bool) -> Void)?
        /// The finish line at the duffel impact: played as prepared (its moment is the host's to choose).
        let forced: Bool
    }

    /// VOICE-003: a moment goes into the queue; it shows, and plays, when its turn comes.
    private func enqueue(_ moment: CoachMoment, bell: URL? = nil, heard: ((Bool) -> Void)? = nil, forced: Bool = false) {
        for gone in queue.add(moment, Pending(bell: bell, heard: heard, forced: forced)) { gone.payload.heard?(false) }
        pumpSoon()
    }

    /// Starts the next line when it may: at once, and then every 100 ms while lines still wait. (Before: a loop that
    /// was only scheduled kept every later call from trying at once, so a line could wait for the loop's next turn
    /// and, under a test clock that jumps, outlive its moment.)
    private func pumpSoon() {
        startNext()
        guard pump == nil, !queue.waiting.isEmpty else { return }
        pump = Task { [weak self] in
            while let self, !Task.isCancelled, !self.queue.waiting.isEmpty {
                try? await Task.sleep(for: .milliseconds(100))
                self.startNext()
            }
            self?.pump = nil
        }
    }

    /// One step of the queue: a line starts if the coach is quiet and its breather is over; stale ones are dropped.
    @discardableResult private func startNext() -> Bool {
        if let quiet = audio.quietAt { queue.finished(at: quiet) }
        let director = self.director, now = clock()
        // A call or another interruption holds the queue (nothing plays, nothing piles up: what waits expires).
        let (entry, dropped) = queue.next(at: audio.clock(), speaking: audio.busy || audio.gate.blocked) { entry in
            entry.payload.forced || (director?.stillDue(entry.moment, at: now) ?? false)
        }
        for gone in dropped { gone.payload.heard?(false) }
        if queue.waiting.isEmpty && !audio.busy && entry == nil { self.director?.voiceQuiet(at: now) }
        guard let entry else { return false }
        show(entry.moment, bell: entry.payload.bell, heard: entry.payload.heard, onScreen: !entry.payload.forced)
        return true
    }

    /// The user's own stop (mute, voice off, ending or discarding the workout, leaving the workout's flow): the line
    /// playing fades out (`CoachAudio.softStop`), nothing waiting is said.
    private func stopForUser() {
        for gone in queue.flush() { gone.payload.heard?(false) }
        pump?.cancel()
        pump = nil
        audio.softStop()
        ending?.cancel()
        ending = nil
        expiry?.cancel()
        current = nil
        queue.cleared()
        director?.voiceQuiet(at: clock())
    }

    /// VOICE-003: the user left the workout's flow (Home, another tab, the results or packs closed): nobody talks
    /// outside a workout. The line stops softly, the queue is cleared, the pack flow's visit is over.
    func leaveFlow() {
        guard director != nil else { return }
        stopForUser()
        director?.leftFlow()
        checkpoint()
    }

    /// The pack flow's line as the flow may show it: its words once it is the line being heard (or has been), nil
    /// while it waits behind another (founder: the screen always shows the line playing). Reads `current` so the view
    /// updates when the line starts.
    func revealed(_ text: String?) -> String? {
        guard let text else { return nil }
        if current?.text == text { return text }
        return queue.waiting.contains(where: { $0.moment.text == text }) ? nil : text
    }

    /// Ending, discarding or leaving the workout (the user's own stops).
    nonisolated static func endsWorkout(_ event: CoachEvent) -> Bool {
        switch event {
        case .workoutFinished, .unwellExit, .forgottenWorkoutSaved: true
        default: false
        }
    }

    /// Put a moment on screen and play its clip (its turn in the queue has come); an automatic one leaves after
    /// `showTime`, and never before its clip is over.
    private func show(_ display: CoachMoment, bell: URL?, heard: ((Bool) -> Void)?, onScreen: Bool = true) {
        // The voice went off (mute, Settings) while it waited: its words only.
        let voiced = display.audioStem != nil && director?.settings.textOnly == false && volume > 0
        if voiced { audio.play(display, bell: bell, started: heard) } else { heard?(false) }
        guard onScreen else { return }
        current = display
        ending?.cancel()
        ending = nil
        expiry?.cancel()
        if automaticDismissal && display.dismissal == .automatic {
            let id = display.line.id
            // TASK-021: a clip that waits for its moment's sound effect ends that much later.
            let shown = showTime(display)
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(shown))
                if !Task.isCancelled, self?.current?.line.id == id { self?.endPresentation() }
            }
        }
    }

    /// TASK-035: a second of a rest (`RestSession`, from 15 s in while the rest runs): the director may answer with
    /// rest chatter (its slots, its turn, the spacing). A pulse that brings nothing leaves the screen and the voice
    /// alone and is not written to disk (only a line said is).
    @discardableResult func restPulse() -> CoachMoment? {
        guard director != nil, let display = director?.handle(.restPulse) else { return nil }
        enqueue(display)
        checkpoint()
        return display
    }

    /// TASK-033: the set under way, about once a second while the app is on screen (`ShellRoot`). A line of set talk
    /// shows and plays like any balloon; a pulse that brings nothing leaves the screen and the voice alone (and is
    /// not written to disk: only a line said is).
    @discardableResult func pulse(_ set: SetUnderWay) -> CoachMoment? {
        guard director != nil, let display = director?.handle(.setPulse(set)) else { return nil }
        enqueue(display)
        checkpoint()
        return display
    }

    /// TASK-033: the workout was paused or resumed (no chatter while paused).
    func pauseChanged(_ paused: Bool) {
        guard director != nil else { return }
        _ = director?.handle(.pauseChanged(paused))
        checkpoint()
    }

    /// TASK-033 admin: what each chatter rule says now, the chatter lines of the current coach, and one line to hear.
    func talkChecks(rest: Bool) -> [TalkCheck] { director?.talkChecks(rest: rest) ?? [] }
    func chatterLines(_ scenario: Scenario) -> [CoachLine] { director?.chatterLines(scenario) ?? [] }
    /// Plays one line's clip (the admin page's "play"): spends nothing, changes no rule.
    @discardableResult func playSample(_ id: String) -> CoachMoment? {
        guard let moment = director?.sample(id) else { return nil }
        audio.play(moment)
        return moment
    }
    var talk: CoachSettings.Talk { director?.settings.talk ?? CoachTalk.current }

    /// Settings → "Delete my data" (FIXLIST-001 item 3): stop any line, drop the director and everything it
    /// remembers (no-repeat decks, budgets, the workout it follows) without saving it, and forget the profile. Until
    /// the next `configure(_:)` (the new profile after onboarding) the coach is silent and writes nothing to disk.
    func reset() {
        expiry?.cancel()
        expiry = nil
        for gone in queue.flush() { gone.payload.heard?(false) }
        pump?.cancel()
        pump = nil
        ending?.cancel()
        ending = nil
        audio.stop()
        director = nil
        profileID = nil
        current = nil
        lastHomeLine = nil
        workoutID = nil
        musicOffWorkout = nil
        keyLine = nil
        volume = 1
        language = "en"
    }

    /// The athlete waved the coach's line away: the lines waiting are not said, a quiet spell follows (the director's
    /// 90 s). VOICE-003: the line being spoken is not cut; its words stay until it is over.
    func dismiss() {
        for gone in queue.flush() { gone.payload.heard?(false) }
        _ = director?.handle(.dismissed)
        // The user asked the line away: it leaves the screen now (a full-screen moment must never hold the page);
        // its voice finishes, and nothing else is shown over it.
        ending?.cancel()
        ending = nil
        clear()
        checkpoint()
    }

    /// The line's time on screen is up. VOICE-003: while its clip still plays it stays (the screen shows the line
    /// being heard) and leaves when the clip is over.
    func endPresentation() {
        guard audio.busy, current?.audioStem != nil else {
            clear()
            _ = director?.handle(.presentationEnded)
            checkpoint()
            return
        }
        // The director hears it now (the next lines may be issued: they wait in the queue); the words leave the screen
        // only when the clip is over.
        _ = director?.handle(.presentationEnded)
        checkpoint()
        guard ending == nil else { return }
        let id = current?.line.id
        ending = Task { [weak self] in
            while let self, self.audio.busy, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
            guard let self, !Task.isCancelled else { return }
            self.ending = nil
            if self.current?.line.id == id { self.clear() }
            self.pumpSoon()
        }
    }

    private func clear() {
        expiry?.cancel()
        current = nil
        queue.cleared()
    }

    func rememberSleep(minutes: Int) {
        _ = director?.handle(.sleepKnown(hours: Double(minutes) / 60))
        checkpoint()
    }

    func liveLine(at time: Date) -> CoachMoment? {
        let line = director?.liveActivity(at: time)
        checkpoint()
        return line
    }
    func timerLine(at delivery: Date) -> CoachMoment? {
        let line = director?.timerNotification(at: delivery)
        checkpoint()
        return line
    }
    func forgottenLine(at delivery: Date) -> CoachMoment? {
        let line = director?.forgottenReminder(at: delivery)
        checkpoint()
        return line
    }
    /// TASK-036: the coach's voice is playing or about to (a clip is claimed). Read-only; the rest tips wait for it.
    var speaking: Bool { audio.busy }

    /// The voice is off for the workout in progress (the speaker key on a coach moment).
    var voiceMuted: Bool { voiceMutedWorkout != nil && voiceMutedWorkout == workoutID }

    /// The voice is on for the workout in progress although Settings says off (the top bar's speaker key).
    var voiceForced: Bool { voiceForcedWorkout != nil && voiceForcedWorkout == workoutID }

    /// What the top bar's speaker key shows: the coach speaks in this workout (Settings, unless a key said otherwise).
    var voiceOnNow: Bool { voiceMuted ? false : voiceForced ? true : !profileTextOnly }

    /// A moment of the workout at which the music may come back (a set, the next set or exercise, the start).
    nonisolated static func natural(_ event: CoachEvent) -> Bool {
        switch event {
        case .workoutStarted, .setLogged, .setFailed, .nextSetStarted, .exercisePreview, .exerciseSwapped: true
        default: false
        }
    }

    /// The music is off for the workout in progress (the speaker key).
    var musicOff: Bool { musicOffWorkout != nil && musicOffWorkout == workoutID }

    /// What the logger's speaker key shows now (`SoundKey`): three states while the music is in play, two otherwise.
    var soundKey: SoundKey { SoundKey.state(inPlay: music.inPlay, voiceOn: voiceOnNow, musicOn: !musicOff) }

    /// The logger's speaker key (founder, 2026-11-29). With the music in play: everything on, music off, everything
    /// off, everything on again, for this workout only, each press answered by the coach in the balloon (`keyLine`).
    /// Otherwise the two states of before (voice on / off). Every press is answered in the balloon.
    func pressSoundKey() {
        let key = soundKey, next = key.next
        guard workoutID != nil else { return }
        if next.voiceOn != voiceOnNow { switchVoice(next.voiceOn) }
        if let musicOn = next.musicOn { musicOffWorkout = musicOn ? nil : workoutID }
        voiceMuteNotice = false
        voiceBarNotice = nil
        keyLine = next.notice.map { KeyLine(notice: $0) }
        let shown = keyLine?.id
        noticeTimer?.cancel()
        noticeTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(KeyLine.seconds))
            if !Task.isCancelled, self?.keyLine?.id == shown { self?.keyLine = nil }
        }
    }

    /// The top bar's speaker key (founder decision 2026-11-28): the voice on or off for this workout only, both ways;
    /// the same switch as the key on a coach moment. The next workout follows Settings › Sound again.
    func setVoiceForThisWorkout(_ on: Bool) {
        guard workoutID != nil else { return }
        switchVoice(on)
        voiceMuteNotice = false
        keyLine = nil
        voiceBarNotice = on
        noticeTimer?.cancel()
        noticeTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { self?.voiceBarNotice = nil }
        }
    }

    private func switchVoice(_ on: Bool) {
        guard let workoutID else { return }
        if on {
            voiceMutedWorkout = nil
            voiceForcedWorkout = profileTextOnly ? workoutID : nil
            director?.settings.textOnly = false
        } else {
            voiceForcedWorkout = nil
            voiceMutedWorkout = workoutID
            audio.softStop()
            director?.settings.textOnly = true
        }
    }

    /// The speaker key shows while a spoken line is on screen during a workout.
    var canMuteVoice: Bool { workoutID != nil && !voiceMuted && current?.audioStem != nil }

    /// The speaker key on a coach moment: silence the voice for the rest of this workout. The words keep coming;
    /// the next workout speaks again; the permanent switch stays in Settings › Sound.
    func muteVoiceForThisWorkout() {
        guard let workoutID else { return }
        voiceMutedWorkout = workoutID
        voiceForcedWorkout = nil
        audio.softStop()
        director?.settings.textOnly = true
        voiceBarNotice = nil
        keyLine = nil
        voiceMuteNotice = true
        noticeTimer?.cancel()
        noticeTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { self?.voiceMuteNotice = false }
        }
    }

    private func checkpoint() {
        guard let director, let profileID else { return }
        workoutID = director.state.workoutID
        if let switched = voiceMutedWorkout ?? voiceForcedWorkout, switched != workoutID {
            // That workout is over: the voice follows Settings again by itself.
            voiceMutedWorkout = nil
            voiceForcedWorkout = nil
            self.director?.settings.textOnly = profileTextOnly
        }
        if let off = musicOffWorkout, off != workoutID { musicOffWorkout = nil }
        if persist { try? LocalCoachState.save(director.state, for: profileID) }
    }

    /// End the recorded training session immediately. The result page plays the line at the duffel impact.
    func prepareFinish(_ event: CoachEvent, profile: UserProfile, workout id: UUID) -> CoachMoment? {
        configure(profile)
        if let active = workoutID, active != id.uuidString { return nil }
        if workoutID == nil { _ = director?.handle(.workoutStarted(id: id.uuidString)) }
        // VOICE-003: ending the workout is the user's own stop (soft exit, nothing waiting is said).
        stopForUser()
        let moment = director?.handle(event)
        _ = director?.handle(.presentationEnded)
        checkpoint()
        return moment
    }

    func playFinish(_ moment: CoachMoment?) {
        guard let moment, director?.settings.textOnly == false, volume > 0 else { return }
        // VOICE-003: never over a line still playing: it waits for it (the flow shows these words itself).
        enqueue(moment, forced: true)
    }

    func reward(_ event: CoachEvent, profile: UserProfile) -> String? {
        configure(profile)
        // The flow shows its own line: the director's screen is free; the line playing is not cut (VOICE-003).
        _ = director?.handle(.presentationEnded)
        return send(event)?.text
    }

    static func exercise(_ exercise: CatalogueExercise) -> Exercise {
        let name = TrainingArt.slug(for: exercise.id) ?? exercise.english.name.lowercased().replacingOccurrences(of: " ", with: "_")
        let signature: String?
        switch name {
        case "barbell_full_squat","barbell_squat": signature = "back_squat"
        case "barbell_bench_press": signature = "bench_press"
        case "dumbbell_incline_bench_press": signature = "incline_press"
        case "dumbbell_lateral_raise": signature = "lateral_raise"
        case "lever_leg_extension": signature = "leg_extension"
        case "front_plank","side_plank","hanging_leg_raise": signature = "core"
        default:
            let rules = [("bulgarian_split_squat","bulgarian_split_squat"),("hip_thrust","hip_thrust"),
                         ("deadlift","deadlift"),("leg_curl","leg_curl"),("pulldown","lat_pulldown"),
                         ("pull_up","pull_up"),("seated_row","cable_row"),("chest_press","chest_press"),
                         ("shoulder_press","shoulder_press"),("overhead_press","shoulder_press"),
                         ("biceps_curl","biceps_curl"),("pushdown","cable_accessory"),("face_pull","cable_accessory"),
                         ("chest_dip","chest_fly"),("pec_deck","chest_fly")]
            signature = rules.first { name.contains($0.0) }?.1
        }
        let group: ExerciseGroup
        switch signature {
        case "back_squat","bulgarian_split_squat": group = .squat
        case "deadlift","hip_thrust": group = .hinge
        case "bench_press","incline_press","chest_press","shoulder_press": group = .push
        case "lat_pulldown","pull_up","cable_row": group = .pull
        default:
            if name.contains("squat") || name.contains("lunge") { group = .squat }
            else if name.contains("press") || name.contains("push_up") { group = .push }
            else if name.contains("row") || name.contains("chin_up") { group = .pull }
            else if exercise.movement.bodyPart == "cardio" { group = .cardio }
            else { group = .isolation }
        }
        return Exercise(key: signature ?? name, group: group, en: exercise.english.name, es: exercise.spanish.name,
                        cue: cueFamily(name: name, bodyPart: exercise.movement.bodyPart, target: exercise.movement.target))
    }

    /// TASK-033: the set-talk cue family of a catalogue exercise (its slug or English name in snake case), by the
    /// movement pattern the cues speak to; nil for cardio and conditioning (set talk is hype only there).
    // DECISION: flies, raises, curls, extensions, calf work, shrugs, abduction and glute kickbacks are "isolation";
    // rear-delt flies, face pulls and pull-aparts are "row" (shoulder blades back); dips are "press"; the Olympic lifts,
    // swings, bridges and back extensions are "hinge"; leg presses, lunges, step-ups and wall sits are "squat"; the
    // high row is "row". Anything unknown: core when it targets the abs or obliques, otherwise isolation.
    static func cueFamily(name: String, bodyPart: String, target: String) -> CueFamily? {
        if bodyPart.lowercased().hasPrefix("cardio") { return nil }
        func has(_ words: String...) -> Bool { words.contains { name.contains($0) } }
        if has("calf") { return .isolation }
        if has("plank", "crunch", "twist", "hollow", "rollout", "rollerout", "body_saw", "leg_raise", "sit_up",
               "dead_bug", "pallof", "v_up") { return .core }
        if has("pulldown", "pull_up", "chin_up", "pullup", "chinup") { return .pulldown }
        if has("reverse_fly", "rear_fly", "face_pull", "pull_apart", "row") { return .row }
        if has("deadlift", "hip_thrust", "bridge", "good_morning", "back_extension", "hyperextension", "hip_extension",
               "swing", "clean", "snatch") { return .hinge }
        if has("squat", "lunge", "leg_press", "step_up", "wall_sit", "hack") { return .squat }
        if has("shoulder_press", "military_press", "overhead_press", "pike_push_up", "landmine_press", "arnold",
               "push_press", "handstand") { return .overhead }
        if has("bench_press", "chest_press", "floor_press", "push_up", "pushup", "dip") { return .press }
        if ["abs", "obliques"].contains(target.lowercased()) { return .core }
        return .isolation
    }
}

/// The coach's line after a press on the logger's three-state speaker key (`CoachSession.keyLine`).
struct KeyLine: Equatable {
    /// How long it stays in the balloon.
    static let seconds: TimeInterval = 4
    let notice: SoundKey.Notice
    /// Changes with every press, so the balloon starts afresh.
    let id = UUID()
}
