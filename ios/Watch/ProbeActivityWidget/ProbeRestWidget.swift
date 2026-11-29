// DIAGNOSTIC UI — to be replaced by the screens team
// SPDX-License-Identifier: AGPL-3.0-only
import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ProbeRestWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: ProbeActivity.self) { context in
      Text(context.state.deadline, style: .timer)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.center) { Text(context.state.deadline, style: .timer) }
      } compactLeading: {
        Text("Rest")
      } compactTrailing: {
        Text(context.state.deadline, style: .timer)
      } minimal: {
        Text("R")
      }
    }
  }
}
