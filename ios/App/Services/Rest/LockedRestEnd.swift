// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// TASK-034: who marks the end of a rest (and the change to red in overtime) while the screen is locked: the rest-over
/// notice as today, or the coach's own call (the bell, then a battle cry) through the voice route.
///
/// Failsafe by construction: the notice stays scheduled, with its sound, until the app has proved it is alive close
/// to the moment. A few seconds before it, the notice is moved `grace` seconds past its moment (its backup, added
/// before the original is withdrawn). At the moment the coach is asked; only once the bell or the clip has actually
/// started is the backup replaced by the same notice without sound. If the coach is not heard the backup rings at
/// once; if the app is gone it rings by itself `grace` seconds late. So a rest never ends with neither.
///
/// The rule is pure (tests drive it directly); `RestSession` carries it out.
enum LockedRestEnd {
    /// How long past its moment the backup rings when the app is gone. The loop needs at most a second to see the
    /// moment and the voice route well under one to start.
    // DECISION: 4 s. Shorter risks a ring on top of a coach that was a moment slow to start; longer leaves a
    // suspended app's rest end late by that much.
    static let grace: TimeInterval = 4
    /// The window before the moment in which the notice is moved (the loop ticks once a second, so it sees it twice).
    static let armWindow: ClosedRange<TimeInterval> = 1.0...3.5
    /// A move is trusted only if it was done this long before the moment (else the original may already be ringing).
    static let moveMargin: TimeInterval = 0.3
    /// "At zero": the moment seen within this many seconds (the on-screen bell's window, and the called cry's).
    static let fresh: TimeInterval = 3
    /// The loop is alive when it ran within this many seconds (the task: "within the last 2 seconds").
    static let aliveWithin: TimeInterval = 2

    /// The app is demonstrably alive: the phone holds its workout session and the loop ran just now.
    static func alive(held: Bool, sinceLastTick: TimeInterval?) -> Bool {
        held && (sinceLastTick.map { $0 >= 0 && $0 <= aliveWithin } ?? false)
    }

    /// What became of moving the notice before its moment.
    enum Armed: Equatable {
        /// Not moved: the original rings at its moment.
        case no
        /// A move is under way (not yet confirmed): treated as not moved.
        case moving
        /// The original is gone; its backup rings `grace` seconds late unless settled.
        case moved
        /// There was no notice to move (the wrist rings this rest, notifications are off).
        case nothingToMove
        /// The move finished too close to the moment: the original may have rung; the backup is left as it is.
        case uncertain
    }

    /// Move the notice now? Only with the screen off, the app alive, the coach free to speak, and the moment
    /// `untilMoment` seconds away inside `armWindow`.
    static func arm(onScreen: Bool, alive: Bool, voiceBlock: String?, untilMoment: TimeInterval) -> Bool {
        !onScreen && alive && voiceBlock == nil && armWindow.contains(untilMoment)
    }

    /// The result of a move that returned (`moment`: the original's, nil when there was none) at `finished`.
    static func armed(moment: Date?, finished: Date) -> Armed {
        guard let moment else { return .nothingToMove }
        return finished <= moment.addingTimeInterval(-moveMargin) ? .moved : .uncertain
    }

    /// What the app does at the moment.
    enum Action: Equatable {
        /// On screen: as before TASK-034 (the bell as a sound effect when fresh, the coach's call at Coach talk's turn, TASK-035).
        case screen(bell: Bool)
        /// The coach calls it: the bell and the call through the voice route; the notice is settled once heard.
        case coach
        /// The notice marks it; the coach's line comes as words only (never a second sound over the notice).
        case wordsOnly
    }

    /// What is done with the notice's backup right away (after the coach: `afterCall`).
    enum NoticeStep: Equatable {
        case none
        case withdraw
        case ringNow
    }

    /// The decision at the moment, and the line the admin panel shows for it (nil for an on-screen end and while the
    /// coach is still being asked: `afterCall` tells).
    struct AtMoment: Equatable {
        var action: Action
        var notice: NoticeStep
        var report: String?
    }

    /// `late`: seconds since the moment when the loop saw it (0 on time).
    static func atMoment(onScreen: Bool, alive: Bool, late: TimeInterval, armed: Armed, voiceBlock: String?) -> AtMoment {
        let fresh = late < Self.fresh
        // A moved notice whose backup has not rung yet (it rings `grace` seconds after the moment).
        let backupPending = armed == .moved && late < grace
        if onScreen {
            // The screen is back: the bell as before; a backup still waiting goes, and the bell then rings even a
            // moment late, since nothing else has.
            return AtMoment(action: .screen(bell: fresh || backupPending), notice: backupPending ? .withdraw : .none,
                            report: fresh ? nil : "notification rang: app was not alive")
        }
        // A moved notice the coach will not settle rings now (or has rung by itself).
        let pending: NoticeStep = backupPending ? .ringNow : .none
        guard fresh, alive else {
            return AtMoment(action: .wordsOnly, notice: pending, report: "notification rang: app was not alive")
        }
        if let voiceBlock {
            return AtMoment(action: .wordsOnly, notice: pending, report: "notification rang: voice not allowed (\(voiceBlock))")
        }
        switch armed {
        case .moved, .nothingToMove:
            return AtMoment(action: .coach, notice: .none, report: nil)
        case .no:
            return AtMoment(action: .wordsOnly, notice: .none, report: "notification rang: it was not moved in time")
        case .moving, .uncertain:
            return AtMoment(action: .wordsOnly, notice: .none, report: "notification rang: moving it came too late")
        }
    }

    /// After the coach was asked (`heard`: the bell or the call started): the backup goes silent only when heard.
    static func afterCall(heard: Bool, armed: Armed) -> (settle: RestNotifications.Settle?, report: String) {
        switch (heard, armed) {
        case (true, .moved): (.quiet, "coach called it")
        case (true, _): (nil, "coach called it (no notification to quiet)")
        case (false, .moved): (.ringNow, "notification rang: the coach could not be heard")
        case (false, _): (nil, "the coach could not be heard and no notification was scheduled (the wrist rings it)")
        }
    }
}

/// The notice operations of the locked hand-over (a fake in tests). Every call runs on the rest's serial queue.
@MainActor protocol LockedNotices: AnyObject {
    func postpone(_ kind: RestNotifications.Kind, by seconds: TimeInterval) async -> Date?
    func settle(_ kind: RestNotifications.Kind, _ how: RestNotifications.Settle, at moment: Date?) async
}

/// The real ones: `RestNotifications`.
@MainActor final class SystemLockedNotices: LockedNotices {
    func postpone(_ kind: RestNotifications.Kind, by seconds: TimeInterval) async -> Date? {
        await RestNotifications.postpone(kind, by: seconds)
    }
    func settle(_ kind: RestNotifications.Kind, _ how: RestNotifications.Settle, at moment: Date?) async {
        await RestNotifications.settle(kind, how, at: moment)
    }
}
