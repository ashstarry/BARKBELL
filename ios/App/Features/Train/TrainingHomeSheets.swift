// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import OpenGymCore
import DesignSystem

struct TrainingDayPreview: View {
    let day: TrainingDay
    var detail: (String) -> Void
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    var body: some View {
        let copy = TrainingCopy(locale: locale)
        SheetPage(title: "Workout preview") {
            Text(verbatim: copy.plan(day.name)).font(BBFont.display)
            ForEach(day.exercises) { move in
                Button { detail(move.id) } label: {
                    HStack(spacing: 10) {
                        TrainingArt.exercise(move.id).scaledToFit().frame(width: 94).background(BBColor.paper)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: store.displayName(exerciseID: move.id, language: copy.spanish ? .spanish : .english)).font(BBFont.body)
                            Text(verbatim: move.timed ? copy.text("%@ seconds", String(move.reps)) : "\(move.sets) × \(move.reps)").font(BBFont.digits)
                        }
                        Spacer(); Image(systemName: "chevron.right")
                    }.inkPanel()
                }.buttonStyle(BBPressStyle())
            }
            if day.cardioMinutes > 0 { Text(verbatim: copy.text("+%@ min cardio", String(day.cardioMinutes))).font(BBFont.body) }
        }
    }
}

struct QuickTrainingSheet: View {
    /// TASK-031: "Build and start" is the big key; the home passes `.none` when it starts a fresh workout with START's
    /// bell (the Plan tab's quick start has no bell, so it clicks).
    var startKey: BBKeySound = .big
    var start: (Int, String?) -> Void
    @State private var minutes = 20
    @State private var focus: String?
    @Environment(\.locale) private var locale
    private var copy: TrainingCopy { .init(locale: locale) }
    var body: some View {
        SheetPage(title: "Quick build") {
            Text("HOW MUCH TIME?").font(BBFont.body)
            HStack {
                ForEach([20,40,60], id: \.self) { n in SetupChip(title: "\(n) MIN", selected: minutes == n) { minutes = n }.accessibilityIdentifier("quick.minutes." + String(n)) }
            }
            Text("TODAY’S FOCUS").font(BBFont.body)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
                ForEach(["full","upper","lower","core"], id: \.self) { area in
                    let label = ["full": copy.text("Full body"), "upper": copy.text("Upper body"), "lower": copy.text("Lower body"), "core": copy.text("Core")][area] ?? area
                    SetupChip(title: label, selected: (focus ?? "full") == area) { focus = area == "full" ? nil : area }
                }
            }
            SetupCTA(title: copy.text("Build and start")) { start(minutes, focus) }.bbKeySound(startKey).accessibilityIdentifier("quick.start")
        }.presentationDetents([.medium, .large])
    }
}

