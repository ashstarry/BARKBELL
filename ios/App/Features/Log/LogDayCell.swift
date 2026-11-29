// SPDX-License-Identifier: AGPL-3.0-only
import DesignSystem
import SwiftUI

/// `BBCalendarDay` (`.d`, DesignSystem/Log.swift) with the cell height as a parameter, so the LOG tab can draw a
/// six-row month on one iPhone 15 Pro screen (TASK-026). Everything else is the design component's, value for value:
/// radius 9, the date (Mono 800 13) 5 / 2 pt inside the border, the 26 pt mark 6 pt right and down of the centre,
/// `selected` lifting it (3 pt white outline 1 pt outside, −3°, ×1.06, 3 4 hard drop).
// DECISION: kept beside the screen rather than in DesignSystem (another builder's package); the lead may fold the
// `height` parameter into `BBCalendarDay` and delete this copy.
struct LogDayCell: View {
    let day: Int
    let kind: BBCalendarDay.Kind
    let selected: Bool
    let record: Text
    /// The designed 50 pt, or the denser 46 / 43 pt.
    var height: CGFloat = 50
    /// TASK-028 B2: the next planned training day: a faint outlined bolt (`.ghost`, b12_round2.html) on a future day.
    var nextTraining = false
    @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1

    var body: some View {
        let style = self.style
        ZStack(alignment: .topLeading) {
            mark.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(verbatim: String(day)).font(BBFont.face(.mono(800), 13, relativeTo: .caption))
                .foregroundStyle(style.date).lineLimit(1).fixedSize()
                .frame(height: 17).padding(.leading, style.border.rounded(.down) + 5).padding(.top, style.border.rounded(.down) + 2)
        }
        .frame(maxWidth: .infinity).frame(height: height * max(1, min(scale, 1.3)))
        .background {
            let shape = RoundedRectangle(cornerRadius: 9)
            ZStack {
                if selected { shape.fill(Color.black).offset(x: 3, y: 4) }
                shape.fill(style.fill)
                if style.dashed {
                    shape.inset(by: style.border / 2).stroke(style.edge, style: StrokeStyle(lineWidth: style.border, dash: [2.5, 2]))
                } else {
                    shape.strokeBorder(style.edge, lineWidth: style.border)
                }
            }
        }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 13).strokeBorder(Color.white, lineWidth: 3).padding(-4)
            }
        }
        .scaleEffect(selected ? 1.06 : 1).rotationEffect(.degrees(selected ? -3 : 0))
        .zIndex(selected ? 2 : 0)
    }

    /// How far the mark sits below the centre: 6 pt in the designed cell, less in a shorter one.
    private var drop: CGFloat { max(3, 6 - (50 - height) / 2) }
    /// How far right of the centre: 6 pt in the designed cell, a little more in a shorter one (clear of the date).
    private var shift: CGFloat { 6 + (50 - height) / 2 }

    private struct Style { var fill: Color; var edge: Color; var border: CGFloat; var dashed: Bool; var date: Color }
    private var style: Style {
        let dash = Color(bbRGB: 0x2F303B), date = Color(bbRGB: 0x8A8B99)
        switch kind {
        case .rest: return Style(fill: .clear, edge: dash, border: 1.5, dashed: true, date: BBColor.grip)
        case .future: return Style(fill: .clear, edge: dash, border: 1.5, dashed: true, date: date)
        case .trained, .madeUp: return Style(fill: Color(bbRGB: 0x12160A), edge: Color(bbRGB: 0x34430A), border: 1.5, dashed: false, date: date)
        case .record: return Style(fill: Color(bbRGB: 0x1C1803), edge: BBColor.yellow, border: 2, dashed: false, date: date)
        case .cardio: return Style(fill: .clear, edge: Color(bbRGB: 0x3A2424), border: 1.5, dashed: false, date: date)
        case .shield: return Style(fill: Color(bbRGB: 0x0F1D27), edge: Color(bbRGB: 0x27506B), border: 1.5, dashed: false, date: date)
        case .missed: return Style(fill: Color(bbRGB: 0x230808), edge: BBColor.red, border: 2, dashed: false, date: BBColor.rose)
        case .today: return Style(fill: .clear, edge: BBColor.lime, border: 2.5, dashed: false, date: BBColor.lime)
        }
    }

    @ViewBuilder private var mark: some View {
        switch kind {
        case .future where nextTraining:
            LogGhostBolt().stroke(BBColor.lime, style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                .frame(width: 20, height: 20).opacity(0.75).offset(x: shift, y: drop)
        case .rest, .future: Color.clear
        case .trained: BBMarkIcon(.tick, size: 26, stroke: 3.3).foregroundStyle(BBColor.lime).offset(x: shift, y: drop)
        case .madeUp:
            ZStack {
                BBMarkIcon(.tick, size: 26, stroke: 3.3).offset(x: shift, y: drop)
                BBMarkIcon(.madeUp, size: 14, stroke: 2.2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 5).padding(.trailing, 5)
            }
            .foregroundStyle(BBColor.lime)
        case .record:
            BBStrokedLettering(record, face: .bangers, size: 17, fill: BBColor.yellow, stroke: 1, drop: CGSize(width: 2, height: 2))
                .rotationEffect(.degrees(-9)).offset(x: 4, y: drop + 1)
        case .cardio: BBMarkIcon(.run, size: 26, stroke: 2.6).foregroundStyle(BBColor.rose).offset(x: shift, y: drop)
        case .shield: BBMarkIcon(.shield, size: 26, stroke: 2.3).foregroundStyle(Color(bbRGB: 0x7CC7F0)).offset(x: shift, y: drop)
        case .missed: BBMarkIcon(.cross, size: 26, stroke: 3.4).foregroundStyle(BBColor.red).offset(x: shift, y: drop)
        case .today(let trained):
            if trained { BBMarkIcon(.tick, size: 26, stroke: 3.3).foregroundStyle(BBColor.lime).offset(x: shift, y: drop) }
            else { BBMarkIcon(.bolt, size: 26).foregroundStyle(BBColor.lime).offset(x: shift, y: drop) }
        }
    }
}

extension LogDayCell {
    /// TASK-028 B2: a day before the first day: no square, only the date, faint (`.dn`: `#3B3C48`), where a cell's
    /// date sits.
    struct Blank: View {
        let day: Int
        var height: CGFloat = 50
        @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1

        var body: some View {
            Text(verbatim: String(day)).font(BBFont.face(.mono(800), 13, relativeTo: .caption))
                .foregroundStyle(Color(bbRGB: 0x3B3C48)).lineLimit(1).fixedSize()
                .frame(height: 17).padding(.leading, 6).padding(.top, 3)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: height * max(1, min(scale, 1.3)), alignment: .top)
        }
    }
}

/// The prototype's bolt outline (`M13.5 2.5 6 13.5h5l-1 8 8-11.5h-5z` in a 24 pt box), scaled to the frame.
struct LogGhostBolt: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [(13.5, 2.5), (6, 13.5), (11, 13.5), (10, 21.5), (18, 10), (13, 10)]
        var path = Path()
        for (index, point) in points.enumerated() {
            let p = CGPoint(x: rect.minX + point.0 / 24 * rect.width, y: rect.minY + point.1 / 24 * rect.height)
            if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }
}
