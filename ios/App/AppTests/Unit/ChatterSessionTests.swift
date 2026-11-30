// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import CoachDirector
import OpenGymCore
import SwiftData
import XCTest
@testable import BARKBELL

/// TASK-033: what reaches `CoachSession` of the rest chatter and the set talk, against the synced packs (the Mack
/// English pack installed as a device holds it) and fake audio; nothing is audible.
@MainActor final class ChatterSessionTests: XCTestCase {
    private var root: URL!
    private var library: VoiceLibrary!
    private var session: FakeSession!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("chatter-" + UUID().uuidString, isDirectory: true)
        library = VoiceLibrary(starterRoot: try XCTUnwrap(VoiceLibrary.shared.starterRoot),
                               packsRoot: root.appendingPathComponent("library", isDirectory: true))
        let id = VoicePackID(coach: "mack", language: "en")
        let pack = try XCTUnwrap(VoicePackIndex.bundled?.pack(id))
        let folder = try XCTUnwrap(LocalVoicePackSource.embeddedRoots().lazy
            .map { $0.appendingPathComponent(id.folder, isDirectory: true) }
            .first { FileManager.default.fileExists(atPath: $0.path) }, "the test host embeds the voice packs")
        try library.install(from: folder, pack: pack)
        session = FakeSession()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_796_252_400)
    }

    private func coach(_ time: Clock, tier: String = "drill", effects: (any VoiceFloor)? = nil) -> (CoachSession, CoachAudio) {
        // VOICE-003: the host's breathers run on the test's clock.
        let audio = CoachAudio(muted: true, session: session, gate: FakeGate(), library: library, lowerOthers: { true },
                               effects: effects, clock: { time.now })
        let voices = VoicePackManager(index: nil, library: library, source: LocalVoicePackSource(roots: []), enabled: false)
        let coach = CoachSession(clock: { time.now }, seed: 9, persist: false, automaticDismissal: false,
                                 audio: audio, voices: voices)
        let profile = UserProfile()
        profile.coachID = "mack"
        profile.tier = tier
        profile.languageCode = "en-US"
        profile.voiceEnabled = true
        coach.configure(profile)
        return (coach, audio)
    }

    private let squat = Exercise(key: "back_squat", group: .squat, en: "Back squat", es: "Sentadilla", cue: .squat)

    /// START, its opener's balloon gone, a minute on, and a set 5 s into its window.
    private func underWay(_ coach: CoachSession, _ time: Clock) -> SetUnderWay {
        coach.send(.workoutStarted(id: "w-\(UUID().uuidString)"))
        coach.endPresentation()
        time.now += 60
        return SetUnderWay(id: "row-1", exercise: squat, ordinal: 1, start: time.now.addingTimeInterval(-5), window: 60)
    }

    /// VOICE-003: the fake session never plays, so its clip never ends by itself: report it finished (through the
    /// real gate), let the host's breather pass on the test's clock.
    private func clipOver(_ audio: CoachAudio, _ time: Clock) async {
        await audio.waitForTransition()
        session.finishPlaying()
        for _ in 0..<20 where audio.busy { try? await Task.sleep(for: .milliseconds(10)) }
        time.now += ChatterRules.breather
    }

    /// Waits (up to `seconds`) until the coach shows `id`.
    private func shows(_ coach: CoachSession, _ id: String, within seconds: Double = 4.5) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while coach.current?.line.id != id, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(50)) }
        return coach.current?.line.id == id
    }

    // MARK: Content

    func testThePacksCarryEveryChatterLineWithItsVoiceAtEveryTier() throws {
        let pack = try XCTUnwrap(LocalCoachState.pack)
        for coach in Coach.allCases {
            for tier in Tier.allCases {
                var settings = CoachSettings()
                settings.coach = coach
                settings.tier = tier
                let d = CoachDirector(pack: pack, settings: settings, clock: Date.init, random: SeededCardGenerator(seed: 1))
                let cues = d.chatterLines(.cue), hype = d.chatterLines(.hype)
                XCTAssertEqual(cues.count, 40, "\(coach) \(tier): the cues are the same at every tier")
                XCTAssertEqual(Dictionary(grouping: cues) { $0.cueFamily }.mapValues(\.count),
                               Dictionary(uniqueKeysWithValues: CueFamily.allCases.map { ($0, 5) }))
                XCTAssertEqual(hype.filter { $0.tier == tier }.count, 16, "\(coach) \(tier)")
                XCTAssertGreaterThan(d.chatterLines(.ambient).count, 0)
                for line in cues + hype + d.chatterLines(.ambient) {
                    XCTAssertNotNil(line.audioSeconds, line.id)
                    XCTAssertEqual(line.audioStem, line.id)
                }
            }
        }
        // Every ambient line has its clip now (80 per coach).
        XCTAssertEqual(pack.lines.filter { $0.scenario == .ambient && $0.audioSeconds != nil }.count, 320)
    }

    func testEveryShippedExerciseHasItsCueFamilyAndCardioHasNone() throws {
        let catalogue = try ExerciseCatalogue()
        var families: [CueFamily: Int] = [:]
        for move in catalogue.exercises {
            let exercise = CoachSession.exercise(move)
            if move.movement.bodyPart.lowercased().hasPrefix("cardio") {
                XCTAssertNil(exercise.cue, move.english.name)
            } else {
                let family = try XCTUnwrap(exercise.cue, move.english.name)
                families[family, default: 0] += 1
            }
        }
        XCTAssertEqual(Set(families.keys), Set(CueFamily.allCases), "every family is used")
        func family(_ slug: String, bodyPart: String = "x", target: String = "x") -> CueFamily? {
            CoachSession.cueFamily(name: slug, bodyPart: bodyPart, target: target)
        }
        let expected: [String: CueFamily] = [
            "barbell_bench_press": .press, "push_up": .press, "chest_dip": .press, "barbell_full_squat": .squat,
            "sled_45_degree_leg_press": .squat, "dumbbell_lunge": .squat, "barbell_romanian_deadlift": .hinge,
            "barbell_hip_thrust": .hinge, "glute_bridge_two_legs_on_floor": .hinge, "barbell_standing_military_press": .overhead,
            "pike_push_up": .overhead, "cable_lat_pulldown_full_range_of_motion": .pulldown, "chin_up": .pulldown,
            "cable_seated_row": .row, "cable_standing_face_pull_with_rope": .row, "lever_seated_reverse_fly": .row,
            "front_plank": .core, "weighted_overhead_crunch_on_stability_ball": .core, "barbell_curl": .isolation,
            "cable_overhead_triceps_extension_rope_attachment": .isolation, "sled_45_degree_calf_press": .isolation,
            "lever_seated_fly": .isolation, "dumbbell_lateral_raise": .isolation,
        ]
        for (slug, want) in expected { XCTAssertEqual(family(slug), want, slug) }
        XCTAssertNil(family("run_on_treadmill", bodyPart: "cardio/conditioning"))
        XCTAssertEqual(family("mystery_hold", target: "abs"), .core)
    }

    // MARK: The pulse from the live workout

    func testThePulseFollowsTheLiveWorkout() throws {
        let db = try BarkbellStore.makeContainer(inMemory: true)
        var date = Date(timeIntervalSince1970: 1_795_622_400)
        let cards = try CardStore(container: db, seed: 34, now: { date })
        let store = try TrainingStore(container: db, cards: cards, now: { date })
        var setup = try store.existingSetup()
        setup.pactSigned = true
        setup.bodyweightKg = 80
        setup.sex = "female"
        setup.trainingDays = Array(1...7)
        setup.cardioPreference = "none"
        store.chooseVenue("home", in: &setup)
        setup.equipment = []
        setup.machineKinds = []
        try store.completeSetup(setup)
        _ = try store.startQuick(minutes: 40)
        let catalogue = { (id: String) in store.catalogue[id] }
        func pulse() -> SetUnderWay? { SetTalkPulse.make(store.active!, catalogue: catalogue, now: date) }

        // The first set: its window starts at START.
        let first = try XCTUnwrap(pulse())
        let s = try XCTUnwrap(store.active)
        let next = try XCTUnwrap(s.nextSet)
        XCTAssertEqual(first.start, s.firstSetFrom)
        XCTAssertEqual(first.id, next.rowID.uuidString)
        XCTAssertEqual(first.window, TimeInterval(next.seconds))
        XCTAssertEqual(first.ordinal, 1)
        let entry = try XCTUnwrap(s.entries.first { $0.id == next.entryID })
        XCTAssertEqual(first.exercise.cue, CoachSession.exercise(try XCTUnwrap(store.catalogue[entry.exerciseID])).cue)

        // Logged: resting, no pulse; after the rest the window starts at its end.
        date += 50
        let row = try XCTUnwrap(entry.rows.first { $0.id == next.rowID })
        guard case .saved = try store.logSet(row.id, kg: row.kg, reps: row.reps) else { return XCTFail("not saved") }
        let deadline = try XCTUnwrap(store.active?.restDeadline)
        XCTAssertNil(pulse(), "resting")
        date = deadline.addingTimeInterval(3)
        let second = try XCTUnwrap(pulse())
        XCTAssertEqual(second.start, deadline)
        // Its place among its exercise's rows (warm-ups come first in the list).
        let now = try XCTUnwrap(store.active?.nextSet)
        let rows = try XCTUnwrap(store.active?.entries.first { $0.id == now.entryID }).rows
        XCTAssertEqual(second.ordinal, try XCTUnwrap(rows.firstIndex { $0.id == now.rowID }) + 1)

        // Paused: none.
        try store.pauseWorkout()
        XCTAssertNil(pulse())
        try store.resumeWorkout()
        XCTAssertNotNil(pulse())

        // The next set begun with the key during a rest: no known start (the coach counts from the tap).
        let open = try XCTUnwrap(store.active?.nextSet)
        let openRow = try XCTUnwrap(store.active?.entries.flatMap(\.rows).first { $0.id == open.rowID })
        guard case .saved = try store.logSet(openRow.id, kg: openRow.kg, reps: openRow.reps) else { return XCTFail("not saved") }
        date += 10
        try store.endRest()
        let tapped = try XCTUnwrap(pulse())
        XCTAssertNil(tapped.start)
    }

    // MARK: What reaches the session

    func testSetTalkReachesTheSessionAsASpokenSmallBalloon() async throws {
        let time = Clock()
        let (coach, audio) = coach(time)
        let set = underWay(coach, time)
        await audio.waitForTransition()
        await clipOver(audio, time)
        await audio.waitForTransition()
        let before = session.requests.count
        let line = try XCTUnwrap(coach.pulse(set), "a cue 5 s into the first set")
        XCTAssertEqual(line.line.scenario, .cue)
        XCTAssertEqual(line.line.cueFamily, .squat)
        XCTAssertEqual(line.form, .banterBox)
        XCTAssertNotNil(line.audioStem)
        let shown = await shows(coach, line.line.id)
        XCTAssertTrue(shown)
        await audio.waitForTransition()
        XCTAssertEqual(session.requests.count, before + 1, "the set talk's clip took the audio session")
        // A pulse that brings nothing leaves the balloon and the voice alone.
        time.now += 1
        XCTAssertNil(coach.pulse(set))
        XCTAssertEqual(coach.current?.line.id, line.line.id)
        XCTAssertNotNil(audio.player)
        XCTAssertEqual(coach.directorState?.setTalkCount, 1)
    }

    /// VOICE-003: logging the set never cuts the set talk (a started line always finishes); the clink and its haptic
    /// play over it (instant tap feedback, `SoundEffect.overCoach`), and the set talk is short.
    func testLoggingTheSetNeverCutsTheSetTalk() async throws {
        let playback = FakePlayback()
        let felt = Felt()
        let effects = SoundEffects(silent: false, playback: playback, gate: FakeGate(), enabled: { true }, foreground: { true },
                                   files: { _ in URL(fileURLWithPath: "/dev/null") }, haptics: { _ in felt.count += 1 })
        let time = Clock()
        let (coach, audio) = coach(time, effects: effects)
        let set = underWay(coach, time)
        await audio.waitForTransition()
        await clipOver(audio, time)
        let line = try XCTUnwrap(coach.pulse(set))
        let shown = await shows(coach, line.line.id)
        XCTAssertTrue(shown)
        await audio.waitForTransition()
        XCTAssertLessThanOrEqual(line.line.audioSeconds ?? 0, ChatterRules.setTalkMax)
        let before = felt.count
        XCTAssertEqual(effects.cue(.setLogged), .played, "the clink plays over the set talk (VOICE-003)")
        XCTAssertEqual(felt.count, before + 1, "with its haptic")
        coach.send(.setLogged(LoggedSet(exercise: squat, kg: 60, reps: 5)))
        XCTAssertTrue(audio.busy, "the set talk goes on")
        XCTAssertEqual(coach.current?.line.id, line.line.id, "and stays on screen while it plays")
    }

    func testRestChatterIsSpokenInItsSlot() async throws {
        let time = Clock()
        let (coach, _) = coach(time)
        coach.send(.workoutStarted(id: "rest-chatter"))
        coach.endPresentation()
        time.now += 120
        coach.send(.restStarted(id: "r1", duration: 120, heavy: false))
        time.now += 16
        let line = try XCTUnwrap(coach.send(.restPulse))
        XCTAssertEqual(line.line.scenario, .ambient)
        XCTAssertEqual(line.form, .banterBox)
        XCTAssertNotNil(line.audioStem, "rest chatter is voiced")
        XCTAssertEqual(coach.directorState?.restChatterCount, 1)
    }

    func testTheSpeakerKeyAndTheSwitchSilenceBothKinds() throws {
        let time = Clock()
        let (coach, _) = coach(time)
        let set = underWay(coach, time)
        coach.muteVoiceForThisWorkout()
        XCTAssertNil(coach.pulse(set), "set talk is spoken or not said at all")
        coach.send(.restStarted(id: "r1", duration: 120, heavy: false))
        time.now += 16
        let words = try XCTUnwrap(coach.send(.restPulse))
        XCTAssertNil(words.audioStem, "rest chatter shows its words only")
    }

    /// TASK-035: a key moment that comes while the coach's clip still plays is shown, and played, once that clip is
    /// over: the line before it stays on screen meanwhile, and nothing is cut.
    func testAKeyMomentWaitsForTheClipBeforeIt() async throws {
        let time = Clock()
        let (coach, audio) = coach(time)
        let opener = try XCTUnwrap(coach.send(.workoutStarted(id: "w-key")))
        XCTAssertNotNil(opener.audioStem)
        XCTAssertTrue(audio.busy)
        time.now += 1
        var set = LoggedSet(exercise: squat, kg: 60, reps: 5)
        set.personalRecord = true
        let record = try XCTUnwrap(coach.send(.setLogged(set)))
        XCTAssertGreaterThan(record.delay, 0)
        XCTAssertEqual(coach.current?.line.id, opener.line.id, "the opener stays while its clip plays")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(coach.current?.line.id, opener.line.id)
        // The opener's clip is over: the record comes (a second later on the test's clock).
        session.finishPlaying()
        for _ in 0..<20 where audio.busy { try await Task.sleep(for: .milliseconds(10)) }
        time.now += ChatterRules.urgentBreather
        let shown = await shows(coach, record.line.id)
        XCTAssertTrue(shown, "a second after the opener's clip (the urgent breather)")
        XCTAssertEqual(audio.busy, record.audioStem != nil)
    }

    /// TASK-035: the rest's pulse (once a second from 15 s in) brings the line when its turn and spacing allow, and
    /// leaves the screen and the voice alone otherwise.
    func testTheRestPulseWaitsForItsSpacing() async throws {
        let time = Clock()
        let (coach, audio) = coach(time)
        coach.send(.workoutStarted(id: "rest-pulse"))
        time.now += 3
        coach.send(.restStarted(id: "r1", duration: 120, heavy: false))
        time.now += 15
        let opener = coach.current?.line.id
        XCTAssertNil(coach.restPulse(), "18 s after the opener: Normal's long gap is 35 s")
        XCTAssertEqual(coach.current?.line.id, opener, "a pulse that brings nothing leaves the screen alone")
        coach.endPresentation()
        await clipOver(audio, time)
        time.now += 17
        let line = try XCTUnwrap(coach.restPulse())
        XCTAssertEqual(line.line.scenario, .ambient)
        XCTAssertNotNil(line.audioStem)
        let shown = await shows(coach, line.line.id)
        XCTAssertTrue(shown)
    }

    func testCoachTalkSetting() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "chatter." + UUID().uuidString))
        XCTAssertEqual(CoachTalk.read(defaults), .normal, "default Normal")
        defaults.set("hidden", forKey: SoundPanel.balloonsKey)
        XCTAssertEqual(CoachTalk.read(defaults), .quiet, "the old \"None\" carries over as Quiet")
        defaults.set("important", forKey: SoundPanel.balloonsKey)
        XCTAssertEqual(CoachTalk.read(defaults), .quiet)
        defaults.set("all", forKey: SoundPanel.balloonsKey)
        XCTAssertEqual(CoachTalk.read(defaults), .normal)
        defaults.set("chatty", forKey: CoachTalk.key)
        XCTAssertEqual(CoachTalk.read(defaults), .chatty)

        let standard = UserDefaults.standard
        let saved = standard.object(forKey: CoachTalk.key)
        defer { standard.set(saved, forKey: CoachTalk.key) }
        standard.set("quiet", forKey: CoachTalk.key)
        let settings = LocalCoachState.settings(for: UserProfile())
        XCTAssertEqual(settings.talk, .quiet)
        XCTAssertEqual(settings.visibility, .all)
        // Quiet: no set talk reaches the session, no rest chatter either.
        let time = Clock()
        let (coach, _) = coach(time)
        let set = underWay(coach, time)
        XCTAssertNil(coach.pulse(set))
        coach.send(.restStarted(id: "r1", duration: 120, heavy: false))
        time.now += 16
        XCTAssertNil(coach.send(.restPulse))
    }
}

/// The haptics a test's sound engine fired.
@MainActor private final class Felt { var count = 0 }
