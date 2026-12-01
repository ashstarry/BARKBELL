// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// Everything screen 07A (the BODY tab) shows, already formatted. `BodyScreen` builds it from the stores;
/// `BodyGroupFixture` builds it from the mockup's content.
struct BodyModel {
    /// The figure's state: what the user has (not) been doing lately. Never about the body itself.
    enum Mood: String, CaseIterable {
        /// No finished workout yet.
        case fresh
        /// Trained recently, legs and upper body both: the crowned, flexing figure.
        case praise
        /// Legs untrained for a while: pyjama legs, bunny slippers, alarm clock.
        case asleep
        /// Legs untrained for a long while: stone legs behind a museum rope.
        case stone
        /// Upper body untrained for a while: bathrobe, coffee mug, newspaper.
        case upperOff
        /// No workout at all for two weeks: deck chair, cobwebbed dumbbell.
        case vacation
        // More pictures (docs/02 §5.53): what the last day or two of training looked like, and one more tease.
        /// The latest workout was mostly legs: pumped legs, two footprints stomped into the floor.
        case legsDone
        /// The latest workout was mostly upper body: a bent barbell worn like a scarf.
        case upperDone
        /// The latest workout was cardio only: sprinting on the spot, soles smoking.
        case cardioDone
        /// The latest workout set a record: an overloaded bar held up in one hand, with a fake yawn.
        case record
        /// Four or more training days out of the last seven: juggling kettlebells, whistling.
        case onARoll
        /// The plan has cardio and none was done for two weeks: the treadmill is a coat rack.
        case cardioDusty

        /// The figure is being praised: no "clean week" goal inset beside it.
        var isPraise: Bool { [.praise, .legsDone, .upperDone, .cardioDone, .record, .onARoll].contains(self) }
    }
    struct Record: Identifiable {
        let id: String
        let label: String
        let value: String
        let unit: String
        var change: String? = nil
        var gold = false
        /// Daily values for the faint line under the number (the weight tile, 3 days or more).
        var trace: [Double] = []
        /// b29: the lift's strength-level row — the word (nil: none yet) and the lit ticks (nil: none). Nil: no row
        /// (no weigh-in or no sex given: the founder's rule).
        var level: (word: String?, lit: Int?)? = nil
    }
    /// b29: one column of the body-numbers strip (weight 7-day average, BMI, body fat).
    struct Stat: Identifiable {
        let id: String
        let label: String
        let value: String
        var unit: String = ""
        var change: String? = nil
        var trace: [Double] = []
        var minPad = 0.5
    }
    /// b29: the muscle map — a state per engine muscle; empty = nothing trained yet.
    struct Muscles {
        var states: [String: MuscleState] = [:]
        /// Legend: up to three (state, names) in the order recovering, ready, dusty, never.
        var keys: [(MuscleState, String)] = []
        var isEmpty: Bool { states.values.allSatisfy { $0 == .never } }
    }
    let female: Bool
    let mood: Mood
    /// Days for the sticker (the neglect or the clean streak).
    let days: Int
    let coachID: String
    /// The coach's line about the figure (SEAM: fixed per mood until the coach director has a body-page scenario).
    let line: String
    let cardioMinutes: Int
    /// 0 = no weekly goal (no cardio picked).
    let cardioGoal: Int
    /// b29 option A: the body-numbers strip (weight, BMI, body fat; it opens the weight sheet).
    var stats: [Stat] = []
    /// The four lift tiles: squat, bench, deadlift, overhead press.
    let records: [Record]
    /// The muscle map card at the foot of the page.
    var muscles = Muscles()
    /// Which of the state's pictures shows (`BodyArt.pictures`; the screen passes today's, `BodyArt.picture`).
    var picture = 0
}

/// Every user action of the body tab.
struct BodyActions {
    var turn: () -> Void = {}
    /// The weight tile: open the body-weight sheet.
    var weight: () -> Void = {}
}

/// Screen 07A, laid out from `b5_body_settings.html` (left phone) and `v2.css`.
/// Element numbers refer to `ios/build/ui/07A_body/INVENTORY.md`.
struct BodySurface: View {
    let model: BodyModel
    /// TURN shows the goal: the praise figure big, the current state in the corner.
    @Binding var turned: Bool
    var actions = BodyActions()
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.bodyScrollsToFoot) private var scrollsToFoot

    private func copy(_ key: String, _ values: CVarArg...) -> String {
        let format = TrainingCopy(locale: locale).text(key)
        return values.isEmpty ? format : String(format: format, locale: locale, arguments: values)
    }


    /// TASK-026: prepared densities, loosest first. The figure's art shrinks (its stickers and words keep their type
    /// size) and the gaps tighten until the page fits above the TRAIN key on the iPhone 15 Pro / Pro Max at the default
    /// text size; a phone where none fits scrolls the designed page.
    struct Density: Equatable {
        /// The figure stage's scale (the design's 398 pt stage = 1).
        let stage: CGFloat
        let gap: CGFloat
        static let all = [Density(stage: 1, gap: 9), Density(stage: 0.92, gap: 8), Density(stage: 0.86, gap: 7),
                          Density(stage: 0.8, gap: 6)]
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(Array(Density.all.enumerated()), id: \.offset) { _, density in page(density) }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 0) {
                        page(Density.all[0]).padding(.bottom, 44)
                        Color.clear.frame(height: 0).id("body.foot")
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onAppear { if scrollsToFoot { reader.scrollTo("body.foot", anchor: .bottom) } }
            }
            .padding(.bottom, -LogSurface.knobClearance)
        }
        .padding(.bottom, LogSurface.knobClearance)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(BBColor.text)
    }

    private func page(_ density: Density) -> some View {
        VStack(alignment: .leading, spacing: density.gap) {
            title
            stage(density.stage).padding(.top, -4)
            BBBodySay(face: TrainingArt.coach(model.coachID, "idle"), line: model.line)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: model.line))
                .accessibilityIdentifier("body.coachLine")
                .comicSlam(turned, delay: 0.3, scale: 1.06, angle: -1.5)
            cardio
            // b29 option A: weight · BMI · body fat in one strip; it opens the weight sheet as the weight tile did.
            Button { actions.weight() } label: { stats.contentShape(Rectangle()) }
                .buttonStyle(BBPressStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text(verbatim: copy("body.weight.hint")))
                .accessibilityIdentifier("body.record.weight")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible(), spacing: 9)], spacing: density.gap) {
                ForEach(model.records) { record in
                    BBBodyRecord(label: Text(verbatim: record.label), value: Text(verbatim: record.value),
                                 unit: record.unit.isEmpty ? nil : Text(verbatim: record.unit),
                                 change: record.change.map { Text(verbatim: $0) }, gold: record.gold,
                                 trace: record.trace,
                                 level: record.level.map { BBStrengthLevel(word: $0.word.map { Text(verbatim: copy($0)) }, lit: $0.lit) })
                        .accessibilityIdentifier("body.record." + record.id)
                }
            }
            muscles
        }
        .frame(maxWidth: 650)
        .padding(.horizontal, 16).padding(.top, 2)
        .frame(maxWidth: .infinity)
        // Without a scroll view around it the page is a container of its own, so an identifier set on a host
        // (a fixture's) never replaces the identifiers of the elements inside.
        .accessibilityElement(children: .contain)
    }

    // MARK: 1 · .title

    private var title: some View {
        HStack(spacing: 10) {
            Text(verbatim: copy("tab.body")).font(BBFont.face(.anton, 31, relativeTo: .largeTitle)).tracking(31 * 0.03)
                .bbLineBox(31, relativeTo: .largeTitle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button {
                // The figure spins round (TASK-031: the key's choice click; the coach's balloon slams after it).
                withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8)) { turned.toggle() }
            } label: {
                HStack(spacing: 7) {
                    BBOnboard.Icon(.turn, size: 17, stroke: 2.8)
                    Text(verbatim: copy("TURN"))
                }
            }
            .buttonStyle(BBButtonStyle(ghost: .init(height: 40, fontSize: 14, expands: false))).bbKeySound(.choice)
            .fixedSize()
            .accessibilityIdentifier("body.turn")
        }
        .frame(minHeight: 40)
    }

    // MARK: 2 · .stage

    private var praiseArt: Image { Image(model.female ? "body_female_praise" : "body_male_praise") }

    private func stage(_ scale: CGFloat) -> some View {
        let showGoal = !model.mood.isPraise
        // The goal (TURN) keeps the crowned first picture; the state shows today's picture.
        let today = BodyArt.art(model.mood, female: model.female, picture: model.picture)
        let front = turned ? BodyArt.praise(female: model.female) : today
        let mood = turned ? .praise : model.mood
        return BodyStageFit(
            scale: scale,
            figure: Image(front.name),
            figureLabel: Text(verbatim: copy(BodyArt.label(mood))),
            sign: front.width > 0 ? Text(verbatim: copy(BodyArt.signKey(mood))) : nil, signAnchor: front.sign, signWidth: front.width,
            sound: BodyArt.soundKey(mood).map { Text(verbatim: copy($0)) },
            goal: showGoal ? BBBodyGoal(
                image: turned ? Image(today.name) : praiseArt,
                label: Text(verbatim: copy(turned ? "body.goal.now" : "CLEAN WEEK"))) : nil,
            sticker: sticker(mood))
        .rotation3DEffect(.degrees(turned && !reduceMotion ? 360 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("body.figure")
    }

    private func sticker(_ mood: BodyModel.Mood) -> BBBodySticker {
        let line: String
        switch mood {
        case .asleep: line = copy("body.sticker.asleep_days", copy("Legs"), model.days)
        case .stone: line = copy("body.sticker.stone_days", copy("Legs"), model.days)
        case .upperOff: line = copy("body.sticker.upper_days", copy("Upper body"), model.days)
        case .vacation: line = copy("body.sticker.vacation_days", model.days)
        case .fresh: line = copy("body.sticker.fresh")
        case .praise: line = copy("body.sticker.praise")
        case .legsDone, .upperDone, .cardioDone, .record: line = copy("body.sticker." + mood.rawValue)
        case .onARoll: line = copy("body.sticker.onARoll_days", model.days)
        case .cardioDusty: line = copy("body.sticker.cardioDusty_days", model.days)
        }
        // The copy is "TITLE · detail": the title is lettered big, the detail under it.
        let parts = line.components(separatedBy: " · ")
        let head = parts.first ?? line
        let detail = parts.dropFirst().joined(separator: " · ")
        return BBBodySticker(title: Text(verbatim: head), detail: Text(verbatim: detail))
    }

    // MARK: b29 · the body numbers and the muscle map

    private var stats: some View {
        BBBodyStats(model.stats.map { stat in
            BBBodyStats.Column(label: Text(verbatim: stat.label), value: Text(verbatim: stat.value),
                               unit: stat.unit.isEmpty || stat.value == "—" ? nil : Text(verbatim: stat.unit),
                               change: stat.value == "—" ? nil : stat.change.map { Text(verbatim: $0) },
                               trace: stat.trace, minPad: stat.minPad)
        })
    }

    static func color(_ state: MuscleState) -> Color {
        switch state {
        case .recovering: Color(bbRGB: 0xFF8A80)
        case .ready: BBColor.lime
        case .dusty: Color(bbRGB: 0x8F8B80)
        case .never: BBColor.paper
        }
    }

    private var muscles: some View {
        let m = model.muscles
        return BBBodyMuscles(
            label: Text(verbatim: copy("body.muscles.title")),
            fills: m.states.mapValues(Self.color),
            front: Text(verbatim: copy("body.muscles.front")), back: Text(verbatim: copy("body.muscles.back")),
            keys: m.keys.map { state, names in
                BBBodyMuscles.Key(color: Self.color(state), title: Text(verbatim: copy("body.muscles.key." + state.rawValue)),
                                  names: names)
            },
            empty: m.isEmpty ? (Text(verbatim: copy("body.muscles.empty")), copy("body.muscles.empty.hint")) : nil)
        .accessibilityIdentifier("body.muscles")
    }

    // MARK: 4 · .darkcard.cardio

    private var cardio: some View {
        let goal = model.cardioGoal
        let done = goal > 0 && model.cardioMinutes >= goal
        // DECISION: yellow fills toward the weekly goal; the bar turns lime once the goal is met.
        let segments: [(fraction: Double, color: Color)] = goal > 0
            ? [(done ? 0 : Double(model.cardioMinutes) / Double(goal), BBColor.yellow), (done ? 1 : 0, BBColor.lime)]
            : []
        return BBBodyCardio(
            label: Text(verbatim: copy("CARDIO THIS WEEK")),
            minutes: Text(verbatim: TrainingNumber.count(model.cardioMinutes)),
            goal: Text(verbatim: goal > 0 ? copy("body.cardio.goal", TrainingNumber.count(goal)) : copy("body.cardio.min")),
            segments: segments)
        .accessibilityIdentifier("body.cardio")
    }
}

/// The production body art per state, with the point where each picture's blank sign hangs (fraction of the
/// 280 × 420 figure box) and the copy keys lettered on it. A state has several pictures (founder 2026-11-30): the first,
/// older one, and boardless variants `<first>_v2`, `_v3`, …; `pick` chooses today's.
enum BodyArt {
    struct Art { let name: String; let sign: UnitPoint; let width: CGFloat }
    /// The first picture of each state. Sign anchors measured on the production pictures
    /// (`assets/production/images/03_body`).
    static func art(_ mood: BodyModel.Mood, female: Bool) -> Art {
        func at(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> (UnitPoint, CGFloat) { (UnitPoint(x: x, y: y), w) }
        let spot: (UnitPoint, CGFloat)
        switch mood {
        case .praise: return praise(female: female)
        // The newer pictures carry no board: nothing is lettered on them.
        case .legsDone, .upperDone, .cardioDone, .record, .onARoll, .cardioDusty: spot = (.center, 0)
        case .asleep: spot = female ? at(0.50, 0.615, 50) : at(0.468, 0.642, 62)
        case .stone: spot = female ? at(0.495, 0.90, 40) : at(0.45, 0.885, 44)
        case .upperOff: spot = female ? at(0.65, 0.51, 36) : at(0.50, 0.50, 40)
        case .vacation: spot = at(0, 0, 0) // the stake sits under the sticker and the sound word: no lettering
        case .fresh: spot = female ? at(0.25, 0.67, 60) : at(0, 0, 0) // the male board sits under the sticker
        }
        return Art(name: name(mood, female: female), sign: spot.0, width: spot.1)
    }
    static func praise(female: Bool) -> Art {
        // The board sits under the sticker and the sound word: no lettering.
        Art(name: name(.praise, female: female), sign: .center, width: 0)
    }
    private static func name(_ mood: BodyModel.Mood, female: Bool) -> String {
        let names: [BodyModel.Mood: String] = [
            .praise: "praise", .asleep: "legs_asleep", .stone: "legs_stone", .upperOff: "upper_off", .vacation: "vacation",
            .fresh: "fresh_start", .legsDone: "praise_legs", .upperDone: "praise_upper", .cardioDone: "praise_cardio",
            .record: "praise_record", .onARoll: "praise_streak", .cardioDusty: "cardio_dusty"]
        return "body_\(female ? "female" : "male")_\(names[mood] ?? "praise")"
    }

    /// How many boardless variants each state has beside its first picture (the most seen states have the most).
    static func variants(_ mood: BodyModel.Mood) -> Int {
        switch mood {
        case .praise, .legsDone: 3
        case .upperDone, .asleep: 2
        case .fresh, .stone, .upperOff, .vacation, .cardioDone, .record, .onARoll, .cardioDusty: 1
        }
    }
    /// All of the state's pictures, the first one first. Variants carry no board: nothing is lettered on them (the
    /// sticker and the sound word still show).
    static func pictures(_ mood: BodyModel.Mood, female: Bool) -> [Art] {
        let first = art(mood, female: female)
        return [first] + (0..<variants(mood)).map { Art(name: first.name + "_v\($0 + 2)", sign: .center, width: 0) }
    }
    /// The picture at `index` (wrapped into range).
    static func art(_ mood: BodyModel.Mood, female: Bool, picture index: Int) -> Art {
        let all = pictures(mood, female: female)
        return all[((index % all.count) + all.count) % all.count]
    }
    /// Today's picture index for the state.
    static func picture(_ mood: BodyModel.Mood, day: Int) -> Int {
        pick(count: variants(mood) + 1, day: day, salt: BodyModel.Mood.allCases.firstIndex(of: mood) ?? 0)
    }

    /// The calendar day number of `date` (consecutive days differ by one, whatever the clock change).
    static func day(_ date: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0)),
                                to: calendar.startOfDay(for: date)).day ?? 0
    }
    /// DECISION: one picture per calendar day, the same all day. Days run in rounds of `count`: each round shows every
    /// picture once in a shuffled order (seeded by the round and `salt`), and a round never opens with the picture the
    /// last one closed on, so the same picture never shows two days running. Nothing is stored.
    static func pick(count: Int, day: Int, salt: Int = 0) -> Int {
        guard count > 1 else { return 0 }
        if count == 2 { return ((day + salt) % 2 + 2) % 2 } // two pictures simply take turns
        let round = day >= 0 ? day / count : -((-day - 1) / count) - 1 // rounded down, before day 0 too
        let position = day - round * count
        var order = shuffled(count, round: round, salt: salt)
        if position < 2, order[0] == shuffled(count, round: round - 1, salt: salt)[count - 1] { order.swapAt(0, 1) }
        return order[position]
    }
    private static func shuffled(_ count: Int, round: Int, salt: Int) -> [Int] {
        // SplitMix64: the same order on every device and every launch (Swift's own hashing is seeded per launch).
        var state = UInt64(bitPattern: Int64(round)) &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(bitPattern: Int64(salt)) &* 0xBF58_476D_1CE4_E5B9
        func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        var order = Array(0..<count)
        for i in stride(from: count - 1, to: 0, by: -1) { order.swapAt(i, Int(next() % UInt64(i + 1))) }
        return order
    }
    static func signKey(_ mood: BodyModel.Mood) -> String {
        switch mood {
        case .asleep: "body.sign.asleep"
        case .stone: "body.sign.stone"
        case .upperOff: "body.sign.upper_off"
        case .vacation: "body.sign.vacation"
        case .fresh: "body.sign.fresh"
        case .praise, .legsDone, .upperDone, .cardioDone, .record, .onARoll, .cardioDusty: "body.sign.praise"
        }
    }
    static func soundKey(_ mood: BodyModel.Mood) -> String? {
        switch mood {
        case .praise: "FLEX!"
        case .legsDone, .upperDone, .cardioDone, .record, .onARoll: "body.sfx." + mood.rawValue
        case .fresh: "body.sfx.fresh"
        default: "body.sfx.busted"
        }
    }
    static func label(_ mood: BodyModel.Mood) -> String { "body.figure." + mood.rawValue }
}

/// `BBBodyStage` (DesignSystem/Body.swift) at a smaller scale for the one-screen densities (TASK-026): the panel, the
/// figure, its sign and the positions shrink by `scale`; the goal inset, the sticker and their type keep the design's
/// size, and the sound word stays clear of the goal inset. At scale 1 it is the design's stage, point for point.
struct BodyStageFit: View {
    let scale: CGFloat
    let figure: Image
    let figureLabel: Text
    let sign: Text?
    var signAnchor: UnitPoint = UnitPoint(x: 0.468, y: 0.642)
    var signWidth: CGFloat = 80
    let sound: Text?
    let goal: BBBodyGoal?
    let sticker: BBBodySticker?

    var body: some View {
        let k = scale
        Color.clear
            .frame(maxWidth: .infinity).frame(height: 398 * k)
            .overlay { BBBodyPanel().padding(.top, 40 * k) }
            .overlay(alignment: .bottomLeading) {
                figure.resizable().scaledToFit().frame(width: 280 * k, height: 420 * k)
                    .shadow(color: BBColor.ink, radius: 0, x: 5, y: 4)
                    .overlay {
                        if let sign {
                            GeometryReader { box in
                                BBBodySign(sign, width: signWidth * k)
                                    .position(x: box.size.width * signAnchor.x, y: box.size.height * signAnchor.y)
                            }
                        }
                    }
                    .offset(x: -8 * k)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(figureLabel)
            }
            .overlay(alignment: .topLeading) {
                if let sound {
                    // The goal inset keeps its size, so a smaller stage moves the word down to stay under it.
                    BBSoundWord(sound, size: 34 * max(k, 0.88), angle: -8)
                        .offset(x: 214 * k, y: max(222 * k, 58 * k + 136)).accessibilityHidden(true)
                }
            }
            .overlay(alignment: .topTrailing) { goal?.offset(x: -4, y: 58 * k) }
            .overlay(alignment: .bottomTrailing) { sticker?.offset(x: -2, y: -26 * k) }
    }
}

extension EnvironmentValues {
    /// Screen fixtures (b29 A2, A3): open the BODY page scrolled to its foot.
    @Entry var bodyScrollsToFoot = false
}
