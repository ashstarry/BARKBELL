// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

// The watch screens are drawn on a fixed 198 × 242 design canvas (the 45 mm watch, as in
// prototypes-and-scripts/v2/watch/watch.css: 1 CSS px = 1 design point). `unit` is the number of screen points
// per design point on this watch; every size and position below is written in design points and multiplied by it.

private struct UnitKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
  /// Screen points per design point (1 on the 45 mm watch, 0.818 on the 40 mm one).
  var unit: CGFloat {
    get { self[UnitKey.self] }
    set { self[UnitKey.self] = newValue }
  }
}

enum Design {
  static let width: CGFloat = 198
  static let height: CGFloat = 242
}

/// One watch screen: a full-bleed backdrop and a design canvas centred on it.
/// Children of the canvas are placed with `.at(…)` in design points; nothing is clipped to the canvas, so art
/// that hangs over the edge runs to the edge of the glass.
struct Face<Backdrop: View, Content: View>: View {
  private let backdrop: Backdrop
  private let content: Content
  init(@ViewBuilder backdrop: () -> Backdrop, @ViewBuilder content: () -> Content) {
    self.backdrop = backdrop()
    self.content = content()
  }
  var body: some View {
    GeometryReader { proxy in
      let size = proxy.size
      let unit = min(size.width / Design.width, size.height / Design.height)
      ZStack {
        backdrop.frame(width: size.width, height: size.height).clipped()
        ZStack(alignment: .topLeading) { content }
          .frame(width: Design.width * unit, height: Design.height * unit, alignment: .topLeading)
      }
      .frame(width: size.width, height: size.height)
      .environment(\.unit, unit)
    }
    .ignoresSafeArea()
  }
}
extension Face where Backdrop == Color {
  /// A screen on a flat colour (black unless given).
  init(_ colour: Color = .black, @ViewBuilder content: () -> Content) {
    self.init(backdrop: { colour }, content: content)
  }
}

private struct Placement: ViewModifier {
  @Environment(\.unit) private var unit
  let alignment: Alignment
  let x: CGFloat, y: CGFloat
  func body(content: Content) -> some View {
    // A frame of exactly the canvas: art wider than the canvas overflows it (as in CSS) instead of widening it.
    content
      .frame(width: Design.width * unit, height: Design.height * unit, alignment: alignment)
      .offset(x: x * unit, y: y * unit)
  }
}
private struct Box: ViewModifier {
  @Environment(\.unit) private var unit
  let width: CGFloat?, height: CGFloat?
  let alignment: Alignment
  func body(content: Content) -> some View {
    content.frame(
      width: width.map { $0 * unit }, height: height.map { $0 * unit }, alignment: alignment)
  }
}
extension View {
  /// CSS `left` / `top`.
  func at(_ left: CGFloat, _ top: CGFloat) -> some View {
    modifier(Placement(alignment: .topLeading, x: left, y: top))
  }
  /// CSS `right` / `top`.
  func at(right: CGFloat, top: CGFloat) -> some View {
    modifier(Placement(alignment: .topTrailing, x: -right, y: top))
  }
  /// CSS `left` / `bottom`.
  func at(left: CGFloat, bottom: CGFloat) -> some View {
    modifier(Placement(alignment: .bottomLeading, x: left, y: -bottom))
  }
  /// CSS `right` / `bottom`.
  func at(right: CGFloat, bottom: CGFloat) -> some View {
    modifier(Placement(alignment: .bottomTrailing, x: -right, y: -bottom))
  }
  /// Horizontally centred on the canvas, CSS `top`.
  func atCentre(top: CGFloat) -> some View {
    modifier(Placement(alignment: .top, x: 0, y: top))
  }
  /// Horizontally centred on the canvas, CSS `bottom`.
  func atCentre(bottom: CGFloat) -> some View {
    modifier(Placement(alignment: .bottom, x: 0, y: -bottom))
  }
  /// CSS `width` / `height` in design points.
  func box(_ width: CGFloat? = nil, _ height: CGFloat? = nil, alignment: Alignment = .center)
    -> some View
  {
    modifier(Box(width: width, height: height, alignment: alignment))
  }
}

/// The palette of watch.css.
enum Ink {
  static let black = Color(hex: 0x000000)
  static let night = Color(hex: 0x0B0B0E)
  static let ink = Color(hex: 0x09090B)
  static let card = Color(hex: 0x15151B)
  static let line = Color(hex: 0x2C2C37)
  static let lime = Color(hex: 0xB8FF00)
  static let paper = Color(hex: 0xF3EBD3)
  static let red = Color(hex: 0xFF2424)
  static let yellow = Color(hex: 0xFFD400)
  static let text = Color(hex: 0xF4F4F6)
  static let dim = Color(hex: 0x9A9BA8)
}
extension Color {
  init(hex: UInt32, alpha: Double = 1) {
    self.init(
      .sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255, opacity: alpha)
  }
}

/// Reads the design unit for one-off drawing code.
struct Scaled<Content: View>: View {
  @Environment(\.unit) private var unit
  let content: (CGFloat) -> Content
  init(@ViewBuilder _ content: @escaping (CGFloat) -> Content) { self.content = content }
  var body: some View { content(unit) }
}
