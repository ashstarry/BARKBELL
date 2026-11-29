// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import OpenGymCore
import DesignSystem

// MARK: - 04A-1 poke the body (b2_coach_body.html, right phone)

struct SetupFocus: View {
    @Binding var setup: TrainingSetup
    var next: () -> Void
    @Environment(\.locale) private var locale
    @State private var direction = 0
    @SoundFX private var effects
    private let directions = ["front", "right", "back", "left"]
    private var copy: TrainingCopy { .init(locale: locale) }
    private let groups = [["chest", "shoulders"], ["back"], ["arms"], ["core"], ["legs", "glutes"]]
    private var names: [String] { [copy.text("Chest & shoulders"), copy.text("Back & lats"), copy.text("Arms"), copy.text("Core"), copy.text("Glutes & legs")] }

    var body: some View {
        OnboardingPage {
            OnboardingStepHeader()
            BBOnboard.Headline(Text(verbatim: copy.text("Poke what you want to build."))).padding(.top, 3)
            goals.padding(.top, 12)
            quip.padding(.top, 14).padding(.leading, 44)
            stage.padding(.top, 12)
        } footer: {
            OnboardingAction(title: copy.text("Lock it in"), action: next)
                .padding(.horizontal, 2).accessibilityIdentifier("onboarding.focus.next")
        }
    }

    /// `.goals`: three 42 pt single-choice keys (Anton 17, tracking .05em).
    private var goals: some View {
        HStack(spacing: 8) {
            ForEach(["build", "strength", "lean"], id: \.self) { goal in
                let on = setup.goal == goal
                Button { setup.goal = goal } label: {
                    Text(verbatim: copy.text(goal.uppercased())).onbType(.anton, 17, tracking: 0.05)
                        .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 4)
                        .frame(maxWidth: .infinity).frame(height: 42)
                        .onbPick(on, radius: 12)
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice).zIndex(on ? 1 : 0)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("onboarding.goal." + goal)
            }
        }
    }

    /// `.quip`: the coach reacts to what is poked (normal 700 15, the picked areas in italic 800 capitals).
    private var quip: some View {
        BBOnboard.Balloon(tail: .left(bottom: 11)) {
            quipText.onbType(.barlow(700), 15, tracking: 0.01, lineHeight: 1.1)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(alignment: .topLeading) { OnboardingCoachFace(coach: setup.coachID).offset(x: -46, y: -1) }
    }

    private var quipText: Text {
        let picked = groups.indices.filter(chosen)
        guard !picked.isEmpty else { return Text(verbatim: copy.text("No picks? We'll train your whole body.")) }
        let short = ["chest", "back", "arms", "core", "legs"]
        let list = picked.map { copy.text(short[$0]) }.formatted(.list(type: .and).locale(locale))
        let tail = picked.count == groups.count ? copy.text("Everything? Bold. We'll spread it out.")
            : picked.count >= 3 ? copy.text("Greedy. I respect it.") : copy.text("Finally, somebody with a plan.")
        return Text(verbatim: list.uppercased(with: locale) + ".").font(BBFont.face(.barlow(800, italic: true), 15))
            + Text(verbatim: " " + tail)
    }

    /// `.stage`: 466 pt dotted panel with the figure (291 × 436 at 24, 10), red heat over the poked areas inside
    /// lime dashed rings, the five area labels, TURN and the back-view thumbnail.
    private var stage: some View {
        ZStack(alignment: .topLeading) {
            Ellipse().fill(RadialGradient(colors: [BBColor.lime.opacity(0.28), .clear], center: .center,
                                          startRadius: 0, endRadius: 95 * 0.7))
                .frame(width: 190, height: 26).frame(maxWidth: .infinity)
                .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 14)
            figure.offset(x: 24, y: 10)
            ForEach(zones, id: \.self) { zone in
                Ellipse().strokeBorder(BBColor.lime, style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
                    .shadow(color: BBColor.lime.opacity(0.7), radius: 2.5)
                    .frame(width: zone.ring.width, height: zone.ring.height)
                    .offset(x: 24 + zone.ring.minX, y: 10 + zone.ring.minY)
            }
            .allowsHitTesting(false)
            pills
            turn.frame(maxHeight: .infinity, alignment: .bottom).padding(.leading, 12).padding(.bottom, 10)
            thumbnail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 10).padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity).frame(height: 466)
        .background {
            RoundedRectangle(cornerRadius: 18).fill(Color(bbRGB: 0x111116))
                .overlay(BBOnboard.Dots(color: .white.opacity(0.06), radius: 1.55, pitch: 12, inset: 1.5)
                    .clipShape(RoundedRectangle(cornerRadius: 18)))
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(BBColor.line, lineWidth: 1.5))
    }

    private var pills: some View {
        GeometryReader { box in
            let w = box.size.width
            pill(0, twoLine: true).offset(x: 6, y: 50)
            pill(1, dotted: true).frame(width: w - 6, alignment: .trailing).offset(y: 70)
            pill(2).offset(x: 8, y: 140)
            pill(3).frame(width: w - 8, alignment: .trailing).offset(y: 168)
            pill(4, twoLine: true).offset(x: 6, y: 268)
        }
    }

    private func pill(_ index: Int, twoLine: Bool = false, dotted: Bool = false) -> some View {
        let on = chosen(index)
        return Button {
            toggle(index)
            if index == 1 && on == false && direction == 0 { direction = 2 }
        } label: {
            // Keep "&" with the word before it (SwiftUI otherwise breaks "GLUTES / & LEGS"; CSS keeps "GLUTES &").
            BBOnboard.Pill(Text(verbatim: names[index].replacingOccurrences(of: " & ", with: "\u{00A0}& ")), on: on,
                           glyph: dotted && !on ? .turn : nil, twoLine: twoLine, dotted: dotted && !on)
                .fixedSize(horizontal: !twoLine, vertical: true)
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.choice)
        .contentShape(Rectangle().inset(by: -5))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("onboarding.focus." + groups[index][0])
    }

    private var turn: some View {
        HStack(spacing: 7) {
            Button { rotate(-1) } label: { BBOnboard.Icon(.left, size: 16).foregroundStyle(BBColor.lime) }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice).frame(width: 16, height: 16).contentShape(Rectangle().inset(by: -14))
                .accessibilityLabel(Text(verbatim: copy.text("Turn left")))
            Text(verbatim: copy.text("TURN")).onbType(.barlow(800), 13, tracking: 0.12).foregroundStyle(BBOnboard.Ink.sub)
            Button { rotate(1) } label: { BBOnboard.Icon(.right, size: 16).foregroundStyle(BBColor.lime) }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice).frame(width: 16, height: 16).contentShape(Rectangle().inset(by: -14))
                .accessibilityLabel(Text(verbatim: copy.text("Turn right")))
        }
    }

    /// `.backthumb`: the opposite view in a tilted 68 × 88 window; tap to flip.
    private var thumbnail: some View {
        let showsBack = direction != 2
        return Button { direction = showsBack ? 2 : 0 } label: {
            BBOnboard.Ink.strip
                .frame(width: 68 - 5, height: 88 - 5)
                .overlay(alignment: .top) {
                    TrainingArt.asset("poke_" + sex + (showsBack ? "_back" : "_front")).scaledToFit()
                        .frame(width: 118 * 2 / 3, height: 118).padding(.top, 4 - 2.5)
                }
                .overlay(alignment: .bottom) {
                    Text(verbatim: copy.text(showsBack ? "BACK" : "FRONT")).onbType(.barlow(800), 13, tracking: 0.12)
                        .foregroundStyle(BBColor.lime).lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.top, 1).padding(.bottom, 2).frame(maxWidth: .infinity).background(BBColor.ink)
                }
                .clipShape(RoundedRectangle(cornerRadius: 9.5))
            .padding(2.5)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.black).offset(x: 3, y: 4)
                    RoundedRectangle(cornerRadius: 13.5).fill(Color(bbRGB: 0x4A4B58)).padding(-1.5)
                    RoundedRectangle(cornerRadius: 12).fill(BBOnboard.Ink.strip)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(BBColor.ink, lineWidth: 2.5))
            .rotationEffect(.degrees(3))
        }
        .buttonStyle(BBPressStyle()).bbKeySound(.choice)
        .accessibilityLabel(Text(verbatim: copy.text(showsBack ? "Back view" : "Front")))
    }

    private var sex: String { setup.sex ?? "male" }

    /// The figure masked to its own silhouette, with the poked areas multiplied in red.
    private var figure: some View {
        let image = TrainingArt.asset("poke_" + sex + "_" + directions[direction])
        return ZStack(alignment: .topLeading) {
            image.scaledToFit()
            ForEach(zones, id: \.self) { zone in
                Ellipse().fill(EllipticalGradient(stops: [
                    .init(color: BBColor.red.opacity(0.95), location: 0),
                    .init(color: BBColor.red.opacity(0.7), location: 0.5),
                    .init(color: BBColor.red.opacity(0), location: 0.74)], center: .center, startRadiusFraction: 0,
                    endRadiusFraction: 0.7071))
                .frame(width: zone.hot.width, height: zone.hot.height)
                .offset(x: zone.hot.minX, y: zone.hot.minY)
                .blendMode(.multiply)
            }
        }
        .frame(width: 291, height: 436, alignment: .topLeading)
        .compositingGroup()
        .mask(image.scaledToFit().frame(width: 291, height: 436))
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { value in
            let x = value.location.x / 291, y = value.location.y / 436
            guard y > 0.16, y < 0.95, x > 0.1, x < 0.9 else { return }
            // Not a key style: the body map's tap answers with the choice click itself (TASK-031 allow-list).
            effects.cue(.choiceTapped)
            if y >= 0.51 { toggle(4) }
            else if (x < 0.34 || x > 0.66) && y > 0.25 { toggle(2) }
            else if y > 0.31 { toggle(direction == 2 ? 1 : 3) }
            else { toggle(direction == 2 ? 1 : 0) }
        })
        .simultaneousGesture(DragGesture(minimumDistance: 22).onEnded { v in
            if abs(v.translation.width) > abs(v.translation.height) { rotate(v.translation.width < 0 ? 1 : -1) }
        })
        .accessibilityHidden(true)
    }

    /// Heat (`.hot`) and ring (`.ring`) boxes in the figure's 291 × 436 space. Front chest and legs are the CSS
    /// values; the other areas and views follow the same drawings.
    private struct Zone: Hashable { let hot: CGRect; let ring: CGRect }
    private var zones: [Zone] {
        let side = direction == 1 || direction == 3
        var out: [Zone] = []
        func add(_ hot: CGRect, ring: CGRect? = nil) { out.append(Zone(hot: hot, ring: ring ?? hot.insetBy(dx: 2, dy: 0).offsetBy(dx: 2, dy: 0))) }
        if chosen(0) && direction != 2 {
            side ? add(CGRect(x: 120, y: 70, width: 60, height: 70)) : add(CGRect(x: 70, y: 72, width: 150, height: 80), ring: CGRect(x: 72, y: 72, width: 146, height: 80))
        }
        if chosen(1) && direction != 0 {
            side ? add(CGRect(x: 110, y: 80, width: 60, height: 80)) : add(CGRect(x: 76, y: 72, width: 140, height: 120))
        }
        if chosen(2) {
            if side { add(CGRect(x: 120, y: 110, width: 50, height: 100)) }
            else {
                add(CGRect(x: 22, y: 112, width: 64, height: 110))
                add(CGRect(x: 205, y: 112, width: 64, height: 110))
            }
        }
        if chosen(3) && direction != 2 { add(CGRect(x: 106, y: 148, width: 80, height: 80)) }
        if chosen(4) {
            side ? add(CGRect(x: 100, y: 222, width: 90, height: 150)) : add(CGRect(x: 82, y: 232, width: 128, height: 128), ring: CGRect(x: 84, y: 232, width: 124, height: 128))
        }
        return out
    }

    private func rotate(_ change: Int) { direction = (direction + change + directions.count) % directions.count }
    private func chosen(_ index: Int) -> Bool { groups[index].contains(where: setup.focusAreas.contains) }
    private func toggle(_ index: Int) {
        var values = Set(setup.focusAreas)
        if chosen(index) { values.subtract(groups[index]) } else { values.formUnion(groups[index]) }
        setup.focusAreas = values.sorted()
    }
}

// MARK: - 04A-2 set your starting line (b2_setup.html, left phone)

struct SetupCalibration: View {
    @Binding var setup: TrainingSetup
    var next: () -> Void
    @Environment(\.locale) private var locale
    @SoundFX private var effects
    private var copy: TrainingCopy { .init(locale: locale) }
    private var unit: MassUnit { MassUnit(rawValue: setup.weightUnit) ?? .lb }
    private var display: Double { Mass.kilograms(setup.bodyweightKg ?? Mass.pounds(165).kilograms).value(in: unit) }

    var body: some View {
        OnboardingPage {
            OnboardingStepHeader()
            BBOnboard.Headline(Text(verbatim: copy.text("Set your starting line."))).padding(.top, 3)
            Text(verbatim: copy.text("We guess your first weights. Your first workout corrects us."))
                .onbType(.barlow(600), 15, lineHeight: 1.2).foregroundStyle(BBOnboard.Ink.sub)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 5)
            BBOnboard.SectionLabel(Text(verbatim: copy.text("I’M"))).padding(EdgeInsets(top: 20, leading: 2, bottom: 9, trailing: 2))
            sexes
            BBOnboard.SectionLabel(Text(verbatim: copy.text("BODYWEIGHT"))) { units }
                .padding(EdgeInsets(top: 20, leading: 2, bottom: 9, trailing: 2))
            weigh
            BBOnboard.SectionLabel(Text(verbatim: copy.text("TIME UNDER THE BAR"))).padding(EdgeInsets(top: 20, leading: 2, bottom: 9, trailing: 2))
            experience
        } footer: {
            OnboardingAction(title: copy.text("Next: your targets")) {
                if setup.sex == nil { setup.sex = "male" }
                setup.addressMode = setup.sex ?? "neutral"
                if setup.bodyweightKg == nil { setMass(display) }
                next()
            }
            .padding(.horizontal, 2).accessibilityIdentifier("onboarding.calibrate.next")
        }
    }

    /// `.sexes`: two 190 pt picture cards (`.pick.sex`); the chosen one gets rays and a yellow name strip.
    private var sexes: some View {
        HStack(spacing: 12) {
            ForEach(["male", "female"], id: \.self) { id in
                let on = (setup.sex ?? "male") == id
                Button { setup.sex = id } label: {
                    let border: CGFloat = on ? 3 : 2
                    VStack(spacing: 0) {
                        ZStack {
                            if on { BBOnboard.Rays(Color(bbRGB: 0x3A4A14), Color(bbRGB: 0x52681C)) }
                            else {
                                Color(bbRGB: 0x1B1B22)
                                BBOnboard.Dots(color: .white.opacity(0.07), radius: 1.55, pitch: 11, inset: 0)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .top) {
                            TrainingArt.asset("poke_" + id + "_front").scaledToFit().frame(width: 226, height: 339)
                                .padding(.top, 8).accessibilityHidden(true)
                        }
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 14 - border, topTrailingRadius: 14 - border))
                        Text(verbatim: id == "male" ? copy.text("MALE") : copy.text("FEMALE"))
                            .onbType(.anton, 22, tracking: 0.06).lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity).frame(height: 42 - 3)
                            .background(on ? BBColor.yellow : BBOnboard.Ink.strip)
                            .overlay(alignment: .top) { Rectangle().fill(BBColor.ink).frame(height: 3).offset(y: -3) }
                            .padding(.top, 3)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14 - border))
                    .padding(border)
                    .frame(height: 190)
                    .onbPick(on, radius: 14, tilt: -1.6)
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice).zIndex(on ? 1 : 0)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("onboarding.sex." + id)
            }
        }
    }

    private var units: some View {
        HStack(spacing: 0) {
            ForEach([MassUnit.lb, .kg], id: \.rawValue) { value in
                let on = unit == value
                Button { setup.weightUnit = value.rawValue } label: {
                    Text(verbatim: value.rawValue.uppercased()).onbType(.barlow(800), 13, tracking: 0.1)
                        .padding(.horizontal, 10).padding(.vertical, 2)
                        .foregroundStyle(on ? BBColor.ink : BBColor.dim).background(on ? BBColor.lime : .clear)
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice).contentShape(Rectangle().inset(by: -12))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 7)).padding(2)
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(BBOnboard.Ink.dash, lineWidth: 2))
    }

    /// `.darkcard.weigh`: the big lime number over the dial.
    private var weigh: some View {
        let step = unit == .lb ? 1.0 : 0.5
        let low = unit == .lb ? 22.0 : 10.0
        let high = unit == .lb ? 880.0 : 400.0
        return VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: display.formatted(.number.locale(locale).precision(.fractionLength(0...1))))
                    .onbType(.anton, 66, tracking: 0.01, lineHeight: 0.95).foregroundStyle(BBColor.lime)
                Text(verbatim: unit.rawValue.uppercased()).onbType(.anton, 22, tracking: 0.05).foregroundStyle(BBOnboard.Ink.steel)
            }
            .accessibilityHidden(true)
            BodyweightDial(value: display, step: step, range: low...high, unit: unit.rawValue.uppercased(), set: setMass)
        }
        .padding(12 + 1.5)
        .frame(maxWidth: .infinity)
        .bbBox(16, fill: BBColor.card, border: BBColor.line, width: 1.5)
    }

    /// `.exps`: three 74 pt keys, title over a one-line description.
    private var experience: some View {
        HStack(spacing: 9) {
            ForEach(["beginner", "intermediate", "advanced"], id: \.self) { value in
                let on = setup.experience == value
                let title = value == "beginner" ? copy.text("NEW") : value == "intermediate" ? copy.text("SOME") : copy.text("1+ YEAR")
                let small = value == "beginner" ? copy.text("just starting") : value == "intermediate" ? copy.text("know the lifts") : copy.text("steady")
                Button { setup.experience = value } label: {
                    VStack(spacing: 3) {
                        Text(verbatim: title).onbType(.anton, 21, tracking: 0.05).lineLimit(1).minimumScaleFactor(0.6)
                        Text(verbatim: small).onbType(.barlow(700), 13)
                            .foregroundStyle(on ? BBOnboard.Ink.onYellow : BBColor.dim).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(minHeight: 74)
                    .onbPick(on, radius: 14, tilt: -1.6)
                }
                .buttonStyle(BBPressStyle()).bbKeySound(.choice).zIndex(on ? 1 : 0)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("onboarding.experience." + value)
            }
        }
    }

    private func setMass(_ value: Double) { setup.bodyweightKg = Mass(value, unit: unit).kilograms }
}

/// `.ruler`: a 46 pt dial. Minor ticks every unit (1.5 pt, `#3A3B48`, 11 tall), major every 5 (2 pt, `#6B6C7A`,
/// 20 tall) with JetBrains Mono 800 13 numbers; the lime index (4 pt, glow) stays centred while the scale moves.
/// Five units span 18.5 % of the width, as the prototype's numbers do. Buttons-free: drag, or VoiceOver adjust.
private struct BodyweightDial: View {
    var value: Double
    var step: Double
    var range: ClosedRange<Double>
    var unit: String
    var set: (Double) -> Void
    @State private var origin: Double?
    @Environment(\.locale) private var locale

    var body: some View {
        GeometryReader { box in
            let width = box.size.width, unitGap = width * 0.185 / 5
            Canvas { ctx, size in
                let center = size.width / 2
                let current = (value / step).rounded()
                let spread = Int(ceil(center / unitGap)) + 1
                for k in -spread...spread {
                    let tick = current + Double(k)
                    let v = tick * step
                    guard range.contains(v) else { continue }
                    let x = center + CGFloat(k) * unitGap
                    let major = Int(tick).isMultiple(of: 5)
                    let rect = major ? CGRect(x: x - 1, y: 0, width: 2, height: 20) : CGRect(x: x - 0.75, y: 0, width: 1.5, height: 11)
                    ctx.fill(Path(rect), with: .color(major ? BBOnboard.Ink.muted : BBOnboard.Ink.dash))
                    if major {
                        let label = Text(verbatim: v.formatted(.number.locale(locale).precision(.fractionLength(0...1))))
                            .font(BBFont.face(.mono(800), 13)).foregroundColor(k == 0 ? BBColor.lime : BBOnboard.Ink.ruler)
                        ctx.draw(label, at: CGPoint(x: x, y: size.height - 4), anchor: .bottom)
                    }
                }
            }
            .overlay(alignment: .top) {
                Rectangle().fill(BBColor.lime).frame(width: 4, height: max(0, box.size.height - 21))
                    .shadow(color: BBColor.lime.opacity(0.7), radius: 5)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { v in
                let start = origin ?? value
                if origin == nil { origin = start }
                update(start - Double(v.translation.width / unitGap) * step)
            }.onEnded { _ in origin = nil })
        }
        .frame(height: 46 - 3)
        .clipShape(RoundedRectangle(cornerRadius: 8.5))
        .padding(1.5)
        .background(Color(bbRGB: 0x0D0D11), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(bbRGB: 0x2C2C37), lineWidth: 1.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: TrainingCopy(locale: locale).text("BODYWEIGHT")))
        .accessibilityValue(Text(verbatim: value.formatted(.number.locale(locale).precision(.fractionLength(0...1))) + " " + unit))
        .accessibilityAdjustableAction { direction in
            switch direction { case .increment: update(value + step); case .decrement: update(value - step); @unknown default: break }
        }
        .accessibilityIdentifier("onboarding.weight")
    }
    private func update(_ next: Double) { set(min(range.upperBound, max(range.lowerBound, (next / step).rounded() * step))) }
}
