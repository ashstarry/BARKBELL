// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// `.bar` — the thin progress bar under a big clock (98 × 7 on the rest and cardio pages).
struct ProgressBar: View {
  @Environment(\.unit) private var unit
  let fraction: Double
  var fill: Color = Ink.lime
  var body: some View {
    GeometryReader { proxy in
      ZStack(alignment: .leading) {
        Capsule().fill(Color(hex: 0x23232C))
        Capsule().fill(fill)
          .frame(width: proxy.size.width * CGFloat(min(1, max(0, fraction))))
      }
      .clipShape(Capsule())
    }
    .overlay(Capsule().inset(by: -1 * unit).stroke(Ink.black, lineWidth: 2 * unit))
    .accessibilityHidden(true)
  }
}

/// The filled heart before a heart rate (the mock-up's "♥", drawn so it sits on the numerals' baseline).
struct HeartGlyph: View {
  @Environment(\.unit) private var unit
  var size: CGFloat = 13
  var colour: Color = Ink.lime
  var body: some View {
    HeartShape().fill(colour)
      .frame(width: size * unit, height: size * 0.9 * unit)
      .accessibilityHidden(true)
  }
}
/// The small live heart rate in a corner of the rest screens: a heart and whole beats, no unit. Shown only
/// while the wrist has a fresh reading; with none it is absent and leaves no gap.
struct Pulse: View {
  @Environment(\.unit) private var unit
  let bpm: Double
  var colour: Color = Ink.lime
  var outline: Color? = Ink.black
  var body: some View {
    HStack(spacing: 3 * unit) {
      HeartGlyph(size: 11, colour: colour)
      Chip(String(Int(bpm.rounded())), colour: colour, size: 13, outline: outline)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("\(Int(bpm.rounded()))"))
  }
}
struct HeartShape: Shape {
  func path(in rect: CGRect) -> Path {
    let w = rect.width, h = rect.height
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * w, y: rect.minY + y * h) }
    var path = Path()
    path.move(to: p(0.5, 1))
    path.addCurve(to: p(0, 0.3), control1: p(0.28, 0.8), control2: p(0, 0.6))
    path.addCurve(to: p(0.5, 0.14), control1: p(0, 0.02), control2: p(0.36, -0.06))
    path.addCurve(to: p(1, 0.3), control1: p(0.64, -0.06), control2: p(1, 0.02))
    path.addCurve(to: p(0.5, 1), control1: p(1, 0.6), control2: p(0.72, 0.8))
    path.closeSubpath()
    return path
  }
}

/// The crossed-out signal of the link chip (the mock-up's 24 × 24 inline SVG).
struct WifiOffGlyph: View {
  @Environment(\.unit) private var unit
  var colour: Color = Ink.yellow
  /// Stroke width in the 24-unit view box.
  var weight: CGFloat = 2.6
  var body: some View {
    GeometryReader { proxy in
      let s = proxy.size.width / 24
      Path { path in
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        path.move(to: p(3, 3))
        path.addLine(to: p(21, 21))
        path.move(to: p(8.5, 16.5))
        path.addQuadCurve(to: p(15.5, 16.5), control: p(12, 13.6))
        path.move(to: p(5, 13))
        path.addQuadCurve(to: p(9, 10.5), control: p(6.8, 11.4))
        path.move(to: p(19, 13))
        path.addQuadCurve(to: p(14, 10.2), control: p(16.8, 10.9))
        path.move(to: p(12, 20))
        path.addLine(to: p(12.01, 20))
      }
      .stroke(colour, style: StrokeStyle(lineWidth: weight * s, lineCap: .round, lineJoin: .round))
    }
    .accessibilityHidden(true)
  }
}
