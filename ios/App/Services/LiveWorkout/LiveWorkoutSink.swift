// SPDX-License-Identifier: AGPL-3.0-only
import ActivityKit
import Foundation
import os

/// Where the controller sends the lock-screen state. `ActivityKitSink` in the app; a recorder in tests.
@MainActor
protocol LiveWorkoutSink: AnyObject {
    /// Shows `state` for the workout: updates its activity, or requests one (ending any other workout's activity).
    func show(_ workoutID: UUID, _ state: BarkbellWorkoutAttributes.ContentState, staleDate: Date?) async
    /// Ends the workout's activity; with `final` it stays on the lock screen until `dismissAt`.
    func end(_ workoutID: UUID, final: BarkbellWorkoutAttributes.ContentState?, dismissAt: Date?) async
}

/// The real Live Activity. One activity per workout; requested while the app is in the foreground (a workout starts
/// there), updated from the background (lock-screen intents run in the app's process).
@MainActor
final class ActivityKitSink: LiveWorkoutSink {
    private(set) var issue: String?
    /// What the last `show` did, for the admin panel ("requested", "updated", "Live Activities are off", an error).
    private(set) var lastShow = "nothing shown yet"
    private let log = Logger(subsystem: BuildIdentity.bundleID, category: "liveworkout")
    private var swept = false

    func show(_ workoutID: UUID, _ state: BarkbellWorkoutAttributes.ContentState, staleDate: Date?) async {
        if !swept {
            swept = true
            // The rest-only activity of builds before TASK-016.
            for activity in Activity<BarkbellRestAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        let running = Activity<BarkbellWorkoutAttributes>.activities
        for activity in running where activity.attributes.workoutID != workoutID {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        let content = ActivityContent(state: state, staleDate: staleDate)
        if let activity = running.first(where: { $0.attributes.workoutID == workoutID }) {
            WidgetHealthTrace.follow(activity)
            await activity.update(content)
            log.debug("update \(state.phase.rawValue, privacy: .public)")
            lastShow = "updated (\(state.phase.rawValue))"
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            do {
                let activity = try Activity.request(
                    attributes: BarkbellWorkoutAttributes(workoutID: workoutID), content: content, pushType: nil)
                // Device report 2026-11-28: when the activity goes away, and how soon (Admin › 7 Outside the app).
                WidgetHealthTrace.follow(activity)
                issue = nil
                log.info("requested \(state.phase.rawValue, privacy: .public)")
                lastShow = "requested (\(state.phase.rawValue))"
            } catch {
                issue = String(describing: error)
                log.error("request failed: \(String(describing: error), privacy: .public)")
                lastShow = "request failed: \(String(describing: error))"
            }
        } else {
            log.error("Live Activities are off")
            lastShow = "Live Activities are off for this app (iPhone Settings)"
        }
    }

    func end(_ workoutID: UUID, final: BarkbellWorkoutAttributes.ContentState?, dismissAt: Date?) async {
        for activity in Activity<BarkbellWorkoutAttributes>.activities where activity.attributes.workoutID == workoutID {
            await activity.end(
                final.map { ActivityContent(state: $0, staleDate: nil) },
                dismissalPolicy: dismissAt.map { .after($0) } ?? .immediate)
        }
    }
}
