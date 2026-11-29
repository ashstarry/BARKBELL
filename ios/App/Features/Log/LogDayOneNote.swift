// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// The frames of the calendar's day cells, by day number (TASK-028 B2: the chalk note is laid out from them).
struct LogCellBounds: PreferenceKey {
    static var defaultValue: [Int: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// TASK-028 B2 (mock-up `b12_log.png`, middle phone): "DAY ONE / starts here" in chalk (Permanent Marker, paper and
/// lime, `.chalk` in `b12_round2.html`) inside `area` (the whole blank rows above today's row), and one hand-drawn lime
/// arrow ending just outside today's square. Fills the calendar grid it overlays; coordinates are the grid's.
///
/// The note takes the largest of its prepared sizes that fits with its tilt. Several blank rows: the two-line note on
/// the side away from today, the arrow leaving from under it (the mock-up). One blank row: the one-line note, tilted
/// less, in the part of the row beside today's column, the arrow hooking from its near end onto today's top. It never
/// reaches into today's row and never leaves the grid.
struct LogDayOneNote: View {
    let title: String
    let subtitle: String
    /// The blank rows, in the grid's coordinates.
    let area: CGRect
    /// Today's square, in the grid's coordinates.
    let target: CGRect
    /// The arrow may come in from the left (every day left of today in its row is blank); otherwise from above.
    var fromLeft = true
    /// How many whole rows `area` spans. One row gets the one-line note, its arrow leaving from the note's end; more
    /// rows get the two-line note, its arrow leaving from under it.
    var rows = 2

    private var single: Bool { rows < 2 }
    /// Today in the left half of the grid.
    private var todayLeft: Bool { target.midX < area.midX - 1 }
    /// Several rows: the note away from today. One row: the note against today's column, on its roomier side.
    private var alignment: Alignment { todayLeft == single ? .leading : .trailing }
    /// Where the note may go: the area (several rows), or the part of the row beside today's column (one row).
    private var box: CGRect {
        guard single else { return area.insetBy(dx: 6, dy: 3) }
        let gap: CGFloat = 6
        let x0 = todayLeft ? target.maxX + gap : area.minX + 2
        let x1 = todayLeft ? area.maxX - 2 : target.minX - gap
        return CGRect(x: x0, y: area.minY + 3, width: max(0, x1 - x0), height: max(0, area.height - 6))
    }

    var body: some View {
        GeometryReader { _ in
            ViewThatFits {
                if !single {
                    stacked(50)
                    stacked(42)
                    stacked(35)
                }
                line(28)
                line(23)
                line(19)
            }
            .frame(width: box.width, height: box.height)
            .position(x: box.midX, y: box.midY)
        }
        .overlayPreferenceValue(NoteBounds.self) { note in
            GeometryReader { proxy in
                if let note { arrow(from: proxy[note]).stroke(BBColor.lime, style: Self.pen) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title + ", " + subtitle))
    }

    private static let pen = StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round)

    /// Two lines, −7°: the title, then the subtitle set in under it (the prototype's 50 / 21 px, 6 px apart).
    private func stacked(_ size: CGFloat) -> some View {
        chalk(angle: -7, tilt: size * 0.3) {
            VStack(alignment: .leading, spacing: size * 0.12) {
                titleText(size)
                subtitleText(size * 0.42).padding(.leading, size * 1.16)
            }
        }
    }

    /// One line, −3°, for a single blank row.
    private func line(_ size: CGFloat) -> some View {
        chalk(angle: -3, tilt: size * 0.2) {
            HStack(alignment: .lastTextBaseline, spacing: size * 0.3) {
                titleText(size)
                subtitleText(size * 0.5)
            }
        }
    }

    private func titleText(_ size: CGFloat) -> some View {
        Text(verbatim: title).font(BBFont.face(.marker, size)).foregroundStyle(BBColor.paper)
            .shadow(color: BBColor.paper.opacity(0.5), radius: 0.5)
            .lineLimit(1).fixedSize().frame(height: size * 0.95)
    }

    private func subtitleText(_ size: CGFloat) -> some View {
        Text(verbatim: subtitle).font(BBFont.face(.marker, size)).tracking(size * 0.02).foregroundStyle(BBColor.lime)
            .lineLimit(1).fixedSize().frame(height: size * 1.05)
    }

    /// The tilted note with room above and below for its tilt, so the fit is judged on what it really covers.
    private func chalk(angle: Double, tilt: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        content()
            .fixedSize()
            .rotationEffect(.degrees(angle))
            .anchorPreference(key: NoteBounds.self, value: .bounds) { $0 }
            .padding(.vertical, tilt)
            .padding(.horizontal, single ? 2 : 20)
            .frame(maxWidth: .infinity, alignment: alignment)
    }

    /// To just outside today's square (clear of its selection outline): from under the note into its left side or onto
    /// its top; for the one-line note, from the note's end nearest today onto its top.
    private func arrow(from note: CGRect) -> Path {
        var path = Path()
        let end: CGPoint, c2: CGPoint
        if single {
            // From the note's end nearest today, out and down onto today's top.
            let start = CGPoint(x: todayLeft ? note.minX - 5 : note.maxX + 5, y: note.midY + 2)
            end = CGPoint(x: min(max(start.x, target.minX + 12), target.maxX - 12), y: target.minY - 9)
            c2 = CGPoint(x: end.x, y: start.y + (end.y - start.y) * 0.3)
            path.move(to: start)
            path.addCurve(to: end, control1: CGPoint(x: start.x + (end.x - start.x) * 0.7, y: start.y), control2: c2)
        } else {
            let start = CGPoint(x: note.minX + note.width * (alignment == .leading ? 0.32 : 0.12), y: note.maxY + 6)
            let left = fromLeft && start.x < target.minX - 30
            end = left ? CGPoint(x: target.minX - 9, y: target.midY) : CGPoint(x: target.midX - 4, y: target.minY - 9)
            let dx = end.x - start.x, dy = end.y - start.y
            c2 = left ? CGPoint(x: start.x + dx * 0.45, y: end.y) : CGPoint(x: end.x, y: start.y + dy * 0.35)
            path.move(to: start)
            path.addCurve(to: end, control1: CGPoint(x: start.x + dx * 0.05, y: start.y + dy * 0.75), control2: c2)
        }
        // An open head along the curve's last direction.
        let angle = atan2(end.y - c2.y, end.x - c2.x)
        // A short arrow gets a smaller head (never longer than about half the shaft).
        let head = min(13, max(7, (path.boundingRect.width + path.boundingRect.height) * 0.4))
        for side in [-1.0, 1.0] {
            let a = angle + .pi - side * .pi / 5.5
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x + cos(a) * head, y: end.y + sin(a) * head))
        }
        return path
    }

    private struct NoteBounds: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }
        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
    }
}
