// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// `.rays` — a sunburst of alternating wedges. `cx` / `cy` / `from` are the numbers of the mockup's
/// `repeating-conic-gradient(from <from>deg at <cx>% <cy>%, <colour> 0 <band>deg, transparent <band>deg <period>deg)`
/// (the CSS element is 160 % of the face, offset by −30 %, and that is accounted for here).
struct Rays: View {
  var cx: CGFloat = 50, cy: CGFloat = 50
  var from: Double = 0
  var colour: Color = Color.black.opacity(0.11)
  var band: Double = 7
  var period: Double = 16
  var body: some View {
    Canvas { context, size in
      let centre = CGPoint(
        x: size.width * (-0.3 + cx / 100 * 1.6), y: size.height * (-0.3 + cy / 100 * 1.6))
      let reach = (size.width + size.height) * 1.6
      var path = Path()
      var angle = from
      while angle < from + 360 {
        // CSS conic angles: 0° points up, clockwise.
        let a = (angle - 90) * .pi / 180, b = (angle + band - 90) * .pi / 180
        path.move(to: centre)
        path.addLine(to: CGPoint(x: centre.x + reach * cos(a), y: centre.y + reach * sin(a)))
        path.addLine(to: CGPoint(x: centre.x + reach * cos(b), y: centre.y + reach * sin(b)))
        path.closeSubpath()
        angle += period
      }
      context.fill(path, with: .color(colour))
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// `.halftone` — a dot screen, faded out along `angle` (CSS `-webkit-mask-image: linear-gradient(<angle>deg, #000,
/// transparent <fade>%)`).
struct Halftone: View {
  @Environment(\.unit) private var unit
  var colour: Color = Ink.ink.opacity(0.2)
  var dot: CGFloat = 1.5
  var pitch: CGFloat = 8
  var angle: Double = 160
  var fade: CGFloat = 55
  var body: some View {
    Canvas { context, size in
      let step = pitch * unit, radius = dot * unit
      var path = Path()
      var y = step / 2
      while y < size.height + step {
        var x = step / 2
        while x < size.width + step {
          path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
          x += step
        }
        y += step
      }
      context.fill(path, with: .color(colour))
    }
    .mask(GeometryReader { proxy in
      // CSS gradient line: 0deg points up, clockwise; its length makes the corners land on 0 % and 100 %.
      let w = proxy.size.width, h = proxy.size.height
      let radians = angle * .pi / 180
      let dx = sin(radians), dy = -cos(radians)
      let length = abs(w * dx) + abs(h * dy)
      let start = UnitPoint(x: 0.5 - dx * length / 2 / w, y: 0.5 - dy * length / 2 / h)
      let end = UnitPoint(x: 0.5 + dx * length / 2 / w, y: 0.5 + dy * length / 2 / h)
      LinearGradient(
        stops: [.init(color: .black, location: 0), .init(color: .clear, location: fade / 100)],
        startPoint: start, endPoint: end)
    })
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// `.burst` — the jagged comic star.
struct Burst: Shape {
  private static let points: [(CGFloat, CGFloat)] = [
    (50, 0), (59, 13), (74, 4), (76, 19), (93, 15), (87, 31), (100, 38), (89, 50), (99, 63), (85, 68),
    (90, 85), (74, 81), (70, 97), (58, 87), (47, 100), (40, 86), (25, 94), (24, 79), (7, 82), (14, 66),
    (0, 58), (11, 47), (1, 34), (16, 30), (11, 13), (28, 17), (33, 3), (43, 13),
  ]
  func path(in rect: CGRect) -> Path {
    var path = Path()
    for (index, point) in Self.points.enumerated() {
      let p = CGPoint(x: rect.minX + rect.width * point.0 / 100, y: rect.minY + rect.height * point.1 / 100)
      if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
    }
    path.closeSubpath()
    return path
  }
}

/// Sound-word lettering (`.sfx`): Bangers, thick ink outline, hard shadow, tilted.
struct SoundWord: View {
  let text: String
  var size: CGFloat = 40
  var colour: Color = Ink.yellow
  var outline: CGFloat = 5
  var shadow: CGFloat = 3
  var tilt: Double = -7
  /// Never wider than this many design points (long Spanish words shrink).
  var limit: CGFloat = 182
  init(_ text: String, size: CGFloat = 40, colour: Color = Ink.yellow, outline: CGFloat = 5, shadow: CGFloat = 3, tilt: Double = -7, limit: CGFloat = 182) {
    self.text = text
    self.size = size
    self.colour = colour
    self.outline = outline
    self.shadow = shadow
    self.tilt = tilt
    self.limit = limit
  }
  var body: some View {
    T(text, .bangers, size, lineHeight: 0.9, tracking: 0.03).colour(colour)
      .outline(Ink.ink, outline).hardShadow(Ink.ink, x: shadow, y: shadow).limited(to: limit)
      .rotationEffect(.degrees(tilt))
  }
}
