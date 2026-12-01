// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import DesignSystem
import OpenGymCore
import SwiftData
import SwiftUI

struct TrainingExerciseDetail: View {
    let exerciseID: String
    @Environment(TrainingStore.self) private var store
    @Environment(TrainingNavigation.self) private var navigation
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL
    @Query private var profiles: [UserProfile]
    @State private var trend: [TrainingTrendPoint] = []
    /// b29: the strength-level line (nil: no standard, no weigh-in, no sex given, or nothing graded yet).
    @State private var strength: StrengthLine?
    @State private var failed = false
    /// The "Add to plan" sheet (TASK-026 item 4: the same sheet the library's "+" opens).
    @State private var adding = false
    private var model: DetailModel? {
        store.catalogue[exerciseID].map {
            DetailModel.make(exerciseID: exerciseID, entry: $0, trend: trend, unit: store.unit,
                             coach: profiles.first?.coachID ?? "mack", now: AppClock.now(), locale: locale, strength: strength)
        }
    }
    var body: some View {
        ZStack {
            BBColor.background.ignoresSafeArea()
            if let model {
                DetailSurface(model: model, close: navigation.close, watch: { openURL($0) },
                              add: { adding = true })
                    .loggerPaperSheet(isPresented: adding, onDismiss: { adding = false }) {
                        PlanAddSheet(exerciseID: exerciseID, name: model.name) { _, _ in adding = false }
                    }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Spacer()
                        Button { navigation.close() } label: { BBDetailCloseKey() }.buttonStyle(BBPressStyle()).bbKeySound(.back)
                            .accessibilityLabel(Text(verbatim: WorkoutCopy.text("Close", locale)))
                            .accessibilityIdentifier("detail.close")
                    }
                    Text("This exercise has no catalogue entry.").font(BBFont.body)
                    Spacer()
                }
                .padding(.horizontal, 18).padding(.top, 4)
            }
        }
        .foregroundStyle(BBColor.text)
        .task(id: exerciseID) {
            do { trend = try store.trend(exerciseID: exerciseID) } catch { failed = true }
            strength = try? store.strengthLine(exerciseID: exerciseID)
        }
        .alert("Couldn’t read workout history", isPresented: $failed) { Button("Close") {} }
    }
}

/// Everything the exercise detail draws, already formatted (live screen and `DetailFixture` alike).
struct DetailModel {
    struct Cue: Identifiable {
        let id: Int
        let head: String?
        let line: String
    }
    var exerciseID: String
    var name: String
    var muscles: String
    var cues: [Cue]
    /// Estimated one-rep maxes in the display unit, oldest first.
    var trend: [Double]
    var latest: String?
    var unit: String
    var scrawl: String?
    var demo: URL?
    /// b29: the strength line under the 1-rep max — lit ticks, the level, how far the next level is. Nil: hidden.
    var strength: (lit: Int?, word: String, next: String?)? = nil

    @MainActor static func make(
        exerciseID: String, entry: CatalogueExercise, trend: [TrainingTrendPoint], unit: MassUnit, coach: String,
        now: Date, locale: Locale, strength line: StrengthLine? = nil
    ) -> DetailModel {
        let spanish = locale.language.languageCode?.identifier == "es"
        let info = entry.text(spanish ? .spanish : .english)
        let points = trend.sorted { $0.date < $1.date }
        let values = points.map { Mass.kilograms($0.kg).value(in: unit) }
        let muscles = [info.target, info.secondaryMuscles.first].compactMap { $0 }.filter { !$0.isEmpty }
        var scrawl: String?
        if let last = points.last?.date {
            let days = Calendar.current.dateComponents([.day], from: last, to: now).day ?? 0
            // The coach's note on the chart only when the lift has been left alone for a week or more.
            if days >= 7 {
                scrawl = String(
                    format: WorkoutCopy.text("%@ days since you last did this. — %@", locale), locale: locale,
                    TrainingNumber.count(days), String(coach.prefix(1)).uppercased() + ".")
            }
        }
        return DetailModel(
            exerciseID: exerciseID, name: ExerciseLibrary.displayName(info.name, language: spanish ? .spanish : .english),
            muscles: muscles.joined(separator: " · "),
            cues: TrainingFormCues.three(for: entry, locale: locale).enumerated().map { i, cue in
                let parts = split(cue)
                return Cue(id: i, head: parts.head, line: parts.line)
            },
            trend: values, latest: values.last.map { TrainingNumber.format($0) }, unit: unit.rawValue.uppercased(),
            scrawl: scrawl, demo: searchURL(name: info.name, spanish: spanish),
            strength: strengthText(line, unit: unit, locale: locale))
    }

    /// "INTERMEDIATE" and "ADVANCED AT 253 LB" (nil at elite); nil without a graded level.
    static func strengthText(_ line: StrengthLine?, unit: MassUnit, locale: Locale) -> (lit: Int?, word: String, next: String?)? {
        guard let line, let word = line.word else { return nil }
        let copy = TrainingCopy(locale: locale)
        let next = line.next.map { next in
            String(format: copy.text("strength.next"), locale: locale, copy.text(next.word),
                   TrainingNumber.format(Mass.kilograms(next.kg).value(in: unit)) + " " + unit.rawValue)
        }
        return (line.level, copy.text(word), next)
    }

    /// "Pin your shoulders. Blades down…" → a short head and its line, as the prototype sets them. A cue whose first
    /// sentence is long (most catalogue instructions) stays one plain line.
    static func split(_ cue: String) -> (head: String?, line: String) {
        guard let dot = cue.range(of: ". ") else { return (nil, cue) }
        let head = String(cue[..<dot.lowerBound])
        let rest = String(cue[dot.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty, head.split(separator: " ").count <= 4 else { return (nil, cue) }
        return (head, rest)
    }

    static func searchURL(name: String, spanish: Bool) -> URL? {
        var url = URLComponents()
        url.scheme = "https"; url.host = "www.youtube.com"; url.path = "/results"
        url.queryItems = [URLQueryItem(name: "search_query", value: name + (spanish ? " técnica ejercicio" : " exercise form"))]
        return url.url
    }
}

/// Screen 10, the exercise detail, laid out from `b3_detail_result.html` (left phone, `.art.one`) and `v2.css`:
/// one comic panel, three cues, one big 1RM number and its line, and the full-width outlined YouTube key under
/// "Want to see it move?" (`docs/08` §11.1c). No animation. Element numbers: `ios/build/ui/10_detail/INVENTORY.md`.
struct DetailSurface: View {
    let model: DetailModel
    let close: () -> Void
    let watch: (URL) -> Void
    /// Opens the "Add to plan" sheet (TASK-026 item 4); nil where there is no plan to add to.
    var add: (() -> Void)?
    @Environment(\.locale) private var locale

    private func copy(_ key: String) -> String { WorkoutCopy.text(key, locale) }

    var body: some View {
        GeometryReader { page in
            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 12) {
                        // 1 · .dhead
                        BBDetailHead(name: model.name, muscles: Text(verbatim: model.muscles)) {
                            HStack(spacing: 8) {
                                if let add {
                                    Button(action: add) {
                                        BBIcon(.plus, size: 16, stroke: 3.4).foregroundStyle(BBColor.ink)
                                            .frame(width: 44, height: 44)
                                            .bbBox(13, fill: BBColor.lime, border: BBColor.ink, width: 2)
                                    }
                                    .buttonStyle(BBPressStyle())
                                    .accessibilityLabel(Text(verbatim: TrainingCopy(locale: locale).text("plan.add.title")))
                                    .accessibilityIdentifier("detail.addToPlan")
                                }
                                Button(action: close) { BBDetailCloseKey() }
                                    .buttonStyle(BBPressStyle()).bbKeySound(.back)
                                    .accessibilityLabel(Text(verbatim: copy("Close"))).accessibilityIdentifier("detail.close")
                            }
                        }
                        // 2 · .art.one
                        BBDetailArt(TrainingArt.exercise(model.exerciseID))
                            .accessibilityLabel(Text(verbatim: model.name))
                        // 3 · .legend
                        BBArtLegend(
                            start: Text(verbatim: copy("Start")), finish: Text(verbatim: copy("Finish")),
                            working: Text(verbatim: copy("Working"))
                        )
                        .padding(.top, 2)
                        // 4 · .cues
                        VStack(spacing: 9) {
                            ForEach(model.cues) { cue in
                                BBDetailCue(number: Text(verbatim: TrainingNumber.count(cue.id + 1)), head: cue.head, line: cue.line)
                            }
                        }
                        .padding(.top, 6)
                        // 5 · .darkcard.trend + .scrawl
                        BBDetailTrend(
                            caption: Text(verbatim: copy("EST. 1-REP MAX")),
                            value: model.latest.map { Text(verbatim: $0) }, unit: Text(verbatim: model.unit),
                            empty: Text(verbatim: copy("Your first loaded sets start this chart.")), points: model.trend
                        ) {
                            if let scrawl = model.scrawl { BBDetailScrawl(scrawl) }
                        }
                        .padding(.top, 12)
                        .accessibilityElement(children: .contain)
                        // b29 S2: the strength line in the free space under the card (nothing below moves).
                        if let strength = model.strength {
                            BBDetailStrength(lit: strength.lit, word: Text(verbatim: strength.word.uppercased(with: locale)),
                                             next: strength.next.map { Text(verbatim: $0) })
                                .padding(.top, -1)
                                .accessibilityIdentifier("detail.strength")
                        }
                    }
                    Spacer(minLength: 12)
                    // 6 · .ythint + .btn.ghost.ytbtn
                    if let url = model.demo {
                        Text(verbatim: copy("detail.demo.prompt"))
                            .font(BBFont.face(.barlow(600), 14, relativeTo: .footnote)).foregroundStyle(Color(bbRGB: 0x8A8B98))
                            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                        Button { watch(url) } label: { Text(verbatim: copy("WATCH A DEMO ON YOUTUBE")) }
                            .buttonStyle(BBDemoButtonStyle())
                            .accessibilityIdentifier("detail.youtube")
                            .padding(.top, 8 + 12)
                    }
                }
                .padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 28)
                .frame(minHeight: page.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }
}

/// Use the selected exercise’s own ordered catalogue cues.
/// The signature bench panel preserves the short, directly actionable cues from screen 10.
enum TrainingFormCues {
    static func three(for exercise: CatalogueExercise, locale: Locale) -> [String] {
        let copy = TrainingCopy(locale: locale)
        if exercise.id == "0025" {
            return [copy.text("Pin your shoulders. Blades down and back, feet planted."),
                    copy.text("Touch, don’t bounce. Lower the bar to mid-chest under control."),
                    copy.text("Drive up and back. Keep your wrists stacked over your elbows.")]
        }
        let all = exercise.text(copy.spanish ? .spanish : .english).instructions
        let specific = all.filter {
            let line = $0.lowercased()
            return !line.hasPrefix("repeat ") && !line.hasPrefix("repite ") && !line.hasPrefix("repita ")
        }
        let source = specific.count >= 3 ? specific : all
        guard source.count > 3 else { return source }
        // DECISION: setup, middle action and return preserve the order of the original instructions.
        return [source[0], source[(source.count - 1)/2], source[source.count - 1]]
    }
}

#if DEBUG || BARKBELL_ADMIN
/// Screen fixtures for the exercise detail (`-ui-fixture detail.<state>`; ShellRoot honours it in DEBUG only): the real `DetailSurface`
/// with the mockup's bench press. `-ui-fixture-exercise <id>` shows another exercise (robustness: long names).
///
/// SEAM: the 1RM history (245 lb after 205 → 213 → 209 → 225 → 233) and the 18 days since the last bench are
/// fixture data, not the training store. Names, muscles and cues come from the catalogue and the app's copy.
struct DetailFixture: View {
    enum State: String, CaseIterable {
        /// The mockup: barbell bench press with a six-session trend and Mack's note.
        case bench
        /// Designed: no loaded sets yet (empty chart line, no note).
        case empty
    }
    let state: State
    @Environment(TrainingStore.self) private var store
    @Environment(\.locale) private var locale
    static let now = Date(timeIntervalSinceReferenceDate: 786_000_000)

    var body: some View {
        let id = LoggerFixture.exerciseOverride ?? "0025"
        let kg = [205.0, 213, 209, 225, 233, 245].map { Mass($0, unit: .lb).kilograms }
        let trend = state == .empty ? [] : kg.enumerated().map { i, kg in
            TrainingTrendPoint(id: UUID(), date: Self.now.addingTimeInterval(-Double(18 + (5 - i) * 7) * 86_400), kg: kg)
        }
        let surface = Group {
            if let entry = store.catalogue[id] {
                DetailSurface(
                    model: DetailModel.make(exerciseID: id, entry: entry, trend: trend, unit: .lb, coach: "mack",
                                            now: Self.now, locale: locale,
                                            // b29 S2: 245 ÷ 168.4 = 1.45 → intermediate; advanced at 1.5 × 168.4 = 253 lb.
                                            strength: state == .bench && id == "0025" ? StrengthLine(
                                                level: 2, word: "strength.level.intermediate",
                                                next: (word: "strength.level.advanced", kg: Mass(253, unit: .lb).kilograms)) : nil),
                    close: {}, watch: { _ in }, add: {})
            }
        }
        return Group {
            if let device = LoggerFixture.deviceOverride {
                GeometryReader { screen in
                    let scale = min(screen.size.width / device.width, screen.size.height / device.height)
                    ZStack(alignment: .top) {
                        BBColor.background
                        surface.padding(.top, device.top)
                    }
                    .frame(width: device.width, height: device.height).clipped()
                    .scaleEffect(scale, anchor: .topLeading)
                }
                .ignoresSafeArea()
            } else {
                ZStack { BBColor.background.ignoresSafeArea(); surface }
            }
        }
        .foregroundStyle(BBColor.text)
        .accessibilityIdentifier("fixture.detail." + state.rawValue)
    }
}
#endif
