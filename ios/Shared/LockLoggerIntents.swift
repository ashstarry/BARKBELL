// SPDX-License-Identifier: AGPL-3.0-only
import AppIntents
import Foundation
#if BARKBELL_APP
import UIKit
#endif

/// What a key on the workout Live Activity asks for. The app performs it through the same `TrainingStore` entry
/// points as the in-app logger (`LiveWorkout.perform`); the widget extension only draws the keys.
enum LockAction: Hashable, Sendable {
    case log(row: UUID)
    case missed(row: UUID)
    case reps(row: UUID, by: Int)
    case weight(row: UUID, by: Int)
    case restAdjust(seconds: Int)
    case go
    case undo(row: UUID)
    case finish
    case cardioStart
    case cardioPause
    case cardioDone
    /// TASK-027: RESUME on a paused workout.
    case resume
    /// b34: the quiet "DROP 80?" key after an exercise's last set: one drop hung on that set, next with no rest.
    case addDrop(row: UUID)
    /// b34: LOG on the drop card: the open drop of that set, as shown.
    case logDrop(row: UUID)
}

/// Runs a lock-screen action. In the app it reaches `LiveWorkout`; the extension never runs these intents (a
/// `LiveActivityIntent` is performed in the app's process, launched in the background when it is not running).
///
/// Device report 2026-11-28 (on the phone the keys did not act in place; once a tap opened the app). Two things the
/// simulator's lock screen never tests are now stated on every key instead of left to the system's defaults:
/// - `authenticationPolicy`: `.alwaysAllowed`, said explicitly (the metadata records whether it was). The keys act
///   on the locked phone like media controls; the simulator's lock screen has no passcode, so it never asks.
/// - `allowedExecutionTargets` (iOS 27) was set to `.main` for one device build (2026-11-28) and taken out again:
///   with it the whole Live Activity stopped appearing on the owner's phone (iOS 27.0.1), while the simulator
///   (27.2) showed it. Do not set it again without a device test.
/// Each run leaves a line in `LockKeyTrace` either way, so the admin panel shows which process got the key.
@MainActor
enum LockLoggerRouter {
    static func run(_ action: LockAction, workout: String) async throws {
        // Written first, so a key that arrives and then hangs or dies shows as received with no outcome after it.
        LockKeyTrace.note(action, "received")
        #if BARKBELL_APP
        // Device report 2026-11-28 (the keys answer late): the trace says how long the app's own part took, so the
        // wait can be split between the system and us. (A Core Haptics tap was tried here the same day: iOS refuses
        // to start the haptic engine for an app that is not on screen, AVAudioSession error 'what'. Do not retry.)
        let began = ContinuousClock.now
        guard let id = UUID(uuidString: workout) else { LockKeyTrace.note(action, "app: bad workout id"); return }
        let target = LiveWorkout.intentTarget
        let started = target.parts == nil
        do {
            try await target.perform(action, workoutID: id)
        } catch {
            LockKeyTrace.note(action, "app: failed (\(error))")
            throw error
        }
        let state = UIApplication.shared.applicationState == .active ? "open" : "in the background"
        // Whether the key's workout is the app's live one (`LiveWorkout.perform` changes nothing otherwise). FINISH
        // ends it, so no live workout after it is the expected outcome.
        let live = target.parts?.store.active?.id
        let matched = live == id ? "" : action == .finish && live == nil ? "" :
            live.map { ", key's workout \(id.uuidString.prefix(8)) is not the live \($0.uuidString.prefix(8)): no change" }
            ?? ", no live workout in the app: no change"
        let took = (ContinuousClock.now - began) / .milliseconds(1)
        LockKeyTrace.note(action, "app " + state + (started ? ", started for this key" : "") + matched
                          + (target.problem.map { ": refused (\($0))" } ?? ": done")
                          + " in \(Int(took.rounded())) ms")
        #else
        // The system ran the key in the widget extension, which cannot change the workout.
        LockKeyTrace.note(action, "widget extension: not performed")
        #endif
    }
    static func uuid(_ text: String) -> UUID { UUID(uuidString: text) ?? UUID() }
}

/// LOG: the open set as shown (the row's current weight and reps).
struct LockLogSetIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Log set"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Workout") var workout: String
    @Parameter(title: "Set") var row: String
    init() {}
    init(workout: UUID, row: UUID) { self.workout = workout.uuidString; self.row = row.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        try await LockLoggerRouter.run(.log(row: LockLoggerRouter.uuid(row)), workout: workout)
        return .result()
    }
}

/// MISSED: the open set as failed, as the logger's "missed a set" (no reps).
struct LockMissedSetIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Mark set missed"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Workout") var workout: String
    @Parameter(title: "Set") var row: String
    init() {}
    init(workout: UUID, row: UUID) { self.workout = workout.uuidString; self.row = row.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        try await LockLoggerRouter.run(.missed(row: LockLoggerRouter.uuid(row)), workout: workout)
        return .result()
    }
}

/// − / + on the reps (one rep, or 5 s on a timed set).
struct LockRepsIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Change reps"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Workout") var workout: String
    @Parameter(title: "Set") var row: String
    @Parameter(title: "Step") var step: Int
    init() {}
    init(workout: UUID, row: UUID, step: Int) { self.workout = workout.uuidString; self.row = row.uuidString; self.step = step }
    @MainActor func perform() async throws -> some IntentResult {
        try await LockLoggerRouter.run(.reps(row: LockLoggerRouter.uuid(row), by: step), workout: workout)
        return .result()
    }
}

/// − / + on the weight: one loadable step for this exercise and bar.
struct LockWeightIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Change weight"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Workout") var workout: String
    @Parameter(title: "Set") var row: String
    @Parameter(title: "Step") var step: Int
    init() {}
    init(workout: UUID, row: UUID, step: Int) { self.workout = workout.uuidString; self.row = row.uuidString; self.step = step }
    @MainActor func perform() async throws -> some IntentResult {
        try await LockLoggerRouter.run(.weight(row: LockLoggerRouter.uuid(row), by: step), workout: workout)
        return .result()
    }
}

/// −15 / +15 on the rest.
struct LockRestAdjustIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Change rest"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Workout") var workout: String
    @Parameter(title: "Seconds") var seconds: Int
    init() {}
    init(workout: UUID, seconds: Int) { self.workout = workout.uuidString; self.seconds = seconds }
    @MainActor func perform() async throws -> some IntentResult {
        try await LockLoggerRouter.run(.restAdjust(seconds: seconds), workout: workout)
        return .result()
    }
}

/// GO: end the rest now and start the next set.
struct LockGoIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start next set"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Workout") var workout: String
    init() {}
    init(workout: UUID) { self.workout = workout.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        try await LockLoggerRouter.run(.go, workout: workout)
        return .result()
    }
}

/// UNDO: take back the set just logged (only the one the surface names).
struct LockUndoIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Undo set"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Workout") var workout: String
    @Parameter(title: "Set") var row: String
    init() {}
    init(workout: UUID, row: UUID) { self.workout = workout.uuidString; self.row = row.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        try await LockLoggerRouter.run(.undo(row: LockLoggerRouter.uuid(row)), workout: workout)
        return .result()
    }
}

/// FINISH: end a workout whose plan is complete.
struct LockFinishIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Finish workout"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Workout") var workout: String
    init() {}
    init(workout: UUID) { self.workout = workout.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        try await LockLoggerRouter.run(.finish, workout: workout)
        return .result()
    }
}

/// START / RESUME, PAUSE and DONE of the cardio block (`kind`: `start`, `pause`, `done`).
struct LockCardioIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Cardio"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Workout") var workout: String
    @Parameter(title: "Kind") var kind: String
    init() {}
    init(workout: UUID, kind: String) { self.workout = workout.uuidString; self.kind = kind }
    @MainActor func perform() async throws -> some IntentResult {
        let action: LockAction = kind == "pause" ? .cardioPause : kind == "done" ? .cardioDone : .cardioStart
        try await LockLoggerRouter.run(action, workout: workout)
        return .result()
    }
}

/// TASK-027: RESUME, the one key of a paused workout.
struct LockResumeIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Resume workout"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Workout") var workout: String
    init() {}
    init(workout: UUID) { self.workout = workout.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        try await LockLoggerRouter.run(.resume, workout: workout)
        return .result()
    }
}

/// b34: "DROP 80?" on the rest card after an exercise's last set: hangs one drop on that set (`addDrop`); the rest
/// ends and the drop card follows (no rest).
struct LockAddDropIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Add a drop"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Workout") var workout: String
    @Parameter(title: "Set") var row: String
    init() {}
    init(workout: UUID, row: UUID) { self.workout = workout.uuidString; self.row = row.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        try await LockLoggerRouter.run(.addDrop(row: LockLoggerRouter.uuid(row)), workout: workout)
        return .result()
    }
}

/// b34: LOG on the drop card: the set's open drop as shown (`logDrop`).
struct LockLogDropIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Log drop"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Workout") var workout: String
    @Parameter(title: "Set") var row: String
    init() {}
    init(workout: UUID, row: UUID) { self.workout = workout.uuidString; self.row = row.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        try await LockLoggerRouter.run(.logDrop(row: LockLoggerRouter.uuid(row)), workout: workout)
        return .result()
    }
}

/// Device report 2026-11-28 (the lock-screen keys did not act on the phone): every key press leaves two lines — that it
/// was received, then which process ran it and how it ended — in the App Group, where the admin panel shows the last
/// sixteen (Admin › 7 Outside the app: "Last lock-screen key" and "Lock-screen keys received"). Nothing about the
/// workout itself is written. No line at all after a tap means the key never reached our code.
enum LockKeyTrace {
    static let key = "lock.keyTrace"
    private static var store: UserDefaults? { UserDefaults(suiteName: BuildIdentity.appGroup) }

    static func note(_ action: LockAction, _ outcome: String, at date: Date = Date()) {
        guard let store else { return }
        let lines = (store.stringArray(forKey: key) ?? []) + ["\(stamp(date)) \(name(action)) · \(outcome)"]
        store.set(Array(lines.suffix(16)), forKey: key)
    }

    /// Oldest first.
    static var lines: [String] { store?.stringArray(forKey: key) ?? [] }

    /// The time of day to the millisecond (the wait between a key, the app's answer and the card's next drawing is
    /// read off these lines).
    static func stamp(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
            .secondFraction(.fractional(3)))
    }

    static func name(_ action: LockAction) -> String {
        switch action {
        case .log: "LOG"
        case .missed: "MISSED"
        case .reps(_, let by): by > 0 ? "REPS +" : "REPS −"
        case .weight(_, let by): by > 0 ? "WEIGHT +" : "WEIGHT −"
        case .restAdjust(let seconds): seconds > 0 ? "REST +15" : "REST −15"
        case .go: "GO"
        case .undo: "UNDO"
        case .finish: "FINISH"
        case .cardioStart: "CARDIO START"
        case .cardioPause: "CARDIO PAUSE"
        case .cardioDone: "CARDIO DONE"
        case .resume: "RESUME"
        case .addDrop: "DROP?"
        case .logDrop: "LOG DROP"
        }
    }
}
