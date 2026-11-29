// SPDX-License-Identifier: AGPL-3.0-only
import AppIntents
import SwiftUI
import WidgetKit

/// One timeline entry: the coach's state at a moment.
struct CoachEntry: TimelineEntry {
    let date: Date
    let state: CoachWidgetState
}

/// Where the poke lives: the App Group's defaults, written by the widget's own intent. The app never reads it,
/// and nothing in the training data changes.
enum PokeStore {
    private static let key = "widget.poke.v1"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: CoachWidgetSnapshot.appGroup) }

    static func read() -> WidgetPlanner.Poke? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder.widget.decode(WidgetPlanner.Poke.self, from: data)
    }
    static func poke(at date: Date = AppClock.now()) {
        let previous = read()
        // A poke after the reaction has worn off starts the count again from the next line.
        let count = (previous?.count ?? 0) + 1
        if let data = try? JSONEncoder.widget.encode(WidgetPlanner.Poke(at: date, count: count)) {
            defaults?.set(data, forKey: key)
        }
    }
}

/// Poking the coach on the medium widget: the coach reacts with another line and another face for fifteen
/// minutes. No effect on training data, no app launch.
struct PokeCoachIntent: AppIntent {
    static let title = LocalizedStringResource("widget.intent.poke", table: "Widget")
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult {
        PokeStore.poke()
        return .result()
    }
}

struct CoachTimeline: TimelineProvider {
    /// The widget gallery and the first draw before the app ever wrote a snapshot.
    static var sample: CoachWidgetState {
        WidgetPlanner(WidgetFixtures.snapshot(.calm), calendar: .current).state(at: WidgetFixtures.moment(.calm))
    }

    func placeholder(in context: Context) -> CoachEntry { CoachEntry(date: AppClock.now(), state: Self.sample) }

    func getSnapshot(in context: Context, completion: @escaping (CoachEntry) -> Void) {
        if context.isPreview, CoachWidgetSnapshot.read() == nil {
            completion(CoachEntry(date: AppClock.now(), state: Self.sample))
        } else {
            completion(entries(from: AppClock.now()).first ?? CoachEntry(date: AppClock.now(), state: Self.sample))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CoachEntry>) -> Void) {
        AppClock.reload()
        let list = entries(from: AppClock.now())
        completion(Timeline(entries: list, policy: .atEnd))
    }

    private func entries(from date: Date) -> [CoachEntry] {
        let snapshot = CoachWidgetSnapshot.read() ?? .invitation()
        let planner = WidgetPlanner(snapshot, calendar: .current, poke: PokeStore.read())
        // TASK-019: states are planned on the app's clock; WidgetKit schedules entries on the real one.
        return planner.timeline(from: date, days: 7).map { CoachEntry(date: AppClock.real($0.date), state: $0.state) }
    }
}

struct CoachWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CoachEntry

    var body: some View {
        CoachWidgetFace(state: entry.state, family: family, poke: family == .systemMedium && entry.state.mood != .invite ? poke : nil)
            .widgetURL(BuildIdentity.url("train"))
            .containerBackground(for: .widget) {
                if family == .accessoryCircular || family == .accessoryRectangular { Color.clear } else { WidgetInk.background }
            }
    }

    /// The coach panel is a button: a tap pokes the coach instead of opening the app.
    private func poke(_ panel: AnyView) -> AnyView {
        let name = entry.state.coach.capitalized
        return AnyView(Button(intent: PokeCoachIntent()) { panel }.buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: SharedCopy.text("widget.a11y.poke", .widget, language: entry.state.language, name))))
    }
}

/// The coach's main stage: home screen small and medium, lock screen circular and rectangular.
struct BarkbellCoachWidget: Widget {
    static let kind = "app.barkbell.coach"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: CoachTimeline()) { entry in
            CoachWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(LocalizedStringResource("widget.gallery.name", table: "Widget"))
        .description(LocalizedStringResource("widget.gallery.description", table: "Widget"))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

@main
struct BarkbellWidgets: WidgetBundle {
    var body: some Widget {
        BarkbellWorkoutWidget()
        BarkbellRestWidget()
        BarkbellCoachWidget()
    }
}
