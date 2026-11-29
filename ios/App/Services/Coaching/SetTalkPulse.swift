// SPDX-License-Identifier: AGPL-3.0-only
import CoachDirector
import Foundation
import OpenGymCore

/// TASK-033: the set under way, as the coach's set talk needs it, read from the live workout once a second while the
/// app is on screen (`ShellRoot`).
@MainActor enum SetTalkPulse {
    /// The set under way in `s` at `now` (both on the app's clock), or nil when none is: the workout is paused,
    /// cardio is running, every set is in, or a rest is still running (the rest has its own chatter).
    /// The window's start is on the real clock (the coach's): the first set's window start, or the end of the rest
    /// before it; nil after the next-set key ended a rest early (the coach counts from that tap).
    static func make(_ s: TrainingSessionView, catalogue: (String) -> CatalogueExercise?, now: Date) -> SetUnderWay? {
        guard s.pausedAt == nil, LiveWorkoutProjection.phase(s) != .cardio, let next = s.nextSet,
              let entry = s.entries.first(where: { $0.id == next.entryID }),
              let move = catalogue(entry.exerciseID) else { return nil }
        let start: Date?
        if let from = s.firstSetFrom {
            start = from
        } else if let deadline = s.restDeadline {
            guard now >= deadline else { return nil }
            start = deadline
        } else {
            start = nil
        }
        // Warm-ups come first: the exercise's first set is its first warm-up when it has any.
        let warmups = entry.rows.filter(\.isWarmup).count
        let ordinal = next.warmup ? next.index : warmups + next.index
        return SetUnderWay(id: next.rowID.uuidString, exercise: CoachSession.exercise(move), ordinal: ordinal,
                           start: start.map(AppClock.real), window: TimeInterval(next.seconds))
    }
}
