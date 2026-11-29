// SPDX-License-Identifier: AGPL-3.0-only
import CoachDirector
import UIKit
import XCTest
@testable import BARKBELL

/// TASK-032: the coach heard with the phone locked. The phone holds its own workout session exactly while a workout is
/// live and the coach may speak aloud, on iOS 26+, with Health access, and never while the watch runs the workout; the
/// session saves nothing to Health; without it the coach's clips stay on screen as before. A fake runtime stands in for
/// HealthKit and a fake audio session for the speaker: nothing here starts a real session or makes a sound.
@MainActor final class LockedVoiceTests: XCTestCase {
    private var inputs = LockedVoice.Inputs()
    private var runtime: FakeLockedRuntime!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        inputs = LockedVoice.Inputs()
        runtime = FakeLockedRuntime()
        now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private func voice() -> LockedVoice {
        let voice = LockedVoice(runtime: runtime, clock: { [unowned self] in self.now }, observeSystem: false)
        voice.follow(inputs: { [unowned self] in self.inputs })
        return voice
    }

    // MARK: the rule

    func testRuleOrder() {
        var i = LockedVoice.Inputs()
        XCTAssertEqual(LockedVoice.decide(i), .noWorkout, "no workout, no session")
        i.workout = UUID()
        XCTAssertEqual(LockedVoice.decide(i), .running)
        var off = i; off.voiceOn = false
        XCTAssertEqual(LockedVoice.decide(off), .voiceOff)
        var old = i; old.systemSupports = false
        XCTAssertEqual(LockedVoice.decide(old), .olderSystem, "iOS 17 to 25: on screen only")
        var noHealth = i; noHealth.healthAvailable = false
        XCTAssertEqual(LockedVoice.decide(noHealth), .noHealth)
        var wrist = i; wrist.wristRuns = true; wrist.allowed = false
        XCTAssertEqual(LockedVoice.decide(wrist), .wrist, "the watch's session carries the workout")
        var refused = i; refused.refusedFor = i.workout
        XCTAssertEqual(LockedVoice.decide(refused), .refused)
        var other = i; other.refusedFor = UUID()
        XCTAssertEqual(LockedVoice.decide(other), .running, "a refusal belongs to its own workout")
        var denied = i; denied.allowed = false
        XCTAssertEqual(LockedVoice.decide(denied), .notAllowed)
        var waiting = i; waiting.retryBlocked = true
        XCTAssertEqual(LockedVoice.decide(waiting), .waiting)
    }

    // MARK: when it starts and stops

    func testSessionLastsFromStartToTheEndOfTheWorkout() {
        let voice = voice()
        XCTAssertEqual(runtime.starts, 0, "no workout: nothing starts")
        XCTAssertFalse(voice.holdsSession)
        inputs.workout = UUID()
        voice.reconcile()
        XCTAssertEqual(runtime.starts, 1)
        XCTAssertTrue(voice.holdsSession)
        XCTAssertEqual(voice.reason, .running)
        // Every later decision with the same answer changes nothing (saves, coming back to the app).
        for _ in 0..<5 { voice.reconcile() }
        XCTAssertEqual(runtime.starts, 1)
        XCTAssertEqual(runtime.stops, 0)
        // The workout ends, however it ends: the session goes.
        inputs.workout = nil
        voice.reconcile()
        XCTAssertEqual(runtime.stops, 1)
        XCTAssertFalse(voice.holdsSession)
        XCTAssertEqual(voice.reason, .noWorkout)
    }

    func testFollowsTheCoachVoice() {
        inputs.workout = UUID()
        let voice = voice()
        XCTAssertEqual(runtime.starts, 1)
        // Voice off (Settings, volume 0, or muted for this workout): nothing to say aloud, no session.
        inputs.voiceOn = false
        voice.reconcile()
        XCTAssertEqual(runtime.stops, 1)
        XCTAssertEqual(voice.reason, .voiceOff)
        inputs.voiceOn = true
        voice.reconcile()
        XCTAssertEqual(runtime.starts, 2)
        XCTAssertTrue(voice.holdsSession)
    }

    func testNeverASecondSessionWhileTheWristRunsTheWorkout() {
        inputs.workout = UUID()
        inputs.wristRuns = true
        let voice = voice()
        XCTAssertEqual(runtime.starts, 0, "the watch runs the workout: the phone starts none")
        XCTAssertEqual(voice.reason, .wrist)
        // The wrist joins a workout the phone started: the phone's own session ends.
        inputs.workout = UUID()
        inputs.wristRuns = false
        voice.reconcile()
        XCTAssertEqual(runtime.starts, 1)
        inputs.wristRuns = true
        voice.reconcile()
        XCTAssertEqual(runtime.stops, 1)
        XCTAssertFalse(voice.holdsSession)
    }

    func testFallbackWithoutTheMechanism() {
        inputs.workout = UUID()
        inputs.systemSupports = false
        var voice = self.voice()
        XCTAssertEqual(runtime.starts, 0)
        XCTAssertEqual(voice.reason, .olderSystem)
        inputs.systemSupports = true
        inputs.allowed = false
        voice = self.voice()
        XCTAssertEqual(runtime.starts, 0, "never asks for Health access by itself")
        XCTAssertEqual(voice.reason, .notAllowed)
    }

    func testTheSystemEndingItIsNotFoughtForThisWorkout() {
        let first = UUID()
        inputs.workout = first
        let voice = voice()
        XCTAssertEqual(runtime.starts, 1)
        runtime.systemEnds()
        XCTAssertFalse(voice.holdsSession)
        XCTAssertEqual(voice.reason, .refused)
        voice.reconcile()
        XCTAssertEqual(runtime.starts, 1, "not started again for this workout")
        inputs.workout = UUID()
        voice.reconcile()
        XCTAssertEqual(runtime.starts, 2, "the next workout tries again")
        // Refused before it ever ran (a start the system turned down): tried again a minute later, not given up.
        runtime.systemEnds(afterRunning: false)
        XCTAssertEqual(voice.reason, .waiting)
        now += 61
        voice.reconcile()
        XCTAssertEqual(runtime.starts, 3)
    }

    func testAFailedStartWaitsAMinute() {
        inputs.workout = UUID()
        runtime.failStart = true
        let voice = voice()
        XCTAssertEqual(runtime.attempts, 1)
        XCTAssertEqual(voice.reason, .waiting)
        now += 30
        voice.reconcile()
        XCTAssertEqual(runtime.attempts, 1, "no retry inside the minute")
        now += 31
        runtime.failStart = false
        voice.reconcile()
        XCTAssertEqual(runtime.attempts, 2)
        XCTAssertTrue(voice.holdsSession)
    }

    func testASessionThatOutlivedTheAppIsTakenBackOrEnded() async {
        runtime.recoverResult = true
        inputs.workout = nil
        let voice = LockedVoice(runtime: runtime, clock: { [unowned self] in self.now }, observeSystem: false)
        voice.follow(inputs: { [unowned self] in self.inputs })
        await voice.recoverThenReconcile()
        XCTAssertEqual(runtime.stops, 1, "no workout live: the recovered session is ended")
        XCTAssertFalse(voice.holdsSession)
        runtime.recoverResult = true
        inputs.workout = UUID()
        await voice.recoverThenReconcile()
        XCTAssertEqual(runtime.starts, 0, "a live workout keeps the recovered session: never a second one")
        XCTAssertTrue(voice.holdsSession)
    }

    // MARK: Health: still exactly one workout per session

    /// The session only keeps the app running: its builder never collects and is discarded, nothing is saved, so
    /// `HealthWriter` (untouched) stays the one writer of a session's one Health workout.
    func testTheSessionSavesNothingToHealth() throws {
        let file = Self.ios.appendingPathComponent("App/Services/Coaching/LockedVoice.swift")
        let code = try String(contentsOf: file, encoding: .utf8)
            .split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("///") }.joined(separator: "\n")
        for forbidden in ["finishWorkout", "beginCollection", "dataSource", "HKLiveWorkoutDataSource", "HKWorkoutBuilder(",
                          ".save(", "addSamples", "add(", "addWorkoutEvents", "addMetadata", "requestAuthorization"] {
            XCTAssertFalse(code.contains(forbidden), "LockedVoice must not call \(forbidden)")
        }
        XCTAssertTrue(code.contains("discardWorkout()"), "the builder is discarded when the session ends")
        // The app's own owner never runs in a unit-test host, UI tests or fixtures.
        XCTAssertTrue(LockedVoice.inert)
        XCTAssertFalse(LockedVoice.shared.holdsSession)
    }

    // MARK: the coach's clips in the background

    func testClipsInTheBackgroundOnlyWithTheSession() async throws {
        let library = VoiceLibrary(starterRoot: try XCTUnwrap(VoiceLibrary.shared.starterRoot),
                                   packsRoot: FileManager.default.temporaryDirectory.appendingPathComponent("lv-" + UUID().uuidString))
        let stem = try XCTUnwrap((LocalCoachState.pack?.lines ?? []).lazy
            .compactMap { $0.clipStem(language: .en, address: .neutral) }.first { library.url(forStem: $0) != nil })
        let session = FakeSession()
        var background = true, held = false
        let audio = CoachAudio(muted: true, session: session, gate: FakeGate(), library: library, lowerOthers: { true },
                               inBackground: { background }, lockedVoice: { held })
        // In the background without the session (iOS 17 to 25, no workout, no Health access): words only.
        audio.play(stem: stem, volume: 1, duck: true)
        await audio.waitForTransition()
        XCTAssertEqual(session.requests.count, 0, "the audio session is never touched")
        XCTAssertTrue(audio.lastOutcome.contains("background"))
        // With the session held: the clip plays, mixing and lowering the user's audio only while it plays.
        held = true
        audio.play(stem: stem, volume: 1, duck: true)
        await audio.waitForTransition()
        XCTAssertEqual(session.requests.count, 1)
        XCTAssertFalse(try XCTUnwrap(session.requests.last).interruptsOthers)
        XCTAssertNotNil(audio.player)
        // Locking the phone mid-clip does not cut it while the session is held…
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        await audio.waitForTransition()
        XCTAssertNotNil(audio.player)
        XCTAssertEqual(session.releases, 0)
        // …and the session is still given back when the clip ends.
        audio.audioPlayerDidFinishPlaying(try XCTUnwrap(audio.player), successfully: true)
        try await waitFor { session.releases == 1 }
        // Without the session, going to the background stops the clip as before.
        held = false
        background = false
        audio.play(stem: stem, volume: 1, duck: true)
        await audio.waitForTransition()
        XCTAssertNotNil(audio.player)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        try await waitFor { session.releases == 2 }
        XCTAssertNil(audio.player)
    }

    private func waitFor(_ condition: @escaping () -> Bool) async throws {
        let end = Date().addingTimeInterval(5)
        while !condition() {
            if Date() > end { XCTFail("timed out"); return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    static let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
}

/// HealthKit's workout session as the tests drive it.
@MainActor final class FakeLockedRuntime: LockedVoiceRuntime {
    var systemSupports = true, healthAvailable = true, allowed = true
    private(set) var running = false
    var ended: ((String, Bool) -> Void)?
    var failStart = false, recoverResult = false
    private(set) var attempts = 0, starts = 0, stops = 0

    func start(at date: Date) throws {
        attempts += 1
        if failStart { throw CocoaError(.featureUnsupported) }
        starts += 1
        running = true
    }
    func stop() { stops += 1; running = false }
    func recover() async -> Bool {
        defer { recoverResult = false }
        if recoverResult { running = true }
        return recoverResult
    }
    /// Another workout app took over: the system ends the session.
    func systemEnds(afterRunning: Bool = true) { running = false; ended?("another workout session started", afterRunning) }
}
