// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// The ink patch the system time sits on, for the bright screens (lime W02 / W08, yellow W10).
///
/// watchOS always draws the time in white in the top-right corner, and no public API hides or tints it on one
/// screen: `.persistentSystemOverlays(.hidden)`, `.toolbar(.hidden, for: .navigationBar)` (with and without a
/// `NavigationStack`), `.toolbarVisibility(.hidden, for: .navigationBar)`, `.toolbarForegroundStyle(.black, for:
/// .navigationBar)` and `.toolbarColorScheme(.light, for: .navigationBar)` all leave it white (simulator, watchOS
/// 26.2, 45 mm). White on lime is unreadable, so the bright screens put a slanted comic patch under it.
/// Sized from the screenshots: the time's glyphs sit at 153–185 × 17–29 design points ("1:52"); "12:59" reaches
/// x ≈ 144. Place it last in the canvas so it covers the art and lettering beneath the time.
struct TimeTab: View {
  var colour: Color = Ink.ink
  var body: some View {
    TimePatch().fill(colour)
      .box(72, 46).at(right: -10, top: -10)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

/// A patch with a slanted left edge and a rounded lower-left corner; it runs off the top and right edges.
private struct TimePatch: Shape {
  func path(in rect: CGRect) -> Path {
    let slant = rect.width * 0.12
    let radius = rect.height * 0.24
    var path = Path()
    path.move(to: CGPoint(x: rect.minX + slant, y: rect.minY))
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
    path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
    path.addQuadCurve(
      to: CGPoint(x: rect.minX + radius * 0.16, y: rect.maxY - radius),
      control: CGPoint(x: rect.minX, y: rect.maxY))
    path.closeSubpath()
    return path
  }
}
