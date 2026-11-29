// SPDX-License-Identifier: AGPL-3.0-only
import CoreText
import SwiftUI

/// The typefaces of the watch screens (bundled TrueType files, registered by `Lettering.register()`).
enum Typeface: Hashable {
  case anton, bangers
  case barlow(Int)  // 600, 700, 800
  case barlowItalic  // 800 italic
  case mono(Int)  // JetBrains Mono, variable weight
  case system(Int)  // San Francisco, for the rare plain label

  fileprivate func font(size: CGFloat) -> CTFont {
    switch self {
    case .anton: return CTFontCreateWithName("Anton-Regular" as CFString, size, nil)
    case .bangers: return CTFontCreateWithName("Bangers-Regular" as CFString, size, nil)
    case .barlow(let weight):
      let name =
        weight >= 800
        ? "BarlowCondensed-ExtraBold"
        : weight >= 700 ? "BarlowCondensed-Bold" : "BarlowCondensed-SemiBold"
      return CTFontCreateWithName(name as CFString, size, nil)
    case .barlowItalic:
      return CTFontCreateWithName("BarlowCondensed-ExtraBoldItalic" as CFString, size, nil)
    case .mono(let weight):
      let base = CTFontCreateWithName("JetBrainsMono-Regular" as CFString, size, nil)
      let weightAxis = 2_003_265_652  // 'wght'
      let descriptor = CTFontDescriptorCreateWithAttributes(
        [kCTFontVariationAttribute: [weightAxis: weight]] as CFDictionary)
      return CTFontCreateCopyWithAttributes(base, size, nil, descriptor)
    case .system(let weight):
      let traits = [kCTFontWeightTrait: weight >= 700 ? 0.4 : weight >= 600 ? 0.3 : 0.0]
      let descriptor = CTFontDescriptorCreateWithAttributes(
        [
          kCTFontFamilyNameAttribute: ".AppleSystemUIFont" as CFString,
          kCTFontTraitsAttribute: traits,
        ] as CFDictionary)
      return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }
  }
}

enum Lettering {
  static let files = [
    "Anton-Regular", "Bangers-Regular", "BarlowCondensed-SemiBold", "BarlowCondensed-Bold",
    "BarlowCondensed-ExtraBold", "BarlowCondensed-ExtraBoldItalic", "JetBrainsMono-Variable",
  ]
  /// Register the bundled fonts for this process. Call once at launch (app and widget extension).
  static func register(bundle: Bundle = .main) {
    for file in files {
      guard let url = bundle.url(forResource: file, withExtension: "ttf") else {
        assertionFailure("font file missing from the bundle: \(file).ttf")
        continue
      }
      CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
  }

  struct Layout {
    let path: Path
    let size: CGSize
  }
  private final class Cached { let value: Layout; init(_ value: Layout) { self.value = value } }
  nonisolated(unsafe) private static let cache: NSCache<NSString, Cached> = {
    let cache = NSCache<NSString, Cached>()
    cache.countLimit = 400
    return cache
  }()

  /// Glyph outlines of `text` laid out the way CSS lays out `font: <size>px/<lineHeight>` with
  /// `letter-spacing: <tracking>em`: the returned size is the line box, lines split at "\n".
  static func layout(
    _ text: String, _ face: Typeface, size: CGFloat, lineHeight: CGFloat, tracking: CGFloat,
    alignment: HorizontalAlignment
  ) -> Layout {
    let key = "\(text)|\(face)|\(size)|\(lineHeight)|\(tracking)|\(alignment == .leading ? 0 : alignment == .center ? 1 : 2)" as NSString
    if let hit = cache.object(forKey: key) { return hit.value }
    let font = face.font(size: size)
    let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
    let lineBox = size * lineHeight
    let baseline = (lineBox - (ascent + descent)) / 2 + ascent
    let attributes: [NSAttributedString.Key: Any] = [
      NSAttributedString.Key(kCTFontAttributeName as String): font,
      NSAttributedString.Key(kCTKernAttributeName as String): tracking * size,
    ]
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map {
      CTLineCreateWithAttributedString(NSAttributedString(string: String($0), attributes: attributes))
    }
    let widths = lines.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) }
    let width = widths.max() ?? 0
    let outline = CGMutablePath()
    for (index, line) in lines.enumerated() {
      let slack = width - widths[index]
      let originX = alignment == .leading ? 0 : alignment == .center ? slack / 2 : slack
      let originY = CGFloat(index) * lineBox + baseline
      for run in CTLineGetGlyphRuns(line) as! [CTRun] {
        let runAttributes = CTRunGetAttributes(run) as NSDictionary
        let runFont = runAttributes[kCTFontAttributeName as String] as! CTFont
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
        for i in 0..<count {
          guard let glyph = CTFontCreatePathForGlyph(runFont, glyphs[i], nil) else { continue }
          let transform = CGAffineTransform(
            a: 1, b: 0, c: 0, d: -1, tx: originX + positions[i].x, ty: originY + positions[i].y)
          outline.addPath(glyph, transform: transform)
        }
      }
    }
    let result = Layout(
      path: Path(outline), size: CGSize(width: width, height: lineBox * CGFloat(max(lines.count, 1))))
    cache.setObject(Cached(result), forKey: key)
    return result
  }
}

/// A line (or several, split at "\n") of display lettering, drawn from glyph outlines so that it can carry the
/// comic outline and hard shadow of the mockups. Sizes are in design points.
///
///     T("LEG\nDAY", .anton, 44, lineHeight: 0.92).outline(Ink.black, 7)
///
/// The view's frame is the CSS line box (`size × lineHeight` per line), so `top` / `left` values from the mockup
/// can be used unchanged. An outline of CSS width `w` is centred on the glyph edge, as `-webkit-text-stroke` is.
struct T: View {
  @Environment(\.unit) private var unit
  private let text: String
  private let face: Typeface
  private let size: CGFloat
  private var lineHeight: CGFloat
  private var tracking: CGFloat
  private var colour: Color = Ink.text
  private var alignment: HorizontalAlignment = .leading
  private var outlineColour: Color?
  private var outlineWidth: CGFloat = 0
  private var shadowColour: Color?
  private var shadowOffset: CGSize = .zero
  private var limit: CGFloat?

  init(
    _ text: String, _ face: Typeface, _ size: CGFloat, lineHeight: CGFloat = 1,
    tracking: CGFloat = 0
  ) {
    self.text = text
    self.face = face
    self.size = size
    self.lineHeight = lineHeight
    self.tracking = tracking
  }
  func colour(_ colour: Color) -> T { with { $0.colour = colour } }
  func aligned(_ alignment: HorizontalAlignment) -> T { with { $0.alignment = alignment } }
  /// CSS `-webkit-text-stroke: <width>px <colour>; paint-order: stroke fill`.
  func outline(_ colour: Color, _ width: CGFloat) -> T {
    with {
      $0.outlineColour = colour
      $0.outlineWidth = width
    }
  }
  /// CSS `text-shadow: <x>px <y>px 0 <colour>` (hard, no blur).
  func hardShadow(_ colour: Color, x: CGFloat, y: CGFloat) -> T {
    with {
      $0.shadowColour = colour
      $0.shadowOffset = CGSize(width: x, height: y)
    }
  }
  /// Never wider than this many design points: the lettering shrinks down to 62 %, then loses its tail.
  func limited(to width: CGFloat) -> T { with { $0.limit = width } }
  private func with(_ change: (inout T) -> Void) -> T {
    var copy = self
    change(&copy)
    return copy
  }

  private func fitted() -> (Lettering.Layout, CGFloat) {
    var pointSize = size * unit
    var string = text
    func make() -> Lettering.Layout {
      Lettering.layout(
        string, face, size: pointSize, lineHeight: lineHeight, tracking: tracking,
        alignment: alignment)
    }
    var layout = make()
    guard let limit else { return (layout, 1) }
    let room = limit * unit
    if layout.size.width > room + 0.5 {
      let shrink = max(0.62, room / layout.size.width)
      pointSize *= shrink
      layout = make()
      while layout.size.width > room + 0.5, string.count > 2 {
        string = String(string.dropLast(2)).trimmingCharacters(in: .whitespaces) + "…"
        layout = make()
      }
      return (layout, shrink)
    }
    return (layout, 1)
  }

  var body: some View {
    let (layout, shrink) = fitted()
    let boxHeight = size * unit * lineHeight * CGFloat(max(text.split(separator: "\n", omittingEmptySubsequences: false).count, 1))
    let stroke = StrokeStyle(lineWidth: outlineWidth * unit * shrink, lineCap: .round, lineJoin: .round)
    ZStack(alignment: .topLeading) {
      if let shadowColour {
        Group {
          if outlineColour != nil { layout.path.stroke(shadowColour, style: stroke) }
          layout.path.fill(shadowColour)
        }
        .offset(x: shadowOffset.width * unit, y: shadowOffset.height * unit)
      }
      if let outlineColour { layout.path.stroke(outlineColour, style: stroke) }
      layout.path.fill(colour)
    }
    .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
    .frame(height: boxHeight, alignment: .center)
    .accessibilityElement()
    .accessibilityLabel(Text(text.replacingOccurrences(of: "\n", with: " ")))
  }
}
