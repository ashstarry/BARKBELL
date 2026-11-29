// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import DesignSystem

// MARK: - the skip moment (b7_skip_cardio.html, left phone)

/// A full-screen comic panel: the coach in front of his week-plan board, "PFFT." and the FINE. I'LL GUESS. burst,
/// then the three assumptions on paper slips and the way out. Positions are the prototype's, measured from the
/// bottom of the status bar (the mockup's 48 pt row) so they keep their place on every phone.
struct SetupSkip: View {
    var setup: TrainingSetup
    var next: () -> Void
    @Environment(\.locale) private var locale
    private var copy: TrainingCopy { .init(locale: locale) }

    var body: some View {
        GeometryReader { screen in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: max(0, 452 - 48))
                    assumed
                    Spacer(minLength: 20)
                    OnboardingAction(title: copy.text("Show me my week"), action: next)
                        .accessibilityIdentifier("onboarding.skip.next")
                }
                .padding(.horizontal, 18).padding(.bottom, 26)
                .frame(minHeight: screen.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(alignment: .topLeading) { panel(safeTop: screen.safeAreaInsets.top) }
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }

    /// The comic panel in screen coordinates: mockup y − 48 + the status bar height.
    private func panel(safeTop: CGFloat) -> some View {
        let top = safeTop - 48
        return GeometryReader { box in
            ZStack(alignment: .topLeading) {
                BBColor.background
                Color(bbRGB: 0x070709).opacity(0.55)
                TrainingArt.asset("bg_plan_board").scaledToFit().frame(width: 384)
                    .opacity(0.9)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.62), .init(color: .clear, location: 0.96)],
                                         startPoint: .top, endPoint: .bottom))
                    .offset(x: -6, y: 44 + top)
                TrainingArt.coach(setup.coachID, "idle").scaledToFit().frame(width: 352, height: 352)
                    .shadow(color: BBColor.ink, radius: 0, x: -6, y: 5)
                    .rotationEffect(.degrees(7))
                    .offset(x: box.size.width + 104 - 352, y: 34 + top)
                BBOnboard.Burst(angle: -8, shadowOffset: CGSize(width: 8, height: 10)) {
                    BurstLabel(text: Self.breakAfterFirstSentence(copy.text("FINE. I’LL GUESS.")), size: 40,
                               lineHeight: 0.96, maxHeight: 150)
                        .padding(.horizontal, 46)
                }
                .frame(width: 276, height: 196).offset(x: -14, y: 204 + top)
                BBSoundWord(Text(verbatim: copy.text("PFFT.")), color: .white, size: 46, angle: -12)
                    .offset(x: 24, y: 126 + top)
            }
            .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: copy.text("FINE. I’LL GUESS.")))
        .accessibilityAddTraits(.isHeader)
    }

    /// The mockups break these bursts after the first sentence (`<br>`).
    static func breakAfterFirstSentence(_ s: String) -> String {
        guard let r = s.range(of: ". ") else { return s }
        return s.replacingCharacters(in: r, with: ".\n")
    }

    private var assumed: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: copy.text("HERE’S WHAT I ASSUMED")).onbType(.barlow(800), 13, tracking: 0.18)
                .foregroundStyle(BBColor.lime).padding(.bottom, 10)
            ForEach(Array([copy.text("Full body, 3 days a week"), copy.text("Big gym, no cardio"),
                           copy.text("Light start. Day one fixes it.")].enumerated()), id: \.offset) { n, note in
                HStack(spacing: 10) {
                    BBOnboard.Icon(.check, size: 20, stroke: 3.4)
                    Text(verbatim: note).onbType(.anton, 21, tracking: 0.03, lineHeight: 1.05, upper: true)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(BBColor.ink)
                .padding(.horizontal, 13 + 3).padding(.top, 9 + 3).padding(.bottom, 10 + 3)
                .bbBox(12, fill: BBColor.paper, border: BBColor.ink, width: 3, shadow: CGSize(width: 4, height: 5), shadowColor: .black)
                .rotationEffect(.degrees([-1.4, 1, -0.7][n]))
                .padding(.leading, n == 1 ? 14 : 0)
                .padding(.bottom, 10)   // CSS 11; each slip measures ~1.3 pt taller here than in Chrome
            }
            later.padding(.top, 4)
        }
    }

    private var later: some View {
        let place = copy.text("Coach & Settings")
        let line = copy.text("Change it later in %@.", place)
        let parts = line.components(separatedBy: place)
        let text = parts.count == 2
            ? Text(verbatim: parts[0]) + Text(verbatim: place).foregroundColor(BBColor.lime).underline(true, color: BBColor.lime) + Text(verbatim: parts[1])
            : Text(verbatim: line)
        return text.onbType(.barlow(700), 15, lineHeight: 1.25).foregroundStyle(BBOnboard.Ink.later)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - 04C the week reveal (b6_week_chill.html, left phone)

struct SetupWeek: View {
    @Binding var setup: TrainingSetup
    var days: [TrainingDay]
    var resuming: Bool
    var update: () -> Void
    var finish: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @SoundFX private var effects
    /// TASK-024: the week has been built in front of the user (the days slam in, the burst pops, the packs drop).
    @State private var built = false
    @State private var burst = false
    @State private var packsIn = false
    @State private var cardOut = false
    private var copy: TrainingCopy { .init(locale: locale) }
    /// Workouts in calendar order, Monday first, like the week strip on the previous page.
    private var workouts: [TrainingDay] {
        days.filter { !$0.exercises.isEmpty }.sorted { isoDay($0.date) < isoDay($1.date) }
    }
    private func isoDay(_ date: Date) -> Int { (Calendar(identifier: .gregorian).component(.weekday, from: date) + 5) % 7 }
    private var columns: Int { typeSize.isAccessibilitySize ? 1 : 2 }
    /// TASK-029: three rows of days (five or six sessions) take the tighter cards and gaps, so the page and the
    /// gift tray still fit one screen at 393 × 852 in both languages.
    private var compact: Bool { (workouts.count + columns - 1) / columns >= 3 }

    var body: some View {
        // TASK-029: the gift tray takes all the height between the cardio line and the key (no dead band).
        OnboardingPage(horizontal: 18, minGap: 4, fills: !resuming) {
            Text(verbatim: copy.text("DONE. HERE IT IS.")).onbType(.barlow(800), 13, tracking: 0.16)
                .foregroundStyle(BBColor.lime)
            headline.padding(.top, 4)
                .overlay(alignment: .bottomTrailing) { builtBurst.offset(x: 4, y: 14) }
                .zIndex(1)
            sessions.padding(.top, compact ? 10 : 16)
            dose.padding(.top, compact ? 12 : 18)
            restLine.padding(.top, compact ? 10 : 14)
            if !resuming { gift.padding(.top, compact ? 10 : 14) }
        } footer: {
            OnboardingAction(title: resuming ? copy.text("Save my week") : copy.text("Rip them open"), action: finish)
                .disabled(workouts.isEmpty).padding(.top, resuming ? 4 : compact ? 12 : 14)
                .accessibilityIdentifier("onboarding.week.finish")
        }
        .task { await buildIn() }
    }

    /// The moment the plan appears: `.planBuilt`, the days slam in one after another (50 ms apart), BUILT! pops for
    /// 0.7 s, then the gift's packs drop in (`.packDropped`) and a card slides up out of the top pack. Nothing here
    /// holds the hand: every key works from the first frame. Reduce Motion: the same beats as short cross-fades.
    private func buildIn() async {
        guard !built else { return }
        effects.cue(.planBuilt)
        try? await Task.sleep(for: .milliseconds(30))   // one frame in the start pose, so the slam is seen
        withAnimation(reduced ? .easeOut(duration: 0.2) : nil) { built = true }
        try? await Task.sleep(for: .milliseconds(260))
        withAnimation(reduced ? .easeOut(duration: 0.15) : .spring(response: 0.24, dampingFraction: 0.5)) { burst = true }
        guard !resuming else {
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation(.easeIn(duration: 0.15)) { burst = false }
            return
        }
        try? await Task.sleep(for: .milliseconds(240))
        effects.cue(.packDropped)
        withAnimation(reduced ? .easeOut(duration: 0.2) : .spring(response: 0.32, dampingFraction: 0.62)) { packsIn = true }
        try? await Task.sleep(for: .milliseconds(460))
        withAnimation(.easeIn(duration: 0.15)) { burst = false }
        withAnimation(reduced ? .easeOut(duration: 0.2) : .spring(response: 0.4, dampingFraction: 0.6)) { cardOut = true }
    }

    /// BUILT!: the burst sticker over the end of the headline, for a moment.
    private var builtBurst: some View {
        BBOnboard.Burst(fill: BBColor.yellow, angle: -9, shadowOffset: CGSize(width: 5, height: 6)) {
            BurstLabel(text: copy.text("week.built.burst"), size: 24, lineHeight: 1, maxHeight: 40)
                .padding(.horizontal, 22)
        }
        .frame(width: 126, height: 84)
        .scaleEffect(burst || reduced ? 1 : 0.3)
        .rotationEffect(.degrees(burst || reduced ? 0 : -20))
        .opacity(burst ? 1 : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// `h1` 44 / .98 with the last sentence in the tilted lime `mark`.
    private var headline: some View {
        let full = copy.text("Your week. Built.")
        var lead = full, mark = ""
        if let r = full.range(of: ". ", options: .backwards) {
            lead = String(full[..<r.lowerBound]) + "."
            mark = String(full[r.upperBound...])
        }
        // TASK-029: a little smaller over three rows of days, so the gift tray keeps its size.
        let size: CGFloat = compact ? 38 : 44
        return VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: lead).onbType(.anton, size, lineHeight: 0.98, upper: true).foregroundStyle(BBColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if !mark.isEmpty {
                Text(verbatim: mark).onbType(.anton, size, lineHeight: 0.98, upper: true).foregroundStyle(BBColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 8)
                    .background { ZStack { Rectangle().fill(Color.black).offset(x: 4, y: 4); Rectangle().fill(BBColor.lime) } }
                    .rotationEffect(.degrees(-2))
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: full)).accessibilityAddTraits(.isHeader)
    }

    /// `.grid4` of `.sess` paper cards (odd −1.4°, even 1.2°). An odd last card takes the whole row.
    private var sessions: some View {
        let rows = stride(from: 0, to: workouts.count, by: columns).map { Array(workouts[$0..<min($0 + columns, workouts.count)]) }
        return VStack(spacing: 11) {
            ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                HStack(alignment: .top, spacing: 11) {
                    ForEach(Array(row.enumerated()), id: \.element.id) { c, day in
                        session(day, index: r * columns + c, wide: row.count < columns && columns > 1)
                            .modifier(Slam(on: built, index: r * columns + c, reduced: reduced))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func session(_ day: TrainingDay, index: Int, wide: Bool) -> some View {
        let lifts = Text(verbatim: copy.text("%@ lifts", String(day.exercises.count)))
            .onbType(.barlow(700), 15).foregroundStyle(BBOnboard.Ink.sepia)
        let cardio = Group {
            if day.cardioMinutes > 0 {
                Text(verbatim: copy.text("+%@ cardio", String(day.cardioMinutes)))
                    .onbType(.barlow(800), 13, tracking: 0.06, upper: true).foregroundStyle(BBOnboard.Ink.salmon)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 7).padding(.top, 1).padding(.bottom, 2)
                    .background(BBColor.ink, in: RoundedRectangle(cornerRadius: 5))
            }
        }
        // `small` is inline in the card, so its line box is the card's 16 px strut (19.2 pt, baseline at 16).
        let dayLabel = Text(verbatim: copy.day(day.date).uppercased(with: locale)).onbType(.barlow(800), 13, tracking: 0.14)
            .frame(height: 19.2, alignment: .bottom)
        // TASK-029: one line, scaled down for the longer Spanish names (two lines made the page scroll).
        let name = Text(verbatim: copy.plan(day.name)).onbType(.anton, compact ? 22 : 25, lineHeight: 1, upper: true)
            .lineLimit(1).minimumScaleFactor(0.6)
        // TASK-029: the cardio tag rides on the day line, so a card is three short lines (three rows of days, or a
        // name too long to leave room for the lifts and the tag side by side, as in Spanish).
        let dayLine = VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 4) { dayLabel; Spacer(minLength: 0); cardio.scaleEffect(0.9, anchor: .trailing) }
            name.padding(.top, 2).padding(.bottom, 2)
            lifts.lineLimit(1).minimumScaleFactor(0.8)
        }
        return Group {
            if compact && !wide {
                dayLine
            } else if wide {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) { dayLabel; name }
                    Spacer(minLength: 0)
                    lifts
                    cardio
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    VStack(alignment: .leading, spacing: 0) {
                        dayLabel
                        name.padding(.top, 3).padding(.bottom, 4)
                        // a word space (≈3.5 pt at 15 px) plus the tag's 3 pt margin
                        HStack(alignment: .firstTextBaseline, spacing: 6.5) { lifts; cardio }.frame(minHeight: 19.2)
                    }
                    dayLine
                }
            }
        }
        .foregroundStyle(BBColor.ink)
        .padding(.horizontal, 12 + 3).padding(.top, (compact ? 6 : 10) + 3).padding(.bottom, (compact ? 7 : 12) + 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bbBox(14, fill: BBColor.paper, border: BBColor.ink, width: 3, shadow: CGSize(width: 0, height: 5), shadowColor: .black)
        .rotationEffect(.degrees(wide ? -0.5 : index.isMultiple(of: 2) ? -1.4 : 1.2))
        .accessibilityElement(children: .combine)
    }

    /// `.dose`: CARDIO AFTER YOU LIFT, single-choice keys. TASK-024: none, a little (20 min), medium (40), a lot
    /// (60); the minutes come from the plan's own table (`TrainingStore.cardioMinutes`).
    private var dose: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(verbatim: copy.text("CARDIO AFTER YOU LIFT")).onbType(.barlow(800), 13, tracking: 0.16).foregroundStyle(BBColor.dim)
            HStack(spacing: 7) {
                ForEach(TrainingStore.cardioOptions, id: \.self) { amount in
                    let on = setup.cardioPreference == amount
                    let minutes = TrainingStore.cardioMinutes(amount)
                    let small = minutes == 0 ? copy.text("just iron") : copy.text("+%@ min", String(minutes))
                    Button { setup.cardioPreference = amount; update() } label: {
                        VStack(spacing: 0) {
                            Text(verbatim: doseTitle(amount)).onbType(.anton, 19, tracking: 0.03, lineHeight: 1.1).lineLimit(1).minimumScaleFactor(0.6)
                            Text(verbatim: small).onbType(.barlow(700), 13).foregroundStyle(on ? BBOnboard.Ink.onYellow : BBColor.dim)
                                .lineLimit(1).minimumScaleFactor(0.75).frame(minHeight: 19.2)
                        }
                        .padding(.horizontal, 3 + 2).padding(.top, 8 + 2).padding(.bottom, 7 + 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onbPick(on, radius: 12)
                    }
                    .buttonStyle(BBPressStyle()).bbKeySound(.choice).zIndex(on ? 1 : 0)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("onboarding.cardio." + amount)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func doseTitle(_ amount: String) -> String {
        switch amount {
        case "little": copy.text("A LITTLE")
        // DECISION: the founder's "中间 40" needs a middle key; there were only none / a little / a lot.
        case "medium": copy.text("cardio.medium")
        case "lot": copy.text("A LOT")
        default: copy.text("NONE")
        }
    }

    /// `.restline`: the cardio minutes in salmon, then the rest days.
    private var restLine: some View {
        let minutes = days.first { $0.cardioMinutes > 0 }?.cardioMinutes ?? 0
        let rest = days.filter { $0.exercises.isEmpty }.sorted { isoDay($0.date) < isoDay($1.date) }.map { copy.day($0.date) }
        var text = minutes > 0
            ? Text(verbatim: copy.text("%@ minutes", String(minutes))).foregroundColor(BBOnboard.Ink.salmon).font(BBFont.face(.barlow(800), 15))
                + Text(verbatim: " " + copy.text("after every workout."))
            : Text(verbatim: copy.text("No cardio."))
        if !rest.isEmpty { text = text + Text(verbatim: " " + copy.text("%@: off.", rest.joined(separator: ", "))) }
        return text.onbType(.barlow(700), 15, tracking: 0.03).foregroundStyle(BBColor.dim)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    /// TASK-024: the gift is an event. Three packs drop onto the page (`.packDropped`, slam), a face-up card slides
    /// up out of the top one with a shimmer, the lime "3 FREE PACKS. ON THE HOUSE." burst, and one line in the coach's
    /// voice saying what the cards are for (docs/06: workouts drop packs; the three cards you play multiply the
    /// score; three of a kind star up). TASK-029: all of it in a dashed lime tray (the home card's YOUR DECK
    /// language) that fills the height left above the key; the packs grow with it, and with three rows of days it
    /// comes back to the old 138 pt.
    private var gift: some View {
        GeometryReader { box in
            let inner = CGSize(width: box.size.width - 24, height: box.size.height - 20)
            // The packs' 132 × 138 drawing scaled to the tray: as tall as it allows, at most 46 % of its width.
            let k = max(0.72, min(inner.height / 138, inner.width * 0.46 / 132))
            // The burst and the line grow with a tall tray and give way in a short one (the line never spills out).
            let grow = min(1.25, max(0.8, min(k * 0.9, inner.height / 150)))
            HStack(alignment: .center, spacing: 8 * grow) {
                GiftPacks(dropped: packsIn, cardOut: cardOut, reduced: reduced)
                    .frame(width: 132, height: 138)
                    .scaleEffect(k, anchor: .center)
                    .frame(width: 132 * k, height: 138 * k)
                VStack(alignment: .leading, spacing: 4 * grow) {
                    BBOnboard.Burst(fill: BBColor.lime, angle: 6, shadowOffset: CGSize(width: 5, height: 6)) {
                        BurstLabel(text: SetupSkip.breakAfterFirstSentence(copy.text("3 free packs. On the house.")), size: 19 * grow,
                                   lineHeight: 1.02, maxHeight: 50 * grow)
                            .padding(.horizontal, 24 * grow)
                    }
                    .frame(width: 162 * grow, height: 76 * grow)
                    .frame(maxWidth: .infinity)
                    .scaleEffect(packsIn || reduced ? 1 : 0.4).opacity(packsIn ? 1 : 0)
                    Text(verbatim: copy.text("gift.cards.line"))
                        .onbType(.barlow(700), 13.5 * min(max(grow, 1), 1.15), lineHeight: 1.14)
                        .foregroundStyle(BBColor.text)
                        .lineLimit(5).minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: inner.height)
            }
            .frame(width: inner.width, height: inner.height)
            .position(x: box.size.width / 2, y: box.size.height / 2)
        }
        .modifier(GiftTrayHeight(minimum: 112))
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(bbRGB: 0x12160A)))
        .overlay {
            RoundedRectangle(cornerRadius: 12).inset(by: 1)
                .stroke(BBColor.limeLine, style: StrokeStyle(lineWidth: 2, dash: [6, 6]))
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.gift")
    }
}

/// The gift tray's height: its minimum plus the room the page leaves free (TASK-029).
private struct GiftTrayHeight: ViewModifier {
    let minimum: CGFloat
    @Environment(\.onboardingRoom) private var room
    func body(content: Content) -> some View { content.frame(height: minimum + room) }
}

/// A day of the week landing (TASK-024 "slam"): from 1.12× and 3° to rest with a little overshoot, `index` × 50 ms
/// after the first. Reduce Motion: a short fade.
private struct Slam: ViewModifier {
    let on: Bool, index: Int, reduced: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(on || reduced ? 1 : 1.12)
            .rotationEffect(.degrees(on || reduced ? 0 : 3))
            .opacity(on ? 1 : 0)
            .animation(reduced ? .easeOut(duration: 0.2)
                       : .spring(response: 0.2, dampingFraction: 0.52).delay(Double(index) * 0.05), value: on)
    }
}

/// The three starter packs, fanned, and the card peeking out of the top one with a shimmer running across it.
private struct GiftPacks: View {
    let dropped: Bool, cardOut: Bool, reduced: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            pack(0).rotationEffect(.degrees(-11)).offset(x: -16, y: -2)
            pack(1).rotationEffect(.degrees(7)).offset(x: 16, y: -4)
            // The card sits between the packs below and the top pack, sticking out over its top edge.
            PeekCard(shimmer: cardOut && !reduced)
                .frame(width: 50, height: 70)
                .rotationEffect(.degrees(8))
                .offset(x: 6, y: cardOut || reduced ? -62 : -26)
                .opacity(cardOut ? 1 : 0)
            pack(2).rotationEffect(.degrees(-2)).offset(y: 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .accessibilityHidden(true)
    }

    /// One pack falling from above the page, 70 ms after the one before.
    private func pack(_ n: Int) -> some View {
        TrainingArt.asset("pack_standard").scaledToFit().frame(width: 104, height: 104)
            .shadow(color: .black, radius: 0, x: 3, y: 4)
            .offset(y: dropped || reduced ? 0 : -240)
            .scaleEffect(dropped || reduced ? 1 : 1.12)
            .opacity(dropped ? 1 : 0)
            .animation(reduced ? .easeOut(duration: 0.2)
                       : .spring(response: 0.3, dampingFraction: 0.58).delay(Double(n) * 0.07), value: dropped)
    }
}

/// A face-up card in a holo frame with a band of light sweeping across it every couple of seconds.
private struct PeekCard: View {
    let shimmer: Bool
    var body: some View {
        BBCardFrame(.holoGold, padding: 2, shadow: CGSize(width: 2, height: 3)) {
            (CardArtwork.name(for: 2).map { Image($0) } ?? Image(systemName: "rectangle.portrait"))
                .resizable().scaledToFill()
        }
        .overlay {
            if shimmer {
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.2) / 1.1
                    GeometryReader { box in
                        LinearGradient(colors: [.clear, .white.opacity(0.75), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: box.size.width * 0.45)
                            .rotationEffect(.degrees(20))
                            .offset(x: -box.size.width * 0.6 + box.size.width * 2.2 * min(1, t))
                            .blendMode(.screen)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .allowsHitTesting(false)
            }
        }
    }
}

/// A burst's label (Barlow 800 italic, uppercase, centred). Longer translations step the size down until the
/// lines fit inside the jagged shape instead of spilling over its points.
struct BurstLabel: View {
    let text: String
    let size: CGFloat
    let lineHeight: CGFloat
    let maxHeight: CGFloat
    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach([1.0, 0.88, 0.76, 0.66], id: \.self) { scale in
                Text(verbatim: text)
                    .onbType(.barlow(800, italic: true), size * scale, lineHeight: lineHeight, upper: true)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxHeight: maxHeight)
    }
}
