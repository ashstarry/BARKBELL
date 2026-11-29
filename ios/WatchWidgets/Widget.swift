// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import WatchLink
import WidgetKit

struct Entry: TimelineEntry {
  let date: Date, state: WidgetState
  var relevance: TimelineEntryRelevance? {
    if state.mode == .rest, let end = state.restDeadline {
      return TimelineEntryRelevance(score: 100, duration: max(0, end.timeIntervalSince(date)))
    }
    if state.mode == .today, let expected = state.expectedTraining,
      abs(expected.timeIntervalSince(date)) < 3600
    {
      return TimelineEntryRelevance(score: 80, duration: 3600)
    }
    return nil
  }
}
struct Provider: TimelineProvider {
  func placeholder(in context: Context) -> Entry {
    let now = Date()
    return Entry(date: now, state: WidgetState(updated: now))
  }
  private func entry(_ date: Date) -> Entry {
    let data = UserDefaults(suiteName: BuildIdentity.watchGroup)?.data(forKey: "widget-state")
    let state =
      data.flatMap { try? JSONDecoder().decode(WidgetState.self, from: $0) }
      ?? WidgetState(updated: date)
    return Entry(date: date, state: state.projected(at: date, calendar: .current))
  }
  func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
    completion(entry(Date()))
  }
  func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
    let now = Date()
    let current = entry(now)
    let midnight = Calendar.current.startOfDay(for: now).addingTimeInterval(36 * 3600)
    let nextDay = Calendar.current.startOfDay(for: midnight)
    let changes = [
      current.state.restDeadline, current.state.expectedTraining?.addingTimeInterval(-3500),
      current.state.lateAt?.addingTimeInterval(1), nextDay,
    ].compactMap { $0 }.filter { $0 > now }.sorted()
    completion(Timeline(entries: [current] + changes.map(entry), policy: .after(nextDay)))
  }
}

/// One entry drawn in the family and rendering mode the system asks for (the looks are in Looks.swift).
struct BarkbellWidgetView: View {
  let entry: Entry
  let kind: LookKind
  @Environment(\.widgetRenderingMode) private var rendering
  @Environment(\.widgetFamily) private var family
  @Environment(\.isLuminanceReduced) private var reduced
  @Environment(\.showsWidgetContainerBackground) private var backdrop

  private var context: LookContext {
    LookContext(rendering: rendering, reduced: reduced, backdrop: backdrop)
  }
  var body: some View {
    look
      .widgetURL(BuildIdentity.watchURL("workout"))
      .containerBackground(for: .widget) {
        if family == .accessoryRectangular {
          CardBackdrop(state: entry.state, context: context, shape: ContainerRelativeShape())
        } else {
          Color.clear
        }
      }
  }
  @ViewBuilder private var look: some View {
    switch family {
    case .accessoryInline:
      InlineLook(state: entry.state, now: entry.date)
    case .accessoryCorner:
      CornerLook(state: entry.state, context: context)
    case .accessoryRectangular:
      CardLook(state: entry.state, now: entry.date, context: context)
    default:
      DialLook(state: entry.state, kind: kind, now: entry.date, context: context)
    }
  }
}

struct BarkbellWidget: Widget {
  let kind: String
  let look: LookKind
  let families: [WidgetFamily]
  init() { self.init(kind: "Today", look: .today, families: [.accessoryRectangular]) }
  init(kind: String, look: LookKind, families: [WidgetFamily]) {
    self.kind = kind
    self.look = look
    self.families = families
  }
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: Provider()) { [look] entry in
      BarkbellWidgetView(entry: entry, kind: look)
    }
    .configurationDisplayName(kind).supportedFamilies(families)
    .contentMarginsDisabled()
  }
}

@main struct BarkbellWatchWidgets: WidgetBundle {
  init() { Lettering.register() }
  var body: some Widget {
    BarkbellWidget(
      kind: "Today", look: .today,
      families: [.accessoryCircular, .accessoryInline, .accessoryRectangular])
    BarkbellWidget(kind: "Streak", look: .streak, families: [.accessoryCircular, .accessoryCorner])
    BarkbellWidget(kind: "Launch", look: .launch, families: [.accessoryCircular])
  }
}
