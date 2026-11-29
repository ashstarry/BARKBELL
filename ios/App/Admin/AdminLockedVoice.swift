// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import AVFAudio
import CoachDirector
import DesignSystem
import HealthKit
import Observation
import SwiftData
import SwiftUI
import UIKit

/// TASK-032: "Speak with the screen locked". Holds the phone's workout session the way a workout does (`LockedVoice`;
/// a live workout is used as it is, otherwise the test stands in for one: no workout is recorded, nothing reaches
/// Health), then plays one installed `cry` clip of the chosen coach every 60 seconds for five minutes, through the
/// coach's own player (`CoachAudio`: same session rules, same call gate, lowers other audio only while it plays).
///
/// Every clip is logged with its planned and actual time and what the phone was doing (app state, locked or not, the
/// session, the audio route, other audio, a call, the player's outcome); so are the moments the app went to the
/// background or came back. The log is kept in the app's defaults, so it can be read after unlocking even if the app
/// was ended in between. A clip whose moment passed by more than 10 seconds (the app was not running) is logged as
/// missed and not played late.
@MainActor @Observable final class AdminLockedVoiceTest {
    static let shared = AdminLockedVoiceTest()
    static let logKey = "admin.lockedVoice.log"
    static let clips = 5
    static let spacing: TimeInterval = 60
    /// A clip later than this was not played on time: logged as missed, never played late.
    static let tolerance: TimeInterval = 10

    private(set) var running = false
    private(set) var log: [String]

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let audio: CoachAudio
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(audio: CoachAudio? = nil) {
        self.audio = audio ?? CoachAudio()
        log = UserDefaults.standard.stringArray(forKey: Self.logKey) ?? []
    }

    /// Starts the five-minute test for `coachID` (the panel's coach picker). One line for the panel's top.
    func start(coachID: String) -> String {
        guard !running else { return "The locked-voice test is already running." }
        running = true
        log = []
        save()
        follow()
        task = Task { @MainActor [weak self] in
            await self?.run(coachID: coachID)
            self?.finish()
        }
        return "Locked-voice test: lock the phone now. A \(coachID.capitalized) line every 60 s for 5 min; "
            + "read the log afterwards (Coach › Locked-voice test log)."
    }

    func stop() -> String {
        guard running else { return "No locked-voice test is running." }
        task?.cancel()
        return "Locked-voice test stopped."
    }

    // MARK: -

    private func run(coachID: String) async {
        let device = UIDevice.current
        note("TEST start · \(device.systemName) \(device.systemVersion) · coach \(coachID)")
        guard let training = AdminCenter.shared.training,
              let profile = try? training.profile(ModelContext(training.container)) else {
            return note("STOP: the gym is not open or there is no profile yet")
        }
        let settings = LocalCoachState.settings(for: profile)
        note("voice in Settings: \(profile.voiceEnabled ? "on" : "OFF") · language \(settings.language.rawValue)"
             + " · Lower my audio: \(UserDefaults.standard.object(forKey: CoachAudio.lowerOthersKey) as? Bool ?? true ? "on" : "off")")
        await askHealthIfNeeded()
        // The workout session: the live workout's, or one held for the test.
        let claim = training.active == nil ? UUID() : nil
        if claim == nil { note("a workout is live: the test uses it") } else { note("no workout is live: the test holds the session itself") }
        LockedVoice.shared.claimForTest(claim)
        defer { if claim != nil { LockedVoice.shared.claimForTest(nil) } }
        try? await Task.sleep(for: .seconds(1))
        note("mechanism: " + (LockedVoice.shared.holdsSession ? "session held" : LockedVoice.shared.reason.rawValue))
        let stems = Self.cryStems(coach: coachID, language: settings.language, address: settings.address)
        guard !stems.isEmpty else {
            return note("STOP: no installed cry clip for \(coachID) in \(settings.language.rawValue)")
        }
        note("\(stems.count) cry clips installed; first clip at +60 s")
        let begin = ContinuousClock.now
        let wallBegin = Self.realNow()
        for index in 1...Self.clips {
            do { try await Task.sleep(until: begin + .seconds(Self.spacing * Double(index)), clock: .continuous) }
            catch { return note("STOP: cancelled") }
            let planned = wallBegin.addingTimeInterval(Self.spacing * Double(index))
            let actual = Self.realNow()
            let late = actual.timeIntervalSince(planned)
            var line = "#\(index) planned \(Self.time(planned)) actual \(Self.time(actual)) "
                + String(format: "(%+.1f s)", late) + " · " + facts()
            if late > Self.tolerance {
                line += " · MISSED (the app was not running at that moment)"
                note(line)
                continue
            }
            let stem = stems[(index - 1) % stems.count]
            audio.play(stem: stem, volume: 1, duck: true)
            try? await Task.sleep(for: .seconds(1.5))
            line += " · " + audio.lastOutcome
            note(line)
        }
        try? await Task.sleep(for: .seconds(8))
        note("TEST end · " + (LockedVoice.shared.holdsSession ? "session held" : LockedVoice.shared.reason.rawValue))
    }

    private func finish() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        audio.stop()
        if LockedVoice.shared.testClaim != nil { LockedVoice.shared.claimForTest(nil) }
        note("after the test: " + (LockedVoice.shared.holdsSession ? "session still held (a workout is live)"
                                    : LockedVoice.shared.reason.rawValue))
        running = false
        task = nil
    }

    /// Admin only: the workout session needs BARKBELL to be allowed to save workouts; ask once if never asked.
    private func askHealthIfNeeded() async {
        guard HKHealthStore.isHealthDataAvailable() else { return note("Health: not on this device") }
        let store = HKHealthStore(), type = HKWorkoutType.workoutType()
        if store.authorizationStatus(for: type) == .notDetermined {
            note("Health: asking to save workouts (admin test only)")
            try? await store.requestAuthorization(toShare: [type], read: [])
        }
        let status = store.authorizationStatus(for: type)
        note("Health, save workouts: " + (status == .sharingAuthorized ? "allowed" : status == .sharingDenied ? "DENIED" : "not asked"))
    }

    /// The moments the app went to the background or came back, and the lock, while the test runs.
    private func follow() {
        let centre = NotificationCenter.default
        let names: [(Notification.Name, String)] = [
            (UIApplication.didEnterBackgroundNotification, "app went to the background"),
            (UIApplication.willEnterForegroundNotification, "app came back to the foreground"),
            (UIApplication.protectedDataWillBecomeUnavailableNotification, "phone locked"),
            (UIApplication.protectedDataDidBecomeAvailableNotification, "phone unlocked"),
            (AVAudioSession.interruptionNotification, "audio interruption"),
        ]
        for (name, text) in names {
            observers.append(centre.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.note("· " + text) }
            })
        }
    }

    /// What the phone is doing right now, one short phrase each.
    private func facts() -> String {
        let app = UIApplication.shared
        let state = switch app.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
        let left = app.backgroundTimeRemaining
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: "+")
        return [
            "app \(state)" + (app.applicationState == .background ? (left > 1e6 ? " (no time limit)" : String(format: " (%.0f s left)", left)) : ""),
            app.isProtectedDataAvailable ? "unlocked" : "locked",
            LockedVoice.shared.holdsSession ? "session held" : "NO session",
            "route " + (route.isEmpty ? "none" : route),
            session.isOtherAudioPlaying ? "other audio playing" : "no other audio",
            audio.gate.blocked ? "CALL or interruption" : "no call",
        ].joined(separator: " · ")
    }

    private func note(_ line: String) {
        let stamped = Self.time(Self.realNow()) + " " + line
        log.append(stamped)
        if log.count > 80 { log.removeFirst(log.count - 80) }
        save()
        AdminLog.note("locked voice: " + line)
    }

    private func save() { UserDefaults.standard.set(log, forKey: Self.logKey) }

    /// The installed clips of the coach's `cry` lines in this language and address (any tier), in pack order.
    static func cryStems(coach: String, language: Language, address: Address) -> [String] {
        var seen = Set<String>()
        return (LocalCoachState.pack?.lines ?? []).filter { $0.coach.rawValue == coach && $0.scenario == .cry && $0.audioSeconds != nil }
            .compactMap { $0.clipStem(language: language, address: address) }
            .filter { CoachAudio.file($0) != nil && seen.insert($0).inserted }
    }

    /// Wall-clock time (the test measures real seconds, whatever the admin clock says).
    static func realNow() -> Date { AppClock.real(AppClock.now()) }

    static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle().hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
            .secondFraction(.fractional(1)))
    }
}

/// The Coach section's rows for TASK-032: the mechanism's state now, the test's key and its log.
struct AdminLockedVoiceRows: View {
    let coachID: String
    let search: String
    @State private var test = AdminLockedVoiceTest.shared
    @State private var voice = LockedVoice.shared
    @State private var loop = WorkoutLoop.shared

    var body: some View {
        if search.isEmpty || ["speak with the screen locked", "locked voice", "lock", "voice"].contains(where: {
            $0.localizedCaseInsensitiveContains(search) || search.localizedCaseInsensitiveContains($0) }) {
            LabeledContent("Locked voice now") {
                Text(verbatim: voice.holdsSession ? "session held" : voice.reason.rawValue)
                    .font(.footnote).multilineTextAlignment(.trailing)
                    .foregroundStyle(voice.holdsSession ? BBColor.lime : .secondary)
            }
            .accessibilityIdentifier("admin.coach.locked.state")
            // TASK-034: the workout's loop with the screen locked, and what the last locked moments did.
            fact("Locked loop", loop.mode.rawValue + " · last tick " + (loop.lastTick.map(Self.time) ?? "never")
                 + " · last locked tick " + (loop.lastLockedTick.map(Self.time) ?? "never"),
                 lit: loop.mode == .locked, id: "admin.coach.locked.loop")
            fact("Last locked rest end", loop.lastRestEnd, lit: loop.lastRestEnd.contains("coach called it"),
                 id: "admin.coach.locked.restEnd")
            fact("Last locked change to red", loop.lastRed, lit: loop.lastRed.contains("coach called it"),
                 id: "admin.coach.locked.red")
            Button {
                AdminCenter.shared.say(test.running ? test.stop() : test.start(coachID: coachID))
            } label: {
                Text(verbatim: test.running ? "Stop the locked-voice test"
                     : "Speak with the screen locked (\(coachID.capitalized), 5 min)").foregroundStyle(BBColor.text)
            }
            .accessibilityIdentifier("admin.coach.locked.run")
            NavigationLink("Locked-voice test log") {
                AdminFactList(title: "Locked-voice test log") {
                    (test.log.isEmpty ? ["No test run yet."] : test.log) + ["— the mechanism —"]
                        + (voice.events.isEmpty ? ["nothing yet since the app opened"] : voice.events)
                        + ["now: " + (voice.holdsSession ? "session held" : voice.reason.rawValue)]
                }
            }
            .accessibilityIdentifier("admin.coach.locked.log")
        }
    }

    private func fact(_ title: String, _ value: String, lit: Bool, id: String) -> some View {
        LabeledContent(title) {
            Text(verbatim: value).font(.footnote).multilineTextAlignment(.trailing)
                .foregroundStyle(lit ? BBColor.lime : .secondary)
        }
        .accessibilityIdentifier(id)
    }

    private static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .standard) }
}
#endif
