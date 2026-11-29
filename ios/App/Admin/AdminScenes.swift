// SPDX-License-Identifier: AGPL-3.0-only
#if DEBUG || BARKBELL_ADMIN
import BarkbellData
import CoachDirector
import DesignSystem
import SwiftData
import SwiftUI

/// TASK-019 Coach: every scenario of the line packs; a line of the chosen coach and tier shown the way the app shows
/// moments — as the logger's balloon, as the full-screen moment, or as the overtime page. A preview: the director,
/// its budgets and no-repeat decks are not touched.
struct AdminCoachMoments: View {
    let coachID: String
    let tier: String
    @State private var spanish = false
    @State private var search = ""
    @State private var shown: Shown?

    struct Shown: Identifiable {
        enum Kind { case balloon, full, overtime }
        let id = UUID()
        let kind: Kind
        let text: String
        let scenario: Scenario
    }

    private var lines: [CoachLine] {
        (LocalCoachState.pack?.lines ?? []).filter { $0.coach.rawValue == coachID && $0.tier.rawValue == tier }
    }

    var body: some View {
        let byScenario = Dictionary(grouping: lines, by: \.scenario)
        let scenarios = Scenario.allCases.filter { byScenario[$0] != nil }
            .filter { search.isEmpty || $0.rawValue.localizedCaseInsensitiveContains(search) }
        List {
            Toggle("Spanish", isOn: $spanish)
            if scenarios.isEmpty { Text("No lines for \(coachID) / \(tier) in this build.").foregroundStyle(.secondary) }
            ForEach(scenarios, id: \.self) { scenario in
                let pool = byScenario[scenario] ?? []
                Section("\(scenario.rawValue) · \(pool.count) lines") {
                    HStack {
                        ForEach([("Balloon", Shown.Kind.balloon), ("Full screen", .full), ("Overtime", .overtime)], id: \.0) { item in
                            Button(item.0) {
                                guard let line = pool.randomElement() else { return }
                                shown = Shown(kind: item.1, text: line.text[spanish ? .es : .en].resolve(.neutral), scenario: scenario)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("admin.moment.\(scenario.rawValue).\(item.0)")
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(BBColor.background)
        .searchable(text: $search, prompt: "Search scenarios")
        .navigationTitle("\(coachID.capitalized) · \(tier)")
        .fullScreenCover(item: $shown) { moment in
            ZStack(alignment: .topTrailing) {
                BBColor.background.ignoresSafeArea()
                switch moment.kind {
                case .balloon:
                    VStack { Spacer(); LoggerCoachBubble(coach: coachID, text: moment.text); Spacer() }.padding()
                case .full, .overtime:
                    CoachMomentView(
                        kind: moment.kind == .overtime ? (tier == "savage" ? .savageOvertime : .drillOvertime)
                            : [.failure, .unwell, .shield, .saved, .lowSleep].contains(moment.scenario) ? .care
                            : moment.scenario == .record ? .record : .shout,
                        coach: coachID, line: moment.text, overtime: moment.kind == .overtime ? 47 : nil, canExtend: true,
                        placement: nil, dismiss: { shown = nil }, nextSet: { shown = nil }, extraRest: { shown = nil })
                }
                Button { shown = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .black)).foregroundStyle(.black)
                        .frame(width: 34, height: 34).background(Color(red: 1, green: 0.42, blue: 0.2), in: Circle())
                }
                .padding(.trailing, 10).padding(.top, 52)
                .accessibilityIdentifier("admin.moment.close")
            }
            .environment(\.locale, Locale(identifier: spanish ? "es" : "en-US"))
            .preferredColorScheme(.dark)
        }
    }
}

/// TASK-019 iCloud: a new phone's first launch (TASK-018) on its own in-memory gym. `welcome`: the gym arrives inside
/// the 8-second search; `late`: after 11 s, when onboarding is already up; `none`: it never comes. The app's data,
/// defaults and iCloud service are not touched (the starter-gift flag is put back on close).
struct AdminCloudScene: View {
    let kind: String
    @Environment(\.dismiss) private var dismiss
    @State private var stage: (ModelContainer, CloudSync)?
    @State private var starterPending = UserDefaults.standard.object(forKey: "training.starterPending")

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let (container, cloud) = stage {
                ShellRoot().modelContainer(container).environment(nil as WorkoutSystemServices?).environment(cloud)
                    .overlay { CloudNewsOverlay().environment(cloud) }
            } else {
                BBColor.background.ignoresSafeArea()
            }
            Button {
                UserDefaults.standard.set(starterPending, forKey: "training.starterPending")
                dismiss()
            } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .black)).foregroundStyle(.black)
                    .frame(width: 34, height: 34).background(Color(red: 1, green: 0.42, blue: 0.2), in: Circle())
            }
            .padding(.trailing, 10).padding(.top, 52)
            .accessibilityIdentifier("admin.cloud.close")
        }
        .preferredColorScheme(.dark)
        .task { start() }
    }

    private func start() {
        guard stage == nil, let container = try? BarkbellStore.makeContainer(inMemory: true) else { return }
        let suite = UserDefaults(suiteName: "admin.cloud." + UUID().uuidString)!
        let cloud = CloudSync(mode: .cloud("iCloud.admin-scene"), defaults: suite, probe: FixedAccount(.available),
                              eraser: FixedEraser(succeeds: true))
        cloud.start(container: container)
        stage = (container, cloud)
        guard kind != "none" else { return }
        Task { @MainActor in
            try? await Task.sleep(for: kind == "welcome" ? .seconds(2) : .seconds(11))
            // "The other phone's" gym arrives as an import, as CloudKit mirroring delivers it.
            guard let other = try? BarkbellStore.makeContainer(inMemory: true),
                  (try? DemoSeed.populate(in: other, endingAt: AppClock.now())) != nil,
                  let data = try? BarkbellBackup.export(from: other) else { return }
            try? BarkbellBackup.restore(data, into: container)
            cloud.handle(MirroringEvent(kind: .importing, finished: true, succeeded: true))
        }
    }
}
#endif
