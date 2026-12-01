// SPDX-License-Identifier: AGPL-3.0-only
import BarkbellData
import CardEngine
import DesignSystem
import SwiftData
import SwiftUI

// MARK: - Shared shell

/// A result beat (`b3_*` `.pad`: padding 4 18 0, gap 12): the beats row, the content (scrolls when it must), and the
/// page action pinned 30 pt above the screen's bottom edge (`.next`: margin-top auto, margin-bottom 30).
struct ResultBeatPage<Content: View, Footer: View>: View {
    let beat: Int
    let caption: Text
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    BBBeats(current: beat, caption: caption).padding(.trailing, 46)
                    content()
                }
                .padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 16)
                .frame(maxWidth: 620).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            footer().padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 30)
                .frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }
}

// MARK: - Beat 1 · the workout (12A)

/// Display values for beat 1, formatted once (from the settled workout, or a fixture).
struct WorkoutBeatModel {
    struct Record { let name: String; let line: String; let previous: String? }
    var caption: String
    var title: String
    var time: String
    var sets: String
    var records: String
    var recordLabel: String
    var moved: String?
    var hippos: String?
    var prs: [Record]
    var cardio: String?
    /// "5 logged · 7 by plan" when sets were filled in from the plan at the finish (nil otherwise).
    var byPlan: String? = nil
}

struct WorkoutBeat: View {
    let result: CardWorkoutResult
    let weightUnit: String
    let next: () -> Void
    @Environment(CardStore.self) private var store
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var context

    var body: some View {
        WorkoutBeatSurface(model: model, next: next) {
            NextLoadChoice(workoutID: result.workoutID)
            CourtesyShareKey(model: shareCard) // TASK-017 Part E: share the best record of this workout.
        }
    }

    @Query private var profiles: [UserProfile]
    /// The share picture of this workout's first record (nil without a record: no share key).
    private var shareCard: ShareCardModel? {
        guard let pr = model.prs.first else { return nil }
        return .record(exercise: pr.name, line: pr.line.replacingOccurrences(of: " × ", with: " \(weightUnit) × "), coachID: profiles.first?.coachID ?? "mack",
                       copy: TrainingCopy(locale: locale))
    }

    private var summary: WorkoutSummary { result.score.workout }
    private var work: [WorkoutSet] { summary.sets.filter { !$0.warmup } }

    private var model: WorkoutBeatModel {
        let sec = Int(max(0, summary.end.timeIntervalSince(summary.start)))
        let time = sec >= 3600 ? String(format: "%d:%02d:%02d", sec / 3600, sec / 60 % 60, sec % 60)
            : String(format: "%d:%02d", sec / 60, sec % 60)
        let records = work.filter(\.personalRecord)
        let volume = work.reduce(0) { $0 + max(0, $1.weightKg) * Double(max(0, $1.reps)) + max(0, $1.extraVolumeKg ?? 0) }
        let weekday = summary.start.formatted(.dateTime.weekday(.abbreviated).locale(locale)).uppercased(with: locale)
        let cardio = summary.cardio.reduce(0) { $0 + max(0, $1.minutes) }
        // DECISION: one hippo is a rounded 1,500 kg; shown from one hippo up, whole hippos from ten.
        let hippoCount = volume / 1500
        return WorkoutBeatModel(
            caption: weekday + " · " + rewardText("THE WORKOUT", locale),
            title: title + ":",
            time: time,
            sets: rewardNumber(Double(work.count), locale),
            records: rewardNumber(Double(records.count), locale),
            recordLabel: rewardText(records.count == 1 ? "New PR" : "New PRs", locale),
            moved: volume > 0 ? rewardText("%@ moved", locale, mass(volume)).uppercased(with: locale) : nil,
            hippos: hippoCount >= 1 ? rewardText("%@ full-grown hippos", locale, rewardNumber(hippoCount, locale, decimals: hippoCount < 10 ? 1 : 0)) : nil,
            prs: records.prefix(3).map { set in
                .init(name: exerciseName(set.exerciseID), line: "\(massValue(set.weightKg)) × \(set.reps)",
                      previous: previousBest(set.exerciseID).map { rewardText("Last time: %@", locale, $0) })
            },
            cardio: cardio > 0 ? rewardText("%@ min of cardio", locale, rewardNumber(cardio, locale)) : nil,
            byPlan: result.filledSets > 0
                ? rewardText("%@ logged · %@ by plan", locale, rewardNumber(Double(result.loggedSets), locale),
                             rewardNumber(Double(result.filledSets), locale)) : nil)
    }

    private var title: String {
        switch result.name {
        case "Lower Body": return rewardText("Lower body", locale)
        case "Upper Body": return rewardText("Upper body", locale)
        case "Sample workout": return rewardText("Sample workout", locale)
        default: return result.name
        }
    }

    private func pounds(_ kg: Double) -> Double {
        weightUnit == "lb" ? Measurement(value: kg, unit: UnitMass.kilograms).converted(to: .pounds).value : kg
    }
    private func massValue(_ kg: Double) -> String {
        let v = pounds(kg)
        return rewardNumber(v, locale, decimals: 1)
    }
    private func mass(_ kg: Double) -> String { "\(massValue(kg)) \(weightUnit)" }

    private func exerciseName(_ id: String) -> String {
        if let exercise = store.exercises[id] {
            return exercise.text(locale.language.languageCode?.identifier == "es" ? .spanish : .english).name.sentenceCased(locale)
        }
        return rewardText("Exercise", locale)
    }

    /// The best finished work set of this exercise in the latest earlier session that has one.
    private func previousBest(_ exerciseID: String) -> String? {
        let start = summary.start
        var query = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.endedAt != nil && $0.startedAt < start },
                                                    sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        query.fetchLimit = 24
        guard let sessions = try? context.fetch(query) else { return nil }
        for session in sessions {
            let sets = (session.entries ?? []).filter { $0.exerciseID == exerciseID }
                .flatMap { $0.sets ?? [] }
                .filter { !$0.isWarmup && !$0.isFailed && $0.completedAt != nil && !$0.isFilledFromPlan && $0.kg > 0 }
            if let best = sets.max(by: { ($0.kg, $0.reps) < ($1.kg, $1.reps) }) {
                return "\(massValue(best.kg)) × \(best.reps)"
            }
        }
        return nil
    }
}

/// 12A laid out from `b3_detail_result.html` (right phone).
struct WorkoutBeatSurface<Ask: View>: View {
    let model: WorkoutBeatModel
    let next: () -> Void
    @ViewBuilder var ask: () -> Ask
    @Environment(\.locale) private var locale

    var body: some View {
        ResultBeatPage(beat: 1, caption: Text(verbatim: model.caption)) {
            doneHead
            stats.padding(.top, 4)
            if let byPlan = model.byPlan {
                // Sets filled in from the plan count, and say so in one quiet line under the stats.
                Text(verbatim: byPlan).font(BBFont.face(.barlow(800), 14, relativeTo: .footnote)).tracking(bbTracking(0.1, 14))
                    .textCase(.uppercase).foregroundStyle(BBColor.dim)
                    .frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.top, 2)
                    .accessibilityIdentifier("reward.workout.byPlan")
            }
            if let moved = model.moved { ton(moved) }
            ForEach(Array(model.prs.enumerated()), id: \.offset) { _, pr in prRow(pr) }
            if let cardio = model.cardio {
                Text(verbatim: cardio).font(BBFont.face(.barlow(700), 17, relativeTo: .body)).foregroundStyle(BBColor.soft)
            }
            ask().padding(.top, 10)
        } footer: {
            Button(action: next) { Text(verbatim: rewardText("See your score", locale)) }
                .buttonStyle(BBActionButtonStyle())
                .accessibilityIdentifier("reward.workout.next")
        }
    }

    // `.done-h h1`: Anton 60 / .95, .01em, two lines; `mark` lime, padding 0 8, −2°, 4 4 black drop.
    // `.sfx` CLANG! 40 pt, +9°, right 4, top 4 (top 12 here, clear of the close key).
    private var doneHead: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: model.title)
                .font(BBFont.face(.anton, 60, relativeTo: .largeTitle)).tracking(bbTracking(0.01, 60)).textCase(.uppercase)
                .lineLimit(1).minimumScaleFactor(0.5).fixedSize(horizontal: false, vertical: true)
                .frame(height: 57, alignment: .leading)
                .padding(.trailing, 110)
            Text("DONE.")
                .font(BBFont.face(.anton, 60, relativeTo: .largeTitle)).tracking(bbTracking(0.01, 60)).textCase(.uppercase)
                .foregroundStyle(BBColor.ink)
                .padding(.horizontal, 8)
                .frame(height: 62.1)
                .background(BBColor.lime)
                .background(Color.black.offset(x: 4, y: 4))
                .rotationEffect(.degrees(-2))
                .padding(.top, -2.5).padding(.bottom, -5.1)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 114, maxHeight: 114, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            // 8 pt lower than the CSS `top: 4px`: the result's close key (not in the mockup) sits above this corner.
            BBSoundWord(Text("CLANG!"), size: 40, angle: 9).padding(.top, 12).padding(.trailing, 4).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // `.paper.dots.stats`: three columns, padding 16 6 14, −0.7°; Anton 46 / 1 over Barlow 800 13 .14em `#4A4536`;
    // 2.5 pt dashed `rgba(9,9,11,.35)` rules between columns.
    private var stats: some View {
        HStack(spacing: 0) {
            stat(model.time, rewardText("Time", locale), rule: false)
            stat(model.sets, rewardText("Work sets", locale), rule: true).accessibilityIdentifier("reward.workout.sets")
            stat(model.records, model.recordLabel, rule: true)
        }
        .padding(.top, 16 + 3).padding(.bottom, 14 + 3).padding(.horizontal, 6 + 3)
        .onbPaper(radius: 14, dots: true)
        .rotationEffect(.degrees(-0.7))
    }

    private func stat(_ value: String, _ label: String, rule: Bool) -> some View {
        VStack(spacing: 0) {
            Text(verbatim: value).font(BBFont.face(.anton, 46, relativeTo: .largeTitle)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true).frame(height: 46)
            Text(verbatim: label).font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(bbTracking(0.14, 13))
                .textCase(.uppercase).foregroundStyle(BBColor.paperInk).lineLimit(1).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
                .frame(height: 19.2) // the paper's own line box (Barlow 16, normal) holds the inline label
                .offset(y: 3) // …on the parent's baseline, which sits lower than the label's own centre
        }
        .foregroundStyle(BBColor.ink)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .leading) {
            if rule {
                Rectangle().fill(.clear).frame(width: 2.5)
                    .overlay(Path { p in p.move(to: CGPoint(x: 1.25, y: 0)); p.addLine(to: CGPoint(x: 1.25, y: 80)) }
                        .stroke(BBColor.ink.opacity(0.35), style: StrokeStyle(lineWidth: 2.5, dash: [7.5, 7.5])))
                    .clipped()
            }
        }
        .accessibilityElement(children: .combine)
    }

    // `.ton`: padding 10 0 6; Anton 38 / 1.05 .02em; Barlow 700 17 `#D4D5DD` with the lime `i`.
    private func ton(_ moved: String) -> some View {
        VStack(spacing: 0) {
            Text(verbatim: moved).font(BBFont.face(.anton, 38, relativeTo: .title)).tracking(bbTracking(0.02, 38))
                .lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true).frame(height: 39.9)
            if let hippos = model.hippos {
                (Text(verbatim: rewardText("That's about", locale) + " ").foregroundColor(BBColor.soft)
                 + Text(verbatim: hippos).foregroundColor(BBColor.lime)
                 + Text(verbatim: ".").foregroundColor(BBColor.soft))
                    .font(BBFont.face(.barlow(700), 17, relativeTo: .body))
                    .multilineTextAlignment(.center).frame(minHeight: 20)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 10).padding(.bottom, 6)
        .accessibilityElement(children: .combine)
    }

    // `.prrow`: auto / 1fr, gap 12. "NEW PR!" is `.sfx` lettering in Barlow 600 34 (the `.prrow span` rule wins the
    // cascade), −7°; name Barlow 800 19 / 1.1 .02em; previous Barlow 600 15 dim.
    private func prRow(_ pr: WorkoutBeatModel.Record) -> some View {
        HStack(alignment: .center, spacing: 12) {
            BBStrokedLettering(Text("NEW PR!"), face: .barlow(600), size: 34, fill: BBColor.yellow, stroke: 2,
                               drop: CGSize(width: 3, height: 3))
                .rotationEffect(.degrees(-7))
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: pr.name + " · " + pr.line).font(BBFont.face(.barlow(800), 19, relativeTo: .body))
                    .tracking(bbTracking(0.02, 19)).fixedSize(horizontal: false, vertical: true).frame(minHeight: 20.9)
                if let previous = pr.previous {
                    Text(verbatim: previous).font(BBFont.face(.barlow(600), 15, relativeTo: .subheadline))
                        .foregroundStyle(BBColor.dim).frame(height: 18)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Beat 2 · the score (12B)

/// Display values for beat 2.
struct PayoutModel {
    struct Hand { let card: CardEngine.Card; let punch: String; let fired: Bool }
    var headline: String
    var hand: [Hand]
    var points: String
    var boost: String
    var boostLive: Bool
    var cards: String
    var why: [(text: String, bold: Bool)]
    var finalScore: Double
    var tierName: String
    var toNext: String?
    var tierBefore: Double
    var tierAfter: Double
    /// Running totals after each card lands (for the count-up), in hand order.
    var steps: [Double]
    var base: Double
}

struct PayoutBeat: View {
    let result: CardWorkoutResult
    let next: () -> Void
    @Environment(\.locale) private var locale
    var score: ScoreBreakdown { result.score }

    var body: some View { PayoutSurface(model: model, next: next) }

    private var model: PayoutModel {
        let hits = score.contributions.filter { $0.results.contains { $0.status == .fired && $0.stacks > 0 } }.count
        let headline = hits == 3 ? "All three cards hit." : hits == 0 ? "Your workout pays out." : hits == 1 ? "One card hit." : "Two cards hit."
        var why: [(String, Bool)] = [(rewardNumber(score.base, locale), true), (" " + rewardText("from the workout", locale), false)]
        for part in score.contributions {
            let flat = part.results.filter { $0.status == .fired }.filter {
                [.flat, .baseFraction, .cardioFraction].contains($0.effect.kind)
            }.reduce(0) { $0 + $1.operand }
            if flat > 0 {
                why += [(" + ", false), (rewardNumber(flat, locale), true),
                        (" " + rewardText("from %@", locale, rewardName(part.equipped.card.name, locale)), false)]
            }
        }
        why.append((".", false))
        if score.add == 0 { why.append((" " + rewardText("No boost cards in today’s deck.", locale), false)) }
        var flat = 0.0, additive = 0.0, multiplier = 1.0
        var steps: [Double] = []
        for part in score.contributions {
            for hit in part.results where hit.status == .fired && hit.stacks > 0 {
                switch hit.effect.kind {
                case .flat, .baseFraction, .cardioFraction: flat += hit.operand
                case .add: additive += hit.operand
                case .times: multiplier *= hit.operand
                case .extraPack, .upgradePack: break
                }
            }
            steps.append(ScoreEngine.final(base: score.base, flat: flat, add: additive, times: multiplier))
        }
        let tier = WeeklyTier.current(points: result.weeklyAfter)
        let nextTier = WeeklyTier(rawValue: tier.rawValue + 1)
        return PayoutModel(
            headline: rewardText(headline, locale),
            hand: score.contributions.map { part in
                let fired = part.results.filter { $0.status == .fired && $0.stacks > 0 }
                return .init(card: part.equipped.card, punch: punch(fired), fired: !fired.isEmpty)
            },
            points: rewardNumber(score.base + score.flat, locale),
            boost: (1 + score.add).formatted(.number.precision(.fractionLength(1...2)).locale(locale)),
            boostLive: score.add > 0,
            cards: score.times.formatted(.number.precision(.fractionLength(1...2)).locale(locale)),
            why: why, finalScore: score.final,
            tierName: rewardText(Self.tierName(tier), locale),
            toNext: nextTier.map { rewardText("%@ to %@", locale, rewardNumber($0.threshold - result.weeklyAfter, locale), rewardText(Self.tierName($0), locale)) },
            tierBefore: WeeklyTier.progress(points: result.weeklyBefore),
            tierAfter: WeeklyTier.progress(points: result.weeklyAfter),
            steps: steps, base: score.base)
    }

    private func punch(_ fired: [EffectResult]) -> String {
        let values = fired.map { hit -> String in
            let number = hit.operand.formatted(.number.precision(.fractionLength(hit.effect.kind == .flat ? 0...0 : 1...2)).locale(locale))
            switch hit.effect.kind {
            case .flat, .baseFraction, .cardioFraction: return "+" + rewardNumber(hit.operand, locale)
            case .add: return "+" + number + "×"
            case .times: return "×" + number
            case .extraPack, .upgradePack: return rewardText("Pack bonus", locale)
            }
        }
        return values.isEmpty ? rewardText("No trigger", locale) : values.joined(separator: " ")
    }

    static func tierName(_ tier: WeeklyTier) -> String {
        switch tier {
        case .bronze: "Bronze Warmup"; case .silver: "Silver Lifter"; case .gold: "Gold Squatter"
        case .platinum: "Platinum Hound"; case .diamond: "Diamond Beast"; case .legend: "Apex Alpha"
        }
    }
}

/// 12B laid out from `b3_result_score.html` (left phone). Cards pop one by one as the total counts up, each with a
/// small FX pop behind it; BOOM! punches in with the final number. Reduce Motion shows the final state.
struct PayoutSurface: View {
    let model: PayoutModel
    let next: () -> Void
    var animate = true
    @Environment(\.locale) private var locale
    @BBReduceMotionApp private var reduceMotion
    @State private var shown = 0
    @State private var total = 0.0
    @State private var tier = 0.0
    @State private var boom = 0
    @SoundFX private var effects

    var body: some View {
        ResultBeatPage(beat: 2, caption: Text(verbatim: rewardText("YOUR DECK PAYS OUT", locale))) {
            BBParagraph([BBRun(model.headline, .anton, 34, color: BBColor.text, tracking: 0.01, uppercase: true)], lineHeight: 1,
                        relativeTo: .largeTitle)
                .accessibilityAddTraits(.isHeader)
            if !model.hand.isEmpty { hand.padding(.top, 2) }
            equation.padding(.top, 14)
            why
            totalBlock.padding(.top, 30)
            tierCard.padding(.top, 8)
        } footer: {
            Button(action: next) { Text(verbatim: rewardText("Grab your loot", locale)) }
                .buttonStyle(BBActionButtonStyle())
                .accessibilityIdentifier("reward.payout.next")
        }
        .task { await play() }
        .onDisappear { effects.stopCountUp() }
    }

    private var settled: Bool { reduceMotion || !animate }

    /// TASK-021: each leg of the count-up ticks for as long as its animation runs; the final stamp lands with BOOM!.
    /// Reduce Motion (no count-up): the stamp once, no ticks.
    private func play() async {
        effects.prepare([.scoreTick, .stamp])
        guard !settled else {
            shown = model.hand.count; total = model.finalScore; tier = model.tierAfter; boom = 1
            effects.cue(.resultStamp)
            return
        }
        tier = model.tierBefore
        total = model.base
        for i in model.hand.indices {
            try? await Task.sleep(for: .milliseconds(i == 0 ? 260 : 330))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { shown = i + 1 }
            withAnimation(.easeOut(duration: 0.3)) { total = model.steps.indices.contains(i) ? model.steps[i] : total }
            effects.countUp(over: 0.3, reduceMotion: false)
        }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.6)) { total = model.finalScore; tier = model.tierAfter }
        effects.countUp(over: 0.6, reduceMotion: false)
        boom += 1
        // DECISION: "the result screen's final stamp" is BOOM! landing on the total (the payout beat); it plays with
        // the picture, over the last leg's quiet ticks.
        effects.cue(.resultStamp)
    }

    // `.hand`: 172 pt; cards 98 × 138 (radius 10, 3 pt ink border, 2.5 pt trait outline, 4 5 drop) at left 8 / 118 /
    // 228, top 6 (the middle one −2, raised), −8° / 0 / 8°; the yellow multiplier tag hangs 14 pt below, −3°.
    private var hand: some View {
        let slots: [(x: CGFloat, y: CGFloat, angle: Double)] = {
            switch model.hand.count {
            case 1: return [(134, -2, 0)]
            case 2: return [(63, 6, -6), (173, 6, 6)]
            default: return [(8, 6, -8), (118, -2, 0), (228, 6, 8)]
            }
        }()
        return ZStack(alignment: .topLeading) {
            BBFXBackdrop(BBCardFX(rarity: .common, intensity: 0.7), center: UnitPoint(x: 0.5, y: 0.45))
                .frame(height: 190).padding(.horizontal, -18).opacity(0.85)
            ForEach(Array(model.hand.enumerated()), id: \.element.card.id) { i, item in
                let slot = slots[min(i, slots.count - 1)]
                let on = shown > i
                ZStack {
                    if on && item.fired {
                        BBJaggedBurst(points: 12, seed: UInt64(i + 4), depth: 0.22)
                            .fill(BBFX.traitInk(item.card.trait.fx).opacity(0.28))
                            .overlay(BBJaggedBurst(points: 12, seed: UInt64(i + 4), depth: 0.22).stroke(BBColor.ink, lineWidth: 2.5))
                            .frame(width: 150, height: 150)
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                    handCard(item)
                }
                .frame(width: 98, height: 138)
                .rotationEffect(.degrees(slot.angle))
                .scaleEffect(on || settled ? 1 : 0.82)
                .opacity(on || settled ? 1 : 0.18)
                .offset(x: slot.x, y: slot.y)
                .zIndex(i == 1 ? 2 : 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(rewardName(item.card.name, locale) + ", " + item.punch)
            }
        }
        .frame(height: 172, alignment: .topLeading)
    }

    private func handCard(_ item: PayoutModel.Hand) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        return CardArt(card: item.card)
            .frame(width: 98, height: 138)
            .clipShape(shape)
            .overlay(shape.strokeBorder(BBColor.ink, lineWidth: 3))
            .background(shape.fill(Color.black).offset(x: 4, y: 5))
            .overlay(shape.inset(by: -1.25).stroke(BBFX.traitInk(item.card.trait.fx), lineWidth: 2.5))
            .overlay(alignment: .bottom) {
                Text(verbatim: item.punch).font(BBFont.face(.anton, 22, relativeTo: .title3)).foregroundStyle(BBColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true).frame(height: 22)
                    .padding(.top, 3 + 2.5).padding(.bottom, 4 + 2.5).padding(.horizontal, 9 + 2.5)
                    .bbBox(0, fill: item.fired ? BBColor.yellow : BBColor.chip, border: BBColor.ink, width: 2.5,
                           shadow: CGSize(width: 2, height: 3), shadowColor: .black)
                    .fixedSize()
                    .rotationEffect(.degrees(-3))
                    .offset(y: 14)
            }
    }

    // `.eq`: 1.25fr auto .9fr auto .9fr, gap 5; `×` Anton 24 dim.
    private var equation: some View {
        BBFrColumnsWeighted(weights: [1.25, 0, 0.9, 0, 0.9], spacing: 5) {
            BBEqTile(label: Text(verbatim: rewardText("Points", locale)), value: Text(verbatim: model.points), tone: .points)
            op
            BBEqTile(label: Text(verbatim: rewardText("Boost", locale)), value: Text(verbatim: model.boost), tone: model.boostLive ? .live : .idle)
            op
            BBEqTile(label: Text(verbatim: rewardText("Cards", locale)), value: Text(verbatim: model.cards), tone: .cards)
        }
        .modifier(OpSpacing())
    }

    private var op: some View {
        Text(verbatim: "×").font(BBFont.face(.anton, 24, relativeTo: .title2)).foregroundStyle(BBColor.dim)
            .fixedSize().frame(height: 66.9).accessibilityHidden(true)
    }

    // `.why`: Barlow 600 14 / 1.3 dim, centred; numbers 700 `#E6E6EC`.
    private var why: some View {
        model.why.reduce(Text(verbatim: "")) { text, run in
            text + Text(verbatim: run.text)
                .font(BBFont.face(.barlow(run.bold ? 700 : 600), 14, relativeTo: .subheadline))
                .foregroundColor(run.bold ? BBColor.bright : BBColor.dim)
        }
        .lineSpacing(14 * 1.3 - 16.8)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
    }

    // `.total`: Anton 82 / .95 lime with a 5 6 black text shadow; BOOM! 40 pt at left 2, top −40, −10°.
    private var totalBlock: some View {
        CountedScore(value: total, locale: locale)
            .font(BBFont.face(.anton, 82, relativeTo: .largeTitle)).tracking(bbTracking(0.01, 82))
            .foregroundStyle(BBColor.lime)
            .lineLimit(1).minimumScaleFactor(0.5).fixedSize(horizontal: false, vertical: true)
            .background(
                CountedScore(value: total, locale: locale)
                    .font(BBFont.face(.anton, 82, relativeTo: .largeTitle)).tracking(bbTracking(0.01, 82))
                    .foregroundStyle(Color.black).lineLimit(1).minimumScaleFactor(0.5).fixedSize(horizontal: false, vertical: true).offset(x: 5, y: 6))
            .frame(maxWidth: .infinity).frame(height: 77.9)
            .overlay(alignment: .topLeading) {
                BBFXSoundWord(Text("BOOM!"), fx: BBCardFX(rarity: .rare, intensity: 0.5),
                              reveal: boom > 0 ? BBFXTime.settled : 0, size: 40, angle: -10)
                    .modifier(BoomPunch(trigger: boom, settled: settled))
                    .offset(x: 2, y: -40)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: rewardText("Final score: %@", locale, rewardNumber(model.finalScore, locale))))
    }

    // `.darkcard.tier`: padding 13 14 15; Anton 19 .04em yellow; Barlow 700 14 .04em `#CFD0D8`; the striped bar 8 below.
    private var tierCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: model.tierName).font(BBFont.face(.anton, 19, relativeTo: .title3)).tracking(bbTracking(0.04, 19))
                    .textCase(.uppercase).foregroundStyle(BBColor.yellow)
                Spacer(minLength: 6)
                if let toNext = model.toNext {
                    Text(verbatim: toNext).font(BBFont.face(.barlow(700), 14, relativeTo: .subheadline)).tracking(bbTracking(0.04, 14))
                        .foregroundStyle(BBColor.steel).multilineTextAlignment(.trailing)
                }
            }
            .frame(minHeight: 28)
            BBTierBar(progress: tier)
        }
        .padding(.top, 13 + 1.5).padding(.horizontal, 14 + 1.5).padding(.bottom, 15 + 1.5)
        .bbBox(16, fill: BBColor.card, border: BBColor.line, width: 1.5)
        .accessibilityElement(children: .combine)
    }
}

/// Gives the `×` operators of the score sum their own width (the weighted row treats them as nearly zero-weight).
private struct OpSpacing: ViewModifier {
    func body(content: Content) -> some View { content }
}

/// BOOM! punches in when the count-up ends (instantly visible when settled).
private struct BoomPunch: ViewModifier {
    let trigger: Int
    let settled: Bool
    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: settled ? 1.0 : 0.0, trigger: trigger) { view, s in
                view.scaleEffect(max(0.01, s)).opacity(s > 0.01 ? 1 : 0)
            } keyframes: { _ in
                if settled || trigger == 0 {
                    LinearKeyframe(settled ? 1.0 : 0.0, duration: 0.01)
                } else {
                    CubicKeyframe(1.4, duration: 0.09)
                    CubicKeyframe(0.94, duration: 0.12)
                    CubicKeyframe(1.0, duration: 0.12)
                }
            }
    }
}

private struct CountedScore: View, Animatable {
    var value: Double
    let locale: Locale
    var animatableData: Double { get { value } set { value = newValue } }
    var body: some View { Text(verbatim: rewardNumber(value, locale)).monospacedDigit() }
}

/// Reduce Motion as the app reads it (the design system's own wrapper is internal to the package).
@propertyWrapper struct BBReduceMotionApp: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    var wrappedValue: Bool { system }
}

extension String {
    /// "barbell squat" → "Barbell squat" (the catalogue stores names in lower case).
    func sentenceCased(_ locale: Locale) -> String {
        guard let first else { return self }
        return String(first).uppercased(with: locale) + dropFirst()
    }
}
