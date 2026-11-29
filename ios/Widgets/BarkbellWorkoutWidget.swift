// SPDX-License-Identifier: AGPL-3.0-only
import ActivityKit
import SwiftUI
import WidgetKit

/// The workout-long Live Activity (TASK-016): the lock-screen logger and its Dynamic Island. The views are in
/// `Shared/LockLoggerViews.swift`; the keys are `LiveActivityIntent`s the app performs without unlocking.
struct BarkbellWorkoutWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BarkbellWorkoutAttributes.self) { context in
            // Device report 2026-11-28: the phone killed this extension for memory; leave a trace the admin panel shows.
            let _ = WidgetHealthTrace.noteMemory("card " + context.state.phase.rawValue)
            LockLoggerCard(workoutID: context.attributes.workoutID, state: context.state, stale: context.isStale)
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(url(context))
        } dynamicIsland: { context in
            let state = context.state, id = context.attributes.workoutID, stale = context.isStale
            // Device report 2026-11-28 (the phone killed this extension for memory): the island draws the current
            // look only (`lockStillImage`): no system-switched looks, so no masks and no stacked copies. Its timers
            // still run; its colours and words follow the next update from the app instead of switching by themselves.
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LockIslandTop(state: state, stale: stale, leading: true).environment(\.lockStillImage, true)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    LockIslandTop(state: state, stale: stale, leading: false).environment(\.lockStillImage, true)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    LockIslandBottom(workoutID: id, state: state, stale: stale).environment(\.lockStillImage, true)
                }
            } compactLeading: {
                LockIslandLeading(state: state, stale: stale).environment(\.lockStillImage, true)
            } compactTrailing: {
                LockIslandTrailing(state: state, stale: stale).environment(\.lockStillImage, true)
            } minimal: {
                LockIslandTrailing(state: state, stale: stale, minimal: true).environment(\.lockStillImage, true)
            }
            .keylineTint(state.phase == .paused ? LockInk.pausedLine
                         : state.phase == .resting ? ClockLook.accent(state.rest?.phase(at: Date()) ?? .rest) : LockInk.lime)
            .widgetURL(url(context))
        }
    }

    private func url(_ context: ActivityViewContext<BarkbellWorkoutAttributes>) -> URL? {
        BuildIdentity.url("workout/" + context.attributes.workoutID.uuidString)
    }
}
