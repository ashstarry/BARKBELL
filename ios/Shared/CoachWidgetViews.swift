// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit
import WidgetKit

// The coach widgets' faces (`prototypes-and-scripts/v2/b9_widgets.html`). Compiled into the widget extension and the
// app, so the app's tests can render every state to an image. Everything is drawn on a fixed design canvas
// (small 170 × 170, medium 364 × 170 pt, as in the mockup) and scaled to the family's real size.

/// Colours of `v2.css` plus the widget grounds.
enum WidgetInk {
    static func rgb(_ hex: UInt32, _ alpha: Double = 1) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
    static let lime = rgb(0xB8FF00), paper = rgb(0xF3EBD3), red = rgb(0xFF2424), yellow = rgb(0xFFD400)
    static let ink = rgb(0x09090B), background = rgb(0x0C0C10), text = rgb(0xF4F4F6), dim = rgb(0x9A9BA8)
    static let cool = rgb(0xD9E4E8), warm = rgb(0xF4BE8E), night = rgb(0x17171D), limeLine = rgb(0x3D5200)
    static let brown = rgb(0x6B2E08)
}

/// The bundled faces (`Widgets/Fonts`, the app's `Resources/Fonts`).
enum WidgetFace {
    static func anton(_ size: CGFloat) -> Font { .custom("Anton-Regular", fixedSize: size) }
    static func barlow(_ size: CGFloat) -> Font { .custom("BarlowCondensed-ExtraBold", fixedSize: size) }
    static func barlowBold(_ size: CGFloat) -> Font { .custom("BarlowCondensed-Bold", fixedSize: size) }
    static func barlowItalic(_ size: CGFloat) -> Font { .custom("BarlowCondensed-ExtraBoldItalic", fixedSize: size) }
}

/// Art names. The extension carries its own downsized cutouts (`w_coach_*`); the app falls back to its catalog.
enum WidgetArt {
    static func coach(_ coach: String, _ pose: String) -> String {
        let small = "w_coach_\(coach)_\(pose)"
        return UIImage(named: small) != nil ? small : "coach_\(coach)_\(pose)"
    }
    static let flame = "badge_streak_flame", shield = "badge_rest_shield", tank = "w_mark_tank"
    /// TASK-014 Part D: the "pick your coach" state shows the four coaches (cropped from the splash art), not the dog.
    static let inviteCoaches = "w_invite_coaches"
    static func avatar(_ coach: String) -> String {
        let small = "w_avatar_\(coach)"
        return UIImage(named: small) != nil ? small : "coach_\(coach)_avatar"
    }
    static func cobweb(_ stage: Int) -> String { "w_prop_barbell_cobweb_\(min(3, max(1, stage)))" }
    static let coaches = ["mack", "roxie", "rocco", "vera"]
}

/// What a state looks like: words, colours, pose. Shared by every family.
struct WidgetLook {
    let state: CoachWidgetState

    private func t(_ key: String, _ values: String...) -> String {
        SharedCopy.text(key, .widget, language: state.language, values: values)
    }
    private func upper(_ text: String) -> String { text.uppercased(with: state.locale) }

    var coachName: String { state.coach.capitalized }
    var sessionName: String { upper(state.session.flatMap { $0.isEmpty ? nil : $0 } ?? t("widget.sticker.training")) }
    /// "5:30 PM": the formatter's narrow no-break space becomes a plain space (the comic faces lack U+202F).
    var startText: String? {
        state.start.map { upper($0.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(state.locale)))
            .replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ") }
    }
    func weekday(_ date: Date) -> String {
        upper(date.formatted(Date.FormatStyle().weekday(.abbreviated).locale(state.locale))).replacingOccurrences(of: ".", with: "")
    }
    var missedText: String {
        state.missed == 1 ? t("widget.sticker.absentOne") : t("widget.sticker.absent", String(state.missed))
    }

    /// TASK-014 Part D: a poke gets one of four reactions per mood (a face and a sticker), in turn, so two pokes in a
    /// row never get the same answer; the line moves one further through the mood's pool as well.
    var pokeReaction: (pose: String, sticker: String) {
        let g = state.gentle
        let poses: [String] = switch state.mood {
        case .calm: ["smirk", "impatient", "proud", g ? "care" : "shout"]
        case .impatient: ["smirk", g ? "care" : "shout", "waiting", "proud"]
        case .furious: [g ? "care" : "shout", "impatient", "waiting", "smirk"]
        case .done: ["proud", "smirk", "idle", g ? "care" : "shout"]
        case .rest: ["smirk", "care", "idle", "proud"]
        case .shield, .care: ["care", "smirk", "restday", "proud"]
        case .absent: [g ? "care" : "shout", "impatient", "smirk", "idle"]
        case .invite: ["idle", "idle", "idle", "idle"]
        }
        let stickers = ["widget.sticker.poked", "widget.sticker.poked.what", "widget.sticker.poked.again",
                        "widget.sticker.poked.see"]
        let i = ((max(1, state.pokeCount) - 1) % 4 + 4) % 4
        return (poses[i], stickers[i])
    }

    var sticker: String {
        if state.poked && state.mood != .invite { return t(pokeReaction.sticker) }
        switch state.mood {
        case .calm: return sessionName
        case .impatient: return t("widget.sticker.impatient")
        case .furious: return t(state.gentle ? "widget.sticker.gentle" : "widget.sticker.furious")
        case .done: return t("widget.sticker.done")
        case .rest: return t("widget.sticker.rest")
        case .shield: return t("widget.sticker.shield")
        case .care: return t("widget.sticker.care")
        case .absent: return missedText
        case .invite: return t("widget.sticker.invite")
        }
    }
    enum StickerStyle { case ink, yellow, white, paper, dim }
    var stickerStyle: StickerStyle {
        switch state.mood {
        case .furious: state.gentle ? .ink : .yellow
        case .rest: .white
        case .shield, .care: .paper
        case .absent: .dim
        default: .ink
        }
    }

    var ground: Color {
        switch state.mood {
        case .calm: WidgetInk.paper
        case .impatient: WidgetInk.yellow
        case .furious: state.gentle ? WidgetInk.yellow : WidgetInk.red
        case .done, .invite: WidgetInk.lime
        case .rest: WidgetInk.cool
        case .shield, .care: WidgetInk.warm
        case .absent: WidgetInk.night
        }
    }
    var dots: Color {
        switch state.mood {
        case .rest: WidgetInk.rgb(0x1E3C50, 0.16)
        case .shield, .care: WidgetInk.rgb(0x78320A, 0.17)
        case .absent: Color.white.opacity(0.07)
        case .furious where !state.gentle: WidgetInk.ink.opacity(0.22)
        default: WidgetInk.ink.opacity(0.15)
        }
    }
    /// Speed lines behind the coach on the loud states.
    var rays: Color? {
        switch state.mood {
        case .impatient: Color.white.opacity(0.30)
        case .furious: state.gentle ? Color.white.opacity(0.30) : WidgetInk.yellow.opacity(0.34)
        case .done: Color.white.opacity(0.40)
        default: nil
        }
    }

    /// Delivered poses: calm idle, impatient, furious shout (CHILL: smirk), done proud, rest restday,
    /// shield / excused care, missed days waiting (beside the cobwebbed barbell). A poke gets a reaction face.
    var pose: String {
        if state.poked && state.mood != .invite { return pokeReaction.pose }
        switch state.mood {
        case .calm: return "idle"
        case .impatient: return "impatient"
        case .furious: return state.gentle ? "smirk" : "shout"
        case .done: return "proud"
        case .rest: return "restday"
        case .shield, .care: return "care"
        case .absent: return "waiting"
        case .invite: return "idle"
        }
    }

    enum BalloonStyle { case plain, yell, care, mutter }
    var balloon: BalloonStyle {
        if state.poked { return state.mood == .furious && !state.gentle ? .yell : .plain }
        switch state.mood {
        case .furious: return state.gentle ? .plain : .yell
        case .rest, .shield, .care: return .care
        case .absent: return .mutter
        default: return .plain
        }
    }
    var line: String? { state.mood == .invite ? t("widget.line.invite") : state.line }

    /// Medium widget, under the balloon: small caps and the big line.
    var todayLabel: String {
        switch state.mood {
        case .done: return t("widget.label.todayDone")
        case .rest: return state.next.map { t("widget.label.next", weekday($0.date)) } ?? t("widget.label.restDay")
        case .shield: return t("widget.label.frozen")
        case .care: return t("widget.label.streakSafe")
        case .invite: return t("widget.label.tap")
        default: return startText.map { t("widget.label.today", $0) } ?? ""
        }
    }
    var todayTitle: String {
        switch state.mood {
        case .rest: return state.next.map { upper($0.name.isEmpty ? t("widget.sticker.training") : $0.name) } ?? t("widget.label.restDay")
        case .shield, .care: return t("widget.label.restUp")
        case .invite: return "BARKBELL"
        default: return sessionName
        }
    }

    /// Lock screen rectangular: title and one line.
    var lockTitle: String {
        switch state.mood {
        case .calm, .impatient, .furious: return sessionName
        case .done: return t("widget.label.done")
        case .rest: return t("widget.label.restDay")
        case .shield: return t("widget.sticker.shield")
        case .care: return t("widget.sticker.care")
        case .absent: return missedText
        case .invite: return "BARKBELL"
        }
    }
    var lockLine: String {
        let next = state.next.map { t("widget.label.next", weekday($0.date)) } ?? ""
        switch state.mood {
        case .calm, .impatient: return startText.map { t("widget.label.today", $0) } ?? ""
        case .furious: return t(state.gentle ? "widget.label.stillTime" : "widget.label.notYet")
        case .done, .rest: return next
        case .shield, .care: return t("widget.label.streakSafe")
        case .absent: return state.session != nil ? t("widget.label.sessionToday", sessionName) : next
        case .invite: return t("widget.sticker.invite")
        }
    }
    var glyph: WidgetGlyph.Kind {
        switch state.mood {
        case .calm: .flame
        case .impatient: .clock
        case .furious: state.gentle ? .clock : .bang
        case .done: .check
        case .rest: .moon
        case .shield, .care: .shield
        case .absent: .web
        case .invite: .four
        }
    }

    var spoken: String {
        var parts = [t("widget.a11y.coach", coachName), sticker]
        if let line { parts.append(line) }
        if state.mood != .invite { parts.append(t("widget.a11y.streak", String(state.streak))) }
        return parts.joined(separator: ". ")
    }
}

// MARK: - Comic pieces

/// Clean halftone: an even dot grid that swells toward the bottom-left corner.
struct WidgetHalftone: View {
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 8
            let reach = hypot(size.width, size.height) * 0.62
            var y: CGFloat = step / 2
            var row = 0
            while y < size.height + step {
                var x: CGFloat = row % 2 == 0 ? step / 2 : step
                while x < size.width + step {
                    let swell = max(0, 1 - hypot(x, size.height - y) / reach)
                    let r = 1.7 + 1.3 * swell
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(color))
                    x += step
                }
                y += step
                row += 1
            }
        }
    }
}

/// Speed lines: wedges from the panel's centre.
struct WidgetRays: View {
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width * 0.62, y: size.height * 0.45)
            let r = hypot(size.width, size.height)
            var a = 0.0
            while a < 360 {
                var p = Path()
                p.move(to: c)
                p.addLine(to: CGPoint(x: c.x + r * cos(a * .pi / 180), y: c.y + r * sin(a * .pi / 180)))
                p.addLine(to: CGPoint(x: c.x + r * cos((a + 7) * .pi / 180), y: c.y + r * sin((a + 7) * .pi / 180)))
                p.closeSubpath()
                ctx.fill(p, with: .color(color))
                a += 18
            }
        }
    }
}

/// `.sticker`: Barlow 800 capitals on a colour, ink border, hard ink drop, tilted.
struct WidgetSticker: View {
    let text: String
    let style: WidgetLook.StickerStyle
    var size: CGFloat = 14
    var body: some View {
        let (fill, ink): (Color, Color) = switch style {
        case .ink: (WidgetInk.ink, WidgetInk.lime)
        case .yellow: (WidgetInk.yellow, WidgetInk.ink)
        case .white: (.white, WidgetInk.ink)
        case .paper: (WidgetInk.paper, WidgetInk.brown)
        case .dim: (WidgetInk.rgb(0x2A2A33), WidgetInk.rgb(0xE6E6EC))
        }
        Text(verbatim: text).font(WidgetFace.barlow(size)).tracking(size * 0.06).foregroundStyle(ink)
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 3)
            .background {
                ZStack {
                    Rectangle().fill(style == .ink ? Color.black.opacity(0.35) : WidgetInk.ink).offset(x: 3, y: 3)
                    Rectangle().fill(fill)
                }
            }
            .overlay { Rectangle().strokeBorder(WidgetInk.ink, lineWidth: 2.5) }
            .rotationEffect(.degrees(-4))
    }
}

/// The streak chip: the delivered flame badge and the number. Grey when the streak is cold, warm while frozen.
struct StreakChip: View {
    enum Heat { case live, cold, frozen }
    let value: Int
    let heat: Heat
    var size: CGFloat = 21
    var body: some View {
        let number: Color = heat == .cold ? WidgetInk.rgb(0x8A8B98) : heat == .frozen ? WidgetInk.warm : WidgetInk.lime
        let border: Color = heat == .cold ? WidgetInk.rgb(0x3A3A46) : heat == .frozen ? WidgetInk.rgb(0x6B4A2A) : WidgetInk.limeLine
        HStack(spacing: 2) {
            Image(WidgetArt.flame).resizable().scaledToFit().frame(width: size + 1, height: size + 1)
                .saturation(heat == .cold ? 0 : 1).brightness(heat == .cold ? -0.25 : 0)
            Text(verbatim: String(value)).font(WidgetFace.anton(size)).foregroundStyle(number).lineLimit(1).fixedSize()
        }
        .padding(.leading, 3).padding(.trailing, 8).padding(.vertical, 1)
        .background(WidgetInk.ink, in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(border, lineWidth: 2) }
    }
}

/// A speech balloon with its tail on the left, pointing at the coach.
struct BalloonShape: Shape {
    var radius: CGFloat
    var tailY: CGFloat
    /// One outline: the rounded body with the tail cut into its left edge, so the stroke has no seam.
    func path(in r: CGRect) -> Path {
        let k = min(radius, r.height / 2, r.width / 2)
        let y = min(max(tailY, r.minY + k + 9), r.maxY - k - 9)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + k, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - k, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + k), radius: k)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - k))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - k, y: r.maxY), radius: k)
        p.addLine(to: CGPoint(x: r.minX + k, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - k), radius: k)
        p.addLine(to: CGPoint(x: r.minX, y: y + 8))
        p.addLine(to: CGPoint(x: r.minX - 12, y: y + 7))
        p.addLine(to: CGPoint(x: r.minX, y: y - 7))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + k))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + k, y: r.minY), radius: k)
        p.closeSubpath()
        return p
    }
}

struct WidgetBalloon: View {
    let text: String
    let style: WidgetLook.BalloonStyle
    var body: some View {
        let fill: Color = switch style {
        case .plain: .white
        case .yell: WidgetInk.yellow
        case .care: WidgetInk.paper
        case .mutter: WidgetInk.rgb(0x15151B, 0.95)
        }
        let radius: CGFloat = style == .care ? 22 : 16
        let font = style == .yell ? WidgetFace.barlowItalic(16) : WidgetFace.barlowBold(16.5)
        Text(verbatim: style == .yell ? text.uppercased() : text)
            .font(font).foregroundStyle(style == .mutter ? WidgetInk.rgb(0xE6E6EC) : WidgetInk.ink)
            .lineSpacing(-1).lineLimit(4).minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background {
                if style == .mutter {
                    BalloonShape(radius: radius, tailY: 34).fill(fill)
                    RoundedRectangle(cornerRadius: radius).strokeBorder(WidgetInk.rgb(0x6B6C7A), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                } else {
                    BalloonShape(radius: radius, tailY: 34).fill(Color.black).offset(x: 3, y: 4)
                    BalloonShape(radius: radius, tailY: 34).fill(fill)
                    BalloonShape(radius: radius, tailY: 34).stroke(WidgetInk.ink, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                }
            }
    }
}

// MARK: - The comic panel

/// One comic panel: ground colour + halftone (+ speed lines), the coach breaking out of the top edge, the ink frame.
struct WidgetCoachPanel: View {
    let look: WidgetLook
    /// Width of the panel on the design canvas (152 small, 160 medium); height is always 170.
    let width: CGFloat
    static let top: CGFloat = 32, inset: CGFloat = 9

    var body: some View {
        let state = look.state
        let h: CGFloat = 170 - Self.top - Self.inset
        ZStack(alignment: .topLeading) {
            // ground
            ZStack {
                look.ground
                if let rays = look.rays { WidgetRays(color: rays) }
                WidgetHalftone(color: look.dots)
            }
            .frame(width: width, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .offset(x: Self.inset, y: Self.top)

            RoundedRectangle(cornerRadius: 14).strokeBorder(WidgetInk.ink, lineWidth: 3)
                .frame(width: width, height: h).offset(x: Self.inset, y: Self.top)

            // figure: clipped to the inside of the frame at the sides and bottom, free above it
            figure(state)
                .frame(width: width - 6, height: 170 - Self.inset - 3, alignment: .bottomTrailing)
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 11, bottomTrailingRadius: 11))
                .offset(x: Self.inset + 3, y: 0)

            if state.mood == .shield {
                Image(WidgetArt.shield).resizable().scaledToFit().frame(width: 44, height: 44)
                    .shadow(color: WidgetInk.ink, radius: 0, x: 2, y: 3)
                    .rotationEffect(.degrees(-8)).offset(x: 13, y: 66)
            }
        }
        .frame(width: width + 2 * Self.inset, height: 170, alignment: .topLeading)
    }

    @ViewBuilder private func figure(_ state: CoachWidgetState) -> some View {
        switch state.mood {
        case .invite:
            // TASK-014 Part D: the four coaches together (people, not the dog), heads kept at the top.
            Image(WidgetArt.inviteCoaches).resizable().scaledToFill()
                .frame(width: width - 6, height: 170 - Self.top - Self.inset - 6, alignment: .top).clipped()
        case .absent:
            ZStack(alignment: .bottomTrailing) {
                cutout(WidgetArt.coach(state.coach, look.pose), size: 150).offset(x: 30, y: 4)
                Image(WidgetArt.cobweb(state.cobwebStage)).resizable().scaledToFit()
                    .frame(width: width + 12, height: width + 12)
                    .shadow(color: .black.opacity(0.6), radius: 0, x: 0, y: 2)
                    .offset(x: 6 - (width - 146) / 2 - 12, y: 34)
            }
        default:
            cutout(WidgetArt.coach(state.coach, look.pose), size: 170).offset(x: 24, y: 14)
        }
    }

    /// A delivered cutout with a hard ink outline (three zero-blur shadows, like the mockup's drop-shadow stack).
    private func cutout(_ name: String, size: CGFloat) -> some View {
        Image(name).resizable().scaledToFit().frame(width: size, height: size)
            .shadow(color: WidgetInk.ink, radius: 0, x: -2.5, y: 0)
            .shadow(color: WidgetInk.ink, radius: 0, x: 2.5, y: 0)
            .shadow(color: WidgetInk.ink, radius: 0, x: 0, y: -2.5)
    }
}

// MARK: - Families

/// Home screen small: the panel, the streak chip on its corner, the sticker.
struct CoachSmallView: View {
    let state: CoachWidgetState
    var body: some View {
        let look = WidgetLook(state: state)
        ZStack(alignment: .topLeading) {
            WidgetCoachPanel(look: look, width: 152)
            if state.mood != .invite {
                StreakChip(value: state.streak, heat: widgetHeat(state))
                    .shadow(color: .black, radius: 0, x: 2, y: 3).rotationEffect(.degrees(-3)).offset(x: 4, y: 4)
            }
            WidgetSticker(text: look.sticker, style: look.stickerStyle)
                .frame(maxWidth: 140, alignment: .leading).offset(x: 14, y: 128)
        }
        .frame(width: 170, height: 170, alignment: .topLeading)
    }
}

func widgetHeat(_ state: CoachWidgetState) -> StreakChip.Heat {
    state.mood == .absent || state.streak == 0 ? .cold : state.mood == .shield ? .frozen : .live
}

/// Home screen medium: the same panel on the left; the coach's line, today's session and the streak on the right.
/// `poke` wraps the panel in the widget's poke button (the app's renders leave it out).
struct CoachMediumView: View {
    let state: CoachWidgetState
    var width: CGFloat = 364
    var poke: ((AnyView) -> AnyView)? = nil
    var body: some View {
        let look = WidgetLook(state: state)
        let panel = AnyView(
            ZStack(alignment: .topLeading) {
                WidgetCoachPanel(look: look, width: 160)
                WidgetSticker(text: look.sticker, style: look.stickerStyle)
                    .frame(maxWidth: 146, alignment: .leading).offset(x: 14, y: 128)
            }
            .frame(width: 178, height: 170, alignment: .topLeading)
            .contentShape(Rectangle()))
        HStack(alignment: .top, spacing: 0) {
            if let poke { poke(panel) } else { panel }
            VStack(alignment: .leading, spacing: 0) {
                if let line = look.line {
                    WidgetBalloon(text: line, style: look.balloon).padding(.leading, 10)
                }
                Spacer(minLength: 4)
                HStack(alignment: .bottom, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: look.todayLabel).font(WidgetFace.barlow(11)).tracking(1.7).foregroundStyle(WidgetInk.dim)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Text(verbatim: look.todayTitle).font(WidgetFace.anton(line(look) ? 21 : 26)).tracking(0.4)
                            .foregroundStyle(WidgetInk.text).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if state.mood == .invite {
                        HStack(spacing: -10) {
                            ForEach(WidgetArt.coaches, id: \.self) { coach in
                                Image(WidgetArt.avatar(coach)).resizable().scaledToFill().frame(width: 25, height: 25)
                                    .background(WidgetInk.paper).clipShape(Circle())
                                    .overlay { Circle().strokeBorder(WidgetInk.ink, lineWidth: 2) }
                            }
                        }
                    } else {
                        StreakChip(value: state.streak, heat: widgetHeat(state), size: 22)
                    }
                }
                .padding(.leading, 8)
            }
            .padding(.vertical, 10).padding(.trailing, 10)
            .frame(width: width - 178, height: 170)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: look.spoken))
        }
        .frame(width: width, height: 170)
    }
    private func line(_ look: WidgetLook) -> Bool { look.line != nil }
}

/// Simple hand-drawn line glyphs for the lock screen (the project draws its icons in code; no emoji, no SF Symbols).
struct WidgetGlyph: View {
    enum Kind { case flame, clock, bang, check, moon, shield, web, bolt, four }
    let kind: Kind
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 24
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            var p = Path()
            var filled = Path()
            switch kind {
            case .flame:
                p.move(to: pt(12, 3)); p.addQuadCurve(to: pt(17, 13), control: pt(17, 7))
                p.addArc(center: pt(12, 13), radius: 5 * s, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
                p.addQuadCurve(to: pt(9.4, 8.4), control: pt(7, 10)); p.addQuadCurve(to: pt(11.4, 11.4), control: pt(9.8, 10.6))
                p.addQuadCurve(to: pt(12, 3), control: pt(10.5, 7))
            case .clock:
                p.addEllipse(in: CGRect(x: 4 * s, y: 5 * s, width: 16 * s, height: 16 * s))
                p.move(to: pt(12, 9)); p.addLine(to: pt(12, 13)); p.addLine(to: pt(15, 15))
                p.move(to: pt(9, 2.5)); p.addLine(to: pt(15, 2.5))
            case .bang:
                p.move(to: pt(12, 4)); p.addLine(to: pt(12, 14))
                filled.addEllipse(in: CGRect(x: 10.2 * s, y: 17.7 * s, width: 3.6 * s, height: 3.6 * s))
            case .check:
                p.move(to: pt(4.5, 12.5)); p.addLine(to: pt(9.5, 17.5)); p.addLine(to: pt(19.5, 6.5))
            case .moon:
                p.move(to: pt(19, 14.5)); p.addQuadCurve(to: pt(9.5, 5), control: pt(10, 14))
                p.addQuadCurve(to: pt(19, 14.5), control: pt(4, 22))
            case .shield:
                p.move(to: pt(12, 3)); p.addLine(to: pt(19.5, 6)); p.addLine(to: pt(19.5, 11.5))
                p.addQuadCurve(to: pt(12, 21), control: pt(19.5, 18.5)); p.addQuadCurve(to: pt(4.5, 11.5), control: pt(4.5, 18.5))
                p.addLine(to: pt(4.5, 6)); p.closeSubpath()
                p.move(to: pt(9, 12)); p.addLine(to: pt(15, 12)); p.move(to: pt(12, 9)); p.addLine(to: pt(12, 15))
            case .web:
                for (x, y) in [(21.0, 21.0), (21, 3), (3, 21), (12, 21), (21, 12)] { p.move(to: pt(3, 3)); p.addLine(to: pt(x, y)) }
                p.move(to: pt(8, 3)); p.addQuadCurve(to: pt(3, 8), control: pt(6.5, 6.5))
                p.move(to: pt(14, 3)); p.addQuadCurve(to: pt(3, 14), control: pt(10, 10))
                p.move(to: pt(21, 4)); p.addQuadCurve(to: pt(4, 21), control: pt(15, 15))
            case .four:
                // TASK-014 Part D: four dots, one per coach (the lock screen's "pick your coach" mark).
                for (x, y) in [(7.0, 7.0), (17, 7), (7, 17), (17, 17)] {
                    filled.addEllipse(in: CGRect(x: (x - 3.6) * s, y: (y - 3.6) * s, width: 7.2 * s, height: 7.2 * s))
                }
            case .bolt:
                filled.move(to: pt(13.5, 2)); filled.addLine(to: pt(5, 13.5)); filled.addLine(to: pt(11, 13.5))
                filled.addLine(to: pt(9.5, 22)); filled.addLine(to: pt(19, 9.5)); filled.addLine(to: pt(13, 9.5)); filled.closeSubpath()
            }
            let style = StrokeStyle(lineWidth: (kind == .web ? 1.8 : 2.4) * s, lineCap: .round, lineJoin: .round)
            ctx.stroke(p, with: .foreground, style: style)
            ctx.fill(filled, with: .foreground)
        }
        .accessibilityHidden(true)
    }
}

/// Lock screen circular: a glyph for the state and the streak (missed days on the cobweb state).
/// Drawn in one colour so the system's vibrant and tinted renderings stay clean.
struct CoachCircularView: View {
    let state: CoachWidgetState
    var body: some View {
        let look = WidgetLook(state: state)
        ZStack {
            AccessoryWidgetBackground()
            if state.mood == .invite {
                WidgetGlyph(kind: .four).frame(width: 36, height: 36)
            } else {
                VStack(spacing: 0) {
                    WidgetGlyph(kind: look.glyph).frame(width: 21, height: 21)
                    Text(verbatim: String(state.mood == .absent ? state.missed : state.streak))
                        .font(WidgetFace.anton(30)).lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(.bottom, 2)
            }
        }
        .foregroundStyle(.primary)
    }
}

/// Lock screen rectangular: the streak in a tile, a title and one line of state.
struct CoachRectangularView: View {
    let state: CoachWidgetState
    var body: some View {
        let look = WidgetLook(state: state)
        HStack(spacing: 7) {
            VStack(spacing: 0) {
                WidgetGlyph(kind: state.mood == .invite ? .four : .flame)
                    .frame(width: state.mood == .invite ? 26 : 16, height: state.mood == .invite ? 26 : 16)
                if state.mood != .invite {
                    Text(verbatim: String(state.streak)).font(WidgetFace.anton(26)).lineLimit(1).minimumScaleFactor(0.5)
                }
            }
            .frame(width: 48).frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.18)))
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: look.lockTitle).font(WidgetFace.anton(20)).tracking(0.3).lineLimit(1).minimumScaleFactor(0.6)
                Text(verbatim: look.lockLine).font(WidgetFace.barlow(13)).tracking(0.9).lineLimit(1).minimumScaleFactor(0.65)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.primary)
    }
}

/// Picks the face for a family and scales the fixed design canvas to the real widget size.
struct CoachWidgetFace: View {
    let state: CoachWidgetState
    let family: WidgetFamily
    var poke: ((AnyView) -> AnyView)? = nil

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: CoachCircularView(state: state)
            case .accessoryRectangular: CoachRectangularView(state: state)
            case .systemMedium:
                GeometryReader { box in
                    let k = box.size.height / 170
                    CoachMediumView(state: state, width: box.size.width / k, poke: poke)
                        .scaleEffect(k, anchor: .topLeading).frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
                }
            default:
                GeometryReader { box in
                    let k = min(box.size.width, box.size.height) / 170
                    CoachSmallView(state: state)
                        .scaleEffect(k, anchor: .topLeading).frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
                }
            }
        }
        .modifier(SpokenFace(state: state, combined: family != .systemMedium))
    }
}

/// One VoiceOver element for the whole face, except on the medium widget, whose coach panel is the poke button.
private struct SpokenFace: ViewModifier {
    let state: CoachWidgetState
    let combined: Bool
    func body(content: Content) -> some View {
        if combined {
            content.accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: WidgetLook(state: state).spoken))
        } else {
            content.accessibilityElement(children: .contain)
        }
    }
}
