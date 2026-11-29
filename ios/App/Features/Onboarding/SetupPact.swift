// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit
import DesignSystem

// MARK: - 03 tier + the pact (b1_onboarding.html, right phone)

/// TASK-020: how tightly the pact step is set. On a 6.1-inch phone and larger (English and Spanish, the default
/// text size and the two above it) the step never scrolls: `SetupPact` tries each density of `ladder` in order and
/// takes the first whose natural height fits the screen. Level 0 is the designed look. Every text run keeps its own
/// floor (clause text never below 12 pt as rendered, see `PactType`); nothing is cut or shortened.
struct PactDensity: Equatable, Sendable {
    let level: Int
    /// Multiplies every text size on the step (each run keeps its own floor).
    let type: CGFloat
    /// Multiplies the gaps between the blocks and inside the paper (each gap keeps its own floor).
    let space: CGFloat
    /// Clause line height as a ratio of the clause size (CSS 1.36).
    let clauseLine: CGFloat
    /// The audition balloon's line height ratio (CSS 1.1).
    let balloonLine: CGFloat
    /// How far the thumbprint hangs below the paper's lower edge (CSS 22 − 3); less = it overlaps the paper more.
    let thumbDrop: CGFloat
    /// The page's padding under the paper (CSS 24).
    let bottom: CGFloat

    /// Tightening order: first the gaps and the clause line height (the type stays), then all type together in
    /// 3 % steps, with the thumbprint tucked further onto the paper as it goes. Small steps, so the page keeps the
    /// largest type that fits.
    static let ladder: [PactDensity] = [
        PactDensity(level: 0, type: 1.00, space: 1.00, clauseLine: 1.36, balloonLine: 1.10, thumbDrop: 19, bottom: 24),
        PactDensity(level: 1, type: 1.00, space: 0.70, clauseLine: 1.30, balloonLine: 1.06, thumbDrop: 19, bottom: 24),
        PactDensity(level: 2, type: 0.97, space: 0.62, clauseLine: 1.28, balloonLine: 1.05, thumbDrop: 17, bottom: 22),
        PactDensity(level: 3, type: 0.94, space: 0.55, clauseLine: 1.27, balloonLine: 1.04, thumbDrop: 15, bottom: 19),
        PactDensity(level: 4, type: 0.91, space: 0.50, clauseLine: 1.26, balloonLine: 1.03, thumbDrop: 13, bottom: 17),
        PactDensity(level: 5, type: 0.88, space: 0.45, clauseLine: 1.25, balloonLine: 1.02, thumbDrop: 12, bottom: 15),
        PactDensity(level: 6, type: 0.85, space: 0.42, clauseLine: 1.24, balloonLine: 1.01, thumbDrop: 12, bottom: 15),
        PactDensity(level: 7, type: 0.82, space: 0.40, clauseLine: 1.24, balloonLine: 1.00, thumbDrop: 12, bottom: 15),
        PactDensity(level: 8, type: 0.79, space: 0.40, clauseLine: 1.24, balloonLine: 1.00, thumbDrop: 12, bottom: 15),
        PactDensity(level: 9, type: 0.76, space: 0.40, clauseLine: 1.24, balloonLine: 1.00, thumbDrop: 12, bottom: 15),
        PactDensity(level: 10, type: 0.73, space: 0.40, clauseLine: 1.24, balloonLine: 1.00, thumbDrop: 12, bottom: 15),
        PactDensity(level: 11, type: 0.70, space: 0.40, clauseLine: 1.24, balloonLine: 1.00, thumbDrop: 12, bottom: 15),
    ]
}

/// Sizes for one density at one Dynamic Type size.
struct PactType {
    let density: PactDensity
    /// The body-style Dynamic Type factor `onbType` applies (1 at the default size).
    let scale: CGFloat

    /// The size to hand `onbType` (which multiplies by `scale` itself): the designed size times the density's
    /// factor, never below `floor` points as rendered and never above the designed size.
    func size(_ base: CGFloat, floor: CGFloat) -> CGFloat { max(base * density.type, min(base, floor / scale)) }
    /// A gap: the designed value times the density's spacing factor, never below `floor`.
    func gap(_ base: CGFloat, _ floor: CGFloat) -> CGFloat { max(floor, base * density.space) }

    /// Clause text: designed 12.4 pt, floor 12 pt as rendered.
    var clause: CGFloat { size(12.4, floor: 12) }
    /// The clause size as rendered on screen.
    var clausePoints: CGFloat { clause * scale }

    static func scale(_ size: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        return UIFontMetrics(forTextStyle: .body).scaledValue(for: 100, compatibleWith: traits) / 100
    }
}

/// What the pact step chose, for `PactLayoutTests` (nil in the app).
struct PactLayoutReport: Equatable {
    /// The density level used; `pinned` = none fitted, so the page scrolls and the thumbprint is pinned.
    var level: Int
    var pinned: Bool
    /// Clause text as rendered.
    var clausePoints: CGFloat
    /// The thumbprint's frame in window coordinates.
    var thumb: CGRect
}

private struct PactProbeKey: EnvironmentKey { static let defaultValue: ((PactLayoutReport) -> Void)? = nil }
extension EnvironmentValues {
    var pactProbe: ((PactLayoutReport) -> Void)? {
        get { self[PactProbeKey.self] }
        set { self[PactProbeKey.self] = newValue }
    }
}

struct SetupPact: View {
    @Binding var setup: TrainingSetup
    var audition: () -> Void = {}
    var signed: () -> Void
    /// Tests and renders only: lay out at this ladder level (no fitting, no scrolling).
    var forcedLevel: Int? = nil
    /// Screen fixtures only: the thumbprint held this far (0 < x < 1) or sealed (1), frozen.
    var frozenHold: Double? = nil
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.pactProbe) private var probe
    @State private var progress = 0.0
    @State private var stamped = false
    /// The SIGNED IN SWEAT stamp has landed on the signature (after the seal).
    @State private var stampLanded = false
    /// A tap on the signature corner: the thumbprint pulses once so the eye goes there.
    @State private var pulse = 0
    @SoundFX private var effects
    @State private var legal: PactLegal?
    private var copy: TrainingCopy { .init(locale: locale) }

    /// Clause text and the phrase the red marker underlines (both localized; a phrase that is not found in the
    /// clause is simply not marked).
    private var clauses: [(String, String?)] {
        [
            (copy.text("If I camp on a bench scrolling, ghost a training day, or dodge legs three weeks running, my coach gets to say it. Loudly. In my headphones."), copy.text("Loudly. In my headphones.")),
            (copy.text("My phone is a logbook. It is not a couch."), nil),
            (copy.text("I re-rack my plates. Every time. I was not raised in a barn."), copy.text("Every time.")),
            (copy.text("Sick, banged up, or that time of the month: I raise the Rest Shield. Streak frozen. Coach stands down. Nobody asks why."), copy.text("Rest Shield")),
            (copy.text("My coach is a loudmouth, not a doctor. If it hurts, feels wrong, or the room spins, I stop. No set is worth it. I train at my own risk."), copy.text("I train at my own risk")),
            (copy.text("“I’ll start Monday” is not a plan. It is a bedtime story."), nil),
        ]
    }

    var body: some View {
        let ladder = PactDensity.ladder
        let scale = PactType.scale(typeSize)
        Group {
            if let forcedLevel, ladder.indices.contains(forcedLevel) {
                // Natural height, no fitting (PactLayoutTests measures each level this way).
                page(PactType(density: ladder[forcedLevel], scale: scale), thumb: true)
            } else {
                GeometryReader { screen in
                    // `ViewThatFits` takes the first page whose natural height fits; when none does (the largest
                    // accessibility sizes, a 4.7-inch phone) it takes the last child: the tightest page scrolling
                    // under a pinned thumbprint.
                    ViewThatFits(in: .vertical) {
                        ForEach(ladder, id: \.level) { density in
                            page(PactType(density: density, scale: scale), thumb: true)
                        }
                        pinned(PactType(density: ladder[ladder.count - 1], scale: scale))
                    }
                    .frame(width: screen.size.width, height: screen.size.height, alignment: .top)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .onAppear {
            guard let frozenHold else { return }
            progress = min(1, max(0, frozenHold))
            if frozenHold >= 1 { stamped = true; stampLanded = true }
        }
        .sheet(item: $legal) { kind in
            PactLegalSheet(kind: kind).environment(\.locale, locale).presentationDragIndicator(.visible)
        }
    }

    /// The whole step at one density (`.pad`: 18 pt sides, 4 pt top, the paper stretching to the bottom).
    private func page(_ t: PactType, thumb: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            OnboardingStepHeader(size: t.size(12, floor: 11))
            BBOnboard.Headline(Text(verbatim: copy.text("How hard should %@ go?", setup.coachID.capitalized)),
                               size: t.size(30, floor: 24))
                .padding(.top, 3)
            tiers(t).padding(.top, t.gap(11, 6))
            preview(t).padding(.top, t.gap(14, 9)).padding(.leading, 44)
            paper(t, thumb: thumb).padding(.top, t.gap(20, 13)).padding(.bottom, t.density.bottom)
        }
        .padding(.horizontal, 18).padding(.top, 4)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Nothing fits: the tightest page scrolls, and the thumbprint stays pinned where the paper puts it when the
    /// page is scrolled to its end, so it is always in reach.
    private func pinned(_ t: PactType) -> some View {
        ScrollView(.vertical, showsIndicators: false) { page(t, thumb: false) }
            .scrollBounceBehavior(.basedOnSize)
            .overlay(alignment: .bottomTrailing) {
                thumb(t, pinned: true)
                    .padding(.trailing, 18 + 9).padding(.bottom, t.density.bottom - t.density.thumbDrop)
            }
    }

    private func tiers(_ t: PactType) -> some View {
        HStack(spacing: 8) {
            ForEach(Self.tiers, id: \.self) { tier in
                let on = setup.tier == tier
                Button { setup.tier = tier } label: {
                    VStack(spacing: 0) {
                        Text(verbatim: copy.text(tier.uppercased())).onbType(.anton, t.size(19, floor: 16), tracking: 0.04)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        // Inline text in a block: the line box is the block's 16 px strut (19.2 pt), not 12 px.
                        Text(verbatim: copy.text(Self.subtitle[tier] ?? "")).onbType(.barlow(600), t.size(12, floor: 11))
                            .foregroundStyle(on ? BBOnboard.Ink.onYellow : BBColor.dim)
                            .lineLimit(2).multilineTextAlignment(.center).frame(minHeight: 19.2 * min(1, t.density.type))
                    }
                    .padding(.horizontal, 6 + 2)
                    .padding(.top, t.gap(8, 4) + (on ? 3 : 2)).padding(.bottom, t.gap(7, 3) + (on ? 3 : 2))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onbPick(on, radius: 12)
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice).zIndex(on ? 1 : 0)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("onboarding.tier." + tier)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
    static let subtitle = ["chill": "dry nudges", "drill": "whistle & orders", "savage": "full roast"]

    /// `.preview`: the coach's face, the line in the chosen tier's voice and the round play key.
    private func preview(_ t: PactType) -> some View {
        BBOnboard.Balloon(tail: .left(bottom: 12),
                          padding: EdgeInsets(top: t.gap(7, 4), leading: 12, bottom: t.gap(8, 5), trailing: 40)) {
            // TASK-024: the balloon is as tall as the longest of the three tiers' lines, whichever is showing, so the
            // header has one height at every tier: the paper below never changes size and nothing jumps.
            ZStack(alignment: .topLeading) {
                ForEach(Self.tiers, id: \.self) { tier in
                    Text(verbatim: tierLine(tier))
                        .onbType(.barlow(800, italic: true), t.size(15.5, floor: 13.5), tracking: 0.01,
                                 lineHeight: t.density.balloonLine, upper: true)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        .opacity(tier == setup.tier ? 1 : 0)
                        .accessibilityHidden(tier != setup.tier)
                }
            }
        }
        .overlay(alignment: .trailing) {
            Button { audition() } label: {
                BBOnboard.Icon(.play, size: 13).foregroundStyle(BBColor.lime)
                    .frame(width: 26, height: 26).background(BBColor.ink, in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(BBPressStyle()).bbKeySound(.small)
            .accessibilityLabel(Text(verbatim: copy.text("Play")))
        }
        .overlay(alignment: .topLeading) { OnboardingCoachFace(coach: setup.coachID).offset(x: -46) }
    }

    static let tiers = ["chill", "drill", "savage"]

    private func tierLine(_ tier: String) -> String {
        switch tier {
        case "chill": copy.text("Take a breath. The bar can wait a second.")
        case "savage": copy.text("Four minutes on that bench. You paying rent on it?")
        default: copy.text("Rest is up. Back to the bar.")
        }
    }

    /// `.paper.dots.pact`: typed contract on dotted paper, two tape strips, red marker underlines, a coffee ring, the
    /// signature corner and the red thumbprint (hold 1 s, TASK-024).
    private func paper(_ t: PactType, thumb showThumb: Bool) -> some View {
        let d = t.density
        return VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: copy.text("THE NO-EXCUSES PACT")).onbType(.typewriter, t.size(21, floor: 17), tracking: 0.02)
                .foregroundStyle(BBColor.ink).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, t.gap(6, 3)).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Rectangle().fill(BBColor.ink).frame(height: 2.5) }
                .padding(.bottom, 2.5)
                .accessibilityAddTraits(.isHeader)
            // TASK-024: the paper takes all the height the header leaves, at every tier. Spare height is shared
            // equally by the gaps between the clauses and above the foot (each keeps its designed minimum), so there
            // is never a band of empty paper above the signature corner.
            Spacer(minLength: t.gap(9, 4))
            ForEach(Array(clauses.enumerated()), id: \.offset) { n, clause in
                if n > 0 { Spacer(minLength: t.gap(7, 2.5)) }
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(verbatim: String(n + 1) + ".").onbType(.typewriter, t.clause, lineHeight: d.clauseLine)
                        .overlay { Text(verbatim: String(n + 1) + ".").onbType(.typewriter, t.clause, lineHeight: d.clauseLine).offset(x: 0.45) }
                        // Holding the print rings the six numbers in red one after another (they un-ring if the
                        // finger lifts early; sealed, all six stay ringed): "every clause, agreed".
                        .background {
                            PactRing(progress: stamped ? 1 : (reduced ? 0 : progress), index: n)
                                .stroke(BBColor.red.opacity(0.9), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                                .rotationEffect(.degrees(-110))
                                .frame(width: t.clause * 2.0, height: t.clause * 1.75)
                                .offset(x: -1.5)
                        }
                        .frame(width: 22, alignment: .leading)
                    PactClause(text: clause.0, mark: clause.1, size: t.clause, lineHeight: d.clauseLine)
                }
            }
            Spacer(minLength: t.gap(7, 4))   // the last clause's 7 pt margin collapses with this block's 2 pt
            foot(t).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(BBColor.ink)
        .padding(.horizontal, 16 + 3).padding(.top, 3 + t.gap(16, 9)).padding(.bottom, 14 + 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onbPaper(radius: 6, dots: true)
        .overlay(alignment: .bottomLeading) {
            // .ring: coffee stain, left 112 bottom 58, 70 pt, 5 pt brown at 20 %.
            Circle().strokeBorder(Color(bbRGB: 0x784A1C).opacity(0.2), lineWidth: 5)
                .overlay(Circle().strokeBorder(Color(bbRGB: 0x784A1C).opacity(0.08), lineWidth: 2).padding(5))
                .frame(width: 70, height: 70).offset(x: 3 + 112, y: -(3 + 58))
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .overlay(alignment: .topLeading) {
            BBOnboard.Tape().rotationEffect(.degrees(-5)).offset(x: 3 + 38, y: 3 - 11)
        }
        .overlay(alignment: .topTrailing) {
            BBOnboard.Tape().rotationEffect(.degrees(4)).offset(x: -(3 + 30), y: 3 - 10)
        }
        .overlay(alignment: .bottomTrailing) {
            Group {
                if showThumb { thumb(t, pinned: false) } else { Color.clear.frame(width: 104, height: 104) }
            }
            .offset(x: -(3 + 6), y: d.thumbDrop)
        }
        .rotationEffect(.degrees(-1.1))
    }

    /// Under the clauses: on the left the fine print, the terms line and the signature corner (in that order,
    /// measured, so they never collide); on the right "no take-backs ↘" above the thumbprint. The taller of the two
    /// sides sets the height, so clause text always ends above the scrawl and the thumbprint.
    private func foot(_ t: PactType) -> some View {
        let d = t.density
        // The thumbprint's top edge above the paper's content bottom (the paper's bottom padding is 17).
        let thumbTop = 104 - d.thumbDrop - 17
        return ZStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                FractionLayout(fraction: 0.62) {
                    VStack(alignment: .leading, spacing: t.gap(5, 3)) {
                        Text(verbatim: copy.text("Breaking this pact will result in sarcasm. Repeat offenses: more sarcasm."))
                            .onbType(.typewriter, t.size(9.6, floor: 9), lineHeight: 1.3).foregroundStyle(Color(bbRGB: 0x5A5445))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        termsLine(t)
                    }
                    .padding(.top, 6 + 1.5)
                    .overlay(alignment: .top) {
                        Line().stroke(Color(bbRGB: 0x8D846C), style: StrokeStyle(lineWidth: 1.5, dash: [4.5, 3])).frame(height: 1.5)
                    }
                }
                corner(t).padding(.top, t.gap(10, 6))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 0) {
                // .scrawl: no take-backs ↘, right 16, 16 pt above the thumbprint (10 pt when tightened).
                Text(verbatim: copy.text("no take-backs") + " \u{2198}\u{FE0E}").onbType(.marker, t.size(14, floor: 12))
                    .foregroundStyle(BBColor.red)
                    .lineLimit(1).fixedSize()
                    .rotationEffect(.degrees(-7))
                    .padding(.top, 6)
                    .accessibilityHidden(true)
                Color.clear.frame(width: 1, height: thumbTop + (d.level < 2 ? 16 : 10))
            }
            .frame(maxWidth: .infinity, alignment: .bottomTrailing)
        }
    }

    /// TASK-024 item 8: the lower-left corner is the RESULT of holding the thumbprint, never a field. Before: a marker
    /// note pointing at the thumbprint and the witness in small type. While the thumbprint is held the effect is on
    /// the clauses (their numbers are ringed in red one after another, `PactRing`), not here. Sealed: SIGNED IN SWEAT
    /// slams where the note was. A tap here pulses the thumbprint. Every state is laid out
    /// at once (the others invisible), so the corner has one height and nothing moves between them.
    private func corner(_ t: PactType) -> some View {
        let holding = progress > 0 || stamped
        let witness = Text(verbatim: copy.text("Witness: %@", setup.coachID.capitalized))
        return VStack(alignment: .leading, spacing: 2) {
            ZStack(alignment: .bottomLeading) {
                // Before: "hold the print →", pointing across the paper at the thumbprint.
                Text(verbatim: copy.text("hold the print") + " \u{2192}\u{FE0E}")
                    .onbType(.marker, t.size(16, floor: 13)).foregroundStyle(BBColor.red)
                    .lineLimit(1).fixedSize()
                    .rotationEffect(.degrees(-4))
                    .padding(.bottom, 4)
                    .opacity(holding ? 0 : 1)
                // Sealed: the stamp slams where the note was. Nothing here is a signature or a line to sign on (the
                // founder, 2026-11-27 and again after the ink line: no signing logic in this corner).
                BBOnboard.DoubleStamp(Text(verbatim: copy.text("SIGNED IN SWEAT")), color: BBColor.red,
                                      size: t.size(11, floor: 10), face: .anton, tracking: 0.12, angle: -8, lineHeight: nil)
                    .fixedSize()
                    .scaleEffect(stampLanded || reduced ? 1 : 1.9)
                    .opacity(stampLanded ? 0.85 : 0)
                    .offset(x: 30, y: -3)
            }
            witness.onbType(.typewriter, t.size(10.5, floor: 9.5)).foregroundStyle(Color(bbRGB: 0x3D382C))
                .lineLimit(1).fixedSize()
        }
        .padding(.trailing, 8)
        .contentShape(Rectangle())
        // A tap here is never dead: the thumbprint pulses so the eye goes to it.
        .onTapGesture {
            guard !stamped else { return }
            // Not a key style: the paper's tap answers with the choice click itself (TASK-031 allow-list).
            effects.cue(.choiceTapped)
            pulse += 1
        }
        .accessibilityHidden(true)
    }

    /// The one formal line on the paper (docs/14 §3, §5.2; founder, 2026-11-27): "By signing, you agree to the Terms
    /// of Use and the Privacy Policy, which form a legally binding agreement." The pact is style; these two documents
    /// are the agreement. It must be easy to read and its links must look like links (courts have rejected small grey
    /// notices with links in the text colour): the paper's ink, never smaller than the clauses' floor, the two names
    /// in blue ink and underlined. They open the pages (in-app sheets until the website's addresses are configured).
    /// The signature's blue ink: the links' colour, so they read as links against the paper's dark ink.
    private static let linkInk = Color(bbRGB: 0x1A2A6B)

    private func termsLine(_ t: PactType) -> some View {
        // The sentence in ink, each name a link in blue ink and underlined (a name that is not found in the sentence
        // simply stays plain).
        var rest = Substring(copy.text("pact.terms.line"))
        var text = Text(verbatim: "")
        for (name, kind) in [(copy.text("pact.terms.terms"), PactLegal.terms), (copy.text("pact.terms.privacy"), PactLegal.privacy)] {
            guard let r = rest.range(of: name) else { continue }
            var link = AttributedString(String(rest[r]))
            link.link = kind.link
            var piece = Text(link).foregroundColor(Self.linkInk)
            // SwiftUI does not draw an underline on a link run; `PactLinkRenderer` rules it in (iOS 18+).
            if #available(iOS 18.0, *) { piece = piece.customAttribute(PactLinkMark()) }
            text = text + Text(verbatim: String(rest[..<r.lowerBound])) + piece
            rest = rest[r.upperBound...]
        }
        text = text + Text(verbatim: String(rest))
        return text
            .bbFont(.typewriter, t.size(12.5, floor: 12)).lineSpacing(1)
            .modifier(PactLinkUnderline())
            .foregroundStyle(Color(bbRGB: 0x3D382C))
            .tint(Self.linkInk)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                guard let kind = PactLegal(link: url) else { return .systemAction }
                // TASK-031: a text link is a small key (no shared key style can see a link run in a Text).
                effects.cue(.smallKey)
                if let site = kind.site { return .systemAction(site) }
                legal = kind
                return .handled
            })
            .accessibilityIdentifier("onboarding.pact.terms")
    }

    private func thumb(_ t: PactType, pinned: Bool) -> some View {
        BBOnboard.Thumb(label: Text(verbatim: stamped ? copy.text("Stamped.") : copy.text("Hold to sign")),
                        progress: progress, sealed: stamped)
            // A fixed 104 pt seal: its label stays at the designed size so it is never cut ("MANTÉN PARA FIRMAR"
            // needs all of the seal's width at 13 pt). VoiceOver reads the label at any size.
            .dynamicTypeSize(...DynamicTypeSize.large)
            // A tap on the signature corner: one pulse (Reduce Motion: a short flash instead of the scale).
            .keyframeAnimator(initialValue: 1.0, trigger: pulse) { view, k in
                view.scaleEffect(reduced ? 1 : k).brightness(reduced ? (k - 1) * 2 : 0)
            } keyframes: { _ in
                SpringKeyframe(1.14, duration: 0.13, spring: .snappy)
                SpringKeyframe(1.0, duration: 0.3, spring: .bouncy)
            }
            .contentShape(Circle())
            .sensoryFeedback(.success, trigger: stamped)
            // TASK-024: one second (was two); the ink fill and the signature follow `progress`.
            .onLongPressGesture(minimumDuration: Self.holdSeconds, maximumDistance: 45, perform: stamp,
                                onPressingChanged: { pressing in
                guard !stamped else { return }
                if pressing { withAnimation(.linear(duration: Self.holdSeconds)) { progress = 1 } }
                else { withAnimation(.easeOut(duration: 0.2)) { progress = 0 } }
            })
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text(verbatim: copy.text("Hold to sign"))).accessibilityAction { stamp() }
            .accessibilityIdentifier("onboarding.pact.stamp")
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                probe?(PactLayoutReport(level: t.density.level, pinned: pinned, clausePoints: t.clausePoints, thumb: frame))
            }
    }

    /// How long the thumbprint is held to sign.
    // Founder on the phone: 2 s was far too long, 1 s still long: "有个意思就行了".
    static let holdSeconds = 0.6

    private func stamp() {
        guard !stamped else { return }
        effects.cue(.pactSealed)
        // Which terms were accepted, and when (docs/14 §3.2).
        TermsAcceptance.record(version: TermsDocument.bundled?.version ?? 0, at: AppClock.now())
        stamped = true
        progress = 1
        // The stamp slams onto the finished signature (Reduce Motion: it fades in).
        withAnimation(reduced ? .easeOut(duration: 0.15) : .spring(response: 0.22, dampingFraction: 0.5)) { stampLanded = true }
        Task { @MainActor in
            if !reduced { try? await Task.sleep(for: .milliseconds(320)) }
            signed()
        }
    }
}

// MARK: - the terms line's two pages

/// The two names in the pact's terms line. Each opens the website's page once its address is configured
/// (`BarkbellTermsURL` / `BarkbellPrivacyURL` in the Info.plist, from the build settings `BARKBELL_TERMS_URL` /
/// `BARKBELL_PRIVACY_URL`); until then, the app's own pages as a sheet over the pact.
enum PactLegal: String, Identifiable {
    case terms, privacy
    var id: String { rawValue }

    /// The in-text link (never leaves the app; the pact's `openURL` handler catches it).
    var link: URL { URL(string: "barkbell-pact://" + rawValue)! }
    init?(link: URL) {
        guard link.scheme == "barkbell-pact", let kind = PactLegal(rawValue: link.host() ?? "") else { return nil }
        self = kind
    }

    /// The website's page, when the build defines it (an http(s) address); nil today.
    var site: URL? {
        let key = self == .terms ? "BarkbellTermsURL" : "BarkbellPrivacyURL"
        let raw = (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard !raw.hasPrefix("$("), let url = URL(string: raw), ["https", "http"].contains(url.scheme ?? "") else { return nil }
        return url
    }
}

/// The in-app pages: Terms = the full Terms of Use (`TermsCards`, the same document as Settings › About › Terms of
/// Use); Privacy Policy = Settings › About's "Privacy" text.
struct PactLegalSheet: View {
    let kind: PactLegal
    @Environment(CloudSync.self) private var cloud: CloudSync?
    @Environment(\.locale) private var locale

    var body: some View {
        let copy = TrainingCopy(locale: locale)
        switch kind {
        case .terms:
            SettingsSheet(title: "pact.terms.terms", closeID: "pact.legal.close") {
                TermsCards()
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("pact.legal.terms")
        case .privacy:
            SettingsSheet(title: "pact.terms.privacy", closeID: "pact.legal.close") {
                SettingsTextCard(title: copy.text("legal.privacy.title"), paragraphs: [
                    copy.text("legal.privacy.no_tracking"), copy.text("legal.privacy.on_device"),
                ] + (cloud?.isCloudBuild == true ? [copy.text("legal.privacy.icloud")] : []) + [
                    copy.text("legal.privacy.health"), copy.text("legal.privacy.delete"),
                ])
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("pact.legal.privacy")
        }
    }
}

// MARK: - paper pieces

/// Marks a link run in the terms line.
@available(iOS 18.0, *)
private struct PactLinkMark: TextAttribute {}

/// Draws the terms line and rules a thin ink line under its two link runs.
@available(iOS 18.0, *)
private struct PactLinkRenderer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                if run[PactLinkMark.self] != nil {
                    let box = run.typographicBounds
                    let y = box.origin.y + box.descent * 0.55
                    context.fill(Path(CGRect(x: box.rect.minX, y: y, width: box.width, height: 0.9)),
                                 with: .color(Color(bbRGB: 0x1A2A6B)))
                }
                context.draw(run)
            }
        }
    }
}

private struct PactLinkUnderline: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.textRenderer(PactLinkRenderer()) } else { content }
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path(); p.move(to: CGPoint(x: rect.minX, y: rect.midY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)); return p
    }
}

/// Proposes `fraction` of the offered width to its single child and reports the child's height.
private struct FractionLayout: Layout {
    let fraction: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 300
        let h = subviews.first?.sizeThatFits(ProposedViewSize(width: w * fraction, height: nil)).height ?? 0
        return CGSize(width: w, height: h)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width * fraction, height: nil))
    }
}

/// One clause in Special Elite (designed 12.4 / 1.36); the marked phrase gets the red marker under its lower 42 %.
private struct PactClause: View {
    let text: String
    let mark: String?
    var size: CGFloat = 12.4
    var lineHeight: CGFloat = 1.36
    var body: some View {
        styled.onbType(.typewriter, size, lineHeight: lineHeight).fixedSize(horizontal: false, vertical: true)
    }
    private var styled: Text {
        guard let mark, let r = text.range(of: mark) else { return Text(verbatim: text) }
        if #available(iOS 18.0, *) {
            return Text(verbatim: String(text[..<r.lowerBound]))
                + Text(verbatim: String(text[r])).customAttribute(BBOnboard.Marker())
                + Text(verbatim: String(text[r.upperBound...]))
        }
        return Text(verbatim: String(text[..<r.lowerBound]))
            + Text(verbatim: String(text[r])).underline(true, color: BBColor.red.opacity(0.6))
            + Text(verbatim: String(text[r.upperBound...]))
    }
}

/// One hand-drawn ring round a clause number. The six close one after another as `progress` runs 0 → 1 (it is the
/// animatable value, so the hold's own animation drives them in turn).
struct PactRing: Shape {
    var progress: CGFloat
    let index: Int
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let part = min(1, max(0, progress * 6 - CGFloat(index)))
        guard part > 0 else { return Path() }
        return Path(ellipseIn: rect).trimmedPath(from: 0, to: part)
    }
}
