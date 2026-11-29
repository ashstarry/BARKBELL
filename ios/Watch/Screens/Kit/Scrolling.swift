// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// A watch screen whose content scrolls with the Digital Crown. The content is a column one canvas wide
/// (198 design points, centred) laid out with `\.unit`; `overlay` is drawn on the fixed design canvas above it
/// (title line, notch) over a band in the background colour that hides the content scrolling under the clock.
struct ScrollingFace<Content: View, Overlay: View>: View {
  var background: Color = .black
  /// Height of the fixed band behind the title row, in design points (0: no band, content runs to the top).
  var band: CGFloat = 30
  /// Design points scrolled at first appearance (fixtures only).
  var initialOffset: CGFloat = 0
  private let content: Content
  private let overlay: Overlay
  init(
    background: Color = .black, band: CGFloat = 30, initialOffset: CGFloat = 0,
    @ViewBuilder content: () -> Content, @ViewBuilder overlay: () -> Overlay
  ) {
    self.background = background
    self.band = band
    self.initialOffset = initialOffset
    self.content = content()
    self.overlay = overlay()
  }
  var body: some View {
    GeometryReader { proxy in
      let size = proxy.size
      let unit = min(size.width / Design.width, size.height / Design.height)
      let margin = (size.height - Design.height * unit) / 2
      ZStack {
        background
        ScrollViewReader { reader in
          ScrollView(.vertical) {
            content
              .frame(width: Design.width * unit)
              .frame(width: size.width)
              .padding(.top, margin)
              .overlay(alignment: .top) {
                Color.clear.frame(width: 1, height: 1).id(ScrollMark.start)
                  .padding(.top, margin + initialOffset * unit)
              }
          }
          .ignoresSafeArea()
          .onAppear {
            guard initialOffset > 0 else { return }
            reader.scrollTo(ScrollMark.start, anchor: .top)
          }
        }
        if band > 0 {
          background.frame(height: margin + band * unit)
            .frame(maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
        }
        ZStack(alignment: .topLeading) { overlay }
          .frame(width: Design.width * unit, height: Design.height * unit, alignment: .topLeading)
          .allowsHitTesting(false)
      }
      .frame(width: size.width, height: size.height)
      .environment(\.unit, unit)
    }
    .ignoresSafeArea()
  }
}
extension ScrollingFace where Overlay == EmptyView {
  init(
    background: Color = .black, band: CGFloat = 0, initialOffset: CGFloat = 0,
    @ViewBuilder content: () -> Content
  ) {
    self.init(
      background: background, band: band, initialOffset: initialOffset, content: content,
      overlay: { EmptyView() })
  }
}
private enum ScrollMark: Hashable { case start }

/// A fixed-height stretch of a scrolling page drawn on the design canvas: children are placed with `.at(…)`
/// exactly as on a `Face`. The backdrop runs past the canvas to the edges of the glass.
struct CanvasBand<Backdrop: View, Content: View>: View {
  @Environment(\.unit) private var unit
  let height: CGFloat
  private let backdrop: Backdrop
  private let content: Content
  init(height: CGFloat, @ViewBuilder backdrop: () -> Backdrop, @ViewBuilder content: () -> Content) {
    self.height = height
    self.backdrop = backdrop()
    self.content = content()
  }
  var body: some View {
    ZStack(alignment: .topLeading) { content }
      .frame(width: Design.width * unit, height: height * unit, alignment: .topLeading)
      .background(backdrop.padding(.horizontal, -24 * unit).clipped())
  }
}
extension CanvasBand where Backdrop == Color {
  init(height: CGFloat, _ colour: Color = .clear, @ViewBuilder content: () -> Content) {
    self.init(height: height, backdrop: { colour }, content: content)
  }
}
