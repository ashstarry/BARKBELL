// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CoachDirector
import XCTest
@testable import BARKBELL

/// TASK-034: the workout's loop with the screen locked, and who marks a rest's end (and the change to red) then: the
/// notice as today, or the coach's own call. The rule must never leave a rest end with neither. Fake notices, a fake
/// audio session and the synced Mack English pack: nothing here schedules a real hand-over or makes a sound.
@MainActor final class LockedLoopTests: XCTestCase {
    // MARK: when the loop runs

    func testLoopRunsOnScreenOrWhileTheSessionIsHeld() {
        XCTAssertEqual(WorkoutLoop.mode(attached: false, appActive: true, holdsSession: true), .stopped, "no stores yet")
        XCTAssertEqual(WorkoutLoop.mode(attached: true, appActive: true, holdsSession: false), .screen)
        XCTAssertEqual(WorkoutLoop.mode(attached: true, appActive: true, holdsSession: true), .screen)
        XCTAssertEqual(WorkoutLoop.mode(attached: true, appActive: false, holdsSession: true), .locked)
        XCTAssertEqual(WorkoutLoop.mode(attached: true, appActive: false, holdsSession: false), .stopped,
                       "no session (refused, ended, iOS 17-25, the wrist runs it): no loop, the notices as today")
    }

    func testAliveMeansHeldAndTickedWithinTwoSeconds() {
        XCTAssertTrue(LockedRestEnd.alive(held: true, sinceLastTick: 1))
        XCTAssertTrue(LockedRestEnd.alive(held: true, sinceLastTick: 2))
        XCTAssertFalse(LockedRestEnd.alive(held: true, sinceLastTick: 2.5), "the app was suspended in between")
        XCTAssertFalse(LockedRestEnd.alive(held: true, sinceLastTick: nil), "the first turn proves nothing yet")
        XCTAssertFalse(LockedRestEnd.alive(held: false, sinceLastTick: 1))
    }

    func testTheNoticeMovesOnlyJustBeforeItsMomentWithTheScreenLocked() {
        XCTAssertTrue(LockedRestEnd.arm(onScreen: false, alive: true, voiceBlock: nil, untilMoment: 2.4))
        XCTAssertFalse(LockedRestEnd.arm(onScreen: true, alive: true, voiceBlock: nil, untilMoment: 2.4))
        XCTAssertFalse(LockedRestEnd.arm(onScreen: false, alive: false, voiceBlock: nil, untilMoment: 2.4))
        XCTAssertFalse(LockedRestEnd.arm(onScreen: false, alive: true, voiceBlock: "volume 0", untilMoment: 2.4))
        XCTAssertFalse(LockedRestEnd.arm(onScreen: false, alive: true, voiceBlock: nil, untilMoment: 10))
        XCTAssertFalse(LockedRestEnd.arm(onScreen: false, alive: true, voiceBlock: nil, untilMoment: 0.6),
                       "too close: the move might land after the original rang")
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(LockedRestEnd.armed(moment: moment, finished: moment.addingTimeInterval(-2)), .moved)
        XCTAssertEqual(LockedRestEnd.armed(moment: moment, finished: moment.addingTimeInterval(-0.1)), .uncertain)
        XCTAssertEqual(LockedRestEnd.armed(moment: nil, finished: moment), .nothingToMove)
    }

    // MARK: never neither

    /// Every path through the rule, modelled on what each notice does: the original rings at its moment unless it was
    /// moved; a backup rings `grace` seconds late unless settled; "ring now" rings; the coach is heard only when asked
    /// and it started. A locked rest end always has at least one of them (or the wrist, when nothing was scheduled on
    /// the phone), and the notice goes quiet only after the coach was heard.
    func testALockedRestEndNeverHasNeitherTheCoachNorTheNotice() {
        let arms: [LockedRestEnd.Armed] = [.no, .moving, .moved, .nothingToMove, .uncertain]
        let lates: [TimeInterval?] = [nil, 0, 0.9, 2.5, 3.5, 5, 60]    // nil: the app never ticked again
        let blocks: [String?] = [nil, "a call or another audio interruption"]
        var paths = 0
        for armed in arms {
            for late in lates {
                for alive in [true, false] {
                    for block in blocks {
                        for heard in [true, false] {
                            paths += 1
                            let what = "armed \(armed) late \(String(describing: late)) alive \(alive) block \(block ?? "-") heard \(heard)"
                            // Not moved, or a move not confirmed: the original or its backup rings, neither is settled.
                            let originalRings = armed != .moved && armed != .nothingToMove
                            var backupRings = armed == .moved
                            var rangNow = false, coachHeard = false, quieted = false
                            if let late {
                                let at = LockedRestEnd.atMoment(onScreen: false, alive: alive, late: late, armed: armed,
                                                                voiceBlock: block)
                                if at.notice == .ringNow { backupRings = false; rangNow = true }
                                XCTAssertNotEqual(at.notice, .withdraw, what)
                                if at.action == .coach {
                                    XCTAssertTrue(armed == .moved || armed == .nothingToMove, what)
                                    XCTAssertTrue(alive && block == nil && late < LockedRestEnd.fresh, what)
                                    let after = LockedRestEnd.afterCall(heard: heard, armed: armed)
                                    coachHeard = heard
                                    if after.settle == .quiet { backupRings = false; quieted = true }
                                    if after.settle == .ringNow { backupRings = false; rangNow = true }
                                    if armed == .moved { XCTAssertNotNil(after.settle, what) }
                                } else {
                                    XCTAssertNotEqual(at.report, nil, what)
                                }
                            }
                            if quieted { XCTAssertTrue(coachHeard, "quiet only after the coach was heard: " + what) }
                            let wrist = armed == .nothingToMove
                            XCTAssertTrue(originalRings || backupRings || rangNow || coachHeard || wrist,
                                          "neither the coach nor the notice: " + what)
                        }
                    }
                }
            }
        }
        XCTAssertEqual(paths, 5 * 7 * 2 * 2 * 2)
    }

    func testOnScreenNothingChangesAndAWaitingBackupGoesWithTheBell() {
        let fresh = LockedRestEnd.atMoment(onScreen: true, alive: true, late: 0.4, armed: .no, voiceBlock: nil)
        XCTAssertEqual(fresh, .init(action: .screen(bell: true), notice: .none, report: nil))
        let stale = LockedRestEnd.atMoment(onScreen: true, alive: true, late: 30, armed: .no, voiceBlock: nil)
        XCTAssertEqual(stale.action, .screen(bell: false), "coming back long after rings nothing (as before)")
        // Unlocked between the move and its moment: the backup goes, the bell rings (also a moment late).
        let back = LockedRestEnd.atMoment(onScreen: true, alive: false, late: 3.5, armed: .moved, voiceBlock: nil)
        XCTAssertEqual(back.action, .screen(bell: true))
        XCTAssertEqual(back.notice, .withdraw)
    }

    func testReportsSayWhatHappened() {
        XCTAssertEqual(LockedRestEnd.afterCall(heard: true, armed: .moved).report, "coach called it")
        XCTAssertEqual(LockedRestEnd.atMoment(onScreen: false, alive: false, late: 0, armed: .no, voiceBlock: nil).report,
                       "notification rang: app was not alive")
        XCTAssertEqual(LockedRestEnd.atMoment(onScreen: false, alive: true, late: 0, armed: .no, voiceBlock: "volume 0").report,
                       "notification rang: voice not allowed (volume 0)")
    }

    // MARK: the rest session carries it out

    private var root: URL!
    private var library: VoiceLibrary!
    private var session: FakeSession!
    private var gate: FakeGate!
    private var notices: FakeNotices!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("locked-loop-" + UUID().uuidString, isDirectory: true)
        library = VoiceLibrary(starterRoot: try XCTUnwrap(VoiceLibrary.shared.starterRoot),
                               packsRoot: root.appendingPathComponent("library", isDirectory: true))
        let id = VoicePackID(coach: "mack", language: "en")
        let pack = try XCTUnwrap(VoicePackIndex.bundled?.pack(id))
        let folder = try XCTUnwrap(LocalVoicePackSource.embeddedRoots().lazy
            .map { $0.appendingPathComponent(id.folder, isDirectory: true) }
            .first { FileManager.default.fileExists(atPath: $0.path) }, "the test host embeds the voice packs")
        try library.install(from: folder, pack: pack)
        session = FakeSession()
        gate = FakeGate()
        notices = FakeNotices()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private final class Clock: @unchecked Sendable { var now = Date() }

    /// A coach in a workout with the screen locked (the session held), and a rest of `seconds` from now.
    private func lockedRest(_ time: Clock, seconds: TimeInterval = 30, voice: Bool = true, window: TimeInterval? = nil)
        async -> (RestSession, CoachSession, Date) {
        // VOICE-003: each clip reports its end (a started line always finishes, so the opener must end before the
        // rest's call can come); the host's breathers run on the test's clock.
        session.autoFinish = true
        let audio = CoachAudio(muted: true, session: session, gate: gate, library: library, lowerOthers: { true },
                               headphonesOnly: HeadphonesOnly(switchOn: { false }, phoneSpeaker: { false }),
                               inBackground: { true }, lockedVoice: { true }, clock: { time.now })
        let voices = VoicePackManager(index: nil, library: library, source: LocalVoicePackSource(roots: []), enabled: false)
        let coach = CoachSession(clock: { time.now }, seed: 5, persist: false, automaticDismissal: false,
                                 audio: audio, voices: voices)
        let profile = UserProfile()
        profile.coachID = "mack"
        profile.tier = "drill"
        profile.languageCode = "en-US"
        profile.voiceEnabled = voice
        coach.configure(profile)
        coach.send(.workoutStarted(id: "w-\(UUID().uuidString)"))
        // The opener plays to its end (the fake reports it) before the rest begins.
        await audio.waitForTransition()
        for _ in 0..<200 where audio.busy { try? await Task.sleep(for: .milliseconds(10)) }
        await audio.waitForTransition()
        coach.endPresentation()
        let rest = RestSession(coach: coach)
        rest.configure(profile)
        rest.lockedNotices = notices
        rest.lockedBell = { nil }
        if let window { rest.liftingWindow = { window } }
        let deadline = time.now.addingTimeInterval(seconds)
        rest.start(workoutID: UUID(), deadline: deadline, heavy: false)
        coach.endPresentation()
        return (rest, coach, deadline)
    }

    private func at(_ time: Clock, _ rest: RestSession, _ date: Date, onScreen: Bool = false, alive: Bool = true) {
        time.now = date
        rest.tick(at: date, onScreen: onScreen, alive: alive)
    }

    private func waitFor(_ what: String, _ condition: @escaping () -> Bool) async throws {
        let end = Date().addingTimeInterval(5)
        while !condition() {
            if Date() > end { return XCTFail("timed out: " + what) }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testLockedRestEndTheCoachCallsItAndTheNoticeGoesQuiet() async throws {
        let time = Clock()
        let (rest, _, deadline) = await lockedRest(time)
        let opener = session.requests.count
        var reports: [String] = []
        rest.lockedReport = { _, line in reports.append(line) }
        defer { rest.finish() }
        notices.moment = deadline
        at(time, rest, deadline.addingTimeInterval(-5))
        XCTAssertEqual(notices.log, [], "too early to move")
        at(time, rest, deadline.addingTimeInterval(-2.4))
        try await waitFor("the move") { self.notices.log == ["postpone timer +4"] }
        at(time, rest, deadline.addingTimeInterval(-1.4))
        at(time, rest, deadline.addingTimeInterval(0.02))
        try await waitFor("the quiet notice") { self.notices.log.last == "settle timer quiet" }
        XCTAssertEqual(notices.log, ["postpone timer +4", "settle timer quiet"])
        XCTAssertEqual(reports, ["coach called it"])
        XCTAssertEqual(session.requests.count, opener + 1, "the call took the coach's session")
        XCTAssertEqual(session.requests.last?.category, .playback)
    }

    /// The change to red has its own notice with sound: the same hand-over (item 4 of the task).
    func testLockedChangeToRedTheCoachTakesTheOvertimeNoticesPlace() async throws {
        let time = Clock()
        let (rest, _, end) = await lockedRest(time, window: 40)
        defer { rest.finish() }
        var reports: [(RestSession.LockedMoment, String)] = []
        rest.lockedReport = { reports.append(($0, $1)) }
        notices.moment = end
        at(time, rest, end.addingTimeInterval(-2.4))
        try await waitFor("the move") { self.notices.log.count == 1 }
        for offset in [-1.4, 0.02] { at(time, rest, end.addingTimeInterval(offset)) }
        try await waitFor("the rest end") { self.notices.log.contains("settle timer quiet") }
        let red = end.addingTimeInterval(40 + WorkoutClockPhase.redAfter)
        notices.moment = red
        at(time, rest, red.addingTimeInterval(-2.4))
        try await waitFor("the move") { self.notices.log.count == 3 }
        for offset in [-1.4, 0.02] { at(time, rest, red.addingTimeInterval(offset)) }
        try await waitFor("the change to red") { self.notices.log.contains { $0.hasPrefix("settle overtime") } }
        XCTAssertEqual(notices.log, ["postpone timer +4", "settle timer quiet", "postpone overtime +4", "settle overtime quiet"])
        XCTAssertEqual(reports.map(\.0), [.restEnd, .red])
    }

    func testLockedRestEndTheCoachNotHeardTheNoticeRingsAtOnce() async throws {
        let time = Clock()
        let (rest, _, deadline) = await lockedRest(time)
        defer { rest.finish() }
        notices.moment = deadline
        session.failActivation = true
        at(time, rest, deadline.addingTimeInterval(-2.4))
        try await waitFor("the move") { self.notices.log.count == 1 }
        at(time, rest, deadline.addingTimeInterval(-1.4))
        at(time, rest, deadline.addingTimeInterval(0.02))
        try await waitFor("the ring") { self.notices.log.last == "settle timer ringNow" }
        XCTAssertFalse(notices.log.contains("settle timer quiet"))
    }

    func testVoiceNotAllowedNothingIsMovedAndTheCoachStaysWordsOnly() async throws {
        let time = Clock()
        let (rest, _, deadline) = await lockedRest(time)
        let opener = session.requests.count
        var reports: [String] = []
        rest.lockedReport = { _, line in reports.append(line) }
        defer { rest.finish() }
        gate.blocked = true
        at(time, rest, deadline.addingTimeInterval(-2.4))
        at(time, rest, deadline.addingTimeInterval(-1.4))
        at(time, rest, deadline.addingTimeInterval(0.02))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(notices.log, [], "the notice keeps its sound")
        XCTAssertEqual(session.requests.count, opener, "nothing sounds over the notice")
        XCTAssertEqual(reports, ["notification rang: voice not allowed (a call or another audio interruption)"])
    }

    func testOnScreenRestEndIsAsBefore() async throws {
        let time = Clock()
        let (rest, _, deadline) = await lockedRest(time)
        defer { rest.finish() }
        for offset in [-2.4, -1.4, 0.02] { at(time, rest, deadline.addingTimeInterval(offset), onScreen: true) }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(notices.log, [], "on screen the notice is left as today")
    }

    func testTheLoopStoppingPutsAMovedNoticeBackOnItsMoment() async throws {
        let time = Clock()
        let (rest, _, deadline) = await lockedRest(time)
        defer { rest.finish() }
        notices.moment = deadline
        at(time, rest, deadline.addingTimeInterval(-2.4))
        try await waitFor("the move") { self.notices.log.count == 1 }
        rest.lockedLoopStopped()
        try await waitFor("the restore") { self.notices.log.last == "settle timer restore" }
        // No tick comes at the moment: nothing else is done (the original rings by itself).
        XCTAssertEqual(notices.log, ["postpone timer +4", "settle timer restore"])
    }

    func testLoopFollowsTheSessionAndDrivesTheRestWithTheScreenLocked() async throws {
        let time = Clock()
        let (rest, coach, deadline) = await lockedRest(time)
        defer { rest.finish() }
        notices.moment = deadline
        var active = false, held = true
        let loop = WorkoutLoop(appActive: { active }, holdsSession: { held }, clock: { time.now }, observeSystem: false)
        let db = try BarkbellStore.makeContainer(inMemory: true)
        let cards = try CardStore(container: db, seed: 3)
        let training = try TrainingStore(container: db, cards: cards)
        loop.attach(training: training, rest: rest, coach: coach)
        XCTAssertEqual(loop.mode, .locked)
        time.now = deadline.addingTimeInterval(-3.2)
        loop.turn()
        time.now = deadline.addingTimeInterval(-2.2)
        loop.turn()
        XCTAssertNotNil(loop.lastLockedTick)
        try await waitFor("the move") { self.notices.log == ["postpone timer +4"] }
        held = false
        loop.reconcile()
        XCTAssertEqual(loop.mode, .stopped, "the session ended: the loop stops")
        try await waitFor("the restore") { self.notices.log.last == "settle timer restore" }
        active = true
        loop.reconcile()
        XCTAssertEqual(loop.mode, .screen)
    }
}

/// Records the hand-over's notice operations; touches no notification centre.
@MainActor final class FakeNotices: LockedNotices {
    var log: [String] = []
    /// What `postpone` finds: the original's moment, or nil (none scheduled).
    var moment: Date?
    func postpone(_ kind: RestNotifications.Kind, by seconds: TimeInterval) async -> Date? {
        log.append("postpone \(kind == .timer ? "timer" : "overtime") +\(Int(seconds))")
        return moment
    }
    func settle(_ kind: RestNotifications.Kind, _ how: RestNotifications.Settle, at moment: Date?) async {
        log.append("settle \(kind == .timer ? "timer" : "overtime") \(how.rawValue)")
    }
}
