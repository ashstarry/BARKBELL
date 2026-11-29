// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// A stable composition for one interruption. Create a fresh placement per event.
public struct BBInterruptPlacement: Equatable {
    /// Corner or side from which a character breaks into the panel.
    public enum Edge: CaseIterable { case bottomLeading, bottomTrailing, topLeading, topTrailing, leading, trailing }
    public let edge: Edge
    public let angle: Double

    /// Pass an explicit pose for previews or a directed event.
    public init(edge: Edge, angle: Double) { self.edge = edge; self.angle = angle }

    /// Samples only when called. A seeded generator makes director tests reproducible.
    public static func random<R: RandomNumberGenerator>(using generator: inout R) -> Self {
        let edges = Edge.allCases
        return Self(edge: edges[Int.random(in: edges.indices, using: &generator)],
                    angle: Double.random(in: 2...6, using: &generator) * (Bool.random(using: &generator) ? -1 : 1))
    }

    /// The coach enters from the left half of the page.
    var isLeading: Bool { edge == .leading || edge == .bottomLeading || edge == .topLeading }
    /// The coach enters high on its side (the top corners and the plain sides) instead of from the bottom corner.
    var isHigh: Bool { !(edge == .bottomLeading || edge == .bottomTrailing) }
}

/// Full-screen interrupt art direction. CHILL overtime uses `BBChillBar` instead.
public enum BBInterruptStyle {
    case speech, shout, care, drillOvertime, savageOvertime
}

private struct InterruptSafeTopKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
public extension EnvironmentValues {
    /// The screen's safe-area top for full-screen moments drawn inside an emulated (scaled) screen; nil = read it.
    var bbInterruptSafeTop: CGFloat? {
        get { self[InterruptSafeTopKey.self] }
        set { self[InterruptSafeTopKey.self] = newValue }
    }
}

/// `.interrupt`: the coach bursts onto the whole page (`b1_coach_pop.html`, `b3_cardio_overtime.html`). A flat veil
/// covers the screen edge to edge, header included (no rays, no glow: `docs/08` §11.1f); the coach cut-out breaks in
/// from the placement's corner with a 6 5 ink drop; the line is lettered in a burst or a big balloon, with the sound
/// word over it; full-screen overtime puts the measured time at the top as the hero and the next-set key at the bottom.
/// Positions are the prototypes' CSS (393 × 852 phone, 48 pt status row): top-anchored pieces move down with the
/// device's safe area, bottom-anchored ones stay on the screen's bottom edge; the left-entry compositions mirror.
public struct BBCoachInterrupt<Character: View, Actions: View>: View {
    let style: BBInterruptStyle
    let message: Text
    let line: String?
    let sound: Text?
    let soundWord: String?
    let overtime: Text?
    let overLabel: Text?
    let shout: String?
    let hint: Text?
    let record: Bool
    /// Normalized head box in the cut-out (cap / hair to chin); lettering never covers it.
    let face: CGRect
    let dismiss: () -> Void
    let character: Character
    let actions: Actions
    private var customBalloon: ((BBInterruptPlacement) -> AnyView)?
    @State private var placement: BBInterruptPlacement
    @BBReduceMotion private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.bbInterruptSafeTop) private var safeTopOverride
    @State private var appeared = false

    /// Omit placement to randomize the entry for this presentation. Supply an overtime clock for drill/savage;
    /// the host owns timing, de-duplication and input deferral. `portraitFace` is the head box in the cut-out:
    /// lettering never covers it. (`protectedTopHeight` is no longer used: the veil covers the whole page.)
    public init(style: BBInterruptStyle, message: Text, sound: Text? = nil, overtime: Text? = nil,
                placement: BBInterruptPlacement? = nil, protectedTopHeight: CGFloat = 0,
                portraitFace: CGRect = CGRect(x: 0.26, y: 0.02, width: 0.48, height: 0.48), onDismiss: @escaping () -> Void,
                @ViewBuilder character: () -> Character, @ViewBuilder actions: () -> Actions) {
        self.style = style; self.message = message; line = nil; self.sound = sound; soundWord = nil; self.overtime = overtime
        overLabel = nil; shout = nil; hint = nil; record = false; face = portraitFace
        dismiss = onDismiss; self.character = character(); self.actions = actions()
        _placement = State(initialValue: placement ?? Self.randomPlacement())
    }

    /// The lettered form. `line` is the coach's sentence (first sentence set in capitals); `record` stages the
    /// NEW PR! page (`sound` as the giant word, the line in a big balloon); `shout` is the savage overtime burst's
    /// word; `overLabel` the tag under the overtime clock; `hint` the quiet line at the bottom (tap anywhere).
    public init(style: BBInterruptStyle, line: String, record: Bool = false, sound: String? = nil, overtime: Text? = nil,
                overLabel: Text? = nil, shout: String? = nil, hint: Text? = nil, placement: BBInterruptPlacement? = nil,
                portraitFace: CGRect = CGRect(x: 0.26, y: 0.02, width: 0.48, height: 0.48), onDismiss: @escaping () -> Void,
                @ViewBuilder character: () -> Character, @ViewBuilder actions: () -> Actions) {
        self.style = style; message = Text(verbatim: line); self.line = line
        self.sound = sound.map { Text(verbatim: $0) }; soundWord = sound; self.overtime = overtime
        self.overLabel = overLabel; self.shout = shout; self.hint = hint; self.record = record; face = portraitFace
        dismiss = onDismiss; self.character = character(); self.actions = actions()
        _placement = State(initialValue: placement ?? Self.randomPlacement())
    }

    private static func randomPlacement() -> BBInterruptPlacement {
        var generator = SystemRandomNumberGenerator()
        return BBInterruptPlacement.random(using: &generator)
    }

    /// Replaces the default callout with a host-provided balloon, preserving the event's placement.
    public func balloonContent<Balloon: View>(
        @ViewBuilder _ content: @escaping (BBInterruptPlacement) -> Balloon
    ) -> Self {
        var result = self
        result.customBalloon = { AnyView(content($0)) }
        return result
    }

    private var overtimeStyle: Bool { style == .savageOvertime || style == .drillOvertime }
    private var savage: Bool { style == .savageOvertime }
    /// The line goes in a burst (shouted) or a big balloon (spoken, cared, recorded, overtime).
    private var burstLine: Bool { !record && (style == .shout || style == .drillOvertime) }

    public var body: some View {
        GeometryReader { safe in
        // The safe area's top edge on screen (a reader that ignores the safe area reports no insets).
        let top = safeTopOverride ?? safe.frame(in: .global).minY
        GeometryReader { screen in
            let w = screen.size.width, h = screen.size.height
            let t = max(0, top - 48)
            let lead = placement.isLeading
            let high = placement.isHigh
            ZStack(alignment: .topLeading) {
                veil.frame(width: w, height: h)
                    .contentShape(Rectangle()).onTapGesture(perform: dismiss)
                coach(w: w, h: h, lead: lead, high: high)
                if let clock = overtime { overClock(clock).pin(w, h, right: 12, top: 58 + t) }
                callouts(w: w, h: h, t: t, lead: lead, high: high)
                if overtimeStyle {
                    LinearGradient(stops: [.init(color: .clear, location: 0),
                                           .init(color: Color(.sRGB, red: 18 / 255, green: 3 / 255, blue: 3 / 255, opacity: 0.97), location: 0.48),
                                           .init(color: Color(.sRGB, red: 18 / 255, green: 3 / 255, blue: 3 / 255, opacity: 0.97), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .opacity(savage ? 1 : 0.85)
                        .frame(width: w, height: 190).pin(w, h, left: 0, bottom: 0).allowsHitTesting(false)
                    VStack(spacing: 15) { actions }
                        .frame(width: max(0, w - 36)).pin(w, h, left: 18, bottom: 28)
                } else {
                    VStack(spacing: 0) { actions; hintView }
                        .frame(width: w).pin(w, h, left: 0, bottom: 26)
                }
            }
            .frame(width: w, height: h, alignment: .topLeading)
        }
        .ignoresSafeArea()
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, dismiss)
        .sensoryFeedback(.impact(weight: .light), trigger: appeared) { _, visible in
            visible && !reduceMotion && style != .care
        }
        .onAppear { withAnimation(BBMotion.entrance(reduceMotion: reduceMotion)) { appeared = true } }
    }

    // MARK: veil

    @ViewBuilder private var veil: some View {
        if savage { Color(.sRGB, red: 26 / 255, green: 4 / 255, blue: 4 / 255, opacity: 0.82) }
        else if style == .drillOvertime { Color(.sRGB, red: 7 / 255, green: 7 / 255, blue: 9 / 255, opacity: 0.8) }
        else { Color(.sRGB, red: 7 / 255, green: 7 / 255, blue: 9 / 255, opacity: record ? 0.66 : 0.74) }
    }

    // MARK: coach (`.coachcut`)

    /// Size, side offset, bottom and tilt of the cut-out for this style and corner, as seen entering from the right
    /// (CSS of the page that shows that corner; the left entries mirror it, the high corners are designed from them).
    private func coachPose(high: Bool) -> (size: CGFloat, side: CGFloat, bottom: CGFloat, angle: Double) {
        // 11 SAVAGE: 372 wide, 98 past the edge, bottom 92, 6° into the page (from the left in the mockup).
        if overtimeStyle { return high ? (330, -86, 92, -5) : (372, -98, 92, -6) }
        // 09·B: 330 wide, 112 past the edge, bottom 150, 9°.
        if record || style == .care || style == .speech { return high ? (330, -112, 150, -9) : (372, -98, 40, -6) }
        // 09·A: 400 wide, right −92, bottom −34, −7°.
        return high ? (340, -104, 150, -8) : (400, -92, -34, -7)
    }

    /// The cut-out's head on screen (before its few degrees of tilt), widened by a margin for that tilt.
    private func faceRect(w: CGFloat, h: CGFloat, lead: Bool, high: Bool) -> CGRect {
        let pose = coachPose(high: high)
        let x0 = lead ? pose.side : w - pose.side - pose.size
        let y0 = h - pose.bottom - pose.size
        let fx = lead && !record ? 1 - face.maxX : face.minX
        return CGRect(x: x0 + fx * pose.size, y: y0 + face.minY * pose.size,
                      width: face.width * pose.size, height: face.height * pose.size).insetBy(dx: -12, dy: -12)
    }

    private func coach(w: CGFloat, h: CGFloat, lead: Bool, high: Bool) -> some View {
        let pose = coachPose(high: high)
        // The cut-outs face the reader's left; from the left they are mirrored to face into the page (09·B keeps
        // the standing pose unmirrored and leans it the other way instead, as the prototype does).
        let flip = lead && !record
        let angle = lead && record ? -pose.angle : pose.angle
        return character
            .frame(width: pose.size, height: pose.size)
            .shadow(color: BBColor.ink, radius: 0, x: -6, y: 5)
            .rotationEffect(.degrees(angle))
            .scaleEffect(x: flip ? -1 : 1, y: 1)
            .offset(x: appeared || reduceMotion ? 0 : (lead ? -w * 0.6 : w * 0.6))
            .pin(w, h, left: lead ? pose.side : nil, right: lead ? nil : pose.side, bottom: pose.bottom)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    // MARK: lettering

    @ViewBuilder private func callouts(w: CGFloat, h: CGFloat, t: CGFloat, lead: Bool, high: Bool) -> some View {
        let text = line ?? ""
        let pop = appeared || reduceMotion
        let sideTail: BBTailSpec = lead ? .bigLeft : .bigRight
        let downTail: BBTailSpec = lead ? .bigBottomLeft : .bigBottomRight
        if let customBalloon {
            // A host balloon is lettered across the coach's torso, just under the face.
            let head = faceRect(w: w, h: h, lead: lead, high: high)
            let pose = coachPose(high: high)
            let inner = lead ? max(12, pose.side + pose.size * 0.5) : max(12, pose.side + pose.size * 0.5)
            customBalloon(placement)
                .frame(width: max(0, w - inner - 12), alignment: lead ? .leading : .trailing)
                .pin(w, h, left: lead ? inner : nil, right: lead ? nil : inner, top: head.maxY + 16)
        } else if record {
            // 09·B: giant NEW PR! (86, line-height .86, stroke 3.5, 6 6 drop, −8°) in the top corner on the coach's
            // side; the line in a big balloon beside the coach (left 176, right 14, bottom 268, 3°, tail to the left).
            if let word = soundWord ?? (sound == nil ? nil : "") {
                // "NEW PR!" set on two lines like the prototype's `NEW<br>PR!` (line boxes of 86 × .86).
                let words = word.split(separator: " ", maxSplits: 1).map(String.init)
                VStack(alignment: lead ? .leading : .trailing, spacing: 86 * (0.86 - 1.08)) {
                    ForEach(Array(words.enumerated()), id: \.offset) { _, part in
                        BBStrokedLettering(Text(verbatim: part), size: 86, fill: BBColor.yellow, stroke: 3.5,
                                           drop: CGSize(width: 6, height: 6))
                    }
                }
                .rotationEffect(.degrees(lead ? -8 : 8))
                .scaleEffect(pop ? 1 : 0.4).opacity(pop ? 1 : 0)
                .pin(w, h, left: lead ? 22 : nil, right: lead ? nil : 22, top: 118 + t - 86 * (1.08 - 0.86) / 2)
            }
            let balloon = bigBalloon(text, size: 25, tail: high ? sideTail : downTail)
                .frame(width: max(0, w - 190))
                .rotationEffect(.degrees(lead ? 3 : -3))
                .scaleEffect(pop ? 1 : 0.6).opacity(pop ? 1 : 0)
            if high { balloon.pin(w, h, left: lead ? 176 : nil, right: lead ? nil : 176, bottom: 268) }
            else { balloon.pin(w, h, left: lead ? 176 : nil, right: lead ? nil : 176, top: 300 + t) }
        } else if burstLine {
            // 09·A (and DRILL overtime): the line in the burst opposite the coach — 330 × 230 at left −18 / top 138,
            // −9°, shadow +10 +12 — and the sound word (white 44, 11°) at 176 / 98.
            let top: CGFloat = (style == .drillOvertime ? 165 : 138) + t
            BBInterruptBurst(line == nil ? "" : text, fill: BBColor.yellow, size: 37, lineHeight: 0.98, padX: 62,
                             width: 330, height: 230, shadow: CGSize(width: 10, height: 12), angle: lead ? 9 : -9)
                .overlay {
                    if line == nil {
                        message.font(BBFont.face(.barlow(800, italic: true), 30, relativeTo: .title)).textCase(.uppercase)
                            .multilineTextAlignment(.center).foregroundStyle(BBColor.ink).minimumScaleFactor(0.5)
                            .frame(width: 206, height: 150).rotationEffect(.degrees(lead ? 9 : -9))
                    }
                }
                .scaleEffect(pop ? 1 : 0.5).opacity(pop ? 1 : 0)
                .pin(w, h, left: lead ? nil : -18, right: lead ? -18 : nil, top: top)
            if let sound, style != .drillOvertime {
                BBSoundWord(sound, color: .white, size: 44, angle: lead ? -11 : 11)
                    .scaleEffect(pop ? 1 : 0.4)
                    .pin(w, h, left: lead ? nil : 176, right: lead ? 176 : nil, top: 98 + t)
            }
        } else {
            // 11 SAVAGE: the red burst (316 × 212, left −24, top 165, −7°, shadow +10 +11) carries the shout word; the
            // line goes in a big balloon at the coach's head (left 168, right 12, top 372, 3°, 23 pt, tail down to it).
            // Spoken and caring moments use the same balloon with the sound word instead of the burst.
            if savage, let shout {
                let near = lead != high
                BBInterruptBurst(shout, fill: BBColor.red, ink: .white, size: 36, lineHeight: 0.98, padX: 58,
                                 width: 316, height: 212, shadow: CGSize(width: 10, height: 11), angle: near ? -7 : 7)
                    .scaleEffect(pop ? 1 : 0.5).opacity(pop ? 1 : 0)
                    .pin(w, h, left: near ? -24 : nil, right: near ? nil : -24, top: 165 + t)
            } else if let sound, !overtimeStyle {
                BBSoundWord(sound, color: .white, size: 44, angle: lead ? -11 : 11)
                    .scaleEffect(pop ? 1 : 0.4)
                    .pin(w, h, left: lead ? 40 : nil, right: lead ? nil : 40, top: 150 + t)
            }
            let size: CGFloat = overtimeStyle ? 23 : 25
            let tail = overtimeStyle || !high ? downTail : sideTail
            let balloon = bigBalloon(text, size: size, tail: tail)
                .frame(width: max(0, w - (overtimeStyle ? 180 : 190)))
                .rotationEffect(.degrees(lead ? 3 : -3))
                .scaleEffect(pop ? 1 : 0.6).opacity(pop ? 1 : 0)
            let inset: CGFloat = overtimeStyle ? 168 : 176
            let head = faceRect(w: w, h: h, lead: lead, high: high)
            // The balloon's columns; if a coach's head reaches into them, the balloon sits above the head instead.
            let span = lead ? (inset...(w - 12)) : (12...(w - inset))
            let clash = head.maxX > span.lowerBound && head.minX < span.upperBound
            if high && !overtimeStyle {
                balloon.pin(w, h, left: lead ? inset : nil, right: lead ? nil : inset, bottom: 268)
            } else if clash {
                balloon.pin(w, h, left: lead ? inset : nil, right: lead ? nil : inset, bottom: h - head.minY)
            } else {
                balloon.pin(w, h, left: lead ? inset : nil, right: lead ? nil : inset, top: (overtimeStyle ? 372 : 300) + t)
            }
        }
    }

    /// The big balloon with the lettered line, or the caller's `Text` for the older initializer.
    @ViewBuilder private func bigBalloon(_ text: String, size: CGFloat, tail: BBTailSpec) -> some View {
        if line != nil {
            BBBigBalloon(text, size: size, tail: tail)
        } else {
            BBBalloonBox(fill: .white, radius: 26, border: 4, shadow: CGSize(width: 7, height: 8),
                         padding: EdgeInsets(top: 14, leading: 18, bottom: 16, trailing: 18), tail: tail) {
                message.font(BBFont.face(.barlow(800, italic: true), size, relativeTo: .title3))
                    .foregroundStyle(BBColor.ink).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// `.ot .over`: Bangers 98 / .9 white, 4 pt ink stroke, 7 7 drop (red on SAVAGE, yellow on DRILL), right-aligned,
    /// 6°; the tag under it in ink with the accent colour (Barlow 800 14, tracking .2em, padding 2 8, 2 pt above).
    private func overClock(_ clock: Text) -> some View {
        let accent = savage ? BBColor.red : BBColor.yellow
        return VStack(alignment: .trailing, spacing: 2) {
            BBStrokedLettering(clock.monospacedDigit(), size: 98, fill: .white, stroke: 4, drop: CGSize(width: 7, height: 7),
                               dropColor: accent, tracking: 0.02)
                .frame(height: 88)
            if let overLabel {
                overLabel.font(BBFont.face(.barlow(800), 14, relativeTo: .caption)).tracking(14 * 0.2)
                    .foregroundStyle(accent).padding(.horizontal, 8).padding(.vertical, 2).background(BBColor.ink)
                    .fixedSize()
            }
        }
        .rotationEffect(.degrees(6))
        .accessibilityElement(children: .combine)
    }

    /// `.interrupt .tap`: Barlow 700 12, tracking .18em, capitals, white at .55, centred 26 pt above the bottom.
    @ViewBuilder private var hintView: some View {
        if let hint {
            hint.font(BBFont.face(.barlow(700), 12, relativeTo: .caption)).tracking(12 * 0.18).textCase(.uppercase)
                .foregroundStyle(Color.white.opacity(0.55)).multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .allowsHitTesting(false)
        }
    }
}

private extension View {
    /// CSS absolute positioning inside a `w × h` screen: any of left / right / top / bottom (negative allowed).
    func pin(_ w: CGFloat, _ h: CGFloat, left: CGFloat? = nil, right: CGFloat? = nil, top: CGFloat? = nil,
             bottom: CGFloat? = nil) -> some View {
        let horizontal: HorizontalAlignment = left != nil ? .leading : right != nil ? .trailing : .center
        let vertical: VerticalAlignment = top != nil ? .top : bottom != nil ? .bottom : .center
        return self.fixedSize(horizontal: false, vertical: true)
            .padding(.leading, left ?? 0).padding(.trailing, right ?? 0)
            .padding(.top, top ?? 0).padding(.bottom, bottom ?? 0)
            .frame(width: w, height: h, alignment: Alignment(horizontal: horizontal, vertical: vertical))
    }
}

/// `.interrupt .burst` + `.burst.burst-shadow`: the flat impact shape of the full-screen moments — no outline; a
/// second ink burst under it, offset by `shadow`; the line centred (Barlow 800 italic, capitals) within `padX`.
/// Long lines step down in size until they fit. `angle` turns each layer about its own centre, so the shadow
/// offset stays in screen axes, as in the CSS.
public struct BBInterruptBurst: View {
    let text: String
    let fill: Color
    let ink: Color
    let size: CGFloat
    let lineHeight: CGFloat
    let padX: CGFloat
    let width: CGFloat
    let height: CGFloat
    let shadow: CGSize
    let angle: Double
    public init(_ text: String, fill: Color, ink: Color = BBColor.ink, size: CGFloat, lineHeight: CGFloat, padX: CGFloat,
                width: CGFloat, height: CGFloat, shadow: CGSize, angle: Double = 0) {
        self.text = text; self.fill = fill; self.ink = ink; self.size = size; self.lineHeight = lineHeight
        self.padX = padX; self.width = width; self.height = height; self.shadow = shadow; self.angle = angle
    }
    public var body: some View {
        ZStack {
            BBBurstShape().fill(BBColor.ink).rotationEffect(.degrees(angle)).offset(x: shadow.width, y: shadow.height)
            ZStack {
            BBBurstShape().fill(fill)
            ViewThatFits(in: .vertical) {
                ForEach([1.0, 0.86, 0.74, 0.64, 0.56], id: \.self) { k in
                    BBParagraph([BBRun(text, .barlow(800, italic: true), size * k, color: ink, uppercase: true)],
                                lineHeight: lineHeight, alignment: .center, relativeTo: .title)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: width - 2 * padX, height: height * 0.62)
            }.rotationEffect(.degrees(angle))
        }
        .frame(width: width, height: height)
    }
}

/// `.chillbar`: CHILL overtime — the coach's face (54 pt circle, 3 pt ink, lime behind, 3 4 hard shadow) and a
/// care balloon (paper, Barlow 700 18 / 1.12, padding 10 14 11, 5 6 shadow, tail toward the face) 12 pt apart,
/// tilted −1°. It floats 12 pt under the status bar over the workout header; nothing is dimmed.
public struct BBChillBar: View {
    let face: Image
    let line: String
    public init(face: Image, line: String) { self.face = face; self.line = line }
    public var body: some View {
        HStack(spacing: 12) {
            face.resizable().scaledToFill().frame(width: 48, height: 48).clipShape(Circle())
                .frame(width: 54, height: 54)
                .background(Circle().fill(BBColor.lime))
                .overlay { Circle().strokeBorder(BBColor.ink, lineWidth: 3) }
                .background { Circle().fill(Color.black).offset(x: 3, y: 4) }
                .accessibilityHidden(true)
            BBBalloonBox(fill: BBColor.paper, radius: 24, border: 3, shadow: CGSize(width: 5, height: 6),
                         padding: EdgeInsets(top: 10, leading: 14, bottom: 11, trailing: 14),
                         tail: BBTailSpec(x: .left(-10), y: .bottom(16), rotate: 135)) {
                BBParagraph([BBRun(line, .barlow(700), 18, color: BBColor.ink, tracking: 0.01)], lineHeight: 1.12,
                            relativeTo: .body)
            }
        }
        .rotationEffect(.degrees(-1))
    }
}

/// Low-intensity overtime cue (superseded on the logger by `BBChillBar`; kept for the component gallery).
public struct BBOvertimeBanner: View {
    let message: Text
    let elapsed: Text
    /// Supply a localized line and a positive elapsed-time display.
    public init(message: Text, elapsed: Text) { self.message = message; self.elapsed = elapsed }
    public var body: some View {
        HStack(spacing: 10) {
            elapsed.font(BBFont.digits).monospacedDigit().foregroundStyle(BBColor.yellow)
                .padding(6).background(BBColor.ink, in: RoundedRectangle(cornerRadius: 6))
            message.font(BBFont.body).foregroundStyle(BBColor.ink)
        }
        .padding(8).bbPlate(RoundedRectangle(cornerRadius: 12), fill: BBColor.paper, width: 2,
                            shadow: CGSize(width: 2, height: 3))
        .accessibilityElement(children: .combine)
    }
}

/// `.interrupt .tap`: the quiet line at the foot of a full-screen moment (Barlow 700 12, tracking .18em, capitals,
/// white at .55), e.g. "Log your next set to send him away". Make it the label of the dismiss button.
public struct BBInterruptTap: View {
    let text: Text
    public init(_ text: Text) { self.text = text }
    public var body: some View {
        text.font(BBFont.face(.barlow(700), 12, relativeTo: .caption)).tracking(12 * 0.18).textCase(.uppercase)
            .foregroundStyle(Color.white.opacity(0.55)).multilineTextAlignment(.center)
            .padding(.horizontal, 16).frame(minHeight: 15)
    }
}

/// `.ot .acts .more`: "Heavy set? 60 more seconds" under the overtime key (Barlow 700 15, tracking .05em, white
/// at .72; the offer in white, underlined).
public struct BBOvertimeMore: View {
    let lead: Text
    let link: Text
    public init(lead: Text, link: Text) { self.lead = lead; self.link = link }
    public var body: some View {
        HStack(spacing: 4) {
            lead.foregroundStyle(Color.white.opacity(0.72))
            link.foregroundStyle(.white).underline()
        }
        .font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).tracking(15 * 0.05)
        .lineLimit(1).minimumScaleFactor(0.8)
    }
}
