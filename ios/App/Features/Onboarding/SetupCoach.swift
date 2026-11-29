// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import DesignSystem

// MARK: - 01 splash (b1_onboarding.html, left phone)

struct SetupOpening: View {
    var openSample: (() -> Void)?
    /// TASK-018: while the first launch looks for the gym in iCloud, this quiet line stands where the button is.
    var searchLine: String? = nil
    var enter: () -> Void
    @Environment(\.locale) private var locale
    /// "Bring your CSV history" is open (the import flow; closing it returns here, onboarding untouched).
    @State private var importing = false
    @SoundFX private var effects
    private var copy: TrainingCopy { .init(locale: locale) }

    /// The boot through the door sounds the brand sting: one bark, then the ring bell (the founder, 2026-11-27: the
    /// sting replaces the kick's own sound, and no longer follows it onto the coach step).
    private func kick() {
        effects.touch(.doorKicked)
        effects.cue(.brandSting)
        enter()
    }

    var body: some View {
        GeometryReader { screen in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    panel(width: screen.size.width).frame(height: 422, alignment: .top).zIndex(0)
                        // TASK-020: a tap anywhere on the picture kicks the door in too (not while the iCloud search
                        // line stands in for the key). VoiceOver keeps one action: the key.
                        .contentShape(Rectangle())
                        .onTapGesture { if searchLine == nil { kick() } }
                        .accessibilityRespondsToUserInteraction(false)
                        .accessibilityIdentifier("onboarding.hero")
                    bodyColumn.padding(.horizontal, 22).zIndex(1)
                    Spacer(minLength: 20)
                    footer.padding(.horizontal, 22).padding(.bottom, 22)
                }
                .frame(maxWidth: .infinity, minHeight: screen.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .task { if searchLine == nil { effects.prepare([.doorKick, .logoSting]) } }
    }

    /// `.hero` (top 52 → 4 below the status bar, inset 10, 428 tall, tilted −0.7°) with the four balloons and MOVE!.
    private func panel(width: CGFloat) -> some View {
        let w = width - 20
        return ZStack(alignment: .topLeading) {
            hero(width: w).offset(x: 10, y: 4)
            balloon(copy.text("Phone. Down."), upper: true, size: 17, tail: .bottomLeft)
                .rotationEffect(.degrees(-4)).offset(x: 16, y: 14)
            // Vera's line sits in the top-right corner, beside her head: a balloon must never cover a coach's face
            // (it used to sit on hers). Anchored by its trailing edge so longer text grows away from the door frame.
            balloon(copy.text("You’re late."), upper: false, size: 15, tail: .left(bottom: 9))
                .rotationEffect(.degrees(3))
                .frame(width: w + 10, alignment: .topTrailing).offset(x: 0, y: 8)
            balloon(copy.text("Ay, champ!"), upper: true, size: 17, tail: .up)
                .rotationEffect(.degrees(4)).offset(x: 236, y: 158)
            BBOnboard.Burst(angle: 7, shadowOffset: CGSize(width: 6, height: 7)) {
                Text(verbatim: copy.text("MOVE!"))
                    .onbType(.barlow(800, italic: true), 33, lineHeight: 1.02, upper: true)
                    .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 14)
            }
            .frame(width: 140, height: 106).offset(x: 226, y: 275)
        }
        .frame(width: width, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [copy.text("Phone. Down."), copy.text("You’re late."), copy.text("Ay, champ!"), copy.text("MOVE!")].joined(separator: " ")))
    }

    private func hero(width w: CGFloat) -> some View {
        let inner = w - 7
        let shape = RoundedRectangle(cornerRadius: 20, style: .circular)
        return ZStack(alignment: .top) {
            Color(bbRGB: 0x111111)
            // `width: 100%`, natural height (853 × 1280 art), top-aligned and cut by the panel.
            TrainingArt.asset("Opening").scaledToFill().frame(width: inner, height: inner * 1280 / 853)
            LinearGradient(colors: [.clear, BBColor.background.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                .frame(height: 70).frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(width: inner, height: 428 - 7, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: 16.5, style: .circular))
        .padding(3.5)
        .background {
            ZStack {
                shape.fill(Color.black).offset(y: 10)
                RoundedRectangle(cornerRadius: 22, style: .circular).fill(BBColor.lime).padding(-2)
                    .mask { ZStack { Rectangle(); shape.blendMode(.destinationOut) }.compositingGroup() }
            }
        }
        .overlay(shape.strokeBorder(BBColor.ink, lineWidth: 3.5))
        .rotationEffect(.degrees(-0.7))
    }

    private func balloon(_ text: String, upper: Bool, size: CGFloat, tail: BBOnboard.Tail) -> some View {
        BBOnboard.Balloon(tail: tail) {
            Text(verbatim: text).onbType(.barlow(800, italic: true), size, tracking: 0.01, lineHeight: 1.1, upper: upper)
                .lineLimit(1)
        }
        .fixedSize()
    }

    private var bodyColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            BBOnboard.Sticker(Text(verbatim: copy.text("FREE FOREVER · NO SIGN-UP · NO ADS")))
                .padding(.top, -2)
            headline.padding(.top, 20)
            subhead.padding(.top, 8)
            Text(verbatim: copy.text("Four loudmouth coaches. One job: get you off your phone and under the bar."))
                .onbType(.barlow(600), 16.5, lineHeight: 1.25).foregroundStyle(BBOnboard.Ink.body)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 18)
        }
    }

    /// `h1` (Anton 39 / 1.02) with `mark` (paper chip, tilted −1.5°, `3 3 0 #000`) around the marked phrase.
    private var headline: some View {
        let full = copy.text("YOUR GYM APP IS TOO NICE TO YOU.")
        let marked = copy.text("TOO NICE")
        let parts = full.range(of: marked, options: .caseInsensitive).map {
            (String(full[..<$0.lowerBound]).trimmingCharacters(in: .whitespaces), String(full[$0]), String(full[$0.upperBound...]))
        }
        func line(_ s: String) -> some View {
            Text(verbatim: s).onbType(.anton, 39, tracking: 0.01, lineHeight: 1.02, upper: true)
                .foregroundStyle(BBColor.text).fixedSize(horizontal: false, vertical: true)
        }
        return Group {
            if let (before, mark, after) = parts {
                VStack(alignment: .leading, spacing: 0) {
                    line(before)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 0) { markChip(mark); line(after).fixedSize() }
                        VStack(alignment: .leading, spacing: 0) { markChip(mark); line(after) }
                    }
                }
            } else { line(full) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: full)).accessibilityAddTraits(.isHeader)
    }

    private func markChip(_ s: String) -> some View {
        Text(verbatim: s).onbType(.anton, 39, tracking: 0.01, lineHeight: 1.02, upper: true)
            .foregroundStyle(BBColor.ink).lineLimit(1).fixedSize()
            .padding(.horizontal, 6)
            .background { ZStack { Rectangle().fill(Color.black).offset(x: 3, y: 3); Rectangle().fill(BBColor.paper) } }
            .rotationEffect(.degrees(-1.5))
    }

    /// `h2`: Anton 31 / 1 lime with the hand-drawn underline (−2…+8, 7 below, 5 tall, radius 3, −1.2°).
    private var subhead: some View {
        Text(verbatim: copy.text("BARKBELL isn't.")).onbType(.anton, 31, lineHeight: 1, upper: true)
            .foregroundStyle(BBColor.lime).fixedSize()
            .background(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 3).fill(BBColor.lime).frame(height: 5)
                    .padding(.leading, -2).padding(.trailing, -8)
                    .rotationEffect(.degrees(-1.2)).offset(y: 7)
            }
    }

    /// The Strong / Hevy importer has shipped (`ImportFlowView`).
    static let importReady = true

    private var footer: some View {
        VStack(spacing: 0) {
            if let searchLine {
                // TASK-018: while the first launch looks for the gym in iCloud, a quiet line stands where the button is.
                HStack(spacing: 10) {
                    ProgressView().tint(BBColor.lime)
                    Text(verbatim: searchLine).onbType(.barlow(600), 16.5).foregroundStyle(BBOnboard.Ink.body)
                }
                .frame(maxWidth: .infinity, minHeight: 60)
                .accessibilityElement(children: .combine)
            } else {
                OnboardingAction(title: copy.text("Kick the door in"), key: .none, action: kick).accessibilityIdentifier("onboarding.enter")
            }
            // The import line opens the import flow over the splash; onboarding continues where it was after it.
            Button { importing = true } label: {
                (Text(verbatim: copy.text("Switching workout apps?") + " ")
                 + Text(verbatim: copy.text("Bring your CSV history.")).foregroundColor(BBColor.lime).underline(true, color: BBColor.lime))
                    .onbType(.barlow(600), 13.5).foregroundStyle(BBColor.dim)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    .frame(minHeight: 32).contentShape(Rectangle())
            }
            .buttonStyle(BBPressStyle())
            .padding(.top, 6)
            .opacity(Self.importReady && searchLine == nil ? 1 : 0)
            .accessibilityHidden(!Self.importReady || searchLine != nil).disabled(!Self.importReady || searchLine != nil)
            .accessibilityIdentifier("onboarding.import")
            .sheet(isPresented: $importing) {
                ImportFlowView { importing = false }
                    .environment(\.locale, locale)
                    .presentationDragIndicator(.visible)
            }
            #if DEBUG
            if let openSample {
                Button(action: openSample) {
                    Text(verbatim: copy.text("Skip to sample gym")).underline().onbType(.barlow(600), 13.5)
                        .foregroundStyle(BBOnboard.Ink.skip)
                }.buttonStyle(BBPressStyle()).frame(minHeight: 32).padding(.top, 4)
                    .accessibilityIdentifier("onboarding.sampleGym")
            }
            #endif
        }
    }
}

// MARK: - 02 pick your coach (b2_coach_body.html, left phone)

/// TASK-024: who speaks on the coach step. On arrival the selected coach speaks once by themselves; a tap on another
/// coach cuts the one speaking and that coach speaks. A coach who has spoken does not speak again until another has
/// been chosen and then they are chosen again (so the picker never loops the same line). One value per visit to the
/// step: coming back to the step starts a new visit.
struct AuditionTurns: Equatable {
    /// The coach who spoke last in this visit (nil: nobody yet).
    private(set) var last: String?

    /// The step has been on screen for its short pause: whether `selected` speaks now.
    mutating func arrive(selected: String) -> Bool { take(selected) }

    /// A coach's face was tapped: whether that coach speaks now (cutting whoever is speaking).
    // DECISION: a tap on the coach who spoke last (already selected) stays quiet, as the founder's rule reads
    // ("说完不重复，除非换走再换回"); the tap is still felt (`.choiceTapped`).
    mutating func tap(_ id: String) -> Bool { take(id) }

    private mutating func take(_ id: String) -> Bool {
        guard id != last else { return false }
        last = id
        return true
    }
}

struct SetupCoachPicker: View {
    @Binding var setup: TrainingSetup
    var line: String?
    var audition: () -> Void
    var next: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var talking = Date.distantPast
    @State private var turns = AuditionTurns()
    private var copy: TrainingCopy { .init(locale: locale) }
    static let ids = ["mack", "roxie", "rocco", "vera"]
    /// How long the step is on screen before the selected coach speaks by themselves.
    static let arrivalPause: Duration = .milliseconds(400)

    var body: some View {
        OnboardingPage {
            OnboardingStepHeader()
            BBOnboard.Headline(Text(verbatim: copy.text("Pick your loudmouth."))).padding(.top, 3)
            Text(verbatim: copy.text("Tap a face to hear them.")).onbType(.barlow(600), 14.5, lineHeight: 1.2)
                .foregroundStyle(BBOnboard.Ink.sub).padding(.top, 5)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 30) {
                ForEach(Self.ids, id: \.self) { id in card(id) }
            }
            .padding(.top, 30)
            talk.padding(.top, 26).padding(.horizontal, 2)
        } footer: {
            OnboardingAction(title: copy.text("Go with %@", setup.coachID.capitalized), action: next)
                .padding(.horizontal, 2).accessibilityIdentifier("onboarding.coach.next")
        }
        // TASK-024: nobody misses that the coaches talk. The voice itself follows the usual rules (the voice switch,
        // a call, "Headphones only", silent in tests and fixtures: `CoachAudio`).
        .task {
            try? await Task.sleep(for: Self.arrivalPause)
            guard !Task.isCancelled, turns.arrive(selected: setup.coachID) else { return }
            talking = Date(); audition()
        }
    }

    private func card(_ id: String) -> some View {
        let on = setup.coachID == id
        return Button {
            setup.coachID = id
            if turns.tap(id) { talking = Date(); audition() }
        } label: {
            CoachCard(id: id, name: id.uppercased(), role: role(id), on: on, talking: talking, reduced: reduced,
                      picked: copy.text("Picked"))
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.choice)
        .zIndex(on ? 1 : 0)
        .accessibilityLabel(Text(verbatim: id.capitalized + ", " + role(id)))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("onboarding.coach." + id)
    }

    /// `.talk`: the selected coach's line in a tail-less balloon (20 / 1.08, radius 20, −1°) with the
    /// "MACK SAYS" sticker pinned to its top-left corner.
    private var talk: some View {
        BBOnboard.Balloon(tail: nil, radius: 20, padding: EdgeInsets(top: 11, leading: 14, bottom: 12, trailing: 14)) {
            Text(verbatim: line ?? firstLine(setup.coachID))
                .onbType(.barlow(800, italic: true), 20, tracking: 0.01, lineHeight: 1.08, upper: true)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .rotationEffect(.degrees(-1))
        .overlay(alignment: .topLeading) {
            BBOnboard.Sticker(Text(verbatim: copy.text("%@ says", setup.coachID.capitalized)), size: 13, angle: -3)
                .offset(x: 14, y: -13)
        }
        .accessibilityElement(children: .combine)
    }

    private func role(_ id: String) -> String {
        switch id {
        case "roxie": copy.text("Punk garage lifter")
        case "rocco": copy.text("Boxing cornerman")
        case "vera": copy.text("Olympic head coach")
        default: copy.text("Drill instructor")
        }
    }
    private func firstLine(_ id: String) -> String {
        switch id {
        case "roxie": copy.text("Phone down. Show me the set.")
        case "rocco": copy.text("Come on, champ. The corner’s yours.")
        case "vera": copy.text("The stopwatch is ready. Are you?")
        default: copy.text("Rack’s waiting, recruit.")
        }
    }
}

/// `.cc`: one coach panel. 218 tall, 3 pt ink border, radius 14; the portrait (168 wide) stands on the bottom of
/// the 152 pt ray panel and breaks out over the top edge. `.on`: lime ring 3.5, `0 8 0 #000`, lime glow,
/// −1.6° and 3 pt up, PICKED sticker and the speaking bars.
private struct CoachCard: View {
    let id: String, name: String, role: String, on: Bool, talking: Date, reduced: Bool, picked: String

    private var rays: (Color, Color) {
        switch id {
        case "roxie": (Color(bbRGB: 0x2C1A4A), Color(bbRGB: 0x43277A))
        case "rocco": (Color(bbRGB: 0x4A1C18), Color(bbRGB: 0x6B2A20))
        case "vera": (Color(bbRGB: 0x10363A), Color(bbRGB: 0x19535A))
        default: (Color(bbRGB: 0x3A4A14), Color(bbRGB: 0x52681C))
        }
    }
    private var tagColor: Color {
        switch id {
        case "roxie": Color(bbRGB: 0xC49BFF)
        case "rocco": Color(bbRGB: 0xFF9D6B)
        case "vera": Color(bbRGB: 0x6FE0E6)
        default: BBColor.lime
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .circular)
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottom) {
                BBOnboard.Rays(rays.0, rays.1)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 11, topTrailingRadius: 11))
                    .frame(height: 149).frame(maxHeight: .infinity, alignment: .top)
                Rectangle().fill(BBColor.ink).frame(height: 3)
            }
            .frame(height: 152)
            .overlay(alignment: .top) {
                TrainingArt.coach(id, "idle").scaledToFit().frame(width: 168, height: 168)
                    .offset(y: 149 - 168).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).onbType(.anton, 25, tracking: 0.04, lineHeight: 1).foregroundStyle(BBColor.text)
                Text(verbatim: role).onbType(.barlow(800), 13, tracking: 0.08, lineHeight: 1.15, upper: true)
                    // One line always: the card has room for one (the production Spanish roles are longer).
                    .foregroundStyle(tagColor).lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 11).padding(.top, 8)
            Spacer(minLength: 0)
        }
        .padding(3)
        .frame(height: 218)
        .background {
            ZStack {
                if on {
                    shape.fill(BBColor.lime.opacity(0.35)).blur(radius: 15)
                    shape.fill(Color.black).offset(y: 8)
                    RoundedRectangle(cornerRadius: 17.5).fill(BBColor.lime).padding(-3.5)
                } else {
                    shape.fill(Color.black).offset(y: 5)
                    RoundedRectangle(cornerRadius: 15.5).fill(Color(bbRGB: 0x34343F)).padding(-1.5)
                }
                shape.fill(BBColor.card)
                shape.strokeBorder(BBColor.ink, lineWidth: 3)
            }
        }
        .overlay(alignment: .topLeading) {
            if on { SpeakingBars(since: talking, reduced: reduced).offset(x: 11, y: 11) }
        }
        .overlay(alignment: .topTrailing) {
            if on { BBOnboard.Sticker(Text(verbatim: picked), size: 13, angle: 7).offset(x: 6, y: -8) }
        }
        .offset(y: on ? -3 : 0)
        .rotationEffect(.degrees(on ? -1.6 : 0))
    }
}

/// `.eq`: five lime bars on an ink chip; they bounce for a moment after a face is tapped, then rest.
private struct SpeakingBars: View {
    let since: Date, reduced: Bool
    private static let rest: [CGFloat] = [6, 14, 9, 14, 7]
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 12, paused: reduced)) { context in
            let t = context.date.timeIntervalSince(since)
            let live = !reduced && t >= 0 && t < 2.6
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    let h = live ? 4 + 10 * abs(sin(t * 7 + Double(i) * 1.3)) : Self.rest[i]
                    RoundedRectangle(cornerRadius: 2).fill(BBColor.lime).frame(width: 4, height: h)
                }
            }
            .frame(height: 14, alignment: .bottom)
            .padding(.horizontal, 7).padding(.vertical, 5)
            .background(BBColor.ink, in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityHidden(true)
    }
}

