// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// The muscle map's two little comic figures (b29, `docs/02` §5.57): front and back, one region per muscle the
/// recovery engine reports (openGym `recovery.js` MUSCLES), drawn in code in the app's ink language — a bold ink
/// contour round the whole figure, thin ink lines between regions, flat fills with a fine halftone, a hard offset
/// shadow. Original BARKBELL drawing (no third-party art). Regions are SVG path data in a 100 × 200 box; the left
/// half is drawn and mirrored.
public struct BBMuscleFigure: View {
    public enum Side: Sendable { case front, back }
    let side: Side
    /// Fill per muscle slug; a slug missing here is drawn as `blank`.
    let fills: [String: Color]
    let blank: Color
    public init(_ side: Side, fills: [String: Color], blank: Color = BBColor.paper) {
        self.side = side; self.fills = fills; self.blank = blank
    }

    struct Part {
        let slug: String
        let path: Path
        let mirrored: Bool
        init(_ slug: String, _ d: String, mirrored: Bool) {
            self.slug = slug; self.path = BBSVGPath.parse(d); self.mirrored = mirrored
        }
        var paths: [Path] {
            mirrored ? [path, path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 100, ty: 0))] : [path]
        }
    }

    static let front: [Part] = [
        .init("inert", "M50 3 C56.5 3 60 8 60 14.5 C60 21 56.5 26.5 50 26.5 C43.5 26.5 40 21 40 14.5 C40 8 43.5 3 50 3 Z", mirrored: false),
        .init("inert", "M45.5 24 L54.5 24 L55.5 31 L44.5 31 Z", mirrored: false),
        .init("inert", "M31 34 L45 31 L50 31 L50 100 L36.4 97 C35 88 34 70 31.8 50 Z", mirrored: true),
        .init("trapezius", "M44.5 28.5 C41 31 36 32.5 31 34 L37 35.5 L45.5 33.5 Z", mirrored: true),
        .init("side-delts", "M30.5 34 C24.5 35 21 39.5 21 46.5 C22.5 45.5 24 45 25.5 45 C25 40.5 27 37 30.5 34 Z", mirrored: true),
        .init("front-delts", "M31 34 L37.5 35.8 C37.5 40.5 34 45 28 49 C27 47.5 26 46 25.5 45 C25 40.5 27 37 31 34 Z", mirrored: true),
        .init("chest", "M49.3 34.5 L38.2 35.8 C38 40.5 35 45 31.5 48.5 C33 53.5 38 56 43 55.5 C46.5 55 48.5 53.5 49.3 52 Z", mirrored: true),
        .init("serratus", "M31.8 50 C33.5 53.5 36 55.5 38.5 56.3 L37.6 62 C35.3 60 33.5 56.5 31.8 50 Z", mirrored: true),
        .init("biceps", "M21 47.5 C22.5 46.5 24.5 46 26 46.5 C27.5 48.5 28.5 50 29 52 C29 58 27.5 63 25.5 67 C23.5 67.5 21.5 67 19.8 66 C19 59.5 19 53 21 47.5 Z", mirrored: true),
        .init("forearm", "M19.6 68 C21.5 69 23.8 69.2 25.6 68.5 C25.4 76 23.6 84 21.8 91 C20 91.3 18.4 91 17 90.3 C16.6 83 17.5 75 19.6 68 Z", mirrored: true),
        .init("inert", "M16.9 91.5 C18.6 92.3 20.4 92.4 22 92 C22.7 95 22.3 98.5 20.3 100.5 C18 101.3 15.9 100.2 15.4 97.8 C15.1 95.5 15.8 93.3 16.9 91.5 Z", mirrored: true),
        .init("abs", "M43.6 57.5 C45.8 56.8 47.8 56.4 49.4 56.4 L49.4 86.5 C47.3 86.5 45.3 86 43.8 85 C43 76 43 66 43.6 57.5 Z", mirrored: true),
        .init("obliques", "M38.6 57.5 C40 58.3 41.4 58 42.6 57.6 C42 67 42 76 42.8 85 C41 84.5 39.2 83 38 81 C37.4 73 37.6 65 38.6 57.5 Z", mirrored: true),
        .init("inert", "M37.8 82.5 C40 85.5 44 87.8 50 88 L50 100 L36.6 96 C36.4 91 36.9 86.5 37.8 82.5 Z", mirrored: true),
        .init("hip-flexors", "M38.2 87.5 C41.2 90 44.2 92 47 93 L44.5 98.5 L39.8 96.5 C38.6 93.6 38 90.6 38.2 87.5 Z", mirrored: true),
        .init("quadriceps", "M36.2 96.5 L44.2 99.4 C43.3 107 43.2 115 44.5 122.5 C44.2 131 43.2 138 41.8 144 C39.5 144.6 37.5 144.4 35.8 143.6 C33.6 134 32.8 123 33.4 112 C33.8 106 34.8 100.5 36.2 96.5 Z", mirrored: true),
        .init("adductors", "M45.2 99.6 L49.6 100.4 C49.6 107 49 114 47.6 121 C46.8 123 46 124 45.3 124.5 C44.2 117 44.1 108 45.2 99.6 Z", mirrored: true),
        .init("inert", "M35.8 144.5 C38 145.4 40.3 145.5 42.2 145 C43.3 147.2 43.4 150.5 42.6 153 C40.3 154.2 37.6 154 35.8 152.8 C35 150 35 147 35.8 144.5 Z", mirrored: true),
        .init("calves", "M35.4 154 C36.4 154.7 37.3 155 38.1 155.1 C38 163 38.5 172 39.4 182 L37.4 182.5 C35 175 33.4 165 35.4 154 Z", mirrored: true),
        .init("tibialis", "M38.9 155.2 C40.4 155.2 41.7 154.9 42.9 154.2 C44.4 162 43.6 172 41.5 182 L40.2 182.2 C39.3 172 38.8 163 38.9 155.2 Z", mirrored: true),
        .init("inert", "M37 183.5 L42 183.3 C43 186 44.5 189 45.5 192 C45.5 194.6 43 195.6 39 195.4 C35.4 195.2 33.8 194 34.4 192 C35.6 189 36.5 186.5 37 183.5 Z", mirrored: true),
    ]
    static let back: [Part] = [
        .init("inert", "M50 3 C56.5 3 60 8 60 14.5 C60 21 56.5 26.5 50 26.5 C43.5 26.5 40 21 40 14.5 C40 8 43.5 3 50 3 Z", mirrored: false),
        .init("inert", "M45.5 24 L54.5 24 L55.5 29 L44.5 29 Z", mirrored: false),
        .init("inert", "M31 34 L45 28.5 L50 28.5 L50 104 L36.4 101 C35 90 34 72 31.8 50 Z", mirrored: true),
        .init("trapezius", "M50 26 L50 50 C47.5 47 45.5 42 44 38.5 L36.5 35.5 C40 32.5 44 30 46 27 Z", mirrored: true),
        .init("side-delts", "M30.5 34 C24.5 35 21 39.5 21 46.5 C22.5 45.5 24 45 25.5 45 C25 40.5 27 37 30.5 34 Z", mirrored: true),
        .init("rear-delts", "M31 34 L36.3 35.8 C37.2 40.5 35 45.5 28 49 C27 47.5 26 46 25.5 45 C25 40.5 27 37 31 34 Z", mirrored: true),
        .init("upper-back", "M43.6 39.2 C45.2 43 47.3 47.5 49.4 50.8 L49.4 57.5 C46 56 42.5 53.5 39.8 50.2 C39.6 46 40.8 42 43.6 39.2 Z", mirrored: true),
        .init("lats", "M38.6 37.2 L42.8 39 C40 42 38.8 46 39 50.8 C42 54.6 45.8 57.4 49.4 58.8 L49.4 63 C45.5 66 42.5 70 40.6 75.5 C37.4 70 34.6 62 32.6 51 C35 47 36.6 42 38.6 37.2 Z", mirrored: true),
        .init("triceps", "M21 47.5 C22.5 46.5 24.5 46 26 46.5 C27.5 48.5 28.5 50 29 52 C29 58 27.5 63 25.5 67 C23.5 67.5 21.5 67 19.8 66 C19 59.5 19 53 21 47.5 Z", mirrored: true),
        .init("forearm", "M19.6 68 C21.5 69 23.8 69.2 25.6 68.5 C25.4 76 23.6 84 21.8 91 C20 91.3 18.4 91 17 90.3 C16.6 83 17.5 75 19.6 68 Z", mirrored: true),
        .init("inert", "M16.9 91.5 C18.6 92.3 20.4 92.4 22 92 C22.7 95 22.3 98.5 20.3 100.5 C18 101.3 15.9 100.2 15.4 97.8 C15.1 95.5 15.8 93.3 16.9 91.5 Z", mirrored: true),
        .init("lower-back", "M49.4 64.5 L49.4 86 C46 85.5 42.8 84 40.6 81.5 C41 77 42.4 72 44.6 68.6 C46 66.8 47.6 65.4 49.4 64.5 Z", mirrored: true),
        .init("gluteal", "M40.2 83 C43.2 85.4 46.5 86.8 49.6 87.2 L49.6 103.5 C45 105 39.6 104 36.4 100.6 C35.6 94.5 37.2 88 40.2 83 Z", mirrored: true),
        .init("hamstring", "M36.3 102 C39.5 104.8 43.8 105.8 46.6 105.2 C46.4 113 45.4 121 44.2 128 C43.4 134 42.6 139 41.8 144 C39.5 144.6 37.5 144.4 35.8 143.6 C33.6 134 32.8 123 33.4 112 C33.8 108 34.8 104.6 36.3 102 Z", mirrored: true),
        .init("adductors", "M47.6 105.4 L49.6 105.2 C49.6 111 49 117 47.8 122.8 C46.9 124.3 46 125.2 45.2 125.8 C46.2 118.6 47 112 47.6 105.4 Z", mirrored: true),
        .init("inert", "M35.8 144.5 C38 145.4 40.3 145.5 42.2 145 C43.3 147.2 43.4 150.5 42.6 153 C40.3 154.2 37.6 154 35.8 152.8 C35 150 35 147 35.8 144.5 Z", mirrored: true),
        .init("calves", "M35.4 154 C38 155.4 40.8 155.4 42.9 154.2 C44.8 161 44 168 41.5 175 L41.2 182 L37.4 182.5 C37 177 36.2 174 35.2 170 C34 164 34.2 159 35.4 154 Z", mirrored: true),
        .init("inert", "M37 183.5 L42 183.3 C43 186 44.5 189 45.5 192 C45.5 194.6 43 195.6 39 195.4 C35.4 195.2 33.8 194 34.4 192 C35.6 189 36.5 186.5 37 183.5 Z", mirrored: true),
    ]
    /// The abdominal wall's tendon lines and the breastbone (front only): ink detail, not regions.
    static let frontDetail = BBSVGPath.parse("M50 57 L50 86 M43.8 64.5 L56.2 64.5 M43.6 71.5 L56.4 71.5 M43.6 78.5 L56.4 78.5")

    public var body: some View {
        Canvas { context, size in
            let k = size.width / 100
            context.scaleBy(x: k, y: k)
            let parts = side == .front ? Self.front : Self.back
            let outline = 2.4 / k
            let inner = 1.0 / k
            // 1 · the bold contour: every region in ink, stroked wide, under everything.
            for part in parts {
                for p in part.paths {
                    context.fill(p, with: .color(BBColor.ink))
                    context.stroke(p, with: .color(BBColor.ink), style: StrokeStyle(lineWidth: outline, lineJoin: .round))
                }
            }
            // 2 · the fills, a fine halftone on the muscles, thin ink lines between regions.
            for part in parts {
                let fill = part.slug == "inert" ? BBColor.paper : (fills[part.slug] ?? blank)
                for p in part.paths {
                    context.fill(p, with: .color(fill))
                    if part.slug != "inert" {
                        context.drawLayer { layer in
                            layer.clip(to: p)
                            let r: CGFloat = 0.55
                            var dots = Path()
                            let box = p.boundingRect
                            var y = (box.minY / 4).rounded(.down) * 4
                            while y < box.maxY + 4 {
                                var x = (box.minX / 4).rounded(.down) * 4
                                while x < box.maxX + 4 {
                                    dots.addEllipse(in: CGRect(x: x + 1 - r, y: y + 1 - r, width: 2 * r, height: 2 * r))
                                    dots.addEllipse(in: CGRect(x: x + 3 - r, y: y + 3 - r, width: 2 * r, height: 2 * r))
                                    x += 4
                                }
                                y += 4
                            }
                            layer.fill(dots, with: .color(BBColor.ink.opacity(0.2)))
                        }
                    }
                    context.stroke(p, with: .color(BBColor.ink), style: StrokeStyle(lineWidth: inner, lineJoin: .round))
                }
            }
            if side == .front {
                context.stroke(Self.frontDetail, with: .color(BBColor.ink.opacity(0.55)),
                               style: StrokeStyle(lineWidth: 0.8 / k, lineCap: .round))
            }
        }
        .compositingGroup()
        .shadow(color: BBColor.ink, radius: 0, x: 1.5, y: 1.5)
        .accessibilityHidden(true)
    }
}

/// A minimal reader of SVG path data — absolute M, L, C, Q and Z only, which is all `BBMuscleFigure` uses.
enum BBSVGPath {
    static func parse(_ d: String) -> Path {
        var path = Path()
        var tokens: [String] = []
        var number = ""
        for ch in d {
            if "MLCQZ".contains(ch) {
                if !number.isEmpty { tokens.append(number); number = "" }
                tokens.append(String(ch))
            } else if ch == " " || ch == "," {
                if !number.isEmpty { tokens.append(number); number = "" }
            } else if ch == "-" && !number.isEmpty {
                tokens.append(number); number = "-"
            } else {
                number.append(ch)
            }
        }
        if !number.isEmpty { tokens.append(number) }
        var i = 0
        var command = "M"
        func next() -> CGFloat { defer { i += 1 }; return CGFloat(Double(tokens[i]) ?? 0) }
        func point() -> CGPoint { let x = next(); return CGPoint(x: x, y: next()) }
        while i < tokens.count {
            if Double(tokens[i]) == nil { command = tokens[i]; i += 1; if command == "Z" { path.closeSubpath(); continue } }
            switch command {
            case "M": path.move(to: point()); command = "L"
            case "L": path.addLine(to: point())
            case "C": let a = point(), b = point(), c = point(); path.addCurve(to: c, control1: a, control2: b)
            case "Q": let a = point(), b = point(); path.addQuadCurve(to: b, control: a)
            default: i += 1
            }
        }
        return path
    }
}
