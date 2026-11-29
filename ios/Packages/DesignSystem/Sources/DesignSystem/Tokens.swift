// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import CoreText
#if canImport(UIKit)
import UIKit
#endif

public extension Color {
    /// A CSS hex colour, `0xRRGGBB`, in sRGB.
    init(bbRGB hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255,
                  green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// The v2 screen, paper and ink palette. Reserve red for overtime, abandonment and warnings.
public enum BBColor {
    public static let background = Color(bbRGB: 0x0C0C10)
    public static let card = Color(bbRGB: 0x15151B)
    public static let line = Color(bbRGB: 0x292934)
    public static let ink = Color(bbRGB: 0x09090B)
    public static let lime = Color(bbRGB: 0xB8FF00)
    public static let paper = Color(bbRGB: 0xF3EBD3)
    public static let red = Color(bbRGB: 0xFF2424)
    public static let yellow = Color(bbRGB: 0xFFD400)
    public static let text = Color(bbRGB: 0xF4F4F6)
    public static let dim = Color(bbRGB: 0x9A9BA8)
}

/// Comic dimensions in points, based on the v2 prototypes.
public enum BBMetric {
    public static let inkWidth: CGFloat = 3
    public static let cardRadius = Radius.panel
    public static let pageInset = Spacing.large
    public static let hardShadow = Shadow.panel

    /// Rhythm for dense deck strips through full-page gutters.
    public enum Spacing {
        public static let tiny: CGFloat = 4, small: CGFloat = 8, medium: CGFloat = 12
        public static let large: CGFloat = 16, section: CGFloat = 24
    }

    /// Corners from a mini card sleeve to a care balloon.
    public enum Radius {
        public static let pip: CGFloat = 5, chip: CGFloat = 8, sleeve: CGFloat = 10
        public static let panel: CGFloat = 16, care: CGFloat = 24
    }

    /// Zero-blur offsets for distinct paper elevations.
    public enum Shadow {
        public static let chip = CGSize(width: 2, height: 3)
        public static let panel = CGSize(width: 4, height: 5)
        public static let action = CGSize(width: 0, height: 6)
        public static let burst = CGSize(width: 5, height: 7)
    }

    /// Static angles for physical paper pieces and the raised TRAIN control.
    public enum Tilt {
        public static let note = Angle.degrees(-1)
        public static let chip = Angle.degrees(-2)
        public static let train = Angle.degrees(-4)
        public static let stamp = Angle.degrees(-7)
        public static let sound = Angle.degrees(-8)
    }
}

/// Dynamic Type typography. Core Text registers the host's fonts once, at first use.
public enum BBFont {
    /// A role selects a font family and its system fallback.
    public enum Role: CaseIterable {
        case display, body, balloon, sound, typewriter, digits, marker

        fileprivate var postScriptNames: [String] {
            switch self {
            case .display: return ["Anton-Regular", "Anton"]
            case .body: return ["BarlowCondensed-Bold", "BarlowCondensed-SemiBold", "BarlowCondensed-Regular"]
            case .balloon: return ["BarlowCondensed-ExtraBoldItalic", "BarlowCondensed-BoldItalic"]
            case .sound: return ["Bangers-Regular", "Bangers"]
            case .typewriter: return ["SpecialElite-Regular", "SpecialElite"]
            case .digits: return ["JetBrainsMono-Bold", "JetBrainsMonoRoman-Bold", "JetBrainsMono-Regular"]
            case .marker: return ["PermanentMarker-Regular", "PermanentMarker"]
            }
        }

        // These are system faces with scalable point sizes through Font.custom(relativeTo:).
        fileprivate var fallback: String {
            switch self {
            case .display: return "AvenirNextCondensed-Heavy"
            case .body: return "AvenirNextCondensed-DemiBold"
            case .balloon: return "AvenirNextCondensed-HeavyItalic"
            case .sound, .marker: return "ArialRoundedMTBold"
            case .typewriter: return "Courier"
            case .digits: return "Menlo-Bold"
            }
        }
    }

    private static let faces: [Role: String] = {
        let bundle = Bundle.main
        let extensions = ["otf", "ttf", "ttc"]
        var files: Set<URL> = []
        for folder in [nil, "Fonts", "Resources/Fonts"] as [String?] {
            for ext in extensions {
                for url in bundle.urls(forResourcesWithExtension: ext, subdirectory: folder) ?? [] {
                    files.insert(url)
                }
            }
        }
        // Xcode folder references preserve downloaded families in subdirectories.
        for path in ["Fonts", "Resources/Fonts"] {
            guard let folder = bundle.resourceURL?.appendingPathComponent(path),
                  let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in enumerator where extensions.contains(url.pathExtension.lowercased()) {
                files.insert(url)
            }
        }
        for url in files { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        let names = Set(CTFontManagerCopyAvailablePostScriptNames() as? [String] ?? [])
        return Dictionary(uniqueKeysWithValues: Role.allCases.map { role in
            (role, role.postScriptNames.first(where: names.contains) ?? role.fallback)
        })
    }()

    /// Makes a font with a minimum 13-point base size; Dynamic Type scales it relative to the given style.
    public static func font(_ role: Role, size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(faces[role] ?? role.fallback, size: max(13, size), relativeTo: style)
    }

    /// Exact CSS face: family, weight and style as written in `v2.css`, at the CSS pixel size (1 px = 1 pt).
    /// Unlike `font(_:size:)` this does not raise small sizes to 13 pt, so 11–12 px labels stay exact.
    /// Dynamic Type still scales it relative to `style`.
    public static func face(_ face: BBFace, _ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        _ = faces // registers the bundled files once
        let resolved = BBFace.cache(face)
        let font = Font.custom(resolved.name, size: size, relativeTo: style)
        return resolved.weight.map { font.weight($0) } ?? font
    }

    /// PostScript name the face resolves to on this device (for tests and the component gallery).
    public static func resolvedName(_ face: BBFace) -> String {
        return BBFace.cache(face).name
    }

    public static var display: Font { font(.display, size: 32, relativeTo: .largeTitle) }
    public static var body: Font { font(.body, size: 17) }
    public static var balloon: Font { font(.balloon, size: 19) }
    public static var sound: Font { font(.sound, size: 34, relativeTo: .title) }
    public static var typewriter: Font { font(.typewriter, size: 16) }
    public static var digits: Font { font(.digits, size: 18) }
    public static var marker: Font { font(.marker, size: 19) }
}

/// A font as the prototypes' CSS names it. Barlow Condensed and JetBrains Mono take the CSS weight
/// (500…800) and Barlow its italic flag; each resolves to the bundled file for exactly that weight.
public enum BBFace: Hashable, Sendable {
    /// `'Anton'` 400.
    case anton
    /// `'Bangers'` 400 (sound words).
    case bangers
    /// `'Permanent Marker'` 400 (coach scribbles, notes).
    case marker
    /// `'Special Elite'` 400 (the pact).
    case typewriter
    /// `'Barlow Condensed'` at a CSS weight; `italic` for `font-style: italic`.
    case barlow(Int, italic: Bool = false)
    /// `'JetBrains Mono'` at a CSS weight (the bundled file is variable, 100…800).
    case mono(Int)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var resolved: [BBFace: (name: String, weight: Font.Weight?)] = [:]
    static func cache(_ face: BBFace) -> (name: String, weight: Font.Weight?) {
        lock.lock(); defer { lock.unlock() }
        if let hit = resolved[face] { return hit }
        let value = face.resolvedName
        resolved[face] = value
        return value
    }

    var resolvedName: (name: String, weight: Font.Weight?) {
        let available = BBFont.availableNames
        func first(_ names: [String], _ fallback: String) -> String { names.first(where: available.contains) ?? fallback }
        switch self {
        case .anton: return (first(["Anton-Regular", "Anton"], "AvenirNextCondensed-Heavy"), nil)
        case .bangers: return (first(["Bangers-Regular", "Bangers"], "ArialRoundedMTBold"), nil)
        case .marker: return (first(["PermanentMarker-Regular", "PermanentMarker"], "ArialRoundedMTBold"), nil)
        case .typewriter: return (first(["SpecialElite-Regular", "SpecialElite"], "Courier"), nil)
        case .barlow(let weight, let italic):
            // Nearest bundled cut first, then lighter ones; italics exist for 700 and 800 only.
            let ladder: [(Int, String)] = [(400, "Regular"), (500, "Medium"), (600, "SemiBold"), (700, "Bold"), (800, "ExtraBold")]
            let ordered = ladder.sorted { abs($0.0 - weight) == abs($1.0 - weight) ? $0.0 > $1.0 : abs($0.0 - weight) < abs($1.0 - weight) }
            var names: [String] = []
            if italic {
                names += ordered.filter { $0.0 >= 700 }.map { "BarlowCondensed-\($0.1)Italic" }
            }
            names += ordered.map { "BarlowCondensed-\($0.1)" }
            return (first(names, italic ? "AvenirNextCondensed-HeavyItalic" : "AvenirNextCondensed-DemiBold"), nil)
        case .mono(let weight):
            // The variable file exposes named instances; 600 has none, so it takes the axis through Font.weight.
            let named: [Int: String] = [400: "JetBrainsMono-Regular", 500: "JetBrainsMonoRoman-Medium",
                                        700: "JetBrainsMonoRoman-Bold", 800: "JetBrainsMonoRoman-ExtraBold"]
            if let name = named[weight], available.contains(name) { return (name, nil) }
            let base = first(["JetBrainsMono-Regular"], "Menlo-Bold")
            let w: Font.Weight = weight >= 800 ? .heavy : weight >= 700 ? .bold : weight >= 600 ? .semibold : weight >= 500 ? .medium : .regular
            return (base, w)
        }
    }
}

extension BBFont {
    static let availableNames: Set<String> = {
        _ = faces
        return Set(CTFontManagerCopyAvailablePostScriptNames() as? [String] ?? [])
    }()
}

public extension View {
    /// Exact CSS face at any size, including fractional ones such as 13.5 px. `Font.custom(_:size:relativeTo:)`
    /// rounds to whole points (13.5 renders as 14), so this scales the size itself for Dynamic Type and sets a
    /// fixed-size font. Prefer it over `BBFont.face` whenever the CSS size is not a whole number.
    func bbFont(_ face: BBFace, _ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> some View {
        modifier(ExactFont(face: face, size: size, style: style))
    }
}

private struct ExactFont: ViewModifier {
    let face: BBFace
    let size: CGFloat
    let style: Font.TextStyle
    @Environment(\.dynamicTypeSize) private var typeSize
    func body(content: Content) -> some View {
        let resolved = BBFace.cache(face)
        let font = Font.custom(resolved.name, fixedSize: scaled)
        return content.font(resolved.weight.map { font.weight($0) } ?? font)
    }
    private var scaled: CGFloat {
        #if canImport(UIKit)
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return UIFontMetrics(forTextStyle: style.uiStyle).scaledValue(for: size, compatibleWith: traits)
        #else
        return size
        #endif
    }
}

#if canImport(UIKit)
private extension Font.TextStyle {
    var uiStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .callout: return .callout
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        default: return .body
        }
    }
}
#endif

/// CSS `letter-spacing` in em converted to SwiftUI tracking points.
public func bbTracking(_ em: CGFloat, _ size: CGFloat) -> CGFloat { em * size }

extension View {
    func bbPlate<S: Shape>(_ shape: S, fill: Color, outline: Color = BBColor.ink,
                           width: CGFloat = BBMetric.inkWidth,
                           shadow: CGSize = BBMetric.hardShadow) -> some View {
        background {
            ZStack {
                if shadow != .zero {
                    shape.fill(BBColor.ink).offset(x: shadow.width, y: shadow.height)
                }
                shape.fill(fill)
                shape.stroke(outline, style: StrokeStyle(lineWidth: width, lineJoin: .round))
            }
        }
    }
}
