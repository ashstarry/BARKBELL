// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// Components for COACH & SETTINGS (screen 08, `b5_body_settings.html` right phone), one per prototype CSS class.
// Values are the CSS values as written; 1 CSS px = 1 pt.

/// Hex colours the settings CSS names directly (kept out of `BBColor` so parallel pages never collide).
public enum BBSettingsInk {
    /// `#B9BAC6` — status lines under the settings tiles.
    public static let status = Color(bbRGB: 0xB9BAC6)
    /// `#5A5445` — the small label on the coach card's paper.
    public static let paperLabel = Color(bbRGB: 0x5A5445)
    /// `#6B6452` — an unselected tier's lettering.
    public static let tierInk = Color(bbRGB: 0x6B6452)
    /// `#FFFAF0` — an unselected tier's fill.
    public static let tierPaper = Color(bbRGB: 0xFFFAF0)
    /// `#8F90A0` — an unselected switch side, the locked icon.
    public static let quiet = Color(bbRGB: 0x8F90A0)
    /// `#0F0F13` — an unselected switch side's fill.
    public static let switchWell = Color(bbRGB: 0x0F0F13)
    /// `#6D6E7C` — the page foot.
    public static let foot = Color(bbRGB: 0x6D6E7C)
}

// MARK: - .ico (this page's symbols)

/// The settings page's `<symbol>` set (24-unit view box), drawn from the prototype's path data.
public enum BBSettingsGlyph: CaseIterable, Sendable {
    case sound, lift, bell, you, cloud, info, globe, lock, xmark, moon, watch

    var d: String {
        switch self {
        case .sound: "M4 9.5v5h3.5l4.5 4v-13l-4.5 4zM16 9c1.2 1.8 1.2 4.2 0 6M18.5 6.5c2.6 3.3 2.6 7.7 0 11"
        case .lift: "M3 12h18M6.5 7.5v9M17.5 7.5v9M3.5 9.5v5M20.5 9.5v5"
        case .bell: "M6 16.5V11a6 6 0 0 1 12 0v5.5l1.5 2h-15zM10 20.5c.5.8 1.2 1.2 2 1.2s1.5-.4 2-1.2"
        case .you: "M15.8 8a3.8 3.8 0 1 1-7.6 0a3.8 3.8 0 1 1 7.6 0zM4.5 20.5c.8-4 3.8-6 7.5-6s6.7 2 7.5 6"
        case .cloud: "M7 18.5a4 4 0 0 1-.5-8 5.5 5.5 0 0 1 10.7-1A4.5 4.5 0 0 1 17 18.5z"
        case .info: "M20.5 12a8.5 8.5 0 1 1-17 0a8.5 8.5 0 1 1 17 0zM12 11v5.5M12 7.5v.5"
        case .globe: "M20.5 12a8.5 8.5 0 1 1-17 0a8.5 8.5 0 1 1 17 0zM3.5 12h17M12 3.5c2.8 2.3 2.8 14.7 0 17M12 3.5c-2.8 2.3-2.8 14.7 0 17"
        case .lock: "M7.5 10.5h9a2 2 0 0 1 2 2v5.5a2 2 0 0 1-2 2h-9a2 2 0 0 1-2-2v-5.5a2 2 0 0 1 2-2zM8.5 10.5V8a3.5 3.5 0 0 1 7 0v2.5"
        case .xmark: "M6 6l12 12M18 6 6 18"
        // Designed for the sleep-check row (same stroke language): a crescent.
        case .moon: "M19.5 14.5A8 8 0 0 1 9.5 4.5a8 8 0 1 0 10 10z"
        // Designed for the Apple Watch row (TASK-017): the case, two strap stubs and the crown.
        case .watch: "M9 6.5h6a3 3 0 0 1 3 3v5a3 3 0 0 1-3 3H9a3 3 0 0 1-3-3v-5a3 3 0 0 1 3-3zM9 6.5 9.6 3h4.8l.6 3.5M9 17.5l.6 3.5h4.8l.6-3.5M18 10.8h1.6"
        }
    }

    func path() -> Path { BBSettingsPath.parse(d) }
}

/// A stroked settings symbol in the foreground colour; `stroke` in view-box units.
public struct BBSettingsIcon: View {
    let glyph: BBSettingsGlyph
    let size: CGFloat
    let stroke: CGFloat
    public init(_ glyph: BBSettingsGlyph, size: CGFloat = 22, stroke: CGFloat = 2.4) {
        self.glyph = glyph; self.size = size; self.stroke = stroke
    }
    public var body: some View {
        Canvas { context, canvas in
            context.scaleBy(x: canvas.width / 24, y: canvas.height / 24)
            context.stroke(glyph.path(), with: .foreground, style: StrokeStyle(lineWidth: stroke, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// SVG path data with elliptical arcs (M L H V C S A Z, absolute and relative) — the settings symbols need `a`.
enum BBSettingsPath {
    static func parse(_ d: String) -> Path {
        var tokens: [String] = []
        var number = ""
        func flush() { if !number.isEmpty { tokens.append(number); number = "" } }
        for ch in d {
            if ch.isLetter && ch != "e" && ch != "E" { flush(); tokens.append(String(ch)) }
            else if ch == "," || ch == " " { flush() }
            else if ch == "-" || ch == "+" {
                if let last = number.last, last == "e" || last == "E" { number.append(ch) } else { flush(); number.append(ch) }
            } else if ch == "." {
                if number.contains(".") { flush() }
                number.append(ch)
            } else { number.append(ch) }
        }
        flush()
        var p = Path()
        var i = 0, cmd: Character = "M"
        var cur = CGPoint.zero, start = CGPoint.zero, lastControl: CGPoint?
        func num() -> CGFloat { defer { i += 1 }; return i < tokens.count ? CGFloat(Double(tokens[i]) ?? 0) : 0 }
        // Arc flags may be written without separators ("0 1 1"); each flag is one token here because the prototype
        // separates them.
        while i < tokens.count {
            if let c = tokens[i].first, c.isLetter {
                cmd = c; i += 1
                if c == "z" || c == "Z" { p.closeSubpath(); cur = start; lastControl = nil; continue }
            }
            let rel = cmd.isLowercase
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y) }
            switch cmd.uppercased() {
            case "M": cur = pt(num(), num()); start = cur; p.move(to: cur); cmd = rel ? "l" : "L"; lastControl = nil
            case "L": cur = pt(num(), num()); p.addLine(to: cur); lastControl = nil
            case "H": let x = num(); cur = CGPoint(x: rel ? cur.x + x : x, y: cur.y); p.addLine(to: cur); lastControl = nil
            case "V": let y = num(); cur = CGPoint(x: cur.x, y: rel ? cur.y + y : y); p.addLine(to: cur); lastControl = nil
            case "C":
                let c1 = pt(num(), num()), c2 = pt(num(), num()), e = pt(num(), num())
                p.addCurve(to: e, control1: c1, control2: c2); cur = e; lastControl = c2
            case "S":
                let c1 = lastControl.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                let c2 = pt(num(), num()), e = pt(num(), num())
                p.addCurve(to: e, control1: c1, control2: c2); cur = e; lastControl = c2
            case "A":
                let rx = num(), ry = num(), rot = num(), large = num() != 0, sweep = num() != 0
                let e = pt(num(), num())
                arc(&p, from: cur, to: e, rx: rx, ry: ry, rotation: rot, large: large, sweep: sweep)
                cur = e; lastControl = nil
            default: i += 1
            }
        }
        return p
    }

    /// SVG endpoint arc → centre parameterisation (SVG 1.1 appendix F.6), drawn as short line segments.
    private static func arc(_ p: inout Path, from a: CGPoint, to b: CGPoint, rx: CGFloat, ry: CGFloat, rotation: CGFloat,
                            large: Bool, sweep: Bool) {
        var rx = abs(rx), ry = abs(ry)
        guard rx > 0, ry > 0, a != b else { p.addLine(to: b); return }
        let phi = rotation * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
        let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coef = sqrt(max(0, num / den))
        if large == sweep { coef = -coef }
        let cx1 = coef * rx * y1 / ry, cy1 = -coef * ry * x1 / rx
        let cx = cp * cx1 - sp * cy1 + (a.x + b.x) / 2, cy = sp * cx1 + cp * cy1 + (a.y + b.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let s: CGFloat = ux * vy - uy * vx < 0 ? -1 : 1
            let dot = (ux * vx + uy * vy) / (hypot(ux, uy) * hypot(vx, vy))
            return s * acos(min(1, max(-1, dot)))
        }
        let t1 = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var dt = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep && dt > 0 { dt -= 2 * .pi } else if sweep && dt < 0 { dt += 2 * .pi }
        let steps = max(8, Int(abs(dt) / (.pi / 24)))
        for k in 1...steps {
            let t = t1 + dt * CGFloat(k) / CGFloat(steps)
            let x = cx + rx * cos(t) * cp - ry * sin(t) * sp
            let y = cy + rx * cos(t) * sp + ry * sin(t) * cp
            p.addLine(to: CGPoint(x: x, y: y))
        }
    }
}

// MARK: - .shead

/// `.shead`: the page title (Anton 26 / 1, tracking .03em) and the close key on the right (`.x`: 42 pt, radius 12,
/// 2 pt `#292934`, card fill, `#CFD0D8` cross); padding 2 16 6.
public struct BBSettingsHead<Close: View>: View {
    let title: Text
    let close: Close
    public init(title: Text, @ViewBuilder close: () -> Close) { self.title = title; self.close = close() }
    public var body: some View {
        HStack(spacing: 10) {
            title.font(BBFont.face(.anton, 26, relativeTo: .title)).tracking(26 * 0.03).textCase(.uppercase)
                .lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true).bbLineBox(26, relativeTo: .title)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            close
        }
        .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 6)
    }
}

/// `.shead .x`: the close key's face (use as a Button label; at least 44 pt to tap).
public struct BBCloseKey: View {
    public init() {}
    public var body: some View {
        BBSettingsIcon(.xmark).foregroundStyle(BBColor.steel)
            .frame(width: 42, height: 42)
            .bbBox(12, fill: BBColor.card, border: BBColor.line, width: 2)
            .bbHitArea(width: 42, height: 42)
    }
}

// MARK: - .coachcard

/// `.paper.dots.coachcard`: the coach card (paper, 9 pt dots, 3 pt ink, radius 14, 0 6 black drop, padding 12) with
/// the coach's bust breaking out of its top-left (132 pt, at −8 / −26, 4 0 ink drop), the info column 124 pt in
/// (min 92 tall: label Barlow 800 13 tracking .1em `#5A5445`, name Anton 34 / 1 tracking .03em, then the change key
/// 7 pt below) and the tier row 10 pt under it (above the bust).
public struct BBCoachCard<Change: View, Tiers: View>: View {
    let bust: Image
    let label: Text
    let name: Text
    let change: Change
    let tiers: Tiers
    public init(bust: Image, label: Text, name: Text, @ViewBuilder change: () -> Change, @ViewBuilder tiers: () -> Tiers) {
        self.bust = bust; self.label = label; self.name = name; self.change = change(); self.tiers = tiers()
    }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .circular)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // `small` sits in the info block's 19.2 pt line box (Barlow 16 normal), baseline-aligned.
                label.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.1)
                    .foregroundStyle(BBSettingsInk.paperLabel).lineLimit(1)
                    .frame(height: 16).padding(.top, 2.6).padding(.bottom, 0.6)
                name.font(BBFont.face(.anton, 34, relativeTo: .largeTitle)).tracking(34 * 0.03).textCase(.uppercase)
                    .lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true).bbLineBox(34, relativeTo: .largeTitle)
                change.frame(minHeight: 38, alignment: .topLeading).padding(.top, 7)
            }
            .padding(.leading, 124)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            tiers.padding(.top, 10)
        }
        .padding(12 + 3)
        .background(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                shape.fill(Color.black).offset(y: 6)
                BBDots(origin: 3).background(BBColor.paper).clipShape(shape)
                shape.strokeBorder(BBColor.ink, lineWidth: 3)
                // z-index 3: over the paper, under the info and the tiers.
                bust.resizable().scaledToFit().frame(width: 132, height: 132)
                    .shadow(color: BBColor.ink, radius: 0, x: 4, y: 0)
                    .offset(x: 3 - 8, y: 3 - 26)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(BBColor.ink)
    }
}

/// `.coachcard .swap`: the ink key — 38 pt, padding 0 12, radius 10, paper Anton 15 (tracking .06em) after a 16 pt
/// swap icon (gap 7), 3 3 drop at 35 %.
public struct BBSwapKey: View {
    let text: Text
    public init(_ text: Text) { self.text = text }
    public var body: some View {
        HStack(spacing: 7) {
            BBIcon(.swap, size: 16)
            text.font(BBFont.face(.anton, 15, relativeTo: .subheadline)).tracking(15 * 0.06).textCase(.uppercase)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(BBColor.paper)
        .padding(.horizontal, 12).frame(height: 38)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.35)).offset(x: 3, y: 3)
                RoundedRectangle(cornerRadius: 10).fill(BBColor.ink)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// `.tiers div`: one tier key (44 pt, radius 11, 2.5 pt ink, `#FFFAF0`, Anton 18 tracking .05em `#6B6452`);
/// `.on`: yellow, ink, 0 4 black drop, −2°, lifted 2 pt.
public struct BBTierKey: View {
    let text: Text
    let on: Bool
    public init(_ text: Text, on: Bool) { self.text = text; self.on = on }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .circular)
        text.font(BBFont.face(.anton, 18, relativeTo: .headline)).tracking(18 * 0.05).textCase(.uppercase)
            .lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(on ? BBColor.ink : BBSettingsInk.tierInk)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity).frame(height: 44)
            .background {
                ZStack {
                    if on { shape.fill(Color.black).offset(y: 4) }
                    shape.fill(on ? BBColor.yellow : BBSettingsInk.tierPaper)
                    shape.strokeBorder(BBColor.ink, lineWidth: 2.5)
                }
            }
            .rotationEffect(.degrees(on ? -2 : 0))
            .offset(y: on ? -2 : 0)
    }
}

// MARK: - .set

/// `.set .ic`: the lime icon block (40 pt, radius 10, 2.5 pt ink, 2 3 black drop, −4°) with a 20 pt symbol
/// (stroke 2.6); 36 pt in the language row.
public struct BBSetIcon: View {
    let glyph: BBSettingsGlyph
    let size: CGFloat
    public init(_ glyph: BBSettingsGlyph, size: CGFloat = 40) { self.glyph = glyph; self.size = size }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .circular)
        BBSettingsIcon(glyph, size: 20, stroke: 2.6).foregroundStyle(BBColor.ink)
            .frame(width: size, height: size)
            .background {
                ZStack {
                    shape.fill(Color.black).offset(x: 2, y: 3)
                    shape.fill(BBColor.lime)
                    shape.strokeBorder(BBColor.ink, lineWidth: 2.5)
                }
            }
            .rotationEffect(.degrees(-4))
    }
}

/// `.darkcard.set`: one settings tile — padding 10 11 11, a 40 pt icon column and the text 11 pt after it, centred,
/// at least 68 tall; the name (Anton 20 / 1.05, tracking .04em) over one status line (Barlow 600 15 / 1.15,
/// `#B9BAC6`, 2 pt below).
public struct BBSetTile: View {
    let glyph: BBSettingsGlyph
    let title: Text
    let status: Text
    public init(_ glyph: BBSettingsGlyph, title: Text, status: Text) { self.glyph = glyph; self.title = title; self.status = status }
    public var body: some View {
        HStack(spacing: 11) {
            BBSetIcon(glyph)
            VStack(alignment: .leading, spacing: 2) {
                title.font(BBFont.face(.anton, 20, relativeTo: .title3)).tracking(20 * 0.04).textCase(.uppercase)
                    .lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true).bbLineBox(21, relativeTo: .title3)
                status.font(BBFont.face(.barlow(600), 15, relativeTo: .subheadline)).foregroundStyle(BBSettingsInk.status)
                    .lineLimit(2).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 17.25)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 11).padding(.trailing, 11).padding(.top, 10).padding(.bottom, 11)
        .frame(maxWidth: .infinity, minHeight: 68 - 3, maxHeight: .infinity, alignment: .leading)
        .bbDarkCard()
        .foregroundStyle(BBColor.text)
    }
}

// MARK: - .look

/// `.darkcard.look`: padding 10 11 11; the head row (Anton 19 tracking .04em; on the right Barlow 600 14
/// `#B9BAC6`) and the icon row 9 pt below (five equal square tiles, gap 9).
public struct BBLookCard<Icons: View>: View {
    let title: Text
    let note: Text
    let icons: Icons
    public init(title: Text, note: Text, @ViewBuilder icons: () -> Icons) { self.title = title; self.note = note; self.icons = icons() }
    public var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 10) {
                title.font(BBFont.face(.anton, 19, relativeTo: .headline)).tracking(19 * 0.04).textCase(.uppercase)
                    .lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                note.font(BBFont.face(.barlow(600), 14, relativeTo: .subheadline)).foregroundStyle(BBSettingsInk.status)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(minHeight: 28)
            HStack(spacing: 9) { icons }
        }
        .padding(.leading, 11).padding(.trailing, 11).padding(.top, 10).padding(.bottom, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bbDarkCard()
        .foregroundStyle(BBColor.text)
    }
}

/// `.app`: one app-icon tile (square, radius 14, 2.5 pt ink, 2 3 black drop) showing `crop` of the art scaled to
/// cover (CSS `object-view-box`); `.on` adds a 2.5 pt lime ring and turns −4°.
public struct BBAppIconTile: View {
    let image: Image
    let fill: Color
    let crop: CGRect
    let on: Bool
    /// `crop` is the visible part of the art as fractions (x, y, width, height).
    public init(image: Image, fill: Color, crop: CGRect, on: Bool) { self.image = image; self.fill = fill; self.crop = crop; self.on = on }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .circular)
        GeometryReader { box in
            let inner = box.size.width - 5
            // Cover: the crop's shorter side fills the tile.
            let scale = inner / min(crop.width, crop.height)
            image.resizable().frame(width: scale, height: scale)
                .offset(x: -crop.minX * scale - (crop.width * scale - inner) / 2,
                        y: -crop.minY * scale - (crop.height * scale - inner) / 2)
                .frame(width: inner, height: inner, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 11.5))
                .offset(x: 2.5, y: 2.5)
        }
        .aspectRatio(1, contentMode: .fit)
        .background(shape.fill(fill))
        .overlay { shape.strokeBorder(BBColor.ink, lineWidth: 2.5) }
        .background {
            ZStack {
                shape.fill(Color.black).offset(x: 2, y: 3)
                if on { RoundedRectangle(cornerRadius: 16.5).fill(BBColor.lime).padding(-2.5) }
            }
        }
        .rotationEffect(.degrees(on ? -4 : 0))
    }
}

/// `.app.lock`: the locked icon tile (`#1C1C24`, 2 pt dashed `#4A4B58`, no drop) with a 20 pt lock over its
/// label (Barlow 800 13, tracking .04em, `#8F90A0`, the icon overlapping it by 4 pt).
public struct BBLockedIconTile: View {
    let label: Text
    public init(_ label: Text) { self.label = label }
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .circular)
        VStack(spacing: -4) {
            BBSettingsIcon(.lock, size: 20)
            label.font(BBFont.face(.barlow(800), 13, relativeTo: .caption)).tracking(13 * 0.04).textCase(.uppercase)
                .lineLimit(1).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true).frame(height: 16).padding(.horizontal, 3)
        }
        .foregroundStyle(BBSettingsInk.quiet)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .background(shape.fill(BBBodyInk.well))
        .overlay { shape.strokeBorder(BBColor.ghostLine, style: StrokeStyle(lineWidth: 2, dash: [6, 6])) }
    }
}

// MARK: - .lang

/// `.darkcard.lang`: padding 9 11; a 36 pt icon, the name 10 pt after it (Anton 19, tracking .04em) and the switch
/// on the right.
public struct BBLanguageRow<Switch: View>: View {
    let title: Text
    let control: Switch
    public init(title: Text, @ViewBuilder control: () -> Switch) { self.title = title; self.control = control() }
    public var body: some View {
        HStack(spacing: 10) {
            BBSetIcon(.globe, size: 36)
            title.font(BBFont.face(.anton, 19, relativeTo: .headline)).tracking(19 * 0.04).textCase(.uppercase)
                .lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 0)
            control
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bbDarkCard()
        .foregroundStyle(BBColor.text)
    }
}

/// `.sw2 span`: one side of the two-way switch (padding 7 11, Barlow 700 15, tracking .03em; on = lime / ink,
/// off = `#0F0F13` / `#8F90A0`). Use as the label of each side's Button inside `BBTwoWaySwitch`.
public struct BBSwitchSide: View {
    let text: Text
    let on: Bool
    public init(_ text: Text, on: Bool) { self.text = text; self.on = on }
    public var body: some View {
        text.font(BBFont.face(.barlow(700), 15, relativeTo: .subheadline)).tracking(15 * 0.03)
            .lineLimit(1).fixedSize()
            .foregroundStyle(on ? BBColor.ink : BBSettingsInk.quiet)
            .padding(.horizontal, 11).frame(maxWidth: .infinity).frame(height: 32)
            .background(on ? BBColor.lime : BBSettingsInk.switchWell)
    }
}

/// `.sw2`: two equal sides in a 2.5 pt ink frame (radius 10, clipped) with a 1.5 pt `#30303B` ring.
public struct BBTwoWaySwitch<Left: View, Right: View>: View {
    let left: Left
    let right: Right
    public init(@ViewBuilder left: () -> Left, @ViewBuilder right: () -> Right) { self.left = left(); self.right = right() }
    public var body: some View {
        // Grid columns 1fr 1fr: both sides as wide as the wider one.
        Grid(horizontalSpacing: 0) {
            GridRow { left; right }
        }
        .padding(2.5)
        .fixedSize()
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(BBColor.ink, lineWidth: 2.5) }
        .background { RoundedRectangle(cornerRadius: 11.5).fill(BBBodyInk.wellRing).padding(-1.5) }
    }
}

// MARK: - .foot

/// `.foot`: the page's closing line (Barlow 600 12, tracking .08em, `#6D6E7C`, centred, 22 pt above the bottom).
public struct BBPageFoot: View {
    let text: Text
    public init(_ text: Text) { self.text = text }
    public var body: some View {
        text.font(BBFont.face(.barlow(600), 12, relativeTo: .caption)).tracking(12 * 0.08).textCase(.uppercase)
            .foregroundStyle(BBSettingsInk.foot).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}
